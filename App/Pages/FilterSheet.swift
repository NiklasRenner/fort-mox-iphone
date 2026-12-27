import SwiftUI

struct FilterSheet: View {
    @Binding var asked: CardsAsked
    /// Pictures or a table, where the page can be either.
    var table: Binding<Bool>?
    let count: Int?
    /// The order the cards are in now.
    let sort: CardsSort
    @State private var syntax = false
    @Environment(\.dismiss) private var dismiss

    private static let sorts: [(CardsSort, String)] = [
        (.value, "Value"), (.change, "Month change"), (.name, "Name"), (.added, "Added"), (.newest, "Released"), (.set, "Set"), (.gain, "Gain €"), (.gainPct, "Gain %"), (.copies, "Copies"),
    ]
    private static let types = ["Creature", "Enchantment", "Artifact", "Instant", "Sorcery", "Land", "Planeswalker"]
    private static let rarities = ["common", "uncommon", "rare", "mythic"]
    private static let bought: [(BoughtWhen, String)] = [(.any, "Any time"), (.last30Days, "Last 30 days"), (.last90Days, "Last 90 days"), (.thisYear, "This year"), (.lastYear, "Last year")]

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Filters") {
                Button { syntax = true } label: { Pill(title: "Search syntax") }
                Button { asked.clear() } label: { Pill(title: "Clear") }.disabled(asked.active == 0).opacity(asked.active == 0 ? 0.5 : 1)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Screen.fieldGap) {
                    part("Sort") { SidewaysRow { ForEach(sorts, id: \.0) { sort, name in sortPill(sort, name) } } }
                    part("Colour") { colours }
                    part("Type") { SidewaysRow { ForEach(Self.types, id: \.self) { type in toggle(type, in: \.types, type) } } }
                    part("Rarity") { SidewaysRow { ForEach(Self.rarities, id: \.self) { rarity in toggle(rarity, in: \.rarities, rarity.capitalized) } } }
                    HStack(alignment: .top, spacing: 14) {
                        SheetField("Value, €") {
                            HStack(spacing: 8) {
                                NumberField(hint: "from", value: $asked.minCents, read: Format.cents(typed:), write: euro)
                                NumberField(hint: "to", value: $asked.maxCents, read: Format.cents(typed:), write: euro)
                            }
                        }
                        SheetField("Released") {
                            HStack(spacing: 8) {
                                NumberField(hint: "from", value: $asked.fromYear, read: year, write: { "\($0)" })
                                NumberField(hint: "to", value: $asked.toYear, read: year, write: { "\($0)" })
                            }
                        }
                    }
                    .padding(.horizontal, Screen.margin)
                    if asked.mine {
                        part("Finish of your copy") { Choice(name: "Finish", value: $asked.finish, options: [(.all, "Any"), (.nonfoil, "Normal"), (.foil, "Foil")], wide: true).padding(.horizontal, Screen.margin) }
                        part("Since bought") { Choice(name: "Since bought", value: $asked.gain, options: [(.all, "Any"), (.up, "Gained"), (.down, "Lost")], wide: true).padding(.horizontal, Screen.margin) }
                        part("Bought") {
                            SidewaysRow { ForEach(Self.bought, id: \.0) { when, name in Button { asked.bought = when } label: { Pill(title: name, on: asked.bought == when) }.accessibilityAddTraits(asked.bought == when ? .isSelected : []) } }
                        }
                    }
                    part("Show") {
                        VStack(spacing: 8) {
                            Choice(name: "Printings", value: $asked.everyPrinting, options: [(false, "One per card"), (true, "Every printing")], wide: true)
                            if let table { Choice(name: "Look", value: table, options: [(false, "Pictures"), (true, "Table")], wide: true) }
                        }
                        .padding(.horizontal, Screen.margin)
                    }
                }
                .padding(.top, 8).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            BigButton(title: count.map { "Show \(Format.plural($0, "card"))" } ?? "Show") { dismiss() }.padding(.horizontal, Screen.margin).padding(.vertical, 10)
        }
        .sheetLook([.height(672), .large])
        .sheet(isPresented: $syntax) {
            SyntaxSheet { example in
                asked.q = example
                syntax = false
                dismiss()
            }
        }
    }

    /// Its name is in line with the page; what is in it may scroll to the edges.
    private func part(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldName(name).padding(.horizontal, Screen.margin)
            content()
        }
    }

    private var sorts: [(CardsSort, String)] {
        asked.mine ? Self.sorts : Self.sorts.filter { [.value, .name, .newest, .set].contains($0.0) }
    }

    /// Tapping the chosen one again turns the order round, where that can be done.
    private func sortPill(_ which: CardsSort, _ name: String) -> some View {
        let on = sort == which, turns = asked.mine || which == .value
        return Button {
            if on, turns { asked.reversed.toggle() } else { (asked.sort, asked.reversed) = (which, false) }
        } label: { Pill(title: on && turns ? "\(name) \(asked.reversed ? "↑" : "↓")" : name, on: on) }
            .accessibilityLabel(on && asked.reversed ? "\(name), the other way round" : name).accessibilityAddTraits(on ? .isSelected : [])
    }

    private var colours: some View {
        HStack(spacing: 0) {
            ForEach(["W", "U", "B", "R", "G", "C"], id: \.self) { color in
                let on = asked.colors.contains(color)
                Button {
                    // colourless goes with no colour
                    if on { asked.colors.removeAll { String($0) == color } } else if color == "C" { asked.colors = "C" } else { asked.colors = "WUBRG".filter { asked.colors.contains($0) || String($0) == color } }
                } label: {
                    ManaCost(cost: "{\(color)}", size: 31).frame(width: 50, height: 50)
                        .background(on ? Color.chosen : .clear, in: .circle).overlay { Circle().strokeBorder(Color.ink, lineWidth: on ? 2 : 0) }.contentShape(.circle)
                }
                .accessibilityLabel(["W": "White", "U": "Blue", "B": "Black", "R": "Red", "G": "Green"][color] ?? "Colourless").accessibilityAddTraits(on ? .isSelected : [])
                if color != "C" { Spacer(minLength: 0) }
            }
        }
        .padding(.horizontal, Screen.margin)
    }

    private func toggle(_ value: String, in list: WritableKeyPath<CardsAsked, [String]>, _ name: String) -> some View {
        let on = asked[keyPath: list].contains(value)
        return Button { if on { asked[keyPath: list].removeAll { $0 == value } } else { asked[keyPath: list].append(value) } } label: { Pill(title: name, on: on) }
            .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func euro(_ cents: Int) -> String { cents % 100 == 0 ? "\(cents / 100)" : Format.decimal(Double(cents) / 100) }
    private func year(_ typed: String) -> Int? { Int(typed).flatMap { (1993...2100).contains($0) ? $0 : nil } }
}

