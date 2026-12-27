import SwiftUI

// The bar under the pages is one thing that stays where it is while pages come and go, and flows from one shape into the
// next. A page only says what its bar holds (.pageBar, kept in BarState); everything here is drawn from the numbers in BarMotion.

/// What the bar has to know of BarMotion to move.
extension BarShape: VectorArithmetic {}

private extension BarLook {
    func shape(tabs: Bool, typing: Bool, total: Double, place: Double) -> BarShape {
        let middle: BarShape.Middle = switch middle {
        case .nothing: .nothing
        case .search: .search
        case .place: .place
        }
        return BarShape(middle, tabs: tabs, adds: adds, typing: typing, total: total, place: place)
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
        let part = bar.swipe?.part, look = bar.look(front), typing = bar.typing
        let total = Double(screen.width - 2 * Screen.margin)
        let shape = { (key: BarKey) in bar.look(key).shape(tabs: key.route == nil, typing: typing, total: total, place: place) }
        let now = part.map { shape(front).toward(shape(under), still ? $0.rounded() : $0) } ?? shape(front)
        let pieces = part.map { [Piece(key: front, look: look, shown: clamp(1 - 2.2 * $0)), Piece(key: under, look: bar.look(under), shown: clamp(2.2 * $0 - 1.2))] } ?? [Piece(key: front, look: look, shown: 1)]

        // the field back into the tabs is two moves after each other, which take longer
        let motion = bar.switchedTab && look.search == nil ? Patient(spring: Spring(duration: 0.65, bounce: 0.24)) : Patient()

        Blobs(shape: now, total: total, pieces: pieces, front: front, look: look, typing: typing, swiping: part != nil, navigator: navigator, onScan: onScan, place: $place)
            .animation(part == nil && !still ? Animation(motion) : nil, value: now)
            .animation(.snappy(duration: 0.25), value: typing)
            .id(still ? front : nil)  // without motion, one bar fades into the next
            .transition(.opacity)
            .animation(still ? .easeOut(duration: 0.2) : nil, value: front)
            .opacity(look.away ? 0 : 1).allowsHitTesting(!look.away)
            .animation(.easeOut(duration: 0.2), value: look.away)
            // only the bar's own field lifts it, not one in a window over the page
            .ignoresSafeArea(.keyboard, edges: typing ? [] : .bottom)
    }
}

/// What a page has in the middle of its bar. While you swipe there are two, that of the page behind too.
private struct Piece: Identifiable {
    let key: BarKey, look: BarLook, shown: Double
    var id: BarKey { key }
}

private struct Blobs: View, Animatable {
    var shape: BarShape
    let total: Double
    let pieces: [Piece]
    let front: BarKey, look: BarLook
    let typing: Bool, swiping: Bool
    let navigator: Navigator
    let onScan: () -> Void
    @State private var way = BarWay.straight
    @Binding var place: Double
    /// The first drawing of the necks takes the phone a good while, so that is done when the app starts, where you can't see it.
    @State private var warm = false
    @Environment(\.screen) private var screen

    var animatableData: BarShape {
        get { shape }
        set { shape = newValue }
    }

    private var tabs: Bool { front.route == nil }
    private var parts: BarParts { BarParts(shape: shape, way: way, tabs: tabs, total: total, tabCount: Tab.allCases.count) }
    /// While you type on a tab, the tabs make room for the field.
    private var hidden: Bool { typing && tabs }
    /// VoiceOver still finds what is only transparent. One of these at each part, as an outer "not hidden" wins over an inner "hidden".
    private var noTabs: Bool { !tabs || hidden || look.away }
    private var noBack: Bool { tabs || look.away }
    private var noButton: Bool { hidden || look.away || !(tabs || look.adds) }

