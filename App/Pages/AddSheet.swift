import SwiftUI

/// Cardmarket's grades that cards mostly have, best first.
private let grades = ["NM", "EX", "GD", "LP"]

/// Adds one card to a collection, a list or a deck. It starts on the place you came from, or used last.
struct AddSheet: View {
    let idProduct: Int
    let foil: Bool
    /// Where it goes, when that is clear from the page you are on: then nobody is asked.
    var into: PlaceKey?
    /// The rows of a list that this card is on, when you got it: they leave the list.
    var got: [Int] = []
    var done: () -> Void = {}
    @State private var destination = Destination()
    @State private var view: AddView?
    /// The printing, by its place in the view; nil is any.
    @State private var printing: Int? = 0
    /// Nobody chose a printing yet: a list then starts with any.
    @State private var untouched = true
    @State private var finish: AnyFinish?
    @State private var amount = 1
    @State private var paid: Int?
    @State private var board = DeckBoard.main
    /// What the fields need, so that the sheet is no higher.
    @State private var height: CGFloat = 420
    @State private var busy = false
    @State private var trouble: String?
    @AppStorage("add.condition") private var condition = grades[0]
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.screen) private var screen

    private var kind: PlaceKind { destination.kind }
    private var kinds: [PlaceKind] { into.map { [$0.kind] } ?? (got.isEmpty ? PlaceKind.allCases : [.collection]) }
    /// The printing; for any of them, the one you came with.
    private var shown: PrintingChoice? { view?.printings[any ? 0 : printing ?? 0] }
    private var any: Bool { kind == .list && (untouched || printing == nil) }
    private var finishes: [AnyFinish] {
        let own = (shown?.finishes ?? []).compactMap { AnyFinish(rawValue: $0.finish.rawValue) }
        return any ? [.any, .nonfoil, .foil] : kind == .list && own.count > 1 ? [.any] + own : own
    }
    /// The one you chose if there is such a card, or else a likely one.
    private var chosen: AnyFinish? {
        if let finish, finishes.contains(finish) { return finish }
        if finishes.first == .any { return .any }
        return foil ? finishes.first { $0 != .nonfoil } ?? finishes.first : finishes.first
    }
    private var price: Int? {
        if any { return view?.cheapest }
        return (shown?.finishes.first { $0.finish.rawValue == chosen?.rawValue } ?? shown?.finishes.first)?.value
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    head
                    if into == nil { DestinationFields(destination: $destination, kinds: kinds) }
                    if let view {
                        PrintingStrip(printings: view.printings, cheapest: view.cheapest, any: kind == .list, chosen: any ? nil : printing ?? 0) { (printing, untouched) = ($0, false) }
                        if kind == .deck {
                            field("Goes in") { Choice(name: "Goes in", value: $board, options: [(.main, "Main deck")] + (view.canBeCommander ? [(.commander, "Commander")] : []) + [(.maybe, "Maybe")], wide: true) }
                        }
                        HStack(alignment: .top, spacing: 14) {
                            field("Finish") { FinishChoiceField(finishes: finishes, chosen: chosen) { finish = $0 } }
                            field("Amount") { Amount(value: $amount) }.fixedSize()
                        }
                        if kind == .collection { ConditionAndPaid(condition: $condition, paid: $paid) }
                    }
                }
                .padding(.top, 26).padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if view != nil { height = $0 } }
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).scrollDismissesKeyboard(.interactively)
            BigButton(title: destination.chosen.map { "Add to \($0.name)" } ?? "Add", action: add)
                .lineLimit(1).disabled(view == nil || destination.chosen == nil || busy).padding(.horizontal, Screen.margin).padding(.vertical, 10)
        }
        .sheetLook([.height(height + 74 + screen.bottom)])  // with the button
        .fills($destination, kinds: kinds, first: into)
        .task { do { view = try await shell.rules.addView(idProduct) } catch { trouble = error.localizedDescription } }
        .trouble($trouble)
    }

    private var head: some View {
        HStack(spacing: 12) {
            CardPicture(address: shown?.image, width: 40, name: "")
            VStack(alignment: .leading, spacing: 2) {
                Text(view?.name ?? " ").font(.grenze(23)).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                Text([shown?.setName, shown?.label].compactMap { $0 }.joined(separator: " · ")).font(.geist(14)).foregroundStyle(Color.quiet)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(Format.money(price)).font(.geist(16, .medium)).monospacedDigit().fixedSize()
        }
        .frame(minHeight: 56).padding(.horizontal, Screen.margin)
    }

    private func field(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldName(name)
            content()
        }
        .padding(.leading, name == "Amount" ? 0 : Screen.margin).padding(.trailing, name == "Finish" ? 0 : Screen.margin)
    }

    private func add() {
        guard let place = destination.chosen, let shown, let chosen else { return }
        busy = true
        let sold = shown.finishes.first { $0.finish.rawValue == chosen.rawValue }?.idProduct ?? shown.idProduct
        let card = CardToAdd(idProduct: sold, finish: chosen, quantity: amount, anyPrinting: any, condition: kind == .collection ? condition : nil, unitPriceCents: kind == .collection ? paid : nil, board: kind == .deck ? board : nil)
        Task {
            defer { busy = false }
            do {
                let added = try await shell.rules.addCards(place.kind, id: place.id, cards: [card], got: got)
                navigator.added(to: place.key)
                navigator.notice = Notice(text: "Added \(amount > 1 ? "\(amount) " : "")to \(place.name)", undo: added.undo)
                dismiss()
                done()
            } catch { trouble = error.localizedDescription }
        }
    }
}

