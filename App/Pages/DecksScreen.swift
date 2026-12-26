import SwiftUI

/// The formats a deck can have.
enum DeckFormats {
    static let all: [(String, String)] = [("commander", "Commander"), ("duel", "Duel"), ("modern", "Modern"), ("pioneer", "Pioneer"), ("standard", "Standard"), ("legacy", "Legacy"), ("vintage", "Vintage"), ("pauper", "Pauper")]
}

struct DecksScreen: View {
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen
    @State private var decks: [DeckTile]?
    @State private var importing = false
    @State private var making = false

    var body: some View {
        Page(art: .decks) {
            TitleRow(title: "Decks") {
                Menu {
                    Button("New deck") { making = true }
                    Button("Import a deck") { importing = true }
                } label: { RoundIcon(icon: .plus) }.accessibilityLabel("New deck")
            }
            VStack(spacing: 14) {
                ForEach(decks ?? []) { deck in Button { navigator.push(.deck(deck.id)) } label: { tile(deck) } }
                if decks?.isEmpty == true { Text("No decks yet. Make one with +, or import a list, for example from Moxfield.").foregroundStyle(Color.quiet).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .padding(.horizontal, Screen.margin).padding(.top, 42)
        }
        .reading(0) { decks = try await shell.rules.deckTiles() }
        .sheet(isPresented: $importing) { DeckImportSheet(into: nil) { navigator.push(.deck($0)) } }
        .newPlace($making, .deck) { navigator.push(.deck($0.id)) }
    }

    private func tile(_ deck: DeckTile) -> some View {
        let width = screen.width - 2 * Screen.margin
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(deck.name).font(.grenze(24)).lineLimit(1)
                Spacer()
                ManaCost(cost: deck.colors, size: 18)
            }
            Text(deck.about).font(.geist(14)).lineLimit(1)
            HStack(spacing: 16) {
                Text(deck.cards)
                Text(Format.money(deck.valueCents))
                Text("\(deck.ownedPct)% owned")
            }
            .font(.geist(14)).monospacedDigit().lineLimit(1).padding(.top, 6)
            Text("Changed \(Format.day(deck.updatedAt))").font(.geist(13)).foregroundStyle(Color(hex: 0xD8C9BA))
        }
        .foregroundStyle(Color.ink)
        .padding(18)
        .frame(width: width, height: 228, alignment: .bottomLeading)
        .background {
            ZStack {
                ArtPicture(address: deck.art, width: width, height: 228)
                LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.2), .init(color: Color(hex: 0x120C08, opacity: 0.88), location: 0.75)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(.rect(cornerRadius: 18))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A deck from pasted text: Moxfield's export ("1 Sol Ring (CMM) 703 *F*"), Arena's, or plain card names.
struct DeckImportSheet: View {
    /// The deck that gets the cards; without one a new deck is made.
    let into: Int?
    var open: (Int) -> Void = { _ in }
    @State private var name = ""
    @State private var format = "commander"
    @State private var text = ""
    @State private var replace = true
    @State private var report: DeckImportReport?
    @State private var busy = false
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            if let report { done(report) } else { form }
        }
        .sheetLook()
        .trouble($trouble)
    }

    private var lines: Int { text.split(whereSeparator: \.isNewline).count { !$0.allSatisfy(\.isWhitespace) } }

    @ViewBuilder private var form: some View {
        SheetTitle(title: into == nil ? "Import a deck" : "Import into this deck") {
            PasteButton(payloadType: String.self) { texts in Task { @MainActor in text = texts.first ?? text } }.buttonBorderShape(.capsule).tint(.chosen)
        }
        VStack(alignment: .leading, spacing: Screen.fieldGap) {
            Text("In Moxfield: More, Export, Copy plain text. The first card becomes the commander, the sideboard the maybeboard.").font(.geist(14)).foregroundStyle(Color.quiet)
            if into == nil {
                HStack(alignment: .top, spacing: 14) {
                    SheetField("Name") { TextField("Name", text: $name, prompt: Text(guessed).foregroundStyle(Color.quiet)).padding(.horizontal, 15).frame(height: 44).background(Color.field, in: .capsule) }
                    SheetField("Format") {
                        Menu { Picker("Format", selection: $format) { ForEach(DeckFormats.all, id: \.0) { Text($0.1).tag($0.0) } } } label: { Pill(title: DeckFormats.all.first { $0.0 == format }?.1 ?? format, icon: .down) }
                    }
                }
            } else { Toggle("Replace the deck's cards", isOn: $replace) }
            SheetField("Cards") {
                TextEditor(text: $text).font(.geist(15)).scrollContentBackground(.hidden).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .padding(10).background(Color.field, in: .rect(cornerRadius: 16))
                    .overlay(alignment: .topLeading) { if text.isEmpty { Text(verbatim: "1 Caesar, Legion's Emperor (PIP) 529 *F*\n1 Arcane Signet (PIP) 356\n…").foregroundStyle(Color.quiet.opacity(0.7)).padding(.horizontal, 15).padding(.vertical, 18).allowsHitTesting(false) } }
                    .accessibilityLabel("Deck list")
            }
        }
        .padding(.horizontal, Screen.margin)
        BigButton(title: busy ? "Importing" : lines > 0 ? "Import \(Format.plural(lines, "line"))" : "Import") {
            busy = true
            Task {
                defer { busy = false }
                do {
                    if let into { report = try await shell.rules.importIntoDeck(into, text: text, replace: replace) } else {
                        report = try await shell.rules.importDeck(name.trimmingCharacters(in: .whitespaces).isEmpty ? guessed : name, format: format, text: text)
                    }
                } catch { trouble = error.localizedDescription }
            }
        }
        .disabled(busy || lines == 0).padding(.horizontal, Screen.margin).padding(.vertical, 10)
    }

    /// A deck needs a name: the first card's, which is the commander in a Moxfield export.
    private var guessed: String {
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.split(separator: " ", maxSplits: 1)
            guard words.count == 2, Int(words[0].filter { $0 != "x" }) != nil else { continue }
            let card = words[1].prefix { !"(*/,".contains($0) }.trimmingCharacters(in: .whitespaces)
            if !card.isEmpty { return "\(card) deck" }
        }
        return "Imported deck"
    }

    @ViewBuilder private func done(_ report: DeckImportReport) -> some View {
        SheetTitle(title: "Imported \(Format.plural(report.cards, "card"))") {}
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if report.problems.isEmpty, report.notes.isEmpty { Text("Every line was found.").foregroundStyle(Color.quiet) }
                lines("Left out", report.problems)
                lines("Worth a look", report.notes)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Screen.margin)
        }
        BigButton(title: into == nil ? "Open the deck" : "Done") {
            dismiss()
            if into == nil { open(report.deckId) }
        }
        .padding(.horizontal, Screen.margin).padding(.vertical, 10)
    }

    @ViewBuilder private func lines(_ title: String, _ list: [DeckLineProblem]) -> some View {
        if !list.isEmpty {
            Text("\(title) (\(list.count))").font(.grenze(24)).padding(.top, 10)
            ForEach(Array(list.enumerated()), id: \.offset) { _, line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.raw.trimmingCharacters(in: .whitespaces))
                    Text(line.message).font(.geist(13)).foregroundStyle(Color.quiet)
                }
            }
        }
    }
}
