import SwiftUI

struct FilterSheet: View {
    /// The filters with a page of their own.
    private enum Inner { case sets, tags }
    /// The filters that open in place.
    private enum Row { case price, released, legal }

    @Binding var asked: CardsAsked
    /// Pictures or a table, where the page can be either.
    var table: Binding<Bool>?
    let count: Int?
    /// The order the cards are in now, and those there are.
    let sort: CardsSort, sorts: [CardsSort]
    @State private var inner: Inner?
    @State private var open: Row?
    @State private var syntax = false
    @Environment(\.dismiss) private var dismiss

    private static let types = ["Creature", "Instant", "Sorcery", "Artifact", "Enchantment", "Land", "Planeswalker"]
    private static let rarities = ["common", "uncommon", "rare", "mythic"]

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch inner {
                case nil: main.transition(.move(edge: .leading).combined(with: .opacity))
                case .sets: SetFilter(chosen: $asked.sets) { inner = nil }.transition(.move(edge: .trailing).combined(with: .opacity))
                case .tags: TagFilter(chosen: $asked.tags) { inner = nil }.transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.28), value: inner)
            if inner == nil { SortLine(asked: $asked, table: table, sort: sort, sorts: sorts).padding(.horizontal, Screen.margin).padding(.top, 8).padding(.bottom, 2) }
            BigButton(title: count.map { "Show \(Format.plural($0, "card"))" } ?? "Show") { dismiss() }.padding(.horizontal, Screen.margin).padding(.vertical, 10)
        }
        .sheetLook([.height(760), .large])
        .sheet(isPresented: $syntax) {
            SyntaxSheet { example in
                asked.q = example
                syntax = false
                dismiss()
            }
        }
    }

    private var main: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Filters") {
                Button { asked.clear() } label: { Pill(title: "Clear") }.disabled(asked.filters.isEmpty).opacity(asked.filters.isEmpty ? 0.5 : 1)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Screen.fieldGap) {
                    SheetField("Colour") {
                        VStack(spacing: 12) {
                            colours
                            if !asked.colors.isEmpty, asked.colors != "C" { Choice(name: "Colours", value: $asked.colorWay, options: [(.has, "Has these"), (.only, "Only these"), (.fits, "Fits a deck")], wide: true) }
                        }
                    }
                    SheetField("Type") { Wrapping(spacing: 8) { ForEach(Self.types, id: \.self) { type in toggle(type, in: \.types, type) } } }
                    ManaStrip(from: $asked.fromMana, to: $asked.toMana)
                    SheetField("Rarity") { Wrapping(spacing: 8) { ForEach(Self.rarities, id: \.self) { rarity in toggle(rarity, in: \.rarities, rarity.capitalized) } } }
                    VStack(spacing: 0) {
                        inPage(.sets, "Set", asked.sets.map(\.name))
                        inPage(.tags, "Tags", asked.tags.map(\.name))
                        inPlace(.price, "Price", CardsFilter.price.name(in: asked)) {
                            HStack(spacing: 8) {
                                NumberField(hint: "from, €", value: $asked.minCents, read: Format.cents(typed:), write: CardsAsked.euro)
                                NumberField(hint: "to, €", value: $asked.maxCents, read: Format.cents(typed:), write: CardsAsked.euro)
                            }
                        }
                        inPlace(.released, "Released", CardsFilter.released.name(in: asked)) {
                            HStack(spacing: 8) {
                                NumberField(hint: "from", value: $asked.fromYear, read: year, write: { "\($0)" })
                                NumberField(hint: "to", value: $asked.toYear, read: year, write: { "\($0)" })
                            }
                        }
                        inPlace(.legal, "Legal in", asked.legal?.name) {
                            Wrapping(spacing: 8) { ForEach(DeckFormat.allCases, id: \.self) { format in pill(format.name, on: asked.legal == format) { asked.legal = asked.legal == format ? nil : format } } }
                        }
                    }
                    if asked.mine { yours }
                    VStack(spacing: 0) {
                        Hairline()
                        Button { syntax = true } label: { row("Search syntax", nil, .forward) }
                    }
                }
                .padding(.horizontal, Screen.margin).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    /// Only your own copies have these.
    private var yours: some View {
        VStack(alignment: .leading, spacing: Screen.fieldGap) {
            Text("Your copies").font(.grenze(24)).accessibilityAddTraits(.isHeader)
            SheetField("Finish") { Choice(name: "Finish", value: $asked.finish, options: [(.all, "Any"), (.nonfoil, "Normal"), (.foil, "Foil")], wide: true) }
            SheetField("Bought") { Wrapping(spacing: 8) { ForEach(BoughtWhen.allCases, id: \.self) { when in pill(when.name, on: asked.bought == when) { asked.bought = when } } } }
            SheetField("Since bought") { Choice(name: "Since bought", value: $asked.gain, options: [(.all, "Any"), (.up, "Gained"), (.down, "Lost")], wide: true) }
        }
    }

    // MARK: rows

    private func inPage(_ page: Inner, _ name: String, _ chosen: [String]) -> some View {
        VStack(spacing: 0) {
            Hairline()
            Button { inner = page } label: { row(name, chosen.isEmpty ? "Any" : chosen.joined(separator: ", "), .forward, on: !chosen.isEmpty) }
        }
    }

    private func inPlace(_ which: Row, _ name: String, _ chosen: String?, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Hairline()
            Button { withAnimation(.snappy(duration: 0.25)) { open = open == which ? nil : which } } label: { row(name, chosen ?? "Any", .down, on: chosen != nil, turned: open == which) }
            if open == which { content().frame(maxWidth: .infinity, alignment: .leading).padding(.top, 2).padding(.bottom, 16).transition(.opacity) }
        }
        .clipped()
    }

    private func row(_ name: String, _ value: String?, _ icon: Icon, on: Bool = false, turned: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(name).font(.geist(15, .medium)).fixedSize()
            Text(value ?? "").foregroundStyle(on ? Color.ink : .quiet).lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
            icon.view(17, line: 2).foregroundStyle(Color.quiet).rotationEffect(.degrees(turned ? 180 : 0))
        }
        .frame(height: 52).contentShape(.rect)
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
                .accessibilityLabel(CardsAsked.colour(color)).accessibilityAddTraits(on ? .isSelected : [])
                if color != "C" { Spacer(minLength: 0) }
            }
        }
    }

    private func toggle(_ value: String, in list: WritableKeyPath<CardsAsked, [String]>, _ name: String) -> some View {
        let on = asked[keyPath: list].contains(value)
        return pill(name, on: on) { if on { asked[keyPath: list].removeAll { $0 == value } } else { asked[keyPath: list].append(value) } }
    }

    private func pill(_ name: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Pill(title: name, on: on) }.accessibilityAddTraits(on ? .isSelected : [])
    }

    private func year(_ typed: String) -> Int? { Int(typed).flatMap { (1993...2100).contains($0) ? $0 : nil } }
}

