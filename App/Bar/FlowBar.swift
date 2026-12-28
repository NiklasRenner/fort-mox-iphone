import SwiftUI

// The bar under the pages is one thing that stays where it is while pages come and go, and flows from one shape into the
// next. A page only says what its bar holds (.pageBar, kept in BarState); everything here is drawn from the numbers in BarMotion.

/// What the bar has to know of BarMotion to move.
extension BarShape: VectorArithmetic {}

private extension BarLook {
    func shape(onTab: Bool, typing: Bool, total: Double, place: Double) -> BarShape {
        let middle: BarShape.Middle = switch middle {
        case .nothing: .nothing
        case .search: .search
        case .filters(_, _, let inner): .filters(line: !inner)
        case .place: .place
        case .selected: .actions(onTab: onTab)
        case .scanner(_, let count): .scanner(adds: count > 0)
        case .session(let ready): .session(adds: ready > 0)
        }
        return BarShape(middle, tabs: onTab && selected == nil, adds: right != .nothing, typing: typing, total: total, place: place)
    }
}

/// A spring that waits while the app is busy. The page that comes in takes a moment to build, and an ordinary animation would
/// have jumped to its end by then.
private struct Patient: CustomAnimation {
    private struct Clock: AnimationStateKey {
        static var defaultValue: (seen: TimeInterval, played: TimeInterval) { (0, 0) }
    }
    var spring = Spring(duration: 0.5, bounce: 0.24)

    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        var clock = context.state[Clock.self]
        clock = (time, clock.played + min(max(0, time - clock.seen), 1 / 30))
        context.state[Clock.self] = clock
        return clock.played < spring.settlingDuration ? spring.value(target: value, time: clock.played) : nil
    }
}

// MARK: the bar

/// The bar over all pages. It follows the page in front, and your finger while you swipe back.
struct FlowBar: View {
    let navigator: Navigator
    let onScan: () -> Void
    @State private var place = 120.0
    @Environment(\.screen) private var screen
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let bar = navigator.bar, under = navigator.barBehind, front = bar.swipe == .leaving ? under : navigator.barInFront
        let part = bar.swipe?.part, look = bar.look(front), typing = bar.typingIn == front && look.searches
        let total = Double(screen.width - 2 * Screen.margin)
        let shape = { (key: BarKey) in bar.look(key).shape(onTab: BarEnds(key: key, selecting: false).tabs, typing: typing && key == front, total: total, place: place) }
        let now = part.map { shape(front).toward(shape(under), still ? $0.rounded() : $0) } ?? shape(front)
        let ends = BarEnds(key: front, selecting: look.selected != nil)
        let pieces = part.map { [Piece(key: front, look: look, shown: clamp(1 - 2.2 * $0)), Piece(key: under, look: bar.look(under), shown: clamp(2.2 * $0 - 1.2))] } ?? [Piece(key: front, look: look, shown: 1)]

        // the field back into the tabs is two moves after each other, which take longer
        let motion = bar.switchedTab && look.middle == .nothing ? Patient(spring: Spring(duration: 0.65, bounce: 0.24)) : Patient()

        Blobs(shape: now, total: total, pieces: pieces, ends: ends, look: look, typing: typing, swiping: part != nil, navigator: navigator, onScan: onScan, place: $place)
            .animation(part == nil && !still ? Animation(motion) : nil, value: now)
            .animation(.snappy(duration: 0.25), value: typing)
            .id(still ? ends : nil)  // without motion, one bar fades into the next
            .transition(.opacity)
            .animation(still ? .easeOut(duration: 0.2) : nil, value: ends)
            // only the bar's own field lifts it, not one in a window over the page
            .ignoresSafeArea(.keyboard, edges: typing ? [] : .bottom)
    }
}

/// What a page has in the middle of its bar. While you swipe there are two, that of the page behind too.
private struct Piece: Identifiable {
    let key: BarKey, look: BarLook, shown: Double
    var id: BarEnds { BarEnds(key: key, selecting: look.selected != nil) }
}

