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
    /// Counts the times you turned the card from below its picture, which then comes in sight again.
    @State private var turnedBelow = 0
    @State private var showFoil = false
    @State private var sheet: Sheet?
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen

    private enum Sheet: Identifiable {
        case add, pickPrinting
        var id: Self { self }
    }
    private struct SeenNow: Equatable {
        let card: CardSeen, shown: Bool
    }
    private static let width: CGFloat = 290, gap: CGFloat = 12

    init(id: Int, foil: Bool, list: CardList?) {
        _id = State(initialValue: id)
        _foil = State(initialValue: foil)
        _list = State(initialValue: list)
        _middle = State(initialValue: list?.tiles.first { $0.idProduct == id && $0.foil == foil }?.id)
    }

    var body: some View {
        Page(art: Art(tile?.art ?? view?.art), credit: false, top: turnedBelow) {
            pictures.zIndex(1)  // while it turns, the near side is larger than the card
            if let view {
                VStack(alignment: .leading, spacing: 0) {
                    CardText(view: view, back: turned && view.idProduct == id, onTurn: {
                        turn()
                        turnedBelow += 1
                    }, onPick: { sheet = .pickPrinting })
                    CardPrices(view: view, foil: $showFoil)
                    if view.printings.count > 1 { printings(view) }
                    if !view.listings.isEmpty { listings(view) }
                    CardCopies(view: view, act: act)
                }
                .opacity(view.idProduct == id ? 1 : 0.35)
                .animation(nil, value: turned)  // only the picture turns
            }
        }
        .pageBar(BarLook(place, right: .add), onAdd: { if view?.idProduct == id { sheet = .add } })
        .reading(id) {
            if view != nil, view?.idProduct != id { try await Task.sleep(for: .milliseconds(80)) }  // while swiping past cards
            let read = try await shell.rules.cardView(id)
            try Task.checkCancellation()
            if view?.idProduct != read.idProduct { showFoil = read.finishes.count > 1 ? foil || read.foilFirst : read.finishes.first == .foil }
            view = read
        }
        .task(id: SeenNow(card: CardSeen(idProduct: id, foil: foil), shown: view?.idProduct == id)) {
            guard view?.idProduct == id, (try? await Task.sleep(for: .seconds(1))) != nil else { return }  // not those you only swipe past
            navigator.saw(CardSeen(idProduct: id, foil: foil))
        }
        .task {
            if let list, let place = list.newestOf {
                return await act.reading {
                    let all = try await shell.rules.cards(.newest(of: place)).cards
                    if all.contains(where: { $0.id == middle }) { self.list = CardList(list.name, all) }
                }
            }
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
                case .add: AddSheet(idProduct: view.idProduct, foil: showFoil)
                case .pickPrinting: PickPrintingSheet(view: view)
                }
            }
        }
        .trouble(of: act)
    }

    private var tile: Tile? { middle.flatMap { id in list?.tiles.first { $0.id == id } } }

    private var place: BarLook.Middle { .among(list, at: list?.tiles.firstIndex { $0.id == middle }) }

    // MARK: the picture

    private static var height: CGFloat { CardShape.height(width) }

    @ViewBuilder private var pictures: some View {
        Group {
            if let list, let middle {
                Carousel(tiles: list.tiles, middle: $middle, start: middle, width: Self.width, gap: Self.gap) { tile in
                    picture(tile).onTapGesture {
                        if tile.id != middle { withAnimation(.snappy) { self.middle = tile.id } } else if back != nil { turn() }
                    }
                }
            } else {
                Turning(front: view?.image, back: view?.back, turned: turned, name: view?.name ?? "", width: Self.width)
                    .onTapGesture { if view?.back != nil { turn() } }
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: Self.height)
    }

    private func turn() { withAnimation(.easeInOut(duration: 0.45)) { turned.toggle() } }

    private var back: String? { view?.idProduct == id ? view?.back : nil }

    private func picture(_ tile: Tile) -> some View {
        let here = tile.idProduct == id
        return Turning(front: tile.image, sharp: here && view?.idProduct == id ? view?.image : nil, back: here ? back : nil, turned: here && turned, name: tile.name, width: Self.width)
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
                                    .overlay(alignment: .bottomTrailing) { if tile.copies > 0 { Badge(text: "×\(tile.copies)").padding(5) } }
                                    .ringed(printing.current, width: 128).padding(.bottom, 5)
                                Text(tile.setName ?? " ").font(.geist(13)).foregroundStyle(Color.quiet)
                                Text(Format.money(tile.value)).font(.geist(14, .medium)).monospacedDigit()
                            }
                            .lineLimit(1).frame(width: 128, alignment: .leading).padding(.top, 3)
                        }
                        .disabled(printing.current)
                        .accessibilityAddTraits(printing.current ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden).contentMargins(.horizontal, Screen.margin, for: .scrollContent)
            .frame(height: 229)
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
        .scrollIndicators(.hidden).scrollClipDisabled()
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
    /// Its back is in sight. For most cards that says nothing, so the text stays that of the front.
    let back: Bool
    let onTurn: () -> Void
    let onPick: () -> Void
    @Environment(Navigator.self) private var navigator

    private var side: CardSide { view.sides[back && view.sides.count > 1 ? 1 : 0] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(side.title).font(.grenze(34)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if let first = side.parts.first, first.heading == nil, let cost = first.manaCost { ManaCost(cost: cost, size: 21).padding(.top, 6) }
            if let other = side.printedAs { Text("Printed as “\(other)”").foregroundStyle(Color.quiet).padding(.top, 8) }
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
            ForEach(Array(side.parts.enumerated()), id: \.offset) { _, part in said(part) }
            VStack(alignment: .leading, spacing: 0) {
                if view.sides.count > 1 { otherSide(view.sides[back ? 0 : 1]) }
                if !view.tags.isEmpty {
                    row("Tags") { ForEach(view.tags, id: \.self) { tag in Button { navigator.search("otag:\(tag)") } label: { Chip(text: tag) } } }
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

    /// Its type, stats and text; with its own name and cost above them when the title is another's.
    private func said(_ part: CardPart) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let heading = part.heading {
                Hairline().padding(.vertical, 18)
                HStack(spacing: 12) {
                    Text(heading).font(.grenze(24)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
                    ManaCost(cost: part.manaCost, size: 19)
                }
            }
            if !part.type.isEmpty { Text("\(part.type)  \(Text(part.stats ?? "").font(.geist(17, .semibold)))").font(.geist(15, .medium)).padding(.top, part.heading == nil ? 10 : 6) }
            if let rules = part.text {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(rules.split(separator: "\n").enumerated()), id: \.offset) { _, line in Symbols.shared.text(String(line), size: 16).lineSpacing(3) }
                }
                .font(.geist(16)).padding(.top, 12)
            }
            if let flavor = part.flavor { Text(flavor).italic().foregroundStyle(Color.quiet).padding(.top, 12) }
        }
    }

    /// Says what is on the side you don't see, and turns the card to it.
    private func otherSide(_ other: CardSide) -> some View {
        Button(action: onTurn) {
            HStack(spacing: 14) {
                Icon.turn.view(22, line: 1.8).foregroundStyle(Color.ember)
                VStack(alignment: .leading, spacing: 2) {
                    Text(other.title).font(.geist(15, .medium))
                    Text("\(back ? "Front" : "Back")  ·  \(other.parts.first?.type ?? "")").font(.geist(13)).foregroundStyle(Color.quiet)
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                ManaCost(cost: other.parts.first?.manaCost, size: 17)
            }
            .frame(height: 70).contentShape(.rect)
        }
        .overlay(alignment: .top) { Hairline() }.overlay(alignment: .bottom) { Hairline() }
        .accessibilityHint("Turns the card")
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
                    Text(Format.money(reading?.cents ?? prices.trend)).font(.geist(38, .medium)).tracking(-0.8).monospacedDigit()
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

// MARK: where your copies are

/// The copies of this card, of any printing: in your collections, on your lists, in your decks. Only those that have one.
private struct CardCopies: View {
    let view: CardView
    let act: Act
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator

    var body: some View {
        section("In your collections", .collection, view.inCollections)
        section("On your lists", .list, view.onLists)
        section("In your decks", .deck, view.inDecks)
    }

    @ViewBuilder private func section(_ title: String, _ kind: PlaceKind, _ rows: [CopyRow]) -> some View {
        if !rows.isEmpty {
            Heading(title: title, count: rows.map(\.quantity).reduce(0, +))
            ForEach(rows, id: \.nos) { row in line(row, kind) }
        }
    }

    private func line(_ row: CopyRow, _ kind: PlaceKind) -> some View {
        HStack(spacing: 12) {
            Button { navigator.push(kind == .deck ? .deck(row.placeId) : .place(PlaceKey(kind: kind, id: row.placeId))) } label: {
                HStack(spacing: 12) {
                    CardPicture(address: row.image, width: 38, name: "")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.place).font(.geist(15, .medium))
                        Text("\(row.quantity > 1 ? "\(row.quantity)× " : "")\(row.line)").font(.geist(13)).foregroundStyle(Color.quiet)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.money(row.value)).font(.geist(15, .medium))
                        if let gain = row.gain { Text(Format.change(cents: gain)).font(.geist(13)).foregroundStyle(Color.change(Double(gain))) } else if kind == .collection { Text("paid unknown").font(.geist(13)).foregroundStyle(Color.quiet) }
                    }
                    .fixedSize()
                }
                .monospacedDigit().lineLimit(1).contentShape(.rect)
            }
            .accessibilityElement(children: .combine)
            Group {
                if kind == .collection, row.nos.count > 1 {
                    Menu {
                        Button("Remove one") { remove(Array(row.nos.suffix(1)), kind, row) }
                        Button("Remove all \(row.nos.count)", role: .destructive) { remove(row.nos, kind, row) }
                    } label: { bin }
                } else { Button { remove(row.nos, kind, row) } label: { bin } }
            }
            .accessibilityLabel("Remove from \(row.place)")
        }
        .frame(height: 70).overlay(alignment: .bottom) { Hairline() }.padding(.horizontal, Screen.margin)
    }

    private var bin: some View { Icon.trash.view(20, line: 1.7).foregroundStyle(Color.quiet).frame(width: 40, height: 44, alignment: .trailing).contentShape(.rect) }

    private func remove(_ nos: [Int], _ kind: PlaceKind, _ row: CopyRow) {
        act {
            let done = try await shell.rules.removeCards(kind, nos: nos)
            navigator.notice = Notice(text: "Removed \(done.count > 1 ? "\(done.count) " : "")from \(row.place)", action: .undo(done.undo))
        }
    }
}

/// Says which printing Cardmarket's listing really is.
private struct PickPrintingSheet: View {
    let view: CardView
    @State private var found: [LinkCandidate]?
    @State private var act = Act()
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
        .task { await act.reading { found = try await shell.rules.linkCandidates(view.idProduct) } }
        .trouble(of: act)
    }

    private func pick(_ printing: String?) {
        act {
            try await shell.rules.pinLink(view.idProduct, scryfallId: printing)
            shell.updates.start(.links)
            dismiss()
        }
    }
}
