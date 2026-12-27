import SwiftUI

/// The camera over the whole screen. What it saw shows in the bar, which stays on top (Scanning); that opens the list of every scanned
/// card. All of them are saved already; adding is done on Home.
struct ScanView: View {
    let model: ScanModel
    @State private var scanned: Scanned?
    @State private var listing = false
    /// A card you didn't want to be asked about now. The list still has it.
    @State private var later: Set<Int> = []
    @State private var flying: [ScanModel.Item] = []
    @State private var finding: ScannedCard?
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen
    @Environment(\.accessibilityReduceMotion) private var still

    private var cards: [ScannedCard] { scanned?.cards ?? [] }
    private var asking: ScannedCard? { listing ? nil : cards.first { $0.asks && !later.contains($0.id) } }

    var body: some View {
        ZStack(alignment: .top) {
            camera
            Group {
                switch model.stage {
                case .failed(let why): Text(why).multilineTextAlignment(.center)
                case .closed, .preparing: Guide(taken: 0).overlay { ProgressView() }
                case .ready: Guide(taken: model.items.count)
                }
            }
            .frame(width: guide.width, height: guide.height).padding(.top, guide.minY)
            if let advice { words(advice) }
            CameraButtons(model: model).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, Screen.margin).padding(.top, screen.top + 3)
            ForEach(flying) { item in FlyingCard(item: item, from: guide, to: inBar) { flying.removeAll { $0.id == item.id } } }
            ZStack(alignment: .bottom) {
                if let asking { AskPanel(card: asking, act: act, onFind: { finding = asking }) { later.insert(asking.id) }.id(asking.id).transition(OutOfTheBar(still: still)) }
            }
            .padding(.horizontal, Screen.margin).padding(.bottom, screen.underBar + BarShape.row + BarShape.gap).frame(maxHeight: .infinity, alignment: .bottom)
            .animation(.spring(duration: 0.45, bounce: 0.18), value: asking?.id)
            if listing { list.transition(still ? AnyTransition.opacity : .move(edge: .bottom)) }
        }
        .foregroundStyle(Color.ink).font(.geist(15)).tint(.ember).buttonStyle(Pressed())
        .pageBar(BarLook(.scanner(now, ready: scanned?.ready ?? 0)), onAdd: add, onTap: { show(list: !listing) })
        .task { await model.open() }
        .reading(model.changes) {
            let read = try await shell.rules.scanned()
            try Task.checkCancellation()
            withAnimation(.snappy) { scanned = read }
            if read.cards.isEmpty { show(list: false) }
        }
        .onChange(of: model.items.count) { old, new in if new > old, !still, !listing, let item = model.items.last { flying.append(item) } }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            guard !navigator.scanning else { return }  // it was opened again while it slid away
            UIApplication.shared.isIdleTimerDisabled = false
            model.close()
        }
        .sheet(item: $finding) { card in FindScannedSheet(card: card) }
        .trouble(of: act)
    }

    private var now: Scanning {
        if listing { return .list }
        if let card = cards.first { return .latest(card, photo: photo(card)) }
        return switch model.stage {
        case .ready: .hint(model.hint)
        case .preparing: .hint("Getting ready")
        case .failed, .closed: .hint("The scanner is off")
        }
    }
    private func photo(_ card: ScannedCard) -> CGImage? { card.image == nil ? model.items.first { $0.id.uuidString == card.uuid }?.photo : nil }

    private func show(list open: Bool) { withAnimation(.smooth(duration: 0.35)) { listing = open } }

    /// They wait on Home, where you choose the collection.
    private func add() {
        navigator.show(.home, [])
        navigator.scanning = false
    }

    // MARK: the camera

    /// The picture is as high as the screen, and moved up so far that the place for the card has room under it.
    private var camera: some View {
        Color.black
            .overlay(alignment: .top) { CameraView(session: model.camera.session).frame(width: screen.height * 9 / 16, height: screen.height).offset(y: -lift) }
            .overlay(alignment: .bottom) { LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: 220).padding(.bottom, lift) }
            .clipped()  // what sticks out at the top would stay in sight for a moment when the scanner has slid away
    }
    private var guide: CGRect {
        let width = CardScanner.guide.width * screen.height * 9 / 16
        return CGRect(x: (screen.width - width) / 2, y: screen.top + 78, width: width, height: CardScanner.guide.height * screen.height)
    }
    private var lift: CGFloat { CardScanner.guide.minY * screen.height - guide.minY }
    /// Where the bar shows the last card.
    private var inBar: CGRect { CGRect(x: Screen.margin + BarShape.row + BarShape.gap + 14, y: screen.height - screen.underBar - 52, width: 32, height: 45) }

    /// The bar says what to do as long as it has no card to show.
    private var advice: String? { model.trouble ?? (model.stage == .ready && model.seen == .outsideGuide && !cards.isEmpty ? model.hint : nil) }

    private func words(_ text: String) -> some View {
        Text(text).font(.geist(14, .medium)).multilineTextAlignment(.center).padding(.horizontal, 14).padding(.vertical, 7).background(Color.overPicture, in: .rect(cornerRadius: 16))
            .padding(.horizontal, 60).padding(.bottom, 14).frame(height: guide.height, alignment: .bottom).padding(.top, guide.minY)
    }

    // MARK: every scanned card

    private var list: some View {
        VStack(spacing: 0) {
            Color.clear.contentShape(.rect).frame(height: screen.height * 0.34).onTapGesture { show(list: false) }.accessibilityHidden(true)
            ScannedList(scanned: scanned, model: model, act: act) { finding = $0 }
                .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { if $0.startLocation.y < 80, $0.translation.height > 60 { show(list: false) } })
        }
    }
}