private struct Blobs: View, Animatable {
    var shape: BarShape
    let total: Double
    let pieces: [Piece]
    let ends: BarEnds, look: BarLook
    let typing: Bool, swiping: Bool
    let navigator: Navigator
    let onScan: () -> Void
    @State private var way = BarWay.straight
    @Binding var place: Double
    /// The round button at the left is a ×; otherwise it is the way back.
    @State private var closes = false
    /// The last number on the button that adds what you scanned: it stays there while that goes.
    @State private var ready = 0
    /// The round button at the right goes to the next one, instead of adding. Also kept while it goes.
    @State private var next = false
    /// What the button of the filters says; also kept while it goes.
    @State private var show = "Show"
    /// The first drawing of the necks takes the phone a good while, so that is done when the app starts, where you can't see it.
    @State private var warm = false
    @Environment(\.screen) private var screen

    var animatableData: BarShape {
        get { shape }
        set { shape = newValue }
    }

    private var front: BarKey { ends.key }
    private var tabs: Bool { ends.tabs }
    private var parts: BarParts { BarParts(shape: shape, way: way, tabs: tabs, total: total, tabCount: Tab.allCases.count) }
    /// While you type on a tab, the tabs make room for the field. On other pages the field goes over what is beside it.
    private var hidden: Bool { typing && tabs }
    /// VoiceOver still finds what is only transparent. One of these at each part, as an outer "not hidden" wins over an inner "hidden".
    private var noTabs: Bool { !tabs || hidden || look.filtering }
    private var noButton: Bool { typing || !(tabs || adds || look.filtering) }
    private var adds: Bool { look.ready.map { $0 > 0 } ?? (look.right != .nothing) }

    var body: some View {
        ZStack(alignment: .bottom) {
            BarFade(height: shape.fade).opacity(typing ? 0 : 1)
            row.padding(.horizontal, Screen.margin).padding(.bottom, typing ? 10 : screen.underBar - screen.bottom)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .task { if (try? await Task.sleep(for: .seconds(1))) != nil { warm = true } }
        .onChange(of: ends, initial: true) { old, new in
            // over the tabs there is nothing to see of it, so there it keeps what it was
            if !new.tabs { withAnimation(old.tabs ? nil : .snappy(duration: 0.3)) { closes = new.closes } }
            guard shape.resting else { return }  // half-way it goes on, or back, the way it came
            way = BarWay(from: old.tab, to: new.tab, field: shape.up > 0)
        }
        // not when another page came at the same time, which has its own way
        .onChange(of: typing) { if shape.resting, tabs == (shape.tabs > 0.5) { way = .lift } }
        .onChange(of: look.filtering) { if shape.resting { way = .grow } }
        .onChange(of: look.middle, initial: true) { if case .filters(_, let count?, _) = look.middle { withAnimation(.snappy(duration: 0.2)) { show = "Show \(Format.plural(count, "card"))" } } }
        .onChange(of: look.ready, initial: true) { if let now = look.ready, now > 0 { withAnimation(.snappy(duration: 0.2)) { ready = now } } }
        .onChange(of: look.right, initial: true) { if look.right != .nothing { next = look.right == .next } }
        .onChange(of: swiping) { if swiping, shape.resting { way = .straight } }
    }

    private var row: some View {
        let parts = parts, middle = parts.middle, left = parts.left, sticky = parts.sticky, out = parts.comingOut
        return ZStack(alignment: .topLeading) {
            blob(middle, sticky).opacity(parts.apart)
            // under the wide button there is nothing, or its shadow would be there twice
            blob(left, sticky).modifier(Gone(hidden: hidden, part: out?.blob)).opacity(clamp(20 * (1 - shape.wide)) * clamp(1 - shape.over))
            if sticky > 0.02 || !warm { necks([left, middle], sticky).opacity(warm ? 1 : 0.02) }
            // what is on its way out no longer follows the middle, so it is cut off here
            contents(parts, middle).frame(width: total, height: 60, alignment: .topLeading).mask { Blob(box: middle) }
            tabRow(left.width).modifier(Gone(hidden: hidden, part: out?.icons)).opacity(parts.beside)
            back(left.width).opacity(parts.beside)
            button(parts.button).scaleEffect(out?.size ?? 1, anchor: UnitPoint(x: 1 - 30 / total, y: 0.5)).modifier(Gone(hidden: hidden, part: out?.icons))
            if let count = look.selected { head(count) }
        }
        .frame(width: total, height: 60, alignment: .topLeading)
    }

    private func blob(_ box: CGRect, _ sticky: Double) -> some View {
        Blob(box: box).fill(Color.floating).strokeBorder(Color.hairline.opacity(1 - sticky)).floatingShadow()
    }

    /// Two drops that are blurred and then cut off at half their strength grow a neck where they are close.
    private func necks(_ boxes: [CGRect], _ sticky: Double) -> some View {
        let room = CGSize(width: 40, height: 110)
        return Canvas { canvas, _ in
            canvas.translateBy(x: room.width, y: room.height)
            canvas.addFilter(.alphaThreshold(min: 0.5, color: Color(hex: 0x251D18)))
            canvas.addFilter(.blur(radius: warm ? 11 * sticky : 8))
            canvas.drawLayer { drops in
                for box in boxes { drops.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(.black)) }
            }
        }
        .frame(width: total + 2 * room.width, height: 60 + 2 * room.height).offset(x: -room.width, y: -room.height).allowsHitTesting(false)
    }

