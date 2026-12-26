import SwiftUI

/// One card: its picture (a tap turns it over) between those of its neighbours, what it says, its prices, other printings, and your copies.
struct CardScreen: View {
    @State private var id: Int
    @State private var foil: Bool
    /// The cards you can swipe through.
    @State private var list: CardList?
    /// The one in the middle, by the id of its tile.
    @State private var middle: String?
    @State private var view: CardView?
    @State private var turned = false
    @State private var showFoil = false
    @State private var sheet: Sheet?
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen

    private enum Sheet: Identifiable {
        case addCopy, addToDeck, pickPrinting
        var id: Self { self }
    }
    private static let width: CGFloat = 290, gap: CGFloat = 12

    init(id: Int, foil: Bool, list: CardList?) {
        _id = State(initialValue: id)
        _foil = State(initialValue: foil)
        _list = State(initialValue: list)
        _middle = State(initialValue: list?.tiles.first { $0.idProduct == id && $0.foil == foil }?.id)
    }

    var body: some View {
        Page(art: Art(tile?.art ?? view?.art), credit: false) {
            header
            pictures.padding(.top, 4)
            if let view {
                VStack(alignment: .leading, spacing: 0) {
                    CardText(view: view, onPick: { sheet = .pickPrinting })
                    CardPrices(view: view, foil: $showFoil)
                    if view.printings.count > 1 { printings(view) }
                    if !view.listings.isEmpty { listings(view) }
                    CardCopies(view: view, trouble: $trouble) { sheet = .addCopy }
                }
                .opacity(view.idProduct == id ? 1 : 0.35)
            }
        }
        .reading(id) {
            if view != nil, view?.idProduct != id { try await Task.sleep(for: .milliseconds(80)) }  // while swiping past cards
            let read = try await shell.rules.cardView(id)
            try Task.checkCancellation()
            if view?.idProduct != read.idProduct { showFoil = read.finishes.count > 1 ? foil || read.foilFirst : read.finishes.first == .foil }
            view = read
        }
        .task {
            guard list == nil, let tiles = try? await shell.rules.setOf(id) else { return }
            list = CardList(view?.setName ?? tiles.first?.setName ?? "", tiles)
            middle = tiles.first { $0.idProduct == id }?.id
        }
        .onChange(of: middle) {
            guard let tile, tile.idProduct != id || tile.foil != foil else { return }
            (id, foil, turned) = (tile.idProduct, tile.foil, false)
        }
        .sheet(item: $sheet) { which in
            if let view {
                switch which {
                case .addCopy: AddCopySheet(view: view, foil: showFoil)
                case .addToDeck: AddToDeckSheet(view: view, foil: showFoil)
                case .pickPrinting: PickPrintingSheet(view: view)
                }
            }
        }
        .trouble($trouble)
    }

    private var tile: Tile? { middle.flatMap { id in list?.tiles.first { $0.id == id } } }