/// The order of the cards and how they look, always in reach at the end of the window.
private struct SortLine: View {
    @Binding var asked: CardsAsked
    var table: Binding<Bool>?
    let sort: CardsSort, sorts: [CardsSort]

    var body: some View {
        // an order that another one took the place of isn't turned round
        let turned = asked.reversed && (asked.sort ?? sort) == sort
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Menu {
                    // another order starts in its usual way
                    Picker("Sort by", selection: Binding { sort } set: { if $0 != sort { (asked.sort, asked.reversed) = ($0, false) } }) { ForEach(sorts, id: \.self) { Text($0.name).tag($0) } }
                } label: { Text(sort.short).font(.geist(14, .medium)).lineLimit(1).fixedSize().padding(.leading, 15).padding(.trailing, 7).frame(height: 46).contentShape(.rect) }
                    .menuOrder(.fixed).accessibilityLabel("Sort by").accessibilityValue(sort.name)
                Button { (asked.sort, asked.reversed) = (sort, !turned) } label: {
                    Icon.arrow.view(17, line: 2).rotationEffect(.degrees(turned ? 180 : 0)).frame(width: 32, height: 32).background(turned ? Color.chosen : .ink.opacity(0.12), in: .circle)
                        .frame(width: 40, height: 46).contentShape(.rect)
                }
                .animation(.snappy(duration: 0.2), value: turned)
                .accessibilityLabel("Turn the order round").accessibilityAddTraits(turned ? .isSelected : [])
            }
            .background { Capsule().fill(Color.button).frame(height: 38) }
            Spacer(minLength: 4)
            // a list says for each of its cards whether the printing matters
            if asked.list == nil {
                choice("Cards", on: !asked.everyPrinting) { asked.everyPrinting = false }
                choice("Printings", on: asked.everyPrinting) { asked.everyPrinting = true }
            }
            if let table {
                if asked.list == nil { Color.hairline.frame(width: 1, height: 22).padding(.horizontal, 6) }
                look(.grid, "Pictures", on: !table.wrappedValue) { table.wrappedValue = false }
                look(.rows, "Table", on: table.wrappedValue) { table.wrappedValue = true }
            }
        }
        .padding(.horizontal, 4).frame(height: 46).background(Color.field, in: .capsule).foregroundStyle(Color.ink)
    }

    private func choice(_ name: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        part(on: on, action) { Text(name).font(.geist(14, .medium)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 10) }
    }
    private func look(_ icon: Icon, _ name: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        part(on: on, action) { icon.view(19, line: 1.9).padding(.horizontal, 9) }.accessibilityLabel(name)
    }
    private func part(on: Bool, _ action: @escaping () -> Void, @ViewBuilder _ content: () -> some View) -> some View {
        Button { withAnimation(.snappy(duration: 0.2), action) } label: { content().frame(height: 38).background(on ? Color.chosen : .clear, in: .capsule).frame(height: 46).contentShape(.rect) }
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Mana value 0 to 7 and higher. A tap chooses one, a second tap makes it a range, and sliding does that at once.
private struct ManaStrip: View {
    @Binding var from: Int?
    @Binding var to: Int?
    @State private var width: CGFloat = 1
    private static let last = 7

    /// The last one stands for all that are higher, so there the range is open.
    private var chosen: ClosedRange<Int>? { from.map { $0...max($0, to ?? Self.last) } }
    private func choose(_ a: Int, _ b: Int) { (from, to) = (min(a, b), max(a, b) == Self.last ? nil : max(a, b)) }

    private func tap(_ value: Int) {
        switch chosen {
        case let one? where one.count > 1: choose(value, value)
        case let one? where one.lowerBound == value: (from, to) = (nil, nil)
        case let one?: choose(one.lowerBound, value)
        case nil: choose(value, value)
        }
    }
    private func value(at x: CGFloat) -> Int { min(Self.last, max(0, Int(x / width * CGFloat(Self.last + 1)))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                FieldName("Mana value")
                Spacer()
                if let name = CardsAsked.mana(from, to) { Text(name).font(.geist(13)).monospacedDigit() }
            }
            HStack(spacing: 0) {
                ForEach(0...Self.last, id: \.self) { value in
                    let on = chosen?.contains(value) == true
                    Text(value == Self.last ? "\(value)+" : "\(value)").font(.geist(15, .medium)).frame(maxWidth: .infinity).frame(height: 38)
                        .background { if on { UnevenRoundedRectangle(cornerRadii: ends(value)).fill(Color.chosen) } }
                        .accessibilityLabel("Mana value \(value)\(value == Self.last ? " and higher" : "")").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { tap(value) }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(.rect)
            .onTapGesture { tap(value(at: $0.x)) }
            .gesture(DragGesture(minimumDistance: 10).onChanged { choose(value(at: $0.startLocation.x), value(at: $0.location.x)) })
            .padding(3).background(Color.field, in: .capsule)
            .sensoryFeedback(.selection, trigger: chosen)
        }
    }

    private func ends(_ value: Int) -> RectangleCornerRadii {
        let left: CGFloat = value == chosen?.lowerBound ? 19 : 0, right: CGFloat = value == chosen?.upperBound ? 19 : 0
        return RectangleCornerRadii(topLeading: left, bottomLeading: left, bottomTrailing: right, topTrailing: right)
    }
}

/// The title of a page inside the filters, with the way back.
private struct InnerTitle: View {
    let title: String
    let onBack: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            RoundButton(.back, "Back", action: onBack)
            Text(title).besideButtons(26).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
        }
        .frame(height: 66).padding(.horizontal, Screen.margin).padding(.top, 10)
    }
}

