import SwiftUI

/// Finds cards for a deck, among every card there is: close together, so that you see many at once.
struct DeckFindScreen: View {
    let deck: Int
    @State private var asked = CardsAsked.all
    @State private var found: DeckFinds?
    @State private var name = ""
    @State private var adding: DeckFind?
    @State private var filtering: Filtering?
    @State private var look = 0
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.barKey) private var key

    private var nothingAsked: Bool { asked.q.trimmingCharacters(in: .whitespaces).isEmpty && asked.active == 0 }

    private var sorting: Sorting { asked.sorting(found?.sort, found?.sorts) }

    var body: some View {
        Page(art: Art(found?.cards.first?.tile.art, artist: found?.cards.first?.tile.artist) ?? .decks, top: look) {
            TitleRow(title: name.isEmpty ? " " : "Add to \(name)") {}
            if let found, found.cards.isEmpty, !nothingAsked { Text("No card matches.").foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 24) }
            LazyVStack(spacing: 0) {
                ForEach(found?.cards ?? [], id: \.tile.id) { find in
                    Button {
                        navigator.bar.endTyping()
                        adding = find
                    } label: { row(find) }
                    .onAppear { if let found, find.tile.id == found.cards.last?.tile.id { asked.more(shown: found.cards.count, of: found.count) } }
                }
            }
            .padding(.horizontal, Screen.margin).padding(.top, 34)
        }
        .scrollDismissesKeyboard(.immediately)
        .pageBar(BarLook(filtering.map { .filters(sorting, count: found?.count, inner: $0 != .all) } ?? .search(asked.q, filters: asked.active)), text: $asked.q,
                 onFilter: { filtering = filtering == nil ? .all : nil }, onClear: { asked.clear() }, onSort: { asked.follow($0, from: sorting) })
        .filters($filtering, $asked)
        .reading(asked) {
            if name.isEmpty { name = try await shell.rules.places().first { $0.kind == .deck && $0.id == deck }?.name ?? "the deck" }
            guard !nothingAsked else { return found = nil }
            if found != nil { try await CardsAsked.pause() }
            let read = try await shell.rules.deckFinds(deck, asked: asked)
            try Task.checkCancellation()
            found = read
        }
        .onChange(of: asked) { old, _ in if asked.startsOver(after: old) { look += 1 } }
        .onAppear { if nothingAsked { navigator.bar.typing(true, in: key) } }
        .sheet(item: Binding { adding?.tile } set: { if $0 == nil { adding = nil } }) { tile in AddSheet(idProduct: tile.idProduct, foil: false, into: PlaceKey(kind: .deck, id: deck)) }
    }

    private func row(_ find: DeckFind) -> some View {
        HStack(spacing: 8) {
            Text(find.tile.name).foregroundStyle(find.inDeck > 0 ? Color.quiet : .ink)
            if find.inDeck > 0 { Text("in the deck").font(.geist(13)).foregroundStyle(Color.quiet).layoutPriority(1) }
            Spacer(minLength: 4)
            ManaCost(cost: find.cost, size: 15)
            Text(Format.money(find.tile.value)).frame(width: 72, alignment: .trailing)
        }
        .lineLimit(1).monospacedDigit().frame(height: 46).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
