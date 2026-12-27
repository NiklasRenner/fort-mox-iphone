import SwiftUI

/// Your cards, or every card there is, with a search field and filters. A collection and a list are the same page, with
/// only their cards; and so is the page to add cards from.
struct CardsScreen: View {
    enum Kind: Hashable {
        case tab
        /// On top of another page: a set, or a label of a card.
        case search
        case place(PlaceKey)
        /// Each card has a + of its own, which adds to this place, if there is one.
        case adding(PlaceKey?)
    }
    private enum Sheet: Identifiable {
        case filters, add(Tile), addMany([Tile], got: Bool), got(Tile), move([Int]), cover, empty
        var id: String {
            switch self {
            case .filters: "filters"
            case .add(let tile): "add \(tile.id)"
            case .got(let tile): "got \(tile.id)"
            case .addMany: "many"
            case .move: "move"
            case .cover: "cover"
            case .empty: "empty"
            }
        }
    }

    let kind: Kind
    @State private var asked: CardsAsked
    @State private var found: CardsFound?
    @State private var view: PlaceView?
    @State private var list = CardList("", [])
    @State private var started = false
    @State private var adding: Bool
    /// The cards you selected, by the ids of their tiles; nil while you aren't selecting.
    @State private var selected: [String: Tile]?
    @State private var sheet: Sheet?
    @State private var renaming = Naming()
    @State private var deleting = false
    @State private var act = Act()
    /// What a look at the top belongs to: another search starts at its top, more cards of the same don't.
    @State private var look = 0
    @AppStorage("cards.table") private var table = false
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    init(asked: CardsAsked, kind: Kind) {
        self.kind = kind
        _asked = State(initialValue: asked)
        let adding = if case .adding = kind { true } else { false }
        _adding = State(initialValue: adding)
    }

    private var place: PlaceKey? { if case .place(let place) = kind { place } else { nil } }
    private var into: PlaceKey? { if case .adding(let place) = kind { place } else { nil } }
    /// These are cards you own, so that they can be moved and removed.
    private var owned: Bool { asked.mine && asked.list == nil }

    var body: some View {
        Page(art: art, room: Screen.barRoom + (kind == .tab ? 68 : 0) + (selected == nil ? 0 : 54), top: look) {
            if place != nil { placeHead } else {
                TitleRow(title: found.map { Format.plural($0.count, "card") } ?? " ") {
                    Choice(name: "Which cards", value: $asked.mine, options: [(true, "Mine"), (false, "All cards")])
                }
            }
            Group {
                if let found, found.count == 0 { nothing } else if table { TileTable(list: list, actions: actions, onEnd: more) } else { TileGrid(list: list, counts: !asked.mine && place == nil, actions: actions, onEnd: more) }
            }
            .padding(.top, place == nil ? 42 : 22)
        }
        .scrollDismissesKeyboard(.immediately)
        .pageBar(BarLook(.search(asked.q, filters: asked.active), adds: kind != .tab && !adding, away: selected != nil), text: $asked.q, onFilter: {
            navigator.typing = false
            sheet = .filters
        }, onAdd: add)
        .overlay(alignment: .bottom) {
            if let selected {
                SelectBar(count: selected.count, onAll: { self.selected = Dictionary(list.tiles.map { ($0.id, $0) }) { a, _ in a } }, onClose: { withAnimation(.snappy(duration: 0.2)) { self.selected = nil } }, actions: selectActions)
            }
        }
        .reading(asked) {
            if started { try await CardsAsked.pause() }
            started = true
            let now = asked, read = try await shell.rules.cards(now)
            if let place { view = try await shell.rules.placeView(place.kind, id: place.id) }
            try Task.checkCancellation()
            let from = view?.name ?? (!now.q.isEmpty || now.active > 0 ? "Your search" : now.mine ? "Your cards" : "All cards")
            if list.tiles != read.cards || list.name != from { list = CardList(from, read.cards) }
            withAnimation(.snappy(duration: 0.2)) { found = read }
        }
        .onChange(of: asked) { old, new in
            guard asked.startsOver(after: old) else { return }
            if old.mine != new.mine { selected = nil }
            look += 1
        }
        .onChange(of: table, initial: true) { asked.table = table }
        .sheet(item: $sheet, content: open)
        .renames("Name", $renaming) { name in if let place { act { try await shell.rules.renamePlace(place.kind, id: place.id, name: name) } } }
        .confirmationDialog("Delete \(view?.name ?? "this list")? The cards you own stay where they are.", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete the list", role: .destructive) { delete(cardsTo: nil) }
        }
        .trouble(of: act)
    }

