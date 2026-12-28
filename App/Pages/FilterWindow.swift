import SwiftUI

/// What the window with the filters shows.
enum Filtering {
    case all
    /// The filters with a page of their own.
    case sets, tags
}

extension View {
    /// The window with the filters, which rises over the page. The bar stays above it and becomes its end: the order of the
    /// cards, and the button that closes it.
    func filters(_ filtering: Binding<Filtering?>, _ asked: Binding<CardsAsked>) -> some View { modifier(Filters(filtering: filtering, asked: asked)) }
}

private struct Filters: ViewModifier {
    @Binding var filtering: Filtering?
    @Binding var asked: CardsAsked
    /// What the window shows. It is still there while the window goes away.
    @State private var page: Filtering?

    func body(content: Content) -> some View {
        let open = filtering != nil
        content.accessibilityHidden(open)
            .overlay {
                if let page { Rising(window: FilterWindow(page: page, filtering: $filtering, asked: $asked), open: open, onClose: { filtering = nil }) { if filtering == nil { self.page = nil } } }
            }
            .onChange(of: filtering, initial: true) { if let filtering { page = filtering } }
            .onChange(of: open) { BackSwipe.shared.allowed = !open }
            .onDisappear { BackSwipe.shared.allowed = true }
    }
}

/// Brings the window up from under the screen, as the scanner comes, and back down there. Opening, pulling and closing all move
/// the same number, so that one goes on where the other stopped.
private struct Rising: View {
    let window: FilterWindow
    let open: Bool
    let onClose: () -> Void, onGone: () -> Void
    /// How far it is on its way down: 0 in its place, 1 under the screen.
    @State private var down = 1.0
    /// How fast your finger let go of it, in screens a second.
    @State private var thrown = 0.0
    @Environment(\.screen) private var screen
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let inner = window.page != .all
        ZStack(alignment: .top) {
            Color.black.opacity(0.6 * (1 - down)).ignoresSafeArea().onTapGesture(perform: onClose).accessibilityHidden(true)
            window
                // the title is what you pull it down by, beside its buttons; lower there are things that scroll and slide
                .overlay(alignment: .top) { Color.clear.frame(height: inner ? 26 : 70).contentShape(.rect).padding(.trailing, inner ? 0 : 100).gesture(pull) }
                .padding(.top, 54)
                .offset(y: still ? 0 : down * screen.height).opacity(still ? 1 - down : 1)
        }
        .allowsHitTesting(open).accessibilityHidden(!open)
        .onChange(of: open, initial: true) {
            if open {
                withAnimation(Animation(Patient(spring: .smooth(duration: 0.45)))) { down = 0 }
            } else {
                withAnimation(.interpolatingSpring(duration: 0.45, bounce: 0, initialVelocity: thrown / max(0.1, 1 - down))) { down = 1 } completion: { onGone() }
                thrown = 0
            }
        }
    }

    private var pull: some Gesture {
        DragGesture(coordinateSpace: .global).onChanged { down = max(0, $0.translation.height / screen.height) }.onEnded { end in
            if end.predictedEndTranslation.height > 200 {
                thrown = max(0, end.velocity.height / screen.height)
                onClose()
            } else {
                withAnimation(.snappy(duration: 0.25)) { down = 0 }
            }
        }
    }
}

private struct FilterWindow: View {
    /// The filters that open in place.
    private enum Row { case price, released, legal }

    let page: Filtering
    @Binding var filtering: Filtering?
    @Binding var asked: CardsAsked
    @State private var open: Row?
    @State private var syntax = false

    private static let types = ["Creature", "Instant", "Sorcery", "Artifact", "Enchantment", "Land", "Planeswalker"]
    private static let rarities = ["common", "uncommon", "rare", "mythic"]

