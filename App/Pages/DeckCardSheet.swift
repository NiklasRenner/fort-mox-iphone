import SwiftUI

/// One card of a deck: its printing, finish, board and copies.
struct DeckCardSheet: View {
    let deckId: Int
    let page: DeckPage?
    let cardId: Int
    @State private var printings: [DeckPrinting] = []
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    private var row: DeckRow? { page?.sections.lazy.flatMap(\.rows).first { $0.id == cardId } }

    var body: some View {
        ScrollView {
            if let row { content(row) }
        }
        .scrollIndicators(.hidden)
        .sheetLook([.height(640), .large])
        .trouble($trouble)
        .task { if let oracle = row?.card.oracleId { printings = (try? await shell.rules.deckPrintings(oracle)) ?? [] } }
        .onChange(of: row == nil) { if row == nil { dismiss() } }
    }

    private func content(_ row: DeckRow) -> some View {
        let card = row.card
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                CardPicture(address: card.imageNormal, width: 130, name: card.name)
                VStack(alignment: .leading, spacing: 5) {
                    Text(card.name).font(.grenze(25)).fixedSize(horizontal: false, vertical: true)
                    ManaCost(cost: card.manaCost, size: 16)
                    Text(card.typeLine ?? "").font(.geist(14))
                    Text("\(card.setName ?? ""), \(card.setCode?.uppercased() ?? "") \(card.collectorNumber ?? "")").font(.geist(13)).foregroundStyle(Color.quiet)
                    Text(card.unitValueCents.map { Format.money($0) + (card.quantity > 1 ? " × \(card.quantity)" : "") } ?? "No price").font(.geist(17, .medium)).monospacedDigit()
                    Text(card.owned == 0 ? "Not in your collection" : "You have \(card.owned), this printing \(card.ownedPrinting)").font(.geist(13)).foregroundStyle(card.owned == 0 ? Color.ember : .quiet)
                    ForEach(row.problems, id: \.self) { Text("! \($0)").font(.geist(13)).foregroundStyle(Color.ember) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Screen.margin).padding(.top, 30)
            VStack(spacing: 0) {
                FormRow(name: "Copies") {
                    Counter(value: Binding { card.quantity } set: { change(DeckCardChange(quantity: $0)) })
                    Button { change(DeckCardChange(quantity: 0)) } label: { Pill(title: "Remove") }
                }
                FormRow(name: "Board") {
                    Choice(name: "Board", value: Binding { card.board } set: { move(card, to: $0) },
                           options: [(.main, "Deck")] + (card.canBeCommander || card.board == .commander ? [(.commander, "Commander")] : []) + [(.maybe, "Maybe")])
                }
                if card.finishes.count > 1 {
                    FormRow(name: "Finish") {
                        Choice(name: "Finish", value: Binding { card.finish } set: { change(DeckCardChange(scryfallId: card.scryfallId, finish: $0)) }, options: card.finishes.map { ($0, Self.name($0)) })
                    }
                }
            }
            .padding(.horizontal, Screen.margin).padding(.top, 14)
            if printings.count > 1 {
                Heading(title: "Printing", count: printings.count)
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 10) { ForEach(printings) { printing in option(printing, card) } }
                    }
                    .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin, for: .scrollContent).frame(height: 164)
                    .onAppear { reader.scrollTo(card.scryfallId, anchor: .center) }
                }
            }
            if let product = card.idProduct {
                Button {
                    dismiss()
                    navigator.push(.card(product, foil: card.finish != .nonfoil))
                } label: { Pill(title: "Open the card's page") }
                    .padding(.horizontal, Screen.margin).padding(.top, 18)
            }
        }
        .padding(.bottom, 24)
    }

    private static func name(_ finish: DeckFinish) -> String {
        switch finish {
        case .nonfoil: "Normal"
        case .foil: "Foil"
        case .etched: "Etched"
        }
    }

    private func option(_ printing: DeckPrinting, _ card: DeckCard) -> some View {
        let on = printing.id == card.scryfallId
        return Button {
            // the finish stays if this printing comes in it
            let comesIn = (printing.finishes ?? "nonfoil").split(separator: ",").compactMap { DeckFinish(rawValue: String($0)) }
            change(DeckCardChange(scryfallId: printing.id, finish: comesIn.contains(card.finish) ? card.finish : comesIn.first ?? .nonfoil))
        } label: {
            VStack(spacing: 4) {
                CardPicture(address: printing.imageNormal, width: 96, name: "\(printing.setName) \(printing.collectorNumber)")
                    .overlay { if on { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.ember, lineWidth: 2.5) } }
                Text("\(printing.setCode.uppercased()) \(printing.collectorNumber)").font(.geist(13)).foregroundStyle(on ? Color.ink : .quiet).lineLimit(1)
            }
            .frame(width: 96)
        }
        .id(printing.id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func change(_ change: DeckCardChange) {
        Task { do { try await shell.rules.changeDeckCard(deckId, cardId: cardId, to: change) } catch { trouble = error.localizedDescription } }
    }

    /// A deck has one commander: the one it had goes back into the deck.
    private func move(_ card: DeckCard, to board: DeckBoard) {
        let out = board != .commander ? [] : (page?.sections ?? []).flatMap(\.rows).filter { $0.card.board == .commander && $0.id != cardId }
        Task {
            do {
                for other in out { try await shell.rules.changeDeckCard(deckId, cardId: other.id, to: DeckCardChange(board: .main)) }
                try await shell.rules.changeDeckCard(deckId, cardId: cardId, to: DeckCardChange(board: board))
            } catch { trouble = error.localizedDescription }
        }
    }
}