    private var art: Art? {
        if let art = Art(view?.art, artist: view?.artist) { return art }
        return Art(list.tiles.first?.art, artist: list.tiles.first?.artist) ?? (found?.count == 0 ? .decks : nil)
    }

    private func more() {
        if let found { asked.more(shown: found.cards.count, of: found.count) }
    }


    // MARK: a collection or a list

    @ViewBuilder private var placeHead: some View {
        TitleRow(title: view?.name ?? " ") {
            Menu {
                Button("Select") { selected = [:] }.disabled(list.tiles.isEmpty)
                Button("Rename") { renaming = Naming(from: view?.name ?? "") }
                Button("Choose a cover") { sheet = .cover }.disabled(list.tiles.isEmpty)
                Divider()
                Button("Delete", role: .destructive) { if place?.kind == .list { deleting = true } else { sheet = .empty } }
            } label: { RoundIcon(icon: .more) }.accessibilityLabel("More")
        }
        if let view { PlaceWorth(title: Format.plural(view.cards, "card"), cents: view.valueCents, change: view.changeCents, history: view.history, size: 32).padding(.top, 2) }
    }

    private func delete(cardsTo: Int?) {
        guard let place else { return }
        dismiss()
        Task { do { try await shell.rules.deletePlace(place.kind, id: place.id, cardsTo: cardsTo) } catch { navigator.notice = Notice(text: error.localizedDescription) } }
    }

    // MARK: selecting

    private var actions: TileActions {
        TileActions(selected: selected.map { Set($0.keys) }, onToggle: toggle, onHold: { tile in
            guard selected == nil else { return toggle(tile) }
            navigator.typing = false
            withAnimation(.snappy(duration: 0.2)) { selected = [tile.id: tile] }
        }, onAdd: adding ? { sheet = .add($0) } : nil)
    }

    private func toggle(_ tile: Tile) {
        withAnimation(.snappy(duration: 0.15)) { if selected?.removeValue(forKey: tile.id) == nil { selected?[tile.id] = tile } }
    }

    /// In the order of the page; ones that another search left out come last.
    private var picked: [Tile] {
        guard let selected else { return [] }
        let here = list.tiles.compactMap { selected[$0.id] }, known = Set(here.map(\.id))
        return here + selected.values.filter { !known.contains($0.id) }.sorted { $0.name < $1.name }
    }

    private var selectActions: [SelectBar.Action] {
        let nos = picked.flatMap(\.nos), kind = asked.list == nil ? PlaceKind.collection : .list
        let add = SelectBar.Action(name: "Add to", icon: .plus) { sheet = picked.count == 1 ? .add(picked[0]) : .addMany(picked, got: false) }
        guard owned || kind == .list else { return [add] }
        let first = kind == .list ? SelectBar.Action(name: "Got it", icon: .check) { sheet = picked.count == 1 ? .got(picked[0]) : .addMany(picked, got: true) }
            : SelectBar.Action(name: "Move", icon: .move) { sheet = .move(nos) }
        return [first, add, SelectBar.Action(name: "Remove", icon: .trash) {
            act {
                let done = try await shell.rules.removeCards(kind, nos: nos)
                selected = nil
                navigator.notice = Notice(text: "Removed \(Format.plural(done.count, "card"))", undo: done.undo)
            }
        }]
    }

    @ViewBuilder private func open(_ sheet: Sheet) -> some View {
        switch sheet {
        case .filters: FilterSheet(asked: $asked, table: $table, count: found?.count, sort: found?.sort ?? .value)
        case .add(let tile): AddSheet(idProduct: tile.idProduct, foil: tile.foil, into: into) { selected = nil }
        case .got(let tile): AddSheet(idProduct: tile.idProduct, foil: tile.foil, got: tile.nos) { selected = nil }
        case .addMany(let tiles, let got): AddManySheet(picks: tiles.map { Pick($0, asOnList: got) }, into: into, got: got ? tiles.flatMap(\.nos) : []) { selected = nil }
        case .move(let nos):
            CollectionSheet(title: "Move \(Format.plural(nos.count, "card")) to", except: asked.collection) { to in
                act {
                    let done = try await shell.rules.moveCards(nos, to: to.id)
                    selected = nil
                    navigator.notice = Notice(text: "Moved \(Format.plural(done.count, "card")) to \(to.name)", undo: done.undo)
                }
            }
        case .cover: if let place { CoverSheet(place: place, tiles: list.tiles) }
        case .empty: CollectionSheet(title: (view?.cards ?? 0) > 0 ? "Its cards go to" : "Delete, and go on with", except: place?.id) { delete(cardsTo: $0.id) }
        }
    }