/// The printings of a card side by side; a list can also take any.
private struct PrintingStrip: View {
    let printings: [PrintingChoice], cheapest: Int?
    let any: Bool
    let chosen: Int?
    let pick: (Int?) -> Void

    var body: some View {
        if printings.count > 1 {
            VStack(alignment: .leading, spacing: 0) {
                FieldName("Printing").padding(.horizontal, Screen.margin)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        if any {
                            option(nil, "Any, from", cheapest) { Color.button.frame(width: 72, height: 101).overlay { Text("Any").font(.geist(15, .medium)) }.clipShape(.rect(cornerRadius: 5)) }
                        }
                        ForEach(Array(printings.enumerated()), id: \.element.idProduct) { i, printing in
                            option(i, printing.label.replacingOccurrences(of: "#", with: ""), printing.finishes.first?.value, foil: printing.finishes.first?.finish != .nonfoil) { CardPicture(address: printing.image, width: 72, name: printing.label) }
                        }
                    }
                }
                .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin, for: .scrollContent).frame(height: 142)
            }
        }
    }

    private func option(_ i: Int?, _ label: String, _ price: Int?, foil: Bool = false, @ViewBuilder _ picture: () -> some View) -> some View {
        Button { pick(i) } label: {
            VStack(alignment: .leading, spacing: 1) {
                picture().padding(3).overlay { if i == chosen { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.ink, lineWidth: 2) } }.padding(-3).padding(.bottom, 5)
                Text(label).font(.geist(12)).foregroundStyle(Color.quiet)
                HStack(spacing: 3) {
                    Text(Format.money(price)).font(.geist(13, .medium)).monospacedDigit()
                    if foil { FoilMark(name: "Foil") }
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8).frame(width: 72, alignment: .leading).padding(.top, 3)
        }
        .accessibilityAddTraits(i == chosen ? .isSelected : [])
    }
}

extension AnyFinish {
    var name: String {
        switch self {
        case .any: "Any"
        case .nonfoil: "Normal"
        case .foil: "Foil"
        case .etched: "Etched"
        }
    }
}

private struct FinishChoiceField: View {
    let finishes: [AnyFinish], chosen: AnyFinish?
    let pick: (AnyFinish) -> Void

    var body: some View {
        Choice(name: "Finish", value: Binding { chosen ?? .nonfoil } set: { pick($0) }, options: finishes.map { ($0, $0.name) }, wide: true)
    }
}

private struct Amount: View {
    @Binding var value: Int