/// Finds a card by name, among every card there is. With a printing asked for, each printing is a choice of its own.
struct CardFinder: View {
    var printings = false
    @State var text = ""
    let pick: (CardSummary) -> Void
    @State private var found: [CardSummary] = []
    @State private var asked = ""
    @FocusState private var typing: Bool
    @Environment(Shell.self) private var shell

    var body: some View {
        VStack(spacing: 0) {
            SearchField(text: $text, hint: "Card name", focus: $typing).frame(height: 48).background(Color.button, in: .capsule).padding(.horizontal, Screen.margin)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(found, id: \.idProduct) { card in
                        Button { pick(card) } label: {
                            HStack(spacing: 12) {
                                if printings { CardPicture(address: card.imageNormal, width: 46, name: card.name) } else { ArtPicture(address: card.imageArtCrop ?? card.imageNormal, width: 62, height: 46).clipShape(.rect(cornerRadius: 6)) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(card.name).font(.geist(15, .medium))
                                    Text([card.setName, printings ? card.collectorNumber.map { "#\($0)" } : nil].compactMap { $0 }.joined(separator: " ")).font(.geist(13)).foregroundStyle(Color.quiet)
                                }
                                .lineLimit(1)
                                Spacer(minLength: 0)
                                Text(Format.money(card.value ?? card.valueFoil)).font(.geist(14)).monospacedDigit()
                            }
                            .frame(minHeight: 66).overlay(alignment: .bottom) { Hairline() }.contentShape(.rect)
                        }
                    }
                    if found.isEmpty, asked.count >= 2 { Text("No card matches.").foregroundStyle(Color.quiet).padding(.top, 24) }
                }
                .padding(.horizontal, Screen.margin)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .onAppear { typing = true }
        .task(id: text) {
            let words = text.trimmingCharacters(in: .whitespaces)
            guard words.count >= 2 else { return (found, asked) = ([], "") }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let read = try? await shell.rules.search(Search(q: words, unique: !printings, limit: 40)), !Task.isCancelled else { return }
            var seen: Set<String> = []
            (found, asked) = (printings ? read.cards.filter { $0.printingId.map { seen.insert($0).inserted } ?? false } : read.cards, words)
        }
    }
}

struct AddCardSheet: View {
    let deckId: Int
    @State private var added: String?
    @State private var round = 0
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Add a card") { Button { dismiss() } label: { Pill(title: "Done") } }
            if let added { Text("Added \(added)").font(.geist(14)).foregroundStyle(Color.up).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Screen.margin).padding(.bottom, 10) }
            CardFinder { card in
                Task {
                    do {
                        _ = try await shell.rules.addDeckCard(deckId, card: NewDeckCard(idProduct: card.idProduct, board: .main))
                        added = card.name
                        round += 1
                    } catch { trouble = error.localizedDescription }
                }
            }
            .id(round)  // an empty field for the next one
        }
        .sheetLook()
        .sensoryFeedback(.success, trigger: round)
        .trouble($trouble)
    }
}