    /// From a collection or list to all cards; a search is a page to add from already.
    private func add() {
        navigator.typing = false
        if let place { navigator.push(.adding(place)) } else { withAnimation(.snappy(duration: 0.2)) { adding = true } }
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 14) {
            let narrowed = !asked.q.isEmpty || asked.active > 0
            Text(place != nil && !narrowed ? "No cards yet. Add some with +." : asked.mine || place != nil ? "None of your cards match." : "No card matches.").foregroundStyle(Color.quiet)
            HStack(spacing: 10) {
                if asked.mine, place == nil, narrowed { Button { asked.mine = false } label: { Pill(title: "Look in all cards") } }
                if asked.active > 0 { Button { asked.clear() } label: { Pill(title: "Clear the filters") } }
            }
        }
        .padding(.horizontal, Screen.margin)
    }
}

/// "18 cards", what they are worth, how that changed, and a small graph of it.
struct PlaceWorth: View {
    let title: String, cents: Int, change: Int?, history: [ValuePoint]
    var size: CGFloat = 38

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.geist(15)).foregroundStyle(Color.quiet)
                Text(Format.money(cents)).font(.geist(size, .medium)).tracking(-0.8).lineLimit(1).minimumScaleFactor(0.6)
                if let change { ThisMonth(cents: change) }
            }
            .monospacedDigit()
            Spacer(minLength: 0)
            if history.count > 1 { Spark(cents: history.suffix(91).map(\.valueCents)).frame(width: 118, height: 42).padding(.bottom, 4) }
        }
        .padding(.horizontal, Screen.margin)
    }
}

/// "▲ 13,64 € this month"
struct ThisMonth: View {
    let cents: Int
    var body: some View { Text("\(Text(Format.change(cents: cents)).foregroundStyle(Color.change(Double(cents)))) this month").font(.geist(15)).monospacedDigit().foregroundStyle(Color.quiet) }
}

/// A graph without words, which says only which way it goes.
private struct Spark: View {
    let cents: [Int]

    var body: some View {
        GeometryReader { box in
            let low = cents.min() ?? 0, span = max(1, (cents.max() ?? 0) - low), width = box.size.width - 4, height = box.size.height - 8
            let spots = cents.enumerated().map { i, value in CGPoint(x: width * CGFloat(i) / CGFloat(max(1, cents.count - 1)), y: 4 + height * (1 - CGFloat(value - low) / CGFloat(span))) }
            Path { $0.addLines(spots) }.stroke(Color.ember, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let last = spots.last { Circle().fill(Color.ember).frame(width: 7, height: 7).position(last) }
        }
        .accessibilityHidden(true)
    }
}

extension CardsAsked {
    /// How many of all cards come at once: at first, and each time you reach the last one.
    static let firstCards = 120
    private static let moreCards = 240

    /// Your own cards come all at once.
    mutating func more(shown: Int, of count: Int) {
        if !mine, list == nil, shown < count, shown >= limit { limit += Self.moreCards }
    }

    /// Another search begins with its first cards again; more cards of the same one is no other search.
    mutating func startsOver(after old: CardsAsked) -> Bool {
        var same = self
        same.limit = old.limit
        guard same != old else { return false }
        limit = Self.firstCards
        return true
    }

    /// While you type, the last letter is the one that counts.
    static func pause() async throws { try await Task.sleep(for: .milliseconds(120)) }

    /// How many filters narrow it down. The order and the look don't.
    var active: Int {
        [!colors.isEmpty, !types.isEmpty, !rarities.isEmpty, minCents != nil || maxCents != nil, fromYear != nil || toYear != nil,
         mine && finish != .all, mine && gain != .all, mine && bought != .any].count { $0 }
    }

    /// Without its filters; the search text, the order and the look stay.
    mutating func clear() {
        var plain = CardsAsked.usual
        (plain.mine, plain.q, plain.sort, plain.reversed, plain.everyPrinting, plain.table) = (mine, q, sort, reversed, everyPrinting, table)
        (plain.collection, plain.list) = (collection, list)
        self = plain
    }
}
