import SwiftUI

struct DeckScreen: View {
    let id: Int
    @State private var page: DeckPage?
    @State private var stats = false
    @State private var sheet: Sheet?
    @State private var renaming = false
    @State private var name = ""
    @State private var deleting = false
    @State private var trouble: String?
    @State private var q = ""
    /// The rows you selected; nil while you aren't selecting.
    @State private var selected: Set<Int>?
    @State private var moving = false
    @FocusState private var typing: Bool
    @AppStorage("deck.group") private var group = GroupBy.type
    @AppStorage("deck.sort") private var sort = SortBy.name
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    private enum Sheet: Identifiable {
        case card(Int), importing, export, add([Pick])
        var id: String { "\(self)" }
    }
    private struct Order: Equatable {
        let group: GroupBy, sort: SortBy, q: String
    }

    var body: some View {
        Page(art: page.map { Art($0.summary.commanderArt, artist: $0.summary.commanderArtist, focus: 0.15) ?? .decks } ?? nil, room: Screen.barRoom + (selected == nil ? 0 : 54)) {
            TitleRow(title: page?.deck.name ?? " ") { Menu { menu } label: { RoundIcon(icon: .more) }.accessibilityLabel("More") }
            if let page {
                head(page)
                Choice(name: "Show", value: $stats, options: [(false, "Cards \(page.summary.cards)"), (true, "Stats")], wide: true).padding(.horizontal, Screen.margin).padding(.top, 20)
                if stats { DeckStats(page: page) } else { cards(page) }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .overlay(alignment: .bottom) { bar }
        .reading(Order(group: group, sort: sort, q: q)) {
            if page != nil, !q.isEmpty { try await Task.sleep(for: .milliseconds(120)) }  // while you type
            let read = try await shell.rules.deckPage(id, by: group, sort: sort, q: q)
            try Task.checkCancellation()
            page = read
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .card(let card): DeckCardSheet(deckId: id, page: page, cardId: card)
            case .add(let picks): AddManySheet(picks: picks) { selected = nil }
            case .importing: DeckImportSheet(into: id)
            case .export: ExportSheet(deckId: id)
            }
        }
        .alert("Name of the deck", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { save { $0.name = name } }
        }
        .confirmationDialog("Delete \(page?.deck.name ?? "this deck")? Your cards stay in your collection.", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete the deck", role: .destructive) {
                act {
                    try await shell.rules.deleteDeck(id)
                    dismiss()
                }
            }
        }
        .trouble($trouble)
    }