/// A number you type; empty means none.
struct NumberField: View {
    let hint: String
    @Binding var value: Int?
    let read: (String) -> Int?
    let write: (Int) -> String
    @State private var text = ""

    var body: some View {
        TextField(hint, text: $text, prompt: Text(hint).foregroundStyle(Color.quiet))
            .keyboardType(.decimalPad).font(.geist(15)).monospacedDigit().padding(.horizontal, 15).frame(height: 44).background(Color.field, in: .capsule)
            .onChange(of: text) { if value != read(text) { value = read(text) } }
            .onChange(of: value, initial: true) { if value != read(text) { text = value.map(write) ?? "" } }
    }
}

/// What the search field understands. Tapping an example searches for it.
private struct SyntaxSheet: View {
    let pick: (String) -> Void
    @Environment(Shell.self) private var shell
    @State private var rows: [SyntaxRow] = []
    @State private var tags: [CardTag] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SheetTitle(title: "Search syntax") {}
                Text(verbatim: "Words side by side must all match: t:creature c:g mv<=3. Quotes keep words together. mv:, p:, y: and own: also take <, <=, >, >=, = and !=.")
                    .font(.geist(14)).foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.bottom, 10)
                LazyVStack(spacing: 0) {
                    ForEach(rows, id: \.self) { row in
                        Button { pick(row.example) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(row.prefix).font(.geist(15, .medium))
                                    Spacer()
                                    Text(row.example).font(.geist(14)).foregroundStyle(Color.ember)
                                }
                                Text(row.what).font(.geist(14)).foregroundStyle(Color.quiet).multilineTextAlignment(.leading)
                            }
                            .padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading).overlay(alignment: .bottom) { Hairline() }.contentShape(.rect)
                        }
                    }
                }
                .padding(.horizontal, Screen.margin)
                if !tags.isEmpty {
                    Heading(title: "What cards do")
                    Wrapping(spacing: 8) { ForEach(tags, id: \.self) { tag in Button { pick("otag:\(tag.name)") } label: { Chip(text: tag.name) } } }.padding(.horizontal, Screen.margin)
                }
            }
            .padding(.bottom, 30)
        }
        .sheetLook()
        .task {
            rows = (try? await shell.rules.searchSyntax()) ?? []
            tags = ((try? await shell.rules.cardTags()) ?? []).filter { $0.cards > 0 }
        }
    }
}

struct Chip: View {
    let text: String
    var body: some View { Text(text).font(.geist(13)).foregroundStyle(Color.ink).lineLimit(1).padding(.horizontal, 12).frame(height: 30).background(Color.button, in: .capsule) }
}