/// Four corners where the scanner expects the card. They close around it when it was taken.
private struct Guide: View {
    let taken: Int

    var body: some View {
        Corners().stroke(style: StrokeStyle(lineWidth: 4, lineCap: .round)).foregroundStyle(Color.ink)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .phaseAnimator([false, true], trigger: taken) { corners, got in
                corners.overlay { Corners().stroke(Color.ember, style: StrokeStyle(lineWidth: 5, lineCap: .round)).shadow(color: .ember.opacity(0.7), radius: 10).opacity(got ? 1 : 0) }
                    .scaleEffect(got ? 0.965 : 1)
            } animation: { $0 ? .easeOut(duration: 0.12) : .easeInOut(duration: 0.3).delay(0.45) }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    private struct Corners: Shape {
        func path(in r: CGRect) -> Path {
            Path { path in
                let arm: CGFloat = 46, round: CGFloat = 20
                for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1, 1), (CGPoint(x: r.maxX, y: r.maxY), -1, -1), (CGPoint(x: r.minX, y: r.maxY), 1, -1)] {
                    path.move(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
                    path.addLine(to: CGPoint(x: corner.x + dx * round, y: corner.y))
                    path.addQuadCurve(to: CGPoint(x: corner.x, y: corner.y + dy * round), control: corner)
                    path.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
                }
            }
        }
    }
}

/// The photo of a card on its way into the bar.
private struct FlyingCard: View {
    let item: ScanModel.Item, from: CGRect, to: CGRect
    let onArrival: () -> Void
    @State private var arrived = false

    var body: some View {
        let place = arrived ? to : from
        if let photo = item.photo {
            Image(decorative: photo, scale: 1).resizable().scaledToFill().frame(width: place.width, height: place.height).clipShape(.rect(cornerRadius: arrived ? 3 : 14))
                .shadow(color: .black.opacity(0.5), radius: arrived ? 2 : 14).position(x: place.midX, y: place.midY).allowsHitTesting(false)
                .onAppear { withAnimation(.smooth(duration: 0.45).delay(0.1)) { arrived = true } completion: { onArrival() } }
        }
    }
}

/// Light and zoom. They show what the camera really does, not what was asked.
private struct CameraButtons: View {
    let model: ScanModel

    var body: some View {
        let light = model.settings.light, zoom = model.settings.zoom
        HStack(spacing: 0) {
            Button { model.set(light: !light) } label: { Icon.light.view(22, line: 1.7).frame(width: 50, height: 40).background(light ? Color.chosen : .clear, in: .capsule).frame(height: 48).contentShape(.rect) }
                .accessibilityLabel("Light").accessibilityAddTraits(light ? .isSelected : [])
            Button { model.set(zoom: zoom > 2.5 ? 1 : zoom.rounded() + 1) } label: { Text("\(Int(zoom.rounded()))×").font(.geist(16, .semibold)).monospacedDigit().contentTransition(.numericText()).frame(width: 50, height: 48).contentShape(.rect) }
                .accessibilityLabel("Zoom \(Int(zoom.rounded())) times")
        }
        .padding(.horizontal, 4)
        .background { Capsule().fill(Color.floating).strokeBorder(Color.hairline).floatingShadow() }
        .animation(.snappy(duration: 0.2), value: model.settings)
        .disabled(model.stage != .ready)
    }
}

// MARK: one card

extension ScannedCard {
    var title: String { reading ? "Reading" : name ?? "Not recognised" }
    /// What is to be done about it, else its price.
    var state: String? { reading ? nil : versions.isEmpty ? problem ?? valueCents.map { Format.money($0) } : "Which one?" }
    /// The scanner needs you for it.
    var asks: Bool { !versions.isEmpty || problem != nil }
}

