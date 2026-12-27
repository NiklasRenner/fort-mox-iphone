import SwiftUI

/// The camera over the whole screen. What it saw shows in the bar, which stays on top (Scanning); that opens the list of the cards of this
/// session. Nothing is asked here: cards that need you are counted, and wait on the page of their session. All are saved already.
struct ScanView: View {
    let model: ScanModel
    @State private var scanned: Scanned?
    @State private var listing = false
    /// The list of sessions, under their button.
    @State private var choosing = false
    @State private var opened: ScannedCard?
    @State private var renaming = Naming()
    @State private var flying: [ScanModel.Item] = []
    @State private var act = Act()
    @Environment(Shell.self) private var shell
    @Environment(Navigator.self) private var navigator
    @Environment(\.screen) private var screen
    @Environment(\.accessibilityReduceMotion) private var still

    private var cards: [ScannedCard] { scanned?.cards ?? [] }

    var body: some View {
        ZStack(alignment: .top) {
            camera
            Around(hole: guide).fill(Color.ground.opacity(0.5), style: FillStyle(eoFill: true))
            Group {
                switch model.stage {
                case .failed(let why): Text(why).multilineTextAlignment(.center)
                case .closed, .preparing: Guide(taken: 0).overlay { ProgressView() }
                case .ready: Guide(taken: model.items.count)
                }
            }
            .frame(width: guide.width, height: guide.height).padding(.top, guide.minY)
            if let advice { words(advice) }
            if choosing { Color.black.opacity(0.35).contentShape(.rect).onTapGesture { choosing = false }.accessibilityHidden(true).transition(.opacity) }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SessionPill(session: scanned?.session, others: scanned?.sessions.isEmpty == false, open: $choosing) { act { try await shell.rules.newScanSession() } }
                    Spacer(minLength: 0)
                    CameraButtons(model: model).fixedSize()
                }
                if choosing, let scanned {
                    SessionList(sessions: scanned.sessions, current: scanned.session) { session in
                        choosing = false
                        if session.id != scanned.session?.id { act { try await shell.rules.openScanSession(session.id) } }
                    } onRename: {
                        choosing = false
                        renaming = Naming(from: $0.name)
                    }
                    .transition(.scale(scale: 0.9, anchor: .topLeading).combined(with: .opacity))
                }
            }
            .padding(.horizontal, Screen.margin).padding(.top, screen.top + 3).animation(.snappy(duration: 0.22), value: choosing)
            ForEach(flying) { item in FlyingCard(item: item, from: guide, to: inBar) { flying.removeAll { $0.id == item.id } } }
            if listing { list.transition(still ? AnyTransition.opacity : .move(edge: .bottom)) }
        }
        .foregroundStyle(Color.ink).font(.geist(15)).tint(.ember).buttonStyle(Pressed())
        .pageBar(BarLook(.scanner(now, count: scanned?.count ?? 0)), onAdd: add, onTap: { show(list: !listing) })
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
        .sheet(item: $opened) { card in
            if let session = scanned?.session {
                let newest = card.id == cards.first?.id, after = cards.count { $0.id > card.id }
                ScanSheet(card: card, session: session.id, after: card.id == cards.last?.id ? nil : after, onAgain: newest ? { model.scanAgain() } : nil)
            }
        }
        .renamesSession(scanned?.session?.id ?? 0, $renaming)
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

    private func show(list open: Bool) {
        choosing = false
        withAnimation(.smooth(duration: 0.35)) { listing = open }
    }

    /// They wait on Home by session; a single one opens at once.
    private func add() {
        let sessions = scanned?.sessions ?? []
        navigator.show(.home, sessions.count == 1 ? [.session(sessions[0].id, ready: sessions[0].ready)] : [])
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

    // MARK: the cards of this session

    private var list: some View {
        VStack(spacing: 0) {
            Color.clear.contentShape(.rect).frame(height: screen.height * 0.34).onTapGesture { show(list: false) }.accessibilityHidden(true)
            ScannedList(scanned: scanned, model: model) { opened = $0 }
                .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { if $0.startLocation.y < 80, $0.translation.height > 60 { show(list: false) } })
        }
    }
}

/// Where the card goes: the line that is also around a card you chose. It lights up and closes around the card when that was taken.
private struct Guide: View {
    let taken: Int
    static let round: CGFloat = 20

