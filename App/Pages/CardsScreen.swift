import SwiftUI

/// Your cards, or every card there is, with a search field and filters.
struct CardsScreen: View {
    /// On top of another page: "See all", a set, or a label of a card.
    var pushed = false
    @State private var asked: CardsAsked
    @State private var found: CardsFound?
    @State private var list = CardList("", [])
    @State private var filtering = false
    @State private var started = false
    /// What a look at the top belongs to: another search starts at its top, more cards of the same don't.
    @State private var look = 0
    @FocusState private var typing: Bool
    @AppStorage("cards.table") private var table = false
    @Environment(Shell.self) private var shell
    @Environment(\.screen) private var screen
    @Environment(\.dismiss) private var dismiss

    init(asked: CardsAsked, pushed: Bool = false) {
        self.pushed = pushed
        _asked = State(initialValue: asked)
    }

    var body: some View {
        Page(art: Art(list.tiles.first?.art, artist: list.tiles.first?.artist) ?? (found?.count == 0 ? .decks : nil), room: Screen.barRoom + 68, top: look) {
            TitleRow(title: found.map { Format.plural($0.count, "card") } ?? " ", back: pushed) {
                Choice(name: "Which cards", value: $asked.mine, options: [(true, "Mine"), (false, "All cards")])
            }
            Group {
                if let found, found.count == 0 { nothing } else if table { TileTable(list: list, onEnd: more) } else { TileGrid(list: list, counts: !asked.mine, onEnd: more) }
            }
            .padding(.top, 42)
        }
        .scrollDismissesKeyboard(.immediately)
        .overlay(alignment: .bottom) { if screen.height > 0 { searchBar } }
        .reading(asked) {
            if started { try await Task.sleep(for: .milliseconds(120)) }  // while you type
            started = true
            let now = asked, read = try await shell.rules.cards(now)
            try Task.checkCancellation()
            if list.tiles != read.cards { list = CardList(now.mine ? now.q.isEmpty ? "Your cards" : "Your search" : now.q.isEmpty ? "All cards" : "Search", read.cards) }
            withAnimation(.snappy(duration: 0.2)) { found = read }
        }
        .onChange(of: asked) { old, new in
            var same = new
            same.limit = old.limit
            guard same != old else { return }
            asked.limit = CardsAsked.firstCards
            look += 1
        }
        .onChange(of: table, initial: true) { asked.table = table }
        .sheet(isPresented: $filtering) { FilterSheet(asked: $asked, table: $table, count: found?.count, sort: found?.sort ?? .value) }
    }

    private func more() {
        guard !asked.mine, let found, found.cards.count < found.count, found.cards.count >= asked.limit else { return }
        asked.limit += 240
    }

    private var searchBar: some View {
        ZStack(alignment: .bottom) {
            BarFade(height: 200).opacity(typing ? 0 : 1)
            HStack(spacing: 10) {
                SearchField(text: $asked.q, focus: $typing).modifier(FieldLook())
                let active = asked.active
                Button {
                    typing = false
                    filtering = true
                } label: {
                    HStack(spacing: 5) {
                        Icon.filter.view(21)
                        if active > 0 { Text("\(active)").font(.geist(15, .semibold)).monospacedDigit() }
                    }
                    .frame(width: 60, height: 52)
                    .background { Capsule().fill(active > 0 ? Color.chosen : .floating).strokeBorder(Color.hairline).shadow(color: .black.opacity(0.45), radius: 12, y: 8) }
                    .contentShape(.capsule)
                }
                .accessibilityLabel(active > 0 ? "Filters, \(active) on" : "Filters")
            }
            .padding(.horizontal, Screen.margin)
            .padding(.bottom, typing ? 10 : 96 - screen.bottom)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .animation(.snappy(duration: 0.25), value: typing)
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(asked.mine ? "None of your cards match." : "No card matches.").foregroundStyle(Color.quiet)
            HStack(spacing: 10) {
                if asked.mine, !asked.q.isEmpty || asked.active > 0 { Button { asked.mine = false } label: { Pill(title: "Look in all cards") } }
                if asked.active > 0 { Button { asked.clear() } label: { Pill(title: "Clear the filters") } }
            }
        }
        .padding(.horizontal, Screen.margin)
    }
}

extension CardsAsked {
    /// How many filters narrow it down. The order and the look don't.
    var active: Int {
        [!colors.isEmpty, !types.isEmpty, !rarities.isEmpty, minCents != nil || maxCents != nil, fromYear != nil || toYear != nil,
         mine && finish != .all, mine && gain != .all, mine && bought != .any].count { $0 }
    }

    /// Without its filters; the search text, the order and the look stay.
    mutating func clear() {
        var plain = CardsAsked.usual
        (plain.mine, plain.q, plain.sort, plain.reversed, plain.everyPrinting, plain.table) = (mine, q, sort, reversed, everyPrinting, table)
        self = plain
    }
}