    // MARK: what is on it

    private func contents(_ parts: BarParts, _ middle: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(pieces) { piece in
                Group {
                    switch piece.look.middle {
                    case .nothing: EmptyView()
                    case .search(let text, let filters): BarField(key: piece.key, text: text, filters: filters, live: piece.key == front, bar: navigator.bar)
                    case .filters(let sorting, _, _): SortingRow(sorting: sorting) { navigator.bar.sort(front, $0) }
                    case .place(let name, let words):
                        VStack(spacing: 1) {
                            Text(name).font(.geist(12)).foregroundStyle(Color.quiet).frame(maxWidth: total - 180).fixedSize()
                            Text(words).font(.geist(14, .medium)).monospacedDigit()
                        }
                        .lineLimit(1).padding(.horizontal, 20).fixedSize()
                        .onGeometryChange(for: Double.self) { $0.size.width.rounded(.up) } action: { place = $0 }
                    case .selected(let count, let actions): actionRow(actions).opacity(count == 0 ? 0.5 : 1).disabled(count == 0)
                    case .scanner(let now, _): ScanningRow(now: now) { navigator.bar.tapped(front) }
                    case .session:
                        Button { navigator.bar.tapped(front) } label: {
                            HStack(spacing: 10) {
                                Icon.scan.view(20)
                                Text("Scan more").font(.geist(15, .medium)).lineLimit(1).fixedSize()
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.capsule)
                        }
                    }
                }
                .frame(width: middle.width, height: middle.height).clipShape(.capsule)
                .offset(x: middle.minX, y: middle.minY)
                .opacity(piece.shown * parts.room(tabs: piece.id.tabs, typing: typing))
                .allowsHitTesting(piece.key == front).accessibilityHidden(piece.key != front)
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.06)), removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
    }

    private func actionRow(_ actions: [BarLook.Middle.Action]) -> some View {
        HStack(spacing: 0) {
            ForEach(actions.indices, id: \.self) { i in
                Button { navigator.bar.selecting(front)?.actions[i].run() } label: {
                    VStack(spacing: 4) {
                        actions[i].icon.view(21, line: 1.7)
                        Text(actions[i].name).font(.custom("Geist-Medium", fixedSize: 12)).fixedSize()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
                }
            }
        }
        .padding(.horizontal, 6)
    }

    /// Over the bar while you are selecting: how many cards. It waits for the field to be out of its way.
    private func head(_ count: Int) -> some View {
        HStack {
            Text("\(Format.plural(count, "card")) selected").font(.grenze(24)).contentTransition(.numericText()).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { navigator.bar.selecting(front)?.onAll() } label: { Pill(title: "Select all") }
        }
        .animation(.snappy(duration: 0.2), value: count)
        .frame(width: total, height: 44)
        .background {  // the words of a card under it would mix with these
            LinearGradient(colors: [.ground.opacity(0), .ground.opacity(0.9), .ground.opacity(0.9), .ground.opacity(0)], startPoint: .top, endPoint: .bottom)
                .padding(.horizontal, -Screen.margin).padding(.top, -22).padding(.bottom, -10).allowsHitTesting(false)
        }
        .offset(y: -54)
        .opacity(pieces.first?.shown ?? 1)
        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.15)), removal: .opacity.animation(.easeOut(duration: 0.12))))
    }

    private func tabRow(_ width: Double) -> some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { tab in
                let on = tab == navigator.tab
                Button { navigator.tap(tab) } label: {
                    VStack(spacing: 3) {
                        tab.icon.view(21, line: 1.7)
                        Text(tab.name).font(.custom("Geist-Medium", fixedSize: 11)).fixedSize()
                    }
                    .foregroundStyle(on ? Color(hex: 0xFFE6D0) : Color(hex: 0xCFC0B1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(on ? Color.chosen : .clear, in: .capsule)
                    .contentShape(.capsule)
                }
                .accessibilityLabel(tab.name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        // the tabs draw together before they are gone
        .frame(width: max(width, (total - 70) * 0.55), height: 60).frame(width: width, alignment: .leading).clipShape(.capsule)
        .opacity(clamp(2.4 * shape.tabs - 1.4))
        .allowsHitTesting(tabs && !look.filtering)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isTabBar).accessibilityHidden(noTabs)
    }

    private func back(_ width: Double) -> some View {
        let shown = clamp(1 - 2.4 * shape.tabs)
        return Button { if front == .scanner { navigator.scanning = false } else if let selecting = navigator.bar.selecting(front) { selecting.onClose() } else { navigator.back() } } label: {
            ZStack {
                Icon.back.view(23, line: 2).rotationEffect(.degrees(closes ? -90 : 0)).opacity(closes ? 0 : 1)
                Icon.close.view(23, line: 2).rotationEffect(.degrees(closes ? 0 : 90)).opacity(closes ? 1 : 0)
            }
            .scaleEffect(0.6 + 0.4 * shown).frame(width: 60, height: 60).contentShape(.circle)
        }
        .frame(width: width, height: 60)
        .opacity(shown).allowsHitTesting(!tabs && !look.filtering && !typing).accessibilityLabel(ends.selecting ? "Stop selecting" : ends.closes ? "Close" : "Back").accessibilityHidden(tabs || look.filtering || typing)
    }

    private func button(_ width: Double) -> some View {
        let turn = clamp(shape.plus), words = shape.words, size = max(0.001, shape.button), quiet = next && !tabs && words == 0, round = clamp(1 - 2.6 * shape.wide)
        let name: String = if look.filtering { show } else if tabs { "Scan cards" } else if let ready = look.ready { "Add \(Format.plural(ready, "card"))" } else if next { "Later" } else { "Add cards" }
        return Button { if look.filtering { navigator.bar.filter(front) } else if tabs { onScan() } else { navigator.bar.add(front) } } label: {
            ZStack {
                Icon.scan.view(27, line: 2).scaleEffect(1 - 0.5 * turn).rotationEffect(.degrees(90 * turn)).opacity(clamp(1.5 - 2.4 * turn) * clamp(1 - 2.4 * words) * round)
                (next ? Icon.next : .plus).view(23, line: 2).scaleEffect(0.5 + 0.5 * turn).rotationEffect(.degrees(90 * turn - 90)).opacity(clamp(2.4 * turn - 0.9) * round)
                Text("Add \(ready)").font(.geist(17, .semibold)).monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal, 12).opacity(ready > 0 ? clamp(2.4 * words - 1.4) : 0)
                Text(show).font(.geist(17, .semibold)).monospacedDigit().contentTransition(.numericText()).lineLimit(1).fixedSize().opacity(clamp(2.4 * shape.wide - 1.4))
            }
            .foregroundStyle(quiet ? Color.ink : .onEmber).frame(width: width, height: 60)
            .background { Capsule().fill(quiet ? Color.floating : .ember).strokeBorder(Color.hairline.opacity(quiet ? 1 : 0)).floatingShadow() }
            .contentShape(.capsule)
        }
        .scaleEffect(size).opacity(clamp(3 * shape.button)).offset(x: total - width)
        .allowsHitTesting(tabs || adds || look.filtering).accessibilityLabel(name).accessibilityHidden(noButton)
    }
}