/// The card, or its photo until it is known.
struct ScannedPicture: View {
    let card: ScannedCard, photo: CGImage?
    let width: CGFloat

    var body: some View {
        if let image = card.image { CardPicture(address: image, width: width, name: card.name ?? "") } else {
            Color.field.frame(width: width, height: width * 88 / 63)
                .overlay { if let photo { Image(decorative: photo, scale: 1).resizable().scaledToFill().opacity(card.reading ? 0.6 : 1) } }
                .overlay { if card.reading { ProgressView().tint(.ink).controlSize(.small) } else if photo == nil { Text(verbatim: "?").font(.grenze(width / 2)) } }
                .clipShape(.rect(cornerRadius: 4))
        }
    }
}

/// What the scanner has to ask you, over the camera.
private struct AskPanel: View {
    let card: ScannedCard
    let act: Act
    let onFind: () -> Void, onLater: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.versions.isEmpty ? card.title : "Which one is it?").font(.geist(16, .semibold)).accessibilityAddTraits(.isHeader)
                    if let more = card.versions.isEmpty ? card.problem : card.name { Text(more).font(.geist(13)).foregroundStyle(Color.quiet) }
                }
                .lineLimit(2).padding(.top, 2)
                Spacer()
                RoundButton(.close, "Not now", action: onLater)
            }
            .padding(.horizontal, 16)
            if card.versions.isEmpty { Corrections(card: card, act: act, onFind: onFind).padding(.horizontal, 16) } else { Versions(card: card, act: act, onFind: onFind) }
        }
        .padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The printings it could be, side by side, and the way to any other card.
