import SwiftUI

enum Tab: CaseIterable {
    case home, cards, decks, market

    var name: String {
        switch self {
        case .home: "Home"
        case .cards: "Cards"
        case .decks: "Decks"
        case .market: "Market"
        }
    }
    var icon: Icon {
        switch self {
        case .home: .home
        case .cards: .cards
        case .decks: .decks
        case .market: .market
        }
    }
}

/// The cards you opened a card from: you can swipe to the ones beside it.
final class CardList: Hashable {
    /// Says where the cards come from: "Your search", or the name of a collection or set.
    let name: String, tiles: [Tile]
    /// These are only the newest cards of this collection or list; the card's page reads all of them.
    let newestOf: PlaceKey?
    /// With those that aren't in `tiles` yet.
    let count: Int
    init(_ name: String, _ tiles: [Tile]) { (self.name, self.tiles, newestOf, count) = (name, tiles, nil, tiles.count) }
    init(_ shelf: Shelf, of place: PlaceKey) { (name, tiles, newestOf, count) = (shelf.name, shelf.tiles, shelf.tiles.count < shelf.allTiles ? place : nil, shelf.allTiles) }
    func place(of id: Int, foil: Bool) -> Int? { tiles.firstIndex { $0.idProduct == id && $0.foil == foil } }
    static func == (a: CardList, b: CardList) -> Bool { a === b }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// A page on top of a tab's own.
enum Route: Hashable {
    /// Without a list, the card is shown among those of its set.
    case card(Int, foil: Bool, in: CardList? = nil)
    case deck(Int)
    case cards(CardsAsked)
    /// A collection or a list.
    case place(PlaceKey)
    /// The cards there are, to add some of them to a place.
    case adding(PlaceKey?)
    /// The cloud backup.
    case cloud
    /// The cards of a scan session. `ready`: how many could be added when it was opened.
    case session(Int, ready: Int)
    /// The cards of a session that need you, one after the other; or only this scan of it.
    case checking(session: Int, scan: Int? = nil)

    /// The collection, list or deck it is about.
    var place: PlaceKey? {
        switch self {
        case .place(let place): place
        case .deck(let id): PlaceKey(kind: .deck, id: id)
        case .adding(let place): place
        case .card, .cards, .cloud, .session, .checking: nil
        }
    }
}

/// A collection, a list or a deck.
struct PlaceKey: Hashable, Codable {
    let kind: PlaceKind, id: Int
}

/// "Added to Binder", for a few seconds.
struct Notice: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var action: Action?

    enum Action: Equatable {
        /// Takes it back, for Rules.undo.
        case undo(String)
        case openDeck(Int)

        var name: String {
            switch self {
            case .undo: "Undo"
            case .openDeck: "Open deck"
            }
        }
    }
}

/// One of the pages that are still made as a web page, by its path, e.g. "/settings/data".
struct WebPage: Identifiable {
    let path: String
    var id: String { path }
}

/// Something small that this phone remembers. What matters is in the database, which has a backup.
private struct Kept<Value: Codable> {
    private let key: String
    var value: Value { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) } }

    init(_ key: String, _ usual: Value) {
        self.key = key
        value = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } ?? usual
    }
}

/// Which page is open. Each tab remembers its own.
@MainActor @Observable
final class Navigator {
    private(set) var tab = Tab.home
    var paths: [Tab: [Route]] = [:] {
        didSet {
            if paths != oldValue { bar.pagesChanged(open: isOpen) }
        }
    }
    /// Tabs that have been opened, so that the others don't read anything yet.
    private(set) var visited: Set<Tab> = [.home]
    /// Goes up when the page should scroll to its top.
    private(set) var toTop = 0
    /// The web page that lies over everything.
    var cover: WebPage?
    /// The scanner lies over the pages, but under the bar, which goes along with it.
    var scanning = false {
        didSet { if scanning != oldValue { bar.pagesChanged(open: isOpen) } }
    }
    var notice: Notice?

    /// The bar over the pages.
    let bar = BarState()
    var barInFront: BarKey { scanning ? .scanner : BarKey(tab, paths[tab]?.last) }
    var barBehind: BarKey { BarKey(tab, paths[tab]?.dropLast().last) }
    private func isOpen(_ page: BarKey) -> Bool {
        switch page {
        case .first: true
        case .page(let tab, let route): paths[tab]?.contains(route) == true
        case .scanner: scanning
        }
    }
    /// A page that is on its way out has nothing to say any more.
    func say(_ look: PageBar, for page: BarKey) { if isOpen(page) { bar.say(look, for: page) } }