/// Every set, newest first.
private struct SetFilter: View {
    @Binding var chosen: [CardSet]
    let onBack: () -> Void
    @State private var sets: [CardSet] = []
    @State private var words = ""
    @FocusState private var focus: Bool
    @Environment(Shell.self) private var shell

    var body: some View {
        let shown = words.isEmpty ? sets : sets.filter { $0.name.localizedStandardContains(words) || $0.code.localizedCaseInsensitiveCompare(words) == .orderedSame }
        VStack(spacing: 0) {
            InnerTitle(title: "Set", onBack: onBack)
            SearchField(text: $words, hint: "Name or code", focus: $focus).frame(height: 48).background(Color.field, in: .capsule).padding(.horizontal, Screen.margin).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown, id: \.code) { set in
                        let on = chosen.contains(set)
                        Button { if on { chosen.removeAll { $0 == set } } else { chosen.append(set) } } label: {
                            HStack(spacing: 12) {
                                Text(set.name).font(.geist(15, .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                Text(verbatim: set.year).font(.geist(14)).monospacedDigit().foregroundStyle(Color.quiet)
                                Icon.check.view(20, line: 2.4).foregroundStyle(Color.ember).opacity(on ? 1 : 0)
                            }
                            .frame(height: 52).overlay(alignment: .bottom) { Hairline() }.contentShape(.rect)
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Screen.margin)
            }
            .scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately)
        }
        .task { sets = (try? await shell.rules.cardSets()) ?? [] }
    }
}