    var body: some View {
        HStack(spacing: 0) {
            Button { value -= 1 } label: { Text(verbatim: "−").font(.geist(20)).frame(width: 46, height: 44).contentShape(.rect) }.disabled(value <= 1).opacity(value <= 1 ? 0.4 : 1).accessibilityLabel("One fewer")
            Text("\(value)").font(.geist(16, .medium)).monospacedDigit().frame(minWidth: 40)
            Button { value += 1 } label: { Text(verbatim: "+").font(.geist(20)).frame(width: 46, height: 44).contentShape(.rect) }.disabled(value >= 999).accessibilityLabel("One more")
        }
        .background(Color.field, in: .capsule)
    }
}

struct ConditionAndPaid: View {
    @Binding var condition: String
    @Binding var paid: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                FieldName("Condition")
                HStack(spacing: 6) {
                    ForEach(grades, id: \.self) { grade in
                        Button { condition = grade } label: { Text(grade).font(.geist(14, .medium)).frame(width: 48, height: 44).background(condition == grade ? Color.chosen : .button, in: .capsule).contentShape(.capsule) }
                            .accessibilityAddTraits(condition == grade ? .isSelected : [])
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                FieldName("Paid for each, €")
                NumberField(hint: "Unknown", value: $paid, read: Format.cents(typed:), write: { Format.decimal(Double($0) / 100) })
            }
        }
        .padding(.horizontal, Screen.margin)
    }
}

// MARK: many at once

/// A card that is about to be added.
struct Pick: Identifiable {
    let id: String
    var idProduct: Int
    var finish: AnyFinish
    let name: String
    var label: String
    var image: String?
    var value: Int?
    var quantity = 1
    /// Of this card alone.
    var condition: String?
    var paid: Int?

    /// `asOnList`: as many as the list asks for.
    init(_ tile: Tile, asOnList: Bool = false) {
        self.init(id: tile.id, idProduct: tile.idProduct, foil: tile.foil || tile.foilName != nil, name: tile.name, label: tile.setName ?? "", image: tile.image, value: tile.value)
        if asOnList { quantity = max(1, tile.copies) }
    }
    init(id: String, idProduct: Int, foil: Bool, name: String, label: String, image: String?, value: Int?) {
        (self.id, self.idProduct, self.finish, self.name, self.label, self.image, self.value) = (id, idProduct, foil ? .foil : .nonfoil, name, label, image, value)
    }
}