    // MARK: where a card goes that you add

    private var lastPlace = Kept<PlaceKey?>("add.place", nil)
    /// You chose that after you came to the page of a place, so it comes before the place of the page.
    private var choseLast = false

    /// The place whose page you came from, or the one you chose since then.
    var target: PlaceKey? { (choseLast ? nil : paths[tab]?.reversed().lazy.compactMap(\.place).first) ?? lastPlace.value }

    func added(to place: PlaceKey) { (lastPlace.value, choseLast) = (place, true) }

    // MARK: cards you looked at

    private var lastSeen = Kept<[CardSeen]>("cards.seen", [])
    /// Newest first. Only this phone knows them: they aren't in the backup.
    var seen: [CardSeen] { lastSeen.value }

    func saw(_ card: CardSeen) { lastSeen.value = Array(([card] + seen.filter { $0 != card }).prefix(20)) }

    // MARK: moving about

    /// The tab you are on takes you back to its own page, and from there to its top.
    func tap(_ tapped: Tab) {
        if tapped != tab { show(tapped) } else if paths[tab]?.isEmpty == false { paths[tab] = [] } else { toTop += 1 }
    }

    func show(_ tab: Tab, _ path: [Route]? = nil) {
        visited.insert(tab)
        choseLast = false
        bar.tabShown(another: tab != self.tab)
        self.tab = tab
        if let path { paths[tab] = path }
    }

    func back() { if paths[tab]?.isEmpty == false { paths[tab]?.removeLast() } }

    /// Closes this page and the ones on top of it, when it has nothing to show any more.
    func leave(_ route: Route) {
        for (tab, path) in paths { if let at = path.firstIndex(of: route) { paths[tab] = Array(path[..<at]) } }
    }

    func push(_ route: Route) {
        switch route {
        case .place, .deck: choseLast = false
        case .card, .cards, .adding, .cloud, .session, .checking: break
        }
        paths[tab, default: []].append(route)
    }

    func search(_ words: String, mine: Bool = false) {
        var asked = CardsAsked.usual
        (asked.q, asked.mine) = (words, mine)
        push(.cards(asked))
    }

    /// A link on a web page to one that is native. False when there is no such page.
    @discardableResult func open(_ address: String) -> Bool {
        guard let url = URLComponents(string: address) else { return false }
        let parts = url.path.split(separator: "/").map(String.init), values = url.queryItems ?? []
        switch parts.first {
        case nil: show(.home, [])
        case "cards":
            var asked = CardsAsked.usual
            asked.q = values.first { $0.name == "q" }?.value ?? ""
            asked.mine = values.first { $0.name == "scope" }?.value != "all"
            show(.cards, asked == .all ? [] : [.cards(asked)])
        case "card":
            guard let id = parts.dropFirst().first.flatMap(Int.init) else { return false }
            push(.card(id, foil: false))
        case "decks": show(.decks, parts.dropFirst().first.flatMap(Int.init).map { [.deck($0)] } ?? [])
        case "cloud": show(.home, [.cloud])
        case "market": show(.market, [])
        case "scan" where parts.count == 1: scanning = true
        default: return false
        }
        cover = nil
        return true
    }
}

extension CardsAsked {
    /// Your cards, without a search or filters.
    static let usual = CardsAsked(mine: true, q: "", reversed: false, colors: "", colorWay: .has, types: [], rarities: [], sets: [], tags: [], finish: .all, gain: .all, bought: .any, everyPrinting: false, table: false, limit: firstCards)
    /// Every card there is.
    static var all: CardsAsked {
        var asked = usual
        asked.mine = false
        return asked
    }
    /// In the order of a shelf on Home, which begins with the same cards.
    static func newest(of place: PlaceKey) -> CardsAsked {
        var asked = of(place)
        (asked.sort, asked.everyPrinting) = (.added, true)
        return asked
    }
    /// The cards of a collection or list.
    static func of(_ place: PlaceKey) -> CardsAsked {
        var asked = usual
        if place.kind == .list { (asked.mine, asked.list) = (false, place.id) } else { asked.collection = place.id }
        return asked
    }
}