/// What a card does. It must have all of the chosen ones.
private struct TagFilter: View {
    @Binding var chosen: [Named]
    let onBack: () -> Void
    @State private var groups: [TagGroup] = []
    @Environment(Shell.self) private var shell

    var body: some View {
        VStack(spacing: 0) {
            InnerTitle(title: "Tags", onBack: onBack)
            ScrollView {
                VStack(alignment: .leading, spacing: Screen.fieldGap) {
                    ForEach(groups, id: \.name) { group in
                        SheetField(group.name) {
                            Wrapping(spacing: 8) {
                                ForEach(group.tags, id: \.value) { tag in
                                    let on = chosen.contains(tag)
                                    Button { if on { chosen.removeAll { $0 == tag } } else { chosen.append(tag) } } label: { Pill(title: tag.name, on: on) }.accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Screen.margin).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .task { groups = (try? await shell.rules.filterTags()) ?? [] }
    }
}

// MARK: the filters in use

/// One filter in use, which can be taken off by itself.
enum CardsFilter: Hashable {
    /// One of the colours a card must have, or all of them where they belong together ("Only white, blue").
    case color(Character), colors
    case type(String), mana, rarity(String), set(CardSet), tag(Named), price, released, legal, finish, bought, gain

    /// Nil where it isn't in use.
    func name(in asked: CardsAsked) -> String? {
        switch self {
        case .color(let color): CardsAsked.colour(String(color))
        case .colors: (asked.colorWay == .only ? "Only " : "Fits ") + asked.colors.map { CardsAsked.colour(String($0)).lowercased() }.joined(separator: ", ")
        case .type(let type): type
        case .mana: CardsAsked.mana(asked.fromMana, asked.toMana).map { "Mana \($0)" }
        case .rarity(let rarity): rarity.capitalized
        case .set(let set): set.name
        case .tag(let tag): tag.name
        case .price: CardsAsked.span(asked.minCents.map(CardsAsked.euro), asked.maxCents.map(CardsAsked.euro)).map { "\($0) €" }
        case .released: CardsAsked.span(asked.fromYear.map { "\($0)" }, asked.toYear.map { "\($0)" })
        case .legal: asked.legal?.name
        case .finish:
            switch asked.finish {
            case .all: nil
            case .nonfoil: "Normal"
            case .foil: "Foil"
            }
        case .bought: asked.bought == .any ? nil : asked.bought.name
        case .gain:
            switch asked.gain {
            case .all: nil
            case .up: "Gained"
            case .down: "Lost"
            }
        }
    }
}

extension CardsAsked {
    /// Those in use, in the order of the window.
    var filters: [CardsFilter] {
        var all: [CardsFilter] = colors.isEmpty ? [] : colorWay == .has || colors == "C" ? colors.map { .color($0) } : [.colors]
        all += types.map { .type($0) } + [.mana] + rarities.map { .rarity($0) } + sets.map { .set($0) } + tags.map { .tag($0) } + [.price, .released, .legal]
        if mine { all += [.finish, .bought, .gain] }
        return all.filter { $0.name(in: self) != nil }
    }

    mutating func remove(_ filter: CardsFilter) {
        switch filter {
        case .color(let color): colors.removeAll { $0 == color }
        case .colors: colors = ""
        case .type(let type): types.removeAll { $0 == type }
        case .mana: (fromMana, toMana) = (nil, nil)
        case .rarity(let rarity): rarities.removeAll { $0 == rarity }
        case .set(let set): sets.removeAll { $0 == set }
        case .tag(let tag): tags.removeAll { $0 == tag }
        case .price: (minCents, maxCents) = (nil, nil)
        case .released: (fromYear, toYear) = (nil, nil)
        case .legal: legal = nil
        case .finish: finish = .all
        case .bought: bought = .any
        case .gain: gain = .all
        }
    }

    static func colour(_ letter: String) -> String { ["W": "White", "U": "Blue", "B": "Black", "R": "Red", "G": "Green"][letter] ?? "Colourless" }
    static func euro(_ cents: Int) -> String { cents % 100 == 0 ? "\(cents / 100)" : Format.decimal(Double(cents) / 100) }
    /// "2–4", "3", "5+"
    static func mana(_ from: Int?, _ to: Int?) -> String? { from.map { from in to.map { from == $0 ? "\(from)" : "\(from)–\($0)" } ?? "\(from)+" } }
    static func span(_ from: String?, _ to: String?) -> String? {
        switch (from, to) {
        case (nil, nil): nil
        case (let from?, nil): "from \(from)"
        case (nil, let to?): "up to \(to)"
        case (let from?, let to?): from == to ? from : "\(from)–\(to)"
        }
    }
}

extension BoughtWhen {
    var name: String {
        switch self {
        case .any: "Any time"
        case .last30Days: "Last 30 days"
        case .last90Days: "Last 90 days"
        case .thisYear: "This year"
        case .lastYear: "Last year"
        }
    }
}

extension CardsSort {
    var name: String {
        switch self {
        case .newest: "Released"
        case .value: "Value"
        case .name: "Name"
        case .set: "Set"
        case .added: "Added"
        case .change: "Month change"
        case .gain: "Gain €"
        case .gainPct: "Gain %"
        case .copies: "Copies"
        }
    }
    /// Where there is little room.
    var short: String { self == .change ? "Change" : name }
}

/// The filters in use, under the title of a page. A tap takes one off.
struct FilterChips: View {
    @Binding var asked: CardsAsked

    var body: some View {
        let filters = asked.filters
        if !filters.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(filters, id: \.self) { filter in
                        Button { withAnimation(.snappy(duration: 0.2)) { asked.remove(filter) } } label: {
                            HStack(spacing: 6) {
                                Text(filter.name(in: asked) ?? "").monospacedDigit().lineLimit(1)
                                Icon.close.view(13, line: 2.2).opacity(0.75)
                            }
                            .font(.geist(14, .medium)).foregroundStyle(Color.ink).padding(.leading, 14).padding(.trailing, 11).frame(height: 38).background(Color.chosen, in: .capsule)
                            .padding(.vertical, 3).contentShape(.rect).fixedSize()
                        }
                        .accessibilityLabel("\(filter.name(in: asked) ?? ""), take off")
                    }
                    if filters.count > 1 {
                        Button { withAnimation(.snappy(duration: 0.2)) { asked.clear() } } label: { Text("Clear").font(.geist(14, .medium)).foregroundStyle(Color.quiet).padding(.horizontal, 10).frame(height: 44).contentShape(.rect) }
                    }
                }
            }
            .scrollIndicators(.hidden).contentMargins(.leading, Screen.margin, for: .scrollContent)
            .padding(.trailing, 46)  // the name of the artist has its button there
            .padding(.top, 7)
        }
    }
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
                    Heading(title: "Tags")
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