    var body: some View {
        ZStack(alignment: .bottom) {
            BarFade(height: shape.fade).opacity(typing ? 0 : 1)
            row.padding(.horizontal, Screen.margin).padding(.bottom, typing ? 10 : -min(screen.bottom - 10, 8))
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        .task { if (try? await Task.sleep(for: .seconds(1))) != nil { warm = true } }
        .onChange(of: front) { old, new in
            guard shape.resting else { return }  // half-way it goes on, or back, the way it came
            way = BarWay(from: old.firstOfTab, to: new.firstOfTab, field: shape.up > 0)
        }
        .onChange(of: swiping) { if swiping, shape.resting { way = .straight } }
    }

    private var row: some View {
        let parts = parts, middle = parts.middle, left = parts.left, sticky = parts.sticky
        return ZStack(alignment: .topLeading) {
            blob(middle, sticky).opacity(parts.apart)
            blob(left, sticky).modifier(Gone(hidden: hidden))
            if sticky > 0.02 || !warm { necks([left, middle], sticky).opacity(warm ? 1 : 0.02) }
            // what is on its way out no longer follows the middle, so it is cut off here
            contents(parts, middle).frame(width: total, height: 60, alignment: .topLeading).mask { Blob(box: middle) }
            tabRow(left.width).modifier(Gone(hidden: hidden))
            back(left.width)
            button.modifier(Gone(hidden: hidden))
        }
        .frame(width: total, height: 60, alignment: .topLeading)
    }

    private func blob(_ box: CGRect, _ sticky: Double) -> some View {
        Blob(box: box).fill(Color.floating).strokeBorder(Color.hairline.opacity(1 - sticky)).shadow(color: .black.opacity(0.45), radius: 12, y: 8)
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
                    case .place(let name, let words):
                        VStack(spacing: 1) {
                            Text(name).font(.geist(12)).foregroundStyle(Color.quiet).frame(maxWidth: total - 180).fixedSize()
                            Text(words).font(.geist(14, .medium)).monospacedDigit()
                        }
                        .lineLimit(1).padding(.horizontal, 20).fixedSize()
                        .onGeometryChange(for: Double.self) { $0.size.width.rounded(.up) } action: { place = $0 }
                    }
                }
                .frame(width: middle.width, height: middle.height).clipShape(.capsule)
                .offset(x: middle.minX, y: middle.minY)
                .opacity(piece.shown * parts.room(page: piece.key.route != nil, typing: typing))
                .allowsHitTesting(piece.key == front).accessibilityHidden(piece.key != front || look.away)
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.06)), removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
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
        .allowsHitTesting(tabs)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isTabBar).accessibilityHidden(noTabs)
    }

    private func back(_ width: Double) -> some View {
        let shown = clamp(1 - 2.4 * shape.tabs)
        return Button { navigator.back() } label: {
            Icon.back.view(23, line: 2).scaleEffect(0.6 + 0.4 * shown).frame(width: 60, height: 60).contentShape(.circle)
        }
        .frame(width: width, height: 60)
        .opacity(shown).allowsHitTesting(!tabs).accessibilityLabel("Back").accessibilityHidden(noBack)
    }

    private var button: some View {
        let turn = clamp(shape.plus), size = max(0.001, shape.button)
        return Button { if tabs { onScan() } else { navigator.bar.add(front) } } label: {
            ZStack {
                Icon.scan.view(27, line: 2).scaleEffect(1 - 0.5 * turn).rotationEffect(.degrees(90 * turn)).opacity(clamp(1.5 - 2.4 * turn))
                Icon.plus.view(23, line: 2).scaleEffect(0.5 + 0.5 * turn).rotationEffect(.degrees(90 * turn - 90)).opacity(clamp(2.4 * turn - 0.9))
            }
            .foregroundStyle(Color.onEmber).frame(width: 60, height: 60)
            .background { Circle().fill(Color.ember).shadow(color: .black.opacity(0.45), radius: 12, y: 8) }
            .contentShape(.circle)
        }
        .scaleEffect(size).opacity(clamp(3 * shape.button)).offset(x: total - 60)
        .allowsHitTesting(tabs || look.adds).accessibilityLabel(tabs ? "Scan cards" : "Add cards").accessibilityHidden(noButton)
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
    func body(content: Content) -> some View { content.opacity(hidden ? 0 : 1).allowsHitTesting(!hidden).animation(.easeOut(duration: hidden ? 0.08 : 0.25), value: hidden) }
}

/// The search field of the page in front, with the filters at its end.
private struct BarField: View {
    let key: BarKey, text: String, filters: Int?, live: Bool
    let bar: BarState
    @FocusState private var focus: Bool

    var body: some View {
        HStack(spacing: 0) {
            SearchField(text: Binding { text } set: { bar.typed($0, for: key) }, focus: $focus)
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
        .onChange(of: focus) { if live { bar.typing = focus } }
        .onChange(of: bar.typing) { if live, focus != bar.typing { focus = bar.typing } }
        .task {
            guard live, bar.typing else { return }
            focus = true
            // the page opened with its keyboard; if that didn't work, the bar goes back down
            if (try? await Task.sleep(for: .milliseconds(500))) != nil, live { bar.typing = focus }
        }
    }
}
