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
    init(_ name: String, _ tiles: [Tile]) { (self.name, self.tiles) = (name, tiles) }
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
}

/// A collection, a list or a deck.
struct PlaceKey: Hashable, Codable {
    let kind: PlaceKind, id: Int
}

/// "Added to Binder", for a few seconds.
struct Notice: Identifiable, Equatable {
    let id = UUID()
    let text: String
    /// Takes it back, for Rules.undo.
    var undo: String?
}

/// What lies over everything.
enum Cover: Identifiable, Hashable {
    case scanner
    /// One of the pages that are still made as a web page, by its path, e.g. "/settings/data".
    case web(String)
    var id: Self { self }
}

/// Which page is open. Each tab remembers its own.
@MainActor @Observable
final class Navigator {
    private(set) var tab = Tab.home
    var paths: [Tab: [Route]] = [:] {
        didSet {
            guard paths != oldValue else { return }
            (typing, swipe, switched) = (false, nil, false)
            bars = bars.filter { key, _ in key.route.map { paths[key.tab]?.contains($0) == true } ?? true }
        }
    }
    /// Tabs that have been opened, so that the others don't read anything yet.
    private(set) var visited: Set<Tab> = [.home]
    /// Goes up when the page should scroll to its top.
    private(set) var toTop = 0
    var cover: Cover?
    var notice: Notice?

    // MARK: the bar over the pages

    /// What each open page said its bar holds.
    private(set) var bars: [BarKey: PageBar] = [:]
    /// The keyboard is up for the bar's search field, or should come up.
    var typing = false
    /// You are swiping back to the page behind; `leaving` once you let go and that goes on by itself.
    enum Swipe: Equatable {
        case dragging(Double), leaving
        var part: Double? { if case .dragging(let part) = self { part } else { nil } }
    }
    var swipe: Swipe?
    /// The last thing that changed the bar's page was another tab.
    private(set) var switched = false

    var barInFront: BarKey { BarKey(tab: tab, route: paths[tab]?.last) }
    var barBehind: BarKey { BarKey(tab: tab, route: paths[tab]?.dropLast().last) }
    func look(_ key: BarKey) -> BarLook { bars[key]?.look ?? BarLook(key.route) }

    func say(_ bar: PageBar, for key: BarKey) {
        guard key.route.map({ paths[key.tab]?.contains($0) == true }) ?? true else { return }  // it is on its way out
        bars[key] = bar
    }

    /// The field shows it at once; the page follows.
    func typed(_ text: String, for key: BarKey) {
        if case .search(_, let filters) = bars[key]?.look.middle { bars[key]?.look.middle = .search(text, filters: filters) }
        bars[key]?.onType(text)
    }

    // MARK: where a card goes that you add

    /// Where you put a card last.
    private var last = UserDefaults.standard.data(forKey: "add.place").flatMap { try? JSONDecoder().decode(PlaceKey.self, from: $0) }
    /// That was after you came to the page of a place.
    private var instead = false

    /// The place whose page you came from, or the one you chose since then.
    var target: PlaceKey? {
        let from = instead ? nil : (paths[tab] ?? []).reversed().lazy.compactMap { route -> PlaceKey? in
            switch route {
            case .place(let place): place
            case .deck(let id): PlaceKey(kind: .deck, id: id)
            case .adding(let place): place
            default: nil
            }
        }.first
        return from ?? last
    }

    func added(to place: PlaceKey) {
        (last, instead) = (place, true)
        UserDefaults.standard.set(try? JSONEncoder().encode(place), forKey: "add.place")
    }

    // MARK: cards you looked at

    /// Newest first. Only this phone knows them: they aren't in the backup.
    private(set) var seen = UserDefaults.standard.data(forKey: "cards.seen").flatMap { try? JSONDecoder().decode([CardSeen].self, from: $0) } ?? []

    func saw(_ card: CardSeen) {
        seen = Array(([card] + seen.filter { $0 != card }).prefix(20))
        UserDefaults.standard.set(try? JSONEncoder().encode(seen), forKey: "cards.seen")
    }

    // MARK: moving about

    /// The tab you are on takes you back to its own page, and from there to its top.
    func tap(_ tapped: Tab) {
        if tapped != tab { show(tapped) } else if paths[tab]?.isEmpty == false { paths[tab] = [] } else { toTop += 1 }
    }

    func show(_ tab: Tab, _ path: [Route]? = nil) {
        visited.insert(tab)
        (switched, instead) = (tab != self.tab, false)
        self.tab = tab
        if let path { paths[tab] = path }
    }

    func back() { if paths[tab]?.isEmpty == false { paths[tab]?.removeLast() } }

    func push(_ route: Route) {
        switch route {
        case .place, .deck: instead = false
        default: break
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
            show(.cards, asked == .usual ? [] : [.cards(asked)])
        case "card":
            guard let id = parts.dropFirst().first.flatMap(Int.init) else { return false }
            push(.card(id, foil: false))
        case "decks": show(.decks, parts.dropFirst().first.flatMap(Int.init).map { [.deck($0)] } ?? [])
        case "market": show(.market, [])
        case "scan" where parts.count == 1:
            cover = .scanner
            return true
        default: return false
        }
        cover = nil
        return true
    }
}

extension CardsAsked {
    /// Your cards, without a search or filters.
    static let usual = CardsAsked(mine: true, q: "", reversed: false, colors: "", types: [], rarities: [], finish: .all, gain: .all, bought: .any, everyPrinting: false, table: false, limit: firstCards)
    /// Every card there is.
    static var all: CardsAsked {
        var asked = usual
        asked.mine = false
        return asked
    }
    /// The cards of a collection or list.
    static func of(_ place: PlaceKey) -> CardsAsked {
        var asked = usual
        if place.kind == .list { (asked.mine, asked.list) = (false, place.id) } else { asked.collection = place.id }
        return asked
    }
    /// How many of all cards come at once.
    static let firstCards = 120
}