    private var header: some View {
        HStack(spacing: 10) {
            BackButton()
            VStack(spacing: 1) {
                if let list, list.tiles.count > 1 {
                    Text(list.name).lineLimit(1)
                    if let place = list.tiles.firstIndex(where: { $0.id == middle }) { Text("\(Format.count(place + 1)) of \(Format.count(list.tiles.count))").font(.geist(13)).foregroundStyle(Color.quiet).monospacedDigit() }
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            Menu { menu } label: { RoundIcon(icon: .plus, strong: true) }.accessibilityLabel("Add").disabled(view?.idProduct != id)
        }
        .frame(height: 52).padding(.horizontal, Screen.margin)
    }

    @ViewBuilder private var menu: some View {
        Button("Add to collection") { sheet = .addCopy }
        Button("Add to a deck") { sheet = .addToDeck }
        Button {} label: {
            Text("Add to wishlist")
            Text("Comes later")
        }
        .disabled(true)
    }

    // MARK: the picture

    private static var height: CGFloat { (width * 88 / 63).rounded() }

    @ViewBuilder private var pictures: some View {
        Group {
            if let list, let middle {
                Carousel(tiles: list.tiles, middle: $middle, start: middle, width: Self.width, gap: Self.gap) { tile in
                    picture(tile).onTapGesture {
                        if tile.id != middle { withAnimation(.snappy) { self.middle = tile.id } } else if back != nil { withAnimation(.easeInOut(duration: 0.45)) { turned.toggle() } }
                    }
                }
            } else {
                Turning(front: view?.image, back: view?.back, turned: turned, name: view?.name ?? "", width: Self.width)
                    .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
                    .onTapGesture { if view?.back != nil { withAnimation(.easeInOut(duration: 0.45)) { turned.toggle() } } }
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: Self.height)
    }

    private var back: String? { view?.idProduct == id ? view?.back : nil }

    private func picture(_ tile: Tile) -> some View {
        let here = tile.idProduct == id
        return Turning(front: tile.image, sharp: here && view?.idProduct == id ? view?.image : nil, back: here ? back : nil, turned: here && turned, name: tile.name, width: Self.width)
            .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
    }

    // MARK: the other printings

    private func printings(_ view: CardView) -> some View {
        let others = CardList("Printings", view.printings.map(\.tile))
        return VStack(alignment: .leading, spacing: 0) {
            Heading(title: "Printings", count: view.printings.count) {
                if view.ownedPrintings > 0 { Text("You have \(view.ownedPrintings)").font(.geist(14)).foregroundStyle(Color.quiet) }
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(view.printings, id: \.tile.id) { printing in
                        let tile = printing.tile
                        CardLink(tile: tile, list: others) {
                            VStack(alignment: .leading, spacing: 2) {
                                CardPicture(address: tile.image, width: 128, name: tile.setName ?? tile.name)
                                    .overlay { if printing.current { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.ember, lineWidth: 2.5) } }
                                    .overlay(alignment: .bottomTrailing) { if tile.copies > 0 { Badge(text: "×\(tile.copies)").padding(5) } }
                                    .padding(.bottom, 5)
                                Text(tile.setName ?? " ").font(.geist(13)).foregroundStyle(Color.quiet)
                                Text(Format.money(tile.value)).font(.geist(14, .medium)).monospacedDigit()
                            }
                            .lineLimit(1).frame(width: 128, alignment: .leading)
                        }
                        .disabled(printing.current)
                        .accessibilityAddTraits(printing.current ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin, for: .scrollContent)
            .frame(height: 226)
        }
    }

    /// Cardmarket sells this one printing as several listings, one for each finish.
    private func listings(_ view: CardView) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(title: "Cardmarket listings", count: view.listings.count)
            ForEach(view.listings, id: \.idProduct) { listing in
                HStack(spacing: 12) {
                    Button { navigator.push(.card(listing.idProduct, foil: false)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(listing.name).font(.geist(15, .medium))
                            Text("\(Format.money(listing.trend)), low \(Format.money(listing.low))").font(.geist(13)).monospacedDigit().foregroundStyle(Color.quiet)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .disabled(listing.current)
                    OutLink(name: "Cardmarket", address: listing.address)
                }
                .frame(height: 60).overlay(alignment: .bottom) { Hairline() }.padding(.horizontal, Screen.margin)
            }
        }
    }
}

/// The cards of a list side by side, one of them exactly in the middle of the screen, also the first, the last or an only one.
/// Every card is a step from the next, so where a card lies is worked out and not left to the scroll view.
private struct Carousel<Card: View>: View {
    let tiles: [Tile]
    /// The card in the middle, by the id of its tile.
    @Binding var middle: String?
    let width: CGFloat, gap: CGFloat
    @ViewBuilder let card: (Tile) -> Card
    @Environment(\.screen) private var screen
    @State private var place: ScrollPosition
    @State private var moving = false

    init(tiles: [Tile], middle: Binding<String?>, start: String, width: CGFloat, gap: CGFloat, @ViewBuilder card: @escaping (Tile) -> Card) {
        (self.tiles, self.width, self.gap, self.card) = (tiles, width, gap, card)
        _middle = middle
        _place = State(initialValue: ScrollPosition(x: CGFloat(tiles.firstIndex { $0.id == start } ?? 0) * (width + gap)))
    }

    private var step: CGFloat { width + gap }
    private var whole: CGFloat { screen.width + CGFloat(max(0, tiles.count - 1)) * step }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: gap) {
                ForEach(tiles) { tile in
                    card(tile).scrollTransition(.interactive, axis: .horizontal) { card, phase in card.opacity(phase.isIdentity ? 1 : 0.6) }
                }
            }
            .padding(.horizontal, (screen.width - width) / 2)
            .frame(width: whole, alignment: .leading)
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(Steps(step: step, last: tiles.count - 1))
        .scrollPosition($place)
        .onScrollGeometryChange(for: Int.self) { [step] in Int(($0.contentOffset.x / step).rounded()) } action: { if moving { arrive($1) } }
        .onScrollPhaseChange { _, phase, context in
            // only a finger moves to another card: while the page is laid out, the first one passes by
            if phase == .idle, moving { arrive(Int((context.geometry.contentOffset.x / step).rounded())) }
            moving = phase == .interacting || (moving && phase != .idle)
        }
        .onChange(of: middle) {
            guard !moving, let i = tiles.firstIndex(where: { $0.id == middle }) else { return }
            withAnimation(.snappy) { place.scrollTo(x: CGFloat(i) * step) }
        }
    }

    private func arrive(_ i: Int) {
        if tiles.indices.contains(i), tiles[i].id != middle { middle = tiles[i].id }
    }

    /// Stops with a card in the middle.
    private struct Steps: ScrollTargetBehavior {
        let step: CGFloat, last: Int
        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
            target.rect.origin.x = min(max(0, (target.rect.minX / step).rounded()), CGFloat(max(0, last))) * step
        }
    }
}

/// "Scryfall" with an arrow: opens in the browser.
struct OutLink: View {
    let name: String, address: String
    var body: some View {
        if let url = URL(string: address) {
            Link(destination: url) {
                HStack(spacing: 4) {
                    Text(name)
                    Icon.out.view(14, line: 2)
                }
                .foregroundStyle(Color.ink).frame(height: 44).contentShape(.rect)
            }
        }
    }
}

// MARK: what the card says

private struct CardText: View {
    let view: CardView
    let onPick: () -> Void
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(view.name).font(.grenze(34)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if let cost = view.manaCost { ManaCost(cost: cost, size: 21).padding(.top, 6) }
            if let other = view.printedAs { Text("Printed as “\(other)”").foregroundStyle(Color.quiet).padding(.top, 8) }
            Wrapping(spacing: 0) {
                if let set = view.setName {
                    Button { if let query = view.setQuery { navigator.search(query) } } label: { Text(set).underline(view.setQuery != nil, color: .quiet.opacity(0.5)).padding(.vertical, 6).contentShape(.rect) }.disabled(view.setQuery == nil)
                }
                ForEach(view.facts, id: \.self) { fact in Text("\(Text(verbatim: "  ·  "))\(fact)").padding(.vertical, 6) }
                if let treatment = view.treatment { Text("  \(Text(verbatim: "✦").foregroundStyle(Color.foil)) \(treatment)").foregroundStyle(Color.ink).padding(.vertical, 6) }
                if let match = view.match, !match.sure || match.pinned {
                    Button(action: onPick) { (match.pinned ? Icon.check : .warning).view(17, line: 2).foregroundStyle(match.pinned ? Color.quiet : .ember).frame(width: 40, height: 30).contentShape(.rect) }
                        .accessibilityLabel(match.pinned ? "You picked this printing" : "This may be another printing")
                }
            }
            .font(.geist(14)).foregroundStyle(Color.quiet).padding(.top, 8)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(view.faces.enumerated()), id: \.offset) { _, face in
                    Text("\(face.type)  \(Text(face.stats ?? "").font(.geist(17, .semibold)))").font(.geist(15, .medium))
                }
            }
            .padding(.top, 10)
            if let rules = view.text {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(rules.split(separator: "\n").enumerated()), id: \.offset) { _, line in Symbols.shared.text(String(line), size: 16).lineSpacing(3) }
                }
                .font(.geist(16)).padding(.top, 12)
            }
            if let flavor = view.flavor { Text(flavor).italic().foregroundStyle(Color.quiet).padding(.top, 12) }
            VStack(alignment: .leading, spacing: 0) {
                if !view.tags.isEmpty {
                    row("Does") { ForEach(view.tags, id: \.self) { tag in Button { navigator.search("otag:\(tag)") } label: { Chip(text: tag) } } }
                }
                if let legal = view.legal {
                    row("Legal in") {
                        if legal.isEmpty { Text("no format").padding(.vertical, 6) }
                        ForEach(legal, id: \.self) { format in
                            Text(format.gameChanger ? "\(format.name), game changer" : format.name).font(.geist(13)).foregroundStyle(Color.up).padding(.horizontal, 12).frame(height: 30)
                                .overlay { Capsule().strokeBorder(Color.up.opacity(0.6)) }
                        }
                    }
                }
                HStack(spacing: 22) {
                    Text("View on").font(.geist(14)).foregroundStyle(Color.quiet)
                    Spacer()
                    if let scryfall = view.scryfall { OutLink(name: "Scryfall", address: scryfall) }
                    OutLink(name: "Cardmarket", address: view.cardmarket)
                }
                .frame(height: 56).overlay(alignment: .bottom) { Hairline() }
            }
            .padding(.top, 14)
        }
        .padding(.horizontal, Screen.margin).padding(.top, 30)
        .textSelection(.enabled)
    }

    private func row(_ name: String, @ViewBuilder _ content: () -> some View) -> some View {
        Wrapping(spacing: 8) {
            Text(name).font(.geist(14)).foregroundStyle(Color.quiet).padding(.trailing, 4)
            content()
        }
        .padding(.vertical, 13).overlay(alignment: .bottom) { Hairline() }
    }
}