private struct Versions: View {
    let card: ScannedCard
    let act: Act
    let onFind: () -> Void
    @Environment(Shell.self) private var shell

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(card.versions) { version in
                    Button { act { try await shell.rules.chooseCard(card.id, printingId: version.id, finish: nil, versionPicked: true) } } label: {
                        named("\(version.setCode.uppercased()) \(version.collectorNumber)") { CardPicture(address: version.imageNormal, width: 88, name: version.setName) }
                    }
                }
                Button(action: onFind) {
                    named("Another card") { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.quiet.opacity(0.5), lineWidth: 1.5).frame(width: 88, height: 123).overlay { Icon.search.view(24).foregroundStyle(Color.quiet) } }
                }
            }
        }
        .scrollIndicators(.hidden).contentMargins(.horizontal, 16, for: .scrollContent)
    }

    private func named(_ name: String, @ViewBuilder _ picture: () -> some View) -> some View {
        VStack(spacing: 6) {
            picture()
            Text(name).font(.geist(13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(width: 88).contentShape(.rect)
    }
}

private struct Corrections: View {
    let card: ScannedCard
    let act: Act
    let onFind: () -> Void
    /// For the last card, which may still lie there.
    var onAgain: (() -> Void)?
    @Environment(Shell.self) private var shell

    var body: some View {
        Wrapping(spacing: 8) {
            if !card.reading { Button(action: onFind) { Pill(title: card.name == nil ? "Find the card" : "Another card") } }
            if let onAgain {
                Button {
                    remove()
                    onAgain()
                } label: { Pill(title: "Scan again") }
            }
            Button(action: remove) { Pill(title: "Remove") }
        }
    }

    private func remove() { act { try await shell.rules.skipScan(card.id) } }
}

/// Grows out of the bar, from behind what that says about the last card, and goes back in there.
private struct OutOfTheBar: Transition {
    let still: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let out = phase.isIdentity || still
        content
            .opacity(phase.isIdentity ? 1 : 0).animation(phase.isIdentity ? .easeOut(duration: 0.2).delay(still ? 0 : 0.18) : .easeOut(duration: 0.1), value: phase.isIdentity)
            .background { Drop(out: out ? 1 : 0).fill(Color.floating).strokeBorder(Color.hairline).floatingShadow().opacity(still && !phase.isIdentity ? 0 : 1) }
    }

    /// At 0 it lies under the middle of the bar; at 1 it is as large as the panel.
    private struct Drop: InsettableShape {
        var out: Double, inset = 0.0
        var animatableData: Double {
            get { out }
            set { out = newValue }
        }

        func path(in panel: CGRect) -> Path {
            let end = BarShape.row + BarShape.gap
            let start = CGRect(x: panel.minX + end + 10, y: panel.maxY + BarShape.gap + 10, width: panel.width - 2 * end - 60, height: 40)
            func between(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * out }
            let box = CGRect(x: between(start.minX, panel.minX), y: between(start.minY, panel.minY), width: between(start.width, panel.width), height: between(start.height, panel.height)).insetBy(dx: inset, dy: inset)
            return Path(roundedRect: box, cornerRadius: min(30, box.height / 2, box.width / 2))
        }
        func inset(by amount: CGFloat) -> Drop { Drop(out: out, inset: inset + amount) }
    }
}

// MARK: the list

/// Every scanned card, to put right or remove.
private struct ScannedList: View {
    let scanned: Scanned?
    let model: ScanModel
    let act: Act
    let onFind: (ScannedCard) -> Void
    @State private var chosen: Int?
    @State private var clearing = false
    private static let ground = Color(hex: 0x1A1411)
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let cards = scanned?.cards ?? []
        VStack(spacing: 0) {
            Capsule().fill(Color.quiet.opacity(0.4)).frame(width: 38, height: 5).padding(.top, 8).accessibilityHidden(true)
            HStack(spacing: 10) {
                Text(Format.plural(cards.count, "card")).font(.grenze(26)).contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
                if let value = scanned?.valueCents, value > 0 { Text(Format.money(value)).foregroundStyle(Color.quiet).contentTransition(.numericText()) }
                Spacer()
                Menu {
                    Button("Add to a deck") {
                        navigator.scanning = false
                        navigator.cover = WebPage(path: "/scan/add")
                    }
                    .disabled((scanned?.ready ?? 0) == 0)
                    ShareLink("Share a scan report", item: model.report)
                    Button("Remove all", role: .destructive) { clearing = true }
                } label: { RoundIcon(icon: .more) }.accessibilityLabel("More")
            }
            .monospacedDigit().padding(.horizontal, Screen.margin).padding(.vertical, 6)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(cards) { card in
                        row(card, newest: card.id == cards.first?.id)
                        Hairline().padding(.horizontal, Screen.margin)
                    }
                }
                .padding(.bottom, 130)
            }
            .scrollIndicators(.hidden)
            .overlay(alignment: .bottom) { LinearGradient(colors: [Self.ground.opacity(0), Self.ground], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.7)).frame(height: 130).allowsHitTesting(false) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30).fill(Self.ground) }
        .confirmationDialog("Remove every scanned card?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Remove all", role: .destructive) { act { try await shell.rules.removeScans() } }
        }
    }

    @ViewBuilder private func row(_ card: ScannedCard, newest: Bool) -> some View {
        let open = card.id == chosen
        Button { withAnimation(.snappy(duration: 0.25)) { chosen = open ? nil : card.id } } label: {
            HStack(spacing: 12) {
                ScannedPicture(card: card, photo: model.items.first { $0.id.uuidString == card.uuid }?.photo, width: 43)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title).font(.geist(15, .medium))
                    let about = [card.printing, card.finish.flatMap { $0 == .nonfoil ? nil : $0.name }].compactMap { $0 }.joined(separator: ", ")
                    if !about.isEmpty { Text(about).font(.geist(13)).foregroundStyle(Color.quiet) }
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if let state = card.state { Text(state).font(.geist(15)).foregroundStyle(card.asks ? Color.ember : .ink).multilineTextAlignment(.trailing).lineLimit(2).frame(width: card.asks ? 130 : nil, alignment: .trailing).fixedSize(horizontal: !card.asks, vertical: false) }
            }
            .monospacedDigit().padding(.horizontal, Screen.margin).frame(height: 76).contentShape(.rect)
        }
        .accessibilityElement(children: .combine).accessibilityAddTraits(open ? [.isButton, .isSelected] : .isButton)
        if open {
            VStack(alignment: .leading, spacing: 12) {
                if !card.versions.isEmpty { Versions(card: card, act: act) { onFind(card) } }
                Group {
                    if card.finishes.count > 1, card.versions.isEmpty {
                        Choice(name: "Finish", value: Binding { card.finish ?? .nonfoil } set: { finish in if let printing = card.printingId { act { try await shell.rules.chooseCard(card.id, printingId: printing, finish: finish) } } }, options: card.finishes.map { ($0, $0.name) })
                    }
                    Corrections(card: card, act: act, onFind: { onFind(card) }, onAgain: newest ? { model.scanAgain() } : nil)
                }
                .padding(.horizontal, Screen.margin)
            }
            .padding(.bottom, 12).transition(.opacity)
        }
    }
}

/// For a card the scanner didn't know, or had wrong.
private struct FindScannedSheet: View {
    let card: ScannedCard
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(title: "Find the card") {}
            CardFinder(printings: true, text: card.name ?? "") { found in
                guard let printing = found.printingId else { return }
                act {
                    try await shell.rules.chooseCard(card.id, printingId: printing, finish: nil, versionPicked: true)
                    dismiss()
                }
            }
        }
        .sheetLook()
        .trouble(of: act)
    }
}