/// A capsule at a place of its own. With .frame and .offset SwiftUI would animate that once more, and the drop be seen twice.
private struct Blob: InsettableShape {
    let box: CGRect
    var inset = 0.0
    func path(in rect: CGRect) -> Path {
        let box = box.insetBy(dx: inset, dy: inset)
        return Path(roundedRect: box, cornerRadius: min(box.width, box.height) / 2)
    }
    func inset(by amount: CGFloat) -> Blob { Blob(box: box, inset: inset + amount) }
}

private struct Gone: ViewModifier {
    let hidden: Bool
    /// How much of it there is on the way, where the shape of the bar says that; otherwise it just fades.
    let part: Double?
    func body(content: Content) -> some View {
        content.opacity(part ?? (hidden ? 0 : 1)).allowsHitTesting(!hidden).animation(part == nil ? .easeOut(duration: hidden ? 0.08 : 0.25) : nil, value: hidden)
    }
}

/// What the scanner says: what to do, or the last card, which opens the list of all.
private struct ScanningRow: View {
    let now: Scanning
    let onTap: () -> Void

    var body: some View {
        switch now {
        case .hint(let text): Text(text).font(.geist(15, .medium)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 14).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .latest(let card, let photo):
            Button(action: onTap) {
                HStack(spacing: 11) {
                    ScannedPicture(card: card, width: 32, photo: photo)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.title).font(.geist(15, .medium))
                        if let about = card.about { Text(about).font(.geist(13)).monospacedDigit().foregroundStyle(Color.quiet) }
                    }
                    .lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14).frame(maxHeight: .infinity).contentShape(.capsule)
            }
            .id(card.id).transition(.opacity.animation(.easeOut(duration: 0.2)))
            .accessibilityHint("Shows the cards of this session")
        case .list: Button(action: onTap) { Text("Keep scanning").font(.geist(15, .medium)).lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.capsule) }
        }
    }
}