// MARK: prices

private struct CardPrices: View {
    let view: CardView
    @Binding var foil: Bool
    @Environment(Shell.self) private var shell
    @State private var history: [PricePoint] = []
    @State private var at: Int?
    @AppStorage("card.range") private var range = ChartRange.all

    var body: some View {
        if let prices = view.prices.first(where: { $0.foil == foil }) ?? view.prices.first {
            let points = range.of(history.compactMap { p in (prices.foil ? p.trendFoil : p.trend).map { ChartPoint(day: p.date, cents: $0, estimated: p.estimated) } })
            let reading = at.flatMap { points.indices.contains($0) ? points[$0] : nil }
            VStack(alignment: .leading, spacing: 0) {
                Heading(title: "Prices") {
                    if view.prices.count > 1 { Choice(name: "Finish", value: $foil, options: [(false, "Normal"), (true, "Foil")]) } else if prices.foil { Text("Foil").foregroundStyle(Color.quiet) }
                }
                Group {
                    Text(Format.money(reading?.cents ?? prices.trend)).font(.geist(40, .medium)).tracking(-0.8).monospacedDigit()
                    if let reading { Text("\(Format.day(reading.day))\(reading.estimated ? " (estimated)" : "")").foregroundStyle(Color.quiet) } else if points.count > 1, let percent = Format.percent(from: points.first?.cents, to: points.last?.cents) {
                        Text("\(Text(Format.change(percent)).foregroundStyle(Color.change(percent))) since \(Format.day(points[0].day))").foregroundStyle(Color.quiet)
                    } else { Text("Cardmarket's trend price").foregroundStyle(Color.quiet) }
                }
                .monospacedDigit().padding(.horizontal, Screen.margin)
                if points.count > 1 {
                    PriceChart(points: points, height: 200, paid: prices.paid, color: prices.foil ? .foil : .ember, at: $at).padding(.top, 14)
                    RangePicker(range: $range)
                } else if let paid = prices.paid { Text("You paid \(Format.money(paid))").monospacedDigit().padding(.horizontal, Screen.margin).padding(.top, 4) }
                HStack {
                    Fact("Low", Format.money(prices.low)).frame(maxWidth: .infinity, alignment: .leading)
                    Fact("7-day avg", Format.money(prices.avg7)).frame(maxWidth: .infinity, alignment: .leading)
                    Fact("30-day avg", Format.money(prices.foil ? history.last?.avg30Foil : history.last?.avg30)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, Screen.margin).padding(.top, 18)
            }
            .reading(prices.idProduct) {
                let read = try await shell.rules.history(prices.idProduct)
                (history, at) = (read, nil)
            }
            .onChange(of: range) { at = nil }
        }
    }
}

// MARK: your copies

private struct CardCopies: View {
    let view: CardView
    @Binding var trouble: String?
    let onAdd: () -> Void
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @State private var removing: CopyRow?