    @ViewBuilder private var menu: some View {
        if let page {
            Button("Select") { (stats, selected) = (false, []) }.disabled(page.summary.cards + page.summary.maybe == 0)
            Button("Rename") {
                name = page.deck.name
                renaming = true
            }
            Picker("Format: \(page.formatName)", selection: Binding { page.deck.format } set: { format in save { $0.format = format } }) {
                ForEach(DeckFormats.all, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.menu)
            Divider()
            Button("Import a list") { sheet = .importing }
            Button("Export") { sheet = .export }
            Divider()
            Button("Delete", role: .destructive) { deleting = true }
        }
    }

    private func save(_ change: (inout Deck) -> Void) {
        guard var deck = page?.deck else { return }
        change(&deck)
        let new = deck
        guard !new.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        act { try await shell.rules.updateDeck(id, name: new.name, format: new.format, description: new.description) }
    }

    private func act(_ work: @escaping () async throws -> Void) {
        Task { do { try await work() } catch { trouble = error.localizedDescription } }
    }

    private func head(_ page: DeckPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ManaCost(cost: page.colors, size: 18)
                Text(page.commanders.isEmpty ? page.formatName : page.commanders).foregroundStyle(Color.quiet).lineLimit(1)
            }
            .padding(.trailing, 34)
            HStack(alignment: .top) {
                Fact("Cards", Text("\(page.summary.cards)\(Text(page.size.map { "/\($0)" } ?? "").foregroundStyle(Color.quiet))"))
                Spacer()
                Fact("Avg mana", page.averageMana.map { Format.decimal($0) } ?? "–")
                Spacer()
                Fact("Game changers", "\(page.summary.gameChangers)")
                Spacer()
                Fact("Value", Format.money(page.summary.valueCents))
            }
            .padding(.top, 20)
        }
        .padding(.horizontal, Screen.margin).padding(.top, 8)
    }

    // MARK: cards

    @ViewBuilder private func cards(_ page: DeckPage) -> some View {
        HStack(spacing: 10) {
            Text("Group").font(.geist(13)).foregroundStyle(Color.quiet)
            Menu { Picker("Group", selection: $group) { Text("Type").tag(GroupBy.type); Text("None").tag(GroupBy.none) } } label: { Pill(title: group == .type ? "Type" : "None", icon: .down) }
            Text("Sort").font(.geist(13)).foregroundStyle(Color.quiet).padding(.leading, 8)
            Menu {
                Picker("Sort", selection: $sort) { ForEach(SortBy.allCases, id: \.self) { Text(Self.name($0)).tag($0) } }
            } label: { Pill(title: Self.name(sort), icon: .down) }
        }
        .padding(.horizontal, Screen.margin).padding(.top, 12)
        if page.sections.isEmpty { Text(q.isEmpty ? "No cards yet. Add some with +, or import a list from ⋯." : "None of the deck's cards match.").foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.top, 30) }
        LazyVStack(spacing: 0) {
            ForEach(page.sections, id: \.name) { section in
                HStack {
                    Text("\(Text(section.name).font(.geist(15, .semibold))) \(Text("\(section.count)").foregroundStyle(Color.quiet))").accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(Format.money(section.valueCents)).foregroundStyle(Color.quiet)
                }
                .monospacedDigit().frame(height: 36).padding(.top, 22).overlay(alignment: .bottom) { Hairline() }
                ForEach(section.rows) { row in
                    let on = selected?.contains(row.id) == true
                    line(row).opacity(selected?.isEmpty == false && !on ? 0.5 : 1)
                        .background { if on { RoundedRectangle(cornerRadius: 10).fill(Color.chosen).padding(.horizontal, -8) } }
                        .onTapGesture { if selected == nil { sheet = .card(row.id) } else { toggle(row.id) } }
                        .onLongPressGesture(minimumDuration: 0.4) { if selected == nil { withAnimation(.snappy(duration: 0.2)) { selected = [row.id] } } else { toggle(row.id) } }
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
        .padding(.horizontal, Screen.margin)
    }

    // MARK: the bar

    @ViewBuilder private var bar: some View {
        if let selected {
            let rows = (page?.sections ?? []).flatMap(\.rows).filter { selected.contains($0.id) }
            SelectBar(count: rows.map(\.card.quantity).reduce(0, +), onAll: { self.selected = Set((page?.sections ?? []).flatMap(\.rows).map(\.id)) }, onClose: { withAnimation(.snappy(duration: 0.2)) { self.selected = nil } }, actions: [
                .init(name: "Section", icon: .section) { moving = true },
                .init(name: "Add to", icon: .plus) {
                    sheet = .add(rows.compactMap { row in row.card.idProduct.map { Pick(id: "\(row.id)", idProduct: $0, foil: row.card.finish != .nonfoil, name: row.name, label: row.card.setName ?? "", image: row.card.imageNormal, value: row.card.unitValueCents) } })
                },
                .init(name: "Remove", icon: .trash) { change("Removed") { try await shell.rules.removeCards(.deck, nos: Array(selected)) } },
            ])
            .confirmationDialog("Move to", isPresented: $moving, titleVisibility: .visible) {
                ForEach(DeckBoard.choices(commander: true), id: \.0) { board, name in
                    Button(name) { change("Moved") { try await shell.rules.moveInDeck(id, nos: Array(selected), board: board) } }
                }
            }
        } else {
            EnteredBar(onAdd: {
                typing = false
                navigator.push(.adding(PlaceKey(kind: .deck, id: id)))
            }, typing: typing) { BarSearch(text: $q, focus: $typing) }
        }
    }

    private func toggle(_ row: Int) {
        withAnimation(.snappy(duration: 0.15)) { if selected?.remove(row) == nil { selected?.insert(row) } }
    }

    private func change(_ word: String, _ work: @escaping () async throws -> Changed) {
        act {
            let done = try await work()
            selected = nil
            navigator.notice = Notice(text: "\(word) \(Format.plural(done.count, "card"))", undo: done.undo)
        }
    }

    private static func name(_ sort: SortBy) -> String {
        switch sort {
        case .name: "Name"
        case .mana: "Mana value"
        case .price: "Price"
        }
    }

    private func line(_ row: DeckRow) -> some View {
        let missing = row.card.owned == 0
        return HStack(spacing: 7) {
            Text("\(row.card.quantity)").foregroundStyle(Color.quiet).frame(width: 18)
            Text(row.name).lineLimit(1).foregroundStyle(missing ? Color.quiet : .ink)
            if row.card.finish != .nonfoil { FoilMark(name: "Foil") }
            if missing { Circle().strokeBorder(Color.ember, lineWidth: 1.5).frame(width: 9, height: 9).accessibilityLabel("not in your collection") }
            if !row.problems.isEmpty { Text(verbatim: "!").font(.geist(14, .semibold)).foregroundStyle(Color.onEmber).frame(width: 18, height: 18).background(Color.ember, in: .circle).accessibilityLabel(row.problems.joined(separator: ", ")) }
            Spacer(minLength: 4)
            ManaCost(cost: row.cost, size: 15)
            Text(Format.money(row.valueCents)).frame(width: 66, alignment: .trailing)
        }
        .monospacedDigit().frame(height: 46).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

// MARK: stats

struct DeckStats: View {
    let page: DeckPage
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(title: "Mana curve") { Text("without lands").font(.geist(14)).foregroundStyle(Color.quiet) }
            curve.padding(.horizontal, Screen.margin)
            Heading(title: "Card types")
            VStack(spacing: 10) {
                let most = max(1, page.types.map(\.withBacks).max() ?? 1)
                ForEach(page.types, id: \.name) { type in bar(type.name, type.count, of: most, more: type.withBacks - type.count, label: type.withBacks > type.count ? "\(type.count) (\(type.withBacks))" : "\(type.count)") }
                if page.types.contains(where: { $0.withBacks > $0.count }) { Text("In brackets: with the backs of double-faced cards.").font(.geist(13)).foregroundStyle(Color.quiet).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(.horizontal, Screen.margin)
            Heading(title: "Your collection")
            VStack(alignment: .leading, spacing: 10) {
                bar("Any printing", page.ownAnyPrinting, of: max(1, page.cards), label: "\(page.ownAnyPrinting)/\(page.cards)")
                bar("This printing", page.ownThisPrinting, of: max(1, page.cards), label: "\(page.ownThisPrinting)/\(page.cards)")
                if page.ownAnyPrinting < page.cards {
                    HStack {
                        Text("\(page.cards - page.ownAnyPrinting) missing, \(Format.money(page.summary.missingValueCents)) to complete").monospacedDigit()
                        Spacer()
                        Button { navigator.search(page.missingQuery) } label: { Text("See all").foregroundStyle(Color.ember).frame(height: 44).contentShape(.rect) }
                    }
                    ForEach(page.missing.prefix(6)) { row in
                        HStack {
                            Text(row.name).lineLimit(1)
                            Spacer()
                            Text(Format.money(row.valueCents)).monospacedDigit()
                        }
                        .foregroundStyle(Color.quiet)
                    }
                } else { Text("You own every card\(page.ownThisPrinting < page.cards ? ", some in another printing" : "").").foregroundStyle(Color.quiet) }
            }
            .padding(.horizontal, Screen.margin)
        }
    }

    private var curve: some View {
        let most = max(1, page.curve.max() ?? 1)
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(page.curve.enumerated()), id: \.offset) { i, count in
                VStack(spacing: 5) {
                    Text(count > 0 ? "\(count)" : " ").font(.geist(13))
                    UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5).fill(Color.ember).frame(height: max(2, 110 * CGFloat(count) / CGFloat(most)))
                    Text(i == page.curve.count - 1 ? "\(i)+" : "\(i)").font(.geist(13)).foregroundStyle(Color.quiet)
                }
                .monospacedDigit().frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore).accessibilityLabel("Mana value \(i): \(count) cards")
            }
        }
        .frame(height: 158, alignment: .bottom)
    }

    private func bar(_ name: String, _ count: Int, of most: Int, more: Int = 0, label: String) -> some View {
        HStack(spacing: 10) {
            Text(name).foregroundStyle(Color.quiet).lineLimit(1).frame(width: 110, alignment: .leading)
            GeometryReader { box in
                HStack(spacing: 0) {
                    Color.ember.frame(width: box.size.width * CGFloat(count) / CGFloat(most))
                    Color.ember.opacity(0.4).frame(width: box.size.width * CGFloat(max(0, more)) / CGFloat(most))
                }
                .frame(maxWidth: .infinity, alignment: .leading).background(Color.field).clipShape(.capsule)
            }
            .frame(height: 8)
            Text(label).monospacedDigit().frame(width: 62, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ExportSheet: View {
    let deckId: Int
    @State private var text = ""
    @State private var copied = false
    @Environment(Shell.self) private var shell

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Export") { ShareLink(item: text) { Pill(title: "Share") }.disabled(text.isEmpty) }
            ScrollView { Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Screen.margin) }
            BigButton(title: copied ? "Copied" : "Copy") {
                UIPasteboard.general.string = text
                copied = true
            }
            .disabled(text.isEmpty).padding(.horizontal, Screen.margin).padding(.vertical, 10)
        }
        .sheetLook()
        .task { text = (try? await shell.rules.exportDeck(deckId)) ?? "" }
    }
}
