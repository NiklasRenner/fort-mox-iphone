import SwiftUI

/// One card of a deck: its printing, finish, board and copies.
struct DeckCardSheet: View {
    let deckId: Int
    let page: DeckPage?
    let cardId: Int
    @State private var printings: [DeckPrinting] = []
    @State private var loaded = false
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    private var row: DeckRow? { page?.sections.lazy.flatMap(\.rows).first { $0.id == cardId } }

    var body: some View {
        SheetForm(ready: loaded) {
            if let card = row?.card { fields(card) }
        } actions: {
            HStack(spacing: 10) {
                if let card = row?.card, let product = card.idProduct {
                    Button {
                        dismiss()
                        navigator.push(.card(product, foil: card.finish != .nonfoil))
                    } label: { Pill(title: "Open the card's page") }
                }
                Spacer()
                RoundButton(.trash, "Remove from the deck") { change(DeckCardChange(quantity: 0)) }
            }
        }
        .trouble($trouble)
        .task {
            if let oracle = row?.card.oracleId { printings = (try? await shell.rules.deckPrintings(oracle)) ?? [] }
            loaded = true
        }
        .onChange(of: row == nil) { if row == nil { dismiss() } }
    }

    /// The same fields, in the same order, as when you add a card.
    @ViewBuilder private func fields(_ card: DeckCard) -> some View {
        HStack(alignment: .top, spacing: 16) {
            CardPicture(address: card.imageNormal, width: 130, name: card.name)
            VStack(alignment: .leading, spacing: 6) {
                Text(card.name).font(.grenze(24)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                ManaCost(cost: card.manaCost, size: 16)
                Text(card.typeLine ?? "")
                Text([card.setName, "\(card.setCode?.uppercased() ?? "") #\(card.collectorNumber ?? "")"].compactMap { $0 }.joined(separator: " · ")).font(.geist(13)).foregroundStyle(Color.quiet)
                Text(card.unitValueCents.map { Format.money($0) + (card.quantity > 1 ? " × \(card.quantity)" : "") } ?? "No price").font(.geist(16, .medium)).monospacedDigit()
                Text(card.owned == 0 ? "Not in your collection" : "You have \(card.owned), this printing \(card.ownedPrinting)").font(.geist(13)).foregroundStyle(card.owned == 0 ? Color.ember : .quiet)
                ForEach(row?.problems ?? [], id: \.self) { Text("! \($0)").font(.geist(13)).foregroundStyle(Color.ember) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Screen.margin)
        PrintingStrip(printings: printings.map { .init(label: "\($0.setCode.uppercased()) \($0.collectorNumber)", image: $0.imageNormal) }, chosen: printings.firstIndex { $0.id == card.scryfallId }) { i in
            if let i { choose(printings[i], card) }
        }
        SheetField("Goes in") {
            Choice(name: "Goes in", value: Binding { card.board } set: { move(card, to: $0) }, options: DeckBoard.choices(commander: card.canBeCommander || card.board == .commander), wide: true)
        }
        .padding(.horizontal, Screen.margin)
        HStack(alignment: .top, spacing: 14) {
            SheetField("Finish") {
                Choice(name: "Finish", value: Binding { card.finish } set: { change(DeckCardChange(scryfallId: card.scryfallId, finish: $0)) }, options: card.finishes.map { ($0, Self.name($0)) }, wide: true)
            }
            SheetField("Amount") { Amount(value: Binding { card.quantity } set: { change(DeckCardChange(quantity: $0)) }) }.fixedSize()
        }
        .padding(.horizontal, Screen.margin)
    }

    private static func name(_ finish: DeckFinish) -> String {
        switch finish {
        case .nonfoil: "Normal"
        case .foil: "Foil"
        case .etched: "Etched"
        }
    }

    /// The finish stays if this printing comes in it.
    private func choose(_ printing: DeckPrinting, _ card: DeckCard) {
        let comesIn = (printing.finishes ?? "nonfoil").split(separator: ",").compactMap { DeckFinish(rawValue: String($0)) }
        change(DeckCardChange(scryfallId: printing.id, finish: comesIn.contains(card.finish) ? card.finish : comesIn.first ?? .nonfoil))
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
            SearchField(text: $text, hint: "Card name", focus: $typing).frame(height: 48).background(Color.field, in: .capsule).padding(.horizontal, Screen.margin)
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
                                Text(Format.money(card.value ?? card.valueFoil)).font(.geist(15, .medium)).monospacedDigit()
                            }
                            .frame(height: 70).overlay(alignment: .bottom) { Hairline() }.contentShape(.rect)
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