    var body: some View {
        Heading(title: "Your copies", count: view.copyCount > 0 ? view.copyCount : nil) {
            Button(action: onAdd) { Pill(title: "+ Add a copy") }
        }
        if view.copies.isEmpty { Text("You have no copies of this printing.").foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin) }
        ForEach(Array(view.copies.enumerated()), id: \.offset) { _, copy in row(copy) }
            .confirmationDialog("Remove this copy?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, presenting: removing) { copy in
                Button(copy.quantity > 1 ? "Remove all \(copy.quantity)" : "Remove", role: .destructive) {
                    guard let id = copy.itemId else { return }
                    Task { do { try await shell.rules.deleteItem(id) } catch { trouble = error.localizedDescription } }
                }
            }
    }

    private func row(_ copy: CopyRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text("\(copy.quantity)× \(Text(copy.finish).foregroundStyle(copy.finish == "Foil" ? Color.foil : .ink))\(copy.condition.map { ", \($0)" } ?? "")")
                Spacer()
                Text(Format.money(copy.paid))
                if let gain = copy.gain { Text(Format.change(cents: gain)).foregroundStyle(Color.change(Double(gain))) }
            }
            .font(.geist(15, .medium)).monospacedDigit()
            HStack {
                if let order = copy.orderId {
                    Button { navigator.cover = .web("/settings/orders/\(order.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? order)") } label: {
                        Text(Format.day(copy.day)).underline(color: .quiet.opacity(0.5)).frame(height: 34).contentShape(.rect)
                    }
                    .accessibilityHint("Opens the order")
                } else { Text("\(Format.day(copy.day)), added by hand") }
                Spacer()
                if let why = copy.why { Text(why) } else {
                    Button { removing = copy } label: { Text("Remove").frame(height: 34).padding(.leading, 20).contentShape(.rect) }
                }
            }
            .font(.geist(13)).foregroundStyle(Color.quiet).frame(height: 34)
        }
        .padding(.top, 12).padding(.bottom, 4).overlay(alignment: .bottom) { Hairline() }.padding(.horizontal, Screen.margin)
    }
}