    var body: some View {
        let inner = page != .all
        // a ZStack, as from a Group the movement of these pages would become that of the whole window
        ZStack {
            switch page {
            case .all: main.transition(.move(edge: .leading).combined(with: .opacity))
            case .sets: SetFilter(chosen: $asked.sets) { filtering = .all }.transition(.move(edge: .trailing).combined(with: .opacity))
            case .tags: TagFilter(chosen: $asked.tags) { filtering = .all }.transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.28), value: page)
        .contentMargins(.bottom, inner ? 76 : 130, for: .scrollContent)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) { Capsule().fill(Color.quiet.opacity(0.5)).frame(width: 36, height: 5).padding(.top, 6) }
        .overlay(alignment: .bottom) {
            // what scrolls goes out of sight behind the bar
            LinearGradient(colors: [.sheet.opacity(0), .sheet], startPoint: .top, endPoint: .center).frame(height: inner ? 90 : 150)
                .padding(.bottom, -40).ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
        }
        .background { UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).fill(Color.sheet).ignoresSafeArea(edges: .bottom) }
        .clipShape(WindowShape())
        .environment(\.field, Color(hex: 0x30241D))
        .foregroundStyle(Color.ink).font(.geist(15)).tint(.ember)
        .sheet(isPresented: $syntax) {
            SyntaxSheet { example in
                asked.q = example
                syntax = false
                filtering = nil
            }
        }
    }

    private var main: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Filters") {
                let nothing = asked.active == 0 && asked.q.isEmpty
                Button { asked.clear() } label: { Pill(title: "Clear") }.disabled(nothing).opacity(nothing ? 0.5 : 1)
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
                        inPlace(.price, "Price", CardsAsked.span(asked.minCents.map(CardsAsked.euro), asked.maxCents.map(CardsAsked.euro)).map { "\($0) €" }) {
                            HStack(spacing: 8) {
                                NumberField(hint: "from, €", value: $asked.minCents, read: Format.cents(typed:), write: CardsAsked.euro)
                                NumberField(hint: "to, €", value: $asked.maxCents, read: Format.cents(typed:), write: CardsAsked.euro)
                            }
                        }
                        inPlace(.released, "Released", CardsAsked.span(asked.fromYear.map { "\($0)" }, asked.toYear.map { "\($0)" })) {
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

    private func inPage(_ inner: Filtering, _ name: String, _ chosen: [String]) -> some View {
        VStack(spacing: 0) {
            Hairline()
            Button { filtering = inner } label: { row(name, chosen.isEmpty ? "Any" : chosen.joined(separator: ", "), .forward, on: !chosen.isEmpty) }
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

/// Mana value 0 to 7 and higher. A tap chooses one, a second tap makes it a range, and sliding does that at once.
private struct ManaStrip: View {
    @Binding var from: Int?
    @Binding var to: Int?
    @State private var width: CGFloat = 1
    @Environment(\.field) private var field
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
            .padding(3).background(field, in: .capsule)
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
    @Environment(\.field) private var field
    @Environment(Shell.self) private var shell

    var body: some View {
        let shown = words.isEmpty ? sets : sets.filter { $0.name.localizedStandardContains(words) || $0.code.localizedCaseInsensitiveCompare(words) == .orderedSame }
        VStack(spacing: 0) {
            InnerTitle(title: "Set", onBack: onBack)
            SearchField(text: $words, hint: "Name or code", focus: $focus).frame(height: 48).background(field, in: .capsule).padding(.horizontal, Screen.margin).padding(.bottom, 8)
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

extension CardsAsked {
    /// How many filters narrow it down. The words, the order and the look aren't among them.
    var active: Int {
        [!colors.isEmpty, !types.isEmpty, fromMana != nil, !rarities.isEmpty, !sets.isEmpty, !tags.isEmpty, minCents != nil || maxCents != nil, fromYear != nil || toYear != nil, legal != nil,
         mine && finish != .all, mine && gain != .all, mine && bought != .any].count { $0 }
    }

    /// Without words and filters; the place, the order and the look stay.
    mutating func clear() {
        var plain = CardsAsked.usual
        (plain.mine, plain.sort, plain.reversed, plain.everyPrinting, plain.table) = (mine, sort, reversed, everyPrinting, table)
        (plain.collection, plain.list) = (collection, list)
        self = plain
    }

    /// The order for the bar. `sort` and `sorts`: what the cards that were found have.
    func sorting(_ sort: CardsSort?, _ sorts: [CardsSort]?, table: Bool? = nil) -> Sorting {
        let own = self.sort.flatMap { sorts?.contains($0) == false ? nil : $0 }, shown = own ?? sort ?? .newest
        // a list says for each of its cards whether the printing matters
        return Sorting(sort: shown, turned: reversed && (self.sort ?? shown) == shown, sorts: sorts ?? [], everyPrinting: list == nil ? everyPrinting : nil, table: table)
    }
    /// What you chose in the bar.
    mutating func follow(_ new: Sorting, from old: Sorting) {
        // only then: the usual order goes along with what you search for
        if new.sort != old.sort || new.turned != old.turned { (sort, reversed) = (new.sort, new.turned) }
        if let every = new.everyPrinting { everyPrinting = every }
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

/// The top corners are round; below, it goes on behind the bar.
private struct WindowShape: Shape {
    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28).path(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 200))
    }
}

/// A number you type; empty means none.
struct NumberField: View {
    let hint: String
    @Binding var value: Int?
    let read: (String) -> Int?
    let write: (Int) -> String
    @State private var text = ""
    @Environment(\.field) private var field

    var body: some View {
        TextField(hint, text: $text, prompt: Text(hint).foregroundStyle(Color.quiet))
            .keyboardType(.decimalPad).font(.geist(15)).monospacedDigit().padding(.horizontal, 15).frame(height: 44).background(field, in: .capsule)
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