    var body: some View {
        let line = RoundedRectangle(cornerRadius: Self.round)
        line.strokeBorder(Color.ink.opacity(0.7), lineWidth: 2)
            .phaseAnimator([false, true], trigger: taken) { ring, got in
                ring.overlay { line.strokeBorder(Color.ember, lineWidth: 3).shadow(color: .ember.opacity(0.7), radius: 10).opacity(got ? 1 : 0) }
                    .scaleEffect(got ? 0.97 : 1)
            } animation: { $0 ? .easeOut(duration: 0.12) : .easeInOut(duration: 0.3).delay(0.45) }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Everything but the place for the card, which stays clear.
private struct Around: Shape {
    let hole: CGRect
    func path(in all: CGRect) -> Path {
        Path { path in
            path.addRect(all)
            path.addRoundedRect(in: hole, cornerSize: CGSize(width: Guide.round, height: Guide.round), style: .continuous)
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

// MARK: sessions

/// Which session the cards go into, and a + for the next one. Its name opens the list of all.
private struct SessionPill: View {
    let session: SessionRow?, others: Bool
    @Binding var open: Bool
    let onNew: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session?.name ?? "New session").font(.geist(14, .medium)).lineLimit(1)
                        if let session { SessionCount(session: session, size: 12) }
                    }
                    if session != nil || others { Icon.down.view(14, line: 2).foregroundStyle(Color.quiet).rotationEffect(.degrees(open ? 180 : 0)) }
                }
                .padding(.leading, 18).padding(.trailing, 12).frame(height: 48).contentShape(.rect)
            }
            .disabled(session == nil && !others).accessibilityHint("Shows every session")
            Color.hairline.frame(width: 1, height: 26)
            Button(action: onNew) { Icon.plus.view(19, line: 2).frame(width: 48, height: 48).contentShape(.rect) }
                .disabled((session?.cards ?? 0) == 0).opacity((session?.cards ?? 0) == 0 ? 0.4 : 1).accessibilityLabel("Start a new session")
        }
        .background { Capsule().fill(Color.floating).strokeBorder(Color.hairline).floatingShadow() }
        .animation(.snappy(duration: 0.2), value: session?.id)
    }
}

/// Every session: tap one to go on with it.
private struct SessionList: View {
    let sessions: [SessionRow], current: SessionRow?
    let onPick: (SessionRow) -> Void, onRename: (SessionRow) -> Void

    var body: some View {
        // an empty one isn't among those that wait
        let all = (current.map { now in sessions.contains { $0.id == now.id } ? [] : [now] } ?? []) + sessions
        ScrollView {
            VStack(spacing: 2) {
                ForEach(all, id: \.id) { session in
                    let on = session.id == current?.id
                    HStack(spacing: 0) {
                        Button { onPick(session) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.name).font(.geist(15, .medium)).lineLimit(1)
                                SessionCount(session: session)
                            }
                            .padding(.leading, 14).frame(maxWidth: .infinity, alignment: .leading).frame(height: 60).contentShape(.rect)
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                        if on { Button { onRename(session) } label: { Icon.pencil.view(18).frame(width: 48, height: 60).contentShape(.rect) }.accessibilityLabel("Rename") }
                    }
                    .background(on ? Color.chosen : .clear, in: .rect(cornerRadius: 18))
                }
            }
            .padding(6)
        }
        .scrollBounceBehavior(.basedOnSize).scrollIndicators(.hidden)
        .frame(maxHeight: CGFloat(min(all.count, 6)) * 62 + 10)
        .background { RoundedRectangle(cornerRadius: 24).fill(Color.floating).strokeBorder(Color.hairline).floatingShadow() }
    }
}

// MARK: the list

/// The cards of this session, the newest first.
private struct ScannedList: View {
    let scanned: Scanned?
    let model: ScanModel
    let onOpen: (ScannedCard) -> Void
    private static let ground = Color(hex: 0x1A1411)

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.quiet.opacity(0.4)).frame(width: 38, height: 5).padding(.top, 8).accessibilityHidden(true)
            HStack(spacing: 10) {
                Text(scanned?.session?.name ?? " ").font(.grenze(26)).lineLimit(1).accessibilityAddTraits(.isHeader)
                if let value = scanned?.session?.valueCents, value > 0 { Text(Format.money(value)).foregroundStyle(Color.quiet).contentTransition(.numericText()) }
                Spacer()
                if let scanned, let session = scanned.session { SessionMenu(session: session, others: scanned.sessions.filter { $0.id != session.id }) {} }
            }
            .monospacedDigit().padding(.horizontal, Screen.margin).padding(.vertical, 6)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(scanned?.cards ?? [], id: \.id) { card in
                        Button { onOpen(card) } label: { row(card) }.accessibilityElement(children: .combine)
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
    }

    private func row(_ card: ScannedCard) -> some View {
        HStack(spacing: 12) {
            ScannedPicture(card: card, width: 43, photo: model.items.first { $0.id.uuidString == card.uuid }?.photo)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title).font(.geist(15, .medium))
                let more = [card.printing, card.finish.flatMap { $0 == .nonfoil ? nil : $0.name }].compactMap { $0 }.joined(separator: ", ")
                if !more.isEmpty { Text(more).font(.geist(13)).foregroundStyle(Color.quiet) }
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let about = card.about { Text(about).font(.geist(15)).foregroundStyle(card.state.needsYou ? Color.ember : .ink).lineLimit(1).fixedSize() }
        }
        .monospacedDigit().padding(.horizontal, Screen.margin).frame(height: 76).contentShape(.rect)
    }
}