/// A line of a form: what it is on the left, how to set it on the right.
struct FormRow<Content: View>: View {
    let name: String
    @ViewBuilder let content: Content
    var body: some View {
        HStack(spacing: 12) {
            Text(name).foregroundStyle(Color.quiet)
            Spacer(minLength: 0)
            content
        }
        .frame(minHeight: 60).overlay(alignment: .bottom) { Hairline() }
    }
}

struct Counter: View {
    @Binding var value: Int
    var lowest = 1
    var body: some View {
        HStack(spacing: 6) {
            Button { value -= 1 } label: { Text(verbatim: "−").font(.geist(20)).frame(width: 44, height: 44).background(Color.button, in: .circle) }.disabled(value <= lowest).opacity(value <= lowest ? 0.4 : 1).accessibilityLabel("One fewer")
            Text("\(value)").font(.geist(17, .medium)).monospacedDigit().frame(minWidth: 34)
            Button { value += 1 } label: { Text(verbatim: "+").font(.geist(20)).frame(width: 44, height: 44).background(Color.button, in: .circle) }.accessibilityLabel("One more")
        }
    }
}

struct AddCopySheet: View {
    let view: CardView
    @State var foil: Bool
    @State private var quantity = 1
    /// Cardmarket's grades, best first.
    @State private var condition = "EX"
    @State private var day = Date.now
    @State private var paid: Int?
    @State private var trouble: String?
    @State private var busy = false
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Add a copy") {}
            VStack(spacing: 0) {
                FormRow(name: "Copies") { Counter(value: $quantity) }
                if view.finishes.count > 1 { FormRow(name: "Finish") { Choice(name: "Finish", value: $foil, options: [(false, "Normal"), (true, "Foil")]) } }
                FormRow(name: "Condition") {
                    Menu {
                        Picker("Condition", selection: $condition) { ForEach(["MT", "NM", "EX", "GD", "LP", "PL", "PO"], id: \.self) { Text($0) } }
                    } label: { Pill(title: condition, icon: .down) }
                }
                FormRow(name: "Since") { DatePicker("Since", selection: $day, in: ...Date.now, displayedComponents: .date).labelsHidden() }
                FormRow(name: "Paid each, €") { NumberField(hint: "optional", value: $paid, read: Format.cents(typed:), write: { Format.decimal(Double($0) / 100) }).frame(width: 130) }
            }
            .padding(.horizontal, Screen.margin)
            Spacer(minLength: 12)
            BigButton(title: quantity > 1 ? "Add \(quantity) copies" : "Add") {
                busy = true
                Task {
                    defer { busy = false }
                    let item = NewItem(idProduct: view.idProduct, quantity: quantity, foil: view.finishes.count > 1 ? foil : view.finishes.first == .foil, condition: condition, unitPriceCents: paid, acquiredOn: Format.iso(day))
                    do {
                        _ = try await shell.rules.addItem(item)
                        dismiss()
                    } catch { trouble = error.localizedDescription }
                }
            }
            .disabled(busy).padding(Screen.margin)
        }
        .sheetLook([.height(500), .large])
        .trouble($trouble)
    }
}