/// Adds the cards you selected: where, and what is the same for all, is said once. Each can be opened to change only that one.
struct AddManySheet: View {
    @State var picks: [Pick]
    /// Where it goes, when that is clear from the page you are on: then nobody is asked.
    var into: PlaceKey?
    var got: [Int] = []
    var done: () -> Void = {}
    @State private var destination = Destination()
    @State private var paid: Int?
    @State private var board = DeckBoard.main
    @State private var any = true
    @State private var open: String?
    @State private var views: [String: AddView] = [:]
    @State private var busy = false
    @State private var trouble: String?
    @AppStorage("add.condition") private var condition = grades[0]
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    private var kinds: [PlaceKind] { into.map { [$0.kind] } ?? (got.isEmpty ? PlaceKind.allCases : [.collection]) }
    private var count: Int { picks.reduce(0) { $0 + $1.quantity } }

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Add \(Format.plural(count, "card"))") {}
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if into == nil { DestinationFields(destination: $destination, kinds: kinds) }
                    switch destination.kind {
                    case .collection: ConditionAndPaid(condition: $condition, paid: $paid)
                    case .list: Choice(name: "Printing", value: $any, options: [(true, "Any printing"), (false, "These printings")], wide: true).padding(.horizontal, Screen.margin)
                    case .deck: Choice(name: "Goes in", value: $board, options: [(.main, "Main deck"), (.maybe, "Maybe")], wide: true).padding(.horizontal, Screen.margin)
                    }
                    LazyVStack(spacing: 0) { ForEach($picks) { pick in row(pick) } }.padding(.top, 4)
                }
                .padding(.top, 4).padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            BigButton(title: destination.chosen.map { "Add \(Format.plural(count, "card")) to \($0.name)" } ?? "Add", action: add)
                .lineLimit(1).disabled(destination.chosen == nil || busy).padding(.horizontal, Screen.margin).padding(.vertical, 10)
        }
        .sheetLook()
        .fills($destination, kinds: kinds, first: into)
        .trouble($trouble)
    }

    @ViewBuilder private func row(_ pick: Binding<Pick>) -> some View {
        let card = pick.wrappedValue, isOpen = open == card.id
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { open = isOpen ? nil : card.id }
                guard views[card.id] == nil else { return }
                Task { do { views[card.id] = try await shell.rules.addView(card.idProduct) } catch { trouble = error.localizedDescription } }
            } label: {
                HStack(spacing: 12) {
                    CardPicture(address: card.image, width: 36, name: "")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.name).font(.geist(15, .medium))
                        Text(about(card)).font(.geist(13)).foregroundStyle(Color.quiet)
                    }
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(Format.money(card.value)).font(.geist(15, .medium)).monospacedDigit()
                    Icon.down.view(16, line: 2).foregroundStyle(Color.quiet).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .frame(minHeight: 70).padding(.horizontal, Screen.margin).contentShape(.rect)
            }
            .accessibilityHint(isOpen ? "Closes it" : "Change only this card")
            if isOpen, let view = views[card.id] { details(pick, view) }
        }
        .padding(.bottom, isOpen ? 14 : 0)
        .overlay(alignment: .top) { Hairline().padding(.horizontal, Screen.margin) }
    }

    private func about(_ card: Pick) -> String {
        let loose = destination.kind == .list && any  // the set last, because its name can be cut off
        return (["\(card.quantity)×", loose ? "Any printing" : card.finish.name] + (destination.kind == .collection ? [card.condition ?? condition] : []) + (loose ? [] : [card.label])).joined(separator: " · ")
    }

    @ViewBuilder private func details(_ pick: Binding<Pick>, _ view: AddView) -> some View {
        let card = pick.wrappedValue
        let at = view.printings.firstIndex { $0.idProduct == card.idProduct || $0.finishes.contains { $0.idProduct == card.idProduct } } ?? 0, printing = view.printings[at]
        if !(destination.kind == .list && any) {
            PrintingStrip(printings: view.printings, cheapest: view.cheapest, any: false, chosen: at) { i in if let i { choose(pick, view.printings[i], card.finish) } }
        }
        HStack(spacing: 14) {
            if !(destination.kind == .list && any) { FinishChoiceField(finishes: printing.finishes.compactMap { AnyFinish(rawValue: $0.finish.rawValue) }, chosen: card.finish) { choose(pick, printing, $0) } } else { Spacer() }
            Amount(value: pick.quantity)
        }
        .padding(.horizontal, Screen.margin)
        if destination.kind == .collection { ConditionAndPaid(condition: Binding { card.condition ?? condition } set: { pick.wrappedValue.condition = $0 }, paid: Binding { card.paid ?? paid } set: { pick.wrappedValue.paid = $0 }) }
    }

    /// In the same finish if this printing comes in it.
    private func choose(_ pick: Binding<Pick>, _ printing: PrintingChoice, _ finish: AnyFinish) {
        let sold = printing.finishes.first { $0.finish.rawValue == finish.rawValue } ?? printing.finishes.first
        var card = pick.wrappedValue
        (card.idProduct, card.finish) = (sold?.idProduct ?? printing.idProduct, sold.flatMap { AnyFinish(rawValue: $0.finish.rawValue) } ?? finish)
        (card.label, card.image, card.value) = (printing.setName ?? printing.label, printing.image, sold?.value)
        pick.wrappedValue = card
    }

    private func add() {
        guard let place = destination.chosen else { return }
        busy = true
        let kind = place.kind, loose = kind == .list && any
        let cards = picks.map { pick in
            CardToAdd(idProduct: pick.idProduct, finish: loose ? .any : pick.finish, quantity: pick.quantity, anyPrinting: loose, condition: kind == .collection ? pick.condition ?? condition : nil,
                      unitPriceCents: kind == .collection ? pick.paid ?? paid : nil, board: kind == .deck ? board : nil)
        }
        Task {
            defer { busy = false }
            do {
                let added = try await shell.rules.addCards(kind, id: place.id, cards: cards, got: got)
                navigator.added(to: place.key)
                navigator.notice = Notice(text: "Added \(Format.plural(added.count, "card")) to \(place.name)", undo: added.undo)
                dismiss()
                done()
            } catch { trouble = error.localizedDescription }
        }
    }
}