/// The search field of the page in front, with the filters at its end.
private struct BarField: View {
    let key: BarKey, text: String, filters: Int?, live: Bool
    let bar: BarState
    @FocusState private var focus: Bool

    var body: some View {
        HStack(spacing: 0) {
            SearchField(text: Binding { text } set: { bar.typed($0, for: key) }, focus: $focus, onClear: (filters ?? 0) > 0 || (filters != nil && !text.isEmpty) ? { bar.clear(key) } : nil)
            if let filters {
                Button { bar.filter(key) } label: {
                    HStack(spacing: 4) {
                        Icon.filter.view(21)
                        if filters > 0 { Text("\(filters)").font(.geist(15, .semibold)).monospacedDigit() }
                    }
                    .frame(minWidth: 44).frame(height: 44).background(filters > 0 ? Color.chosen : .clear, in: .capsule).contentShape(.capsule)
                }
                .accessibilityLabel(filters > 0 ? "Filters, \(filters) on" : "Filters").padding(.trailing, 8).padding(.leading, -8)
            }
        }
        .frame(maxHeight: .infinity)
        // the field itself is only as high as its words; a tap beside them would open the card under the bar
        .contentShape(.rect).onTapGesture { focus = true }
        .onChange(of: focus) { if live { bar.typing(focus, in: key) } }
        .onChange(of: bar.typingIn == key) { _, now in if live, focus != now { focus = now } }
        .task {
            guard live, bar.typingIn == key else { return }
            focus = true
            // the page opened with its keyboard; if that didn't work, the bar goes back down
            if (try? await Task.sleep(for: .milliseconds(500))) != nil, live { bar.typing(focus, in: key) }
        }
    }
}