/// Puts this printing in a deck: tap one.
struct AddToDeckSheet: View {
    let view: CardView, foil: Bool
    @State private var decks: [DeckTile]?
    @State private var quantity = 1
    @State private var added: String?
    @State private var busy = false
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            SheetTitle(title: added.map { "Added to \($0)" } ?? "Add to a deck") {}
            VStack(spacing: 0) {
                FormRow(name: "Copies") { Counter(value: $quantity) }
                ForEach(decks ?? [], id: \.id) { deck in
                    row(deck.name, "\(deck.about), \(deck.cards)", art: deck.art) { add(to: deck.name) { deck.id } }
                }
                if decks != nil { row("New deck", nil, art: nil) { add(to: "a new deck") { try await shell.rules.createDeck("Untitled deck").id } } }
            }
            .padding(.horizontal, Screen.margin).padding(.bottom, 24)
            .disabled(busy)
        }
        .sheetLook([.medium, .large])
        .sensoryFeedback(.success, trigger: added)
        .task { do { decks = try await shell.rules.deckTiles() } catch { trouble = error.localizedDescription } }
        .trouble($trouble)
    }

    private func row(_ name: String, _ about: String?, art: String?, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Group {
                    if about == nil { Icon.plus.view(20).frame(width: 62, height: 46).background(Color.button) } else { ArtPicture(address: art, width: 62, height: 46) }
                }
                .clipShape(.rect(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.geist(15, .medium))
                    if let about { Text(about).font(.geist(13)).foregroundStyle(Color.quiet) }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 66).overlay(alignment: .bottom) { Hairline() }.contentShape(.rect)
        }
    }

    private func add(to name: String, _ deck: @escaping () async throws -> Int) {
        busy = true
        Task {
            do {
                let finish: DeckFinish? = view.finishes.count > 1 ? (foil ? .foil : .nonfoil) : nil
                _ = try await shell.rules.addDeckCard(try await deck(), card: NewDeckCard(idProduct: view.idProduct, finish: finish, board: .main, quantity: quantity))
                added = name
                try? await Task.sleep(for: .seconds(0.9))  // long enough to read it
                dismiss()
            } catch {
                trouble = error.localizedDescription
                busy = false
            }
        }
    }
}

/// Says which printing Cardmarket's listing really is.
private struct PickPrintingSheet: View {
    let view: CardView
    @State private var found: [LinkCandidate]?
    @State private var trouble: String?
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            SheetTitle(title: "Which printing is this?") {}
            VStack(alignment: .leading, spacing: 10) {
                if let match = view.match, !match.sure { Text("\(match.name). \(match.why) The picture may be another version, the prices are right.") }
                Text("Cardmarket calls it “\(view.name)” in \(view.setName ?? "an unknown set"). Your pick is kept.").foregroundStyle(Color.quiet)
                if view.match?.pinned == true { Button { pick(nil) } label: { Pill(title: "Undo your pick") } }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Screen.margin).padding(.bottom, 16)
            if found?.isEmpty == true { Text("Scryfall has no card with this name.").foregroundStyle(Color.quiet) }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(114), spacing: 12, alignment: .top), count: 3), spacing: 18) {
                ForEach(found ?? []) { printing in
                    Button { pick(printing.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            CardPicture(address: printing.imageNormal, width: 114, name: "\(printing.setName) \(printing.collectorNumber)")
                            Text(printing.setName).padding(.top, 4)
                            Text(["#\(printing.collectorNumber)", printing.releasedAt.map { String($0.prefix(4)) }, printing.promo ? "promo" : nil].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(Color.quiet)
                        }
                        .font(.geist(13)).lineLimit(1).frame(width: 114, alignment: .leading)
                    }
                }
            }
        }
        .sheetLook()
        .task { do { found = try await shell.rules.linkCandidates(view.idProduct) } catch { trouble = error.localizedDescription } }
        .trouble($trouble)
    }

    private func pick(_ printing: String?) {
        Task {
            do {
                try await shell.rules.pinLink(view.idProduct, scryfallId: printing)
                shell.updates.start(.links)
                dismiss()
            } catch { trouble = error.localizedDescription }
        }
    }
}
