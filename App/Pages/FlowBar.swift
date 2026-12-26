import SwiftUI

// The bar under the pages is one thing that stays where it is while pages come and go, and flows from one shape into the
// next. A page only says what its bar holds (.pageBar); everything here is drawn from the numbers in BarShape.

/// What the bar of a page holds. A tab's first page also has the tabs, any other one the button back.
struct BarLook: Equatable {
    enum Middle: Equatable {
        case nothing
        /// `filters`: how many are on; nil when the page has none.
        case search(String, filters: Int?)
        /// Where you are in a row of cards: "Your search", "28 of 120".
        case place(String, String)

        /// Nothing when there are no other cards to go to.
        static func among(_ list: CardList?, at index: Int?) -> Self {
            guard let list, list.tiles.count > 1, let index else { return .nothing }
            return .place(list.name, "\(Format.count(index + 1)) of \(Format.count(list.tiles.count))")
        }
    }
    var middle = Middle.nothing
    /// There is a + at the right.
    var adds = false
    /// The page shows a bar of its own instead: you are selecting.
    var away = false

    /// Until the page has said it itself.
    init(_ route: Route?) {
        switch route {
        case nil: break
        case .card(let id, let foil, let list): (middle, adds) = (.among(list, at: list?.place(of: id, foil: foil)), true)
        case .deck: (middle, adds) = (.search("", filters: nil), true)
        case .cards, .place: (middle, adds) = (.search("", filters: 0), true)
        case .adding: middle = .search("", filters: 0)
        }
    }
    init(_ middle: Middle = .nothing, adds: Bool = false, away: Bool = false) { (self.middle, self.adds, self.away) = (middle, adds, away) }

    var search: (text: String, filters: Int?)? { if case .search(let text, let filters) = middle { (text, filters) } else { nil } }
}

/// The bar of a page, with what its parts do.
struct PageBar {
    var look: BarLook
    var onType: (String) -> Void = { _ in }
    var onFilter: () -> Void = {}
    var onAdd: () -> Void = {}
}

/// Whose bar it is: the last page on a tab.
struct BarKey: Hashable {
    let tab: Tab, route: Route?
}

extension EnvironmentValues {
    @Entry var barKey = BarKey(tab: .home, route: nil)
}

extension View {
    /// What the bar holds while this page is in front.
    func pageBar(_ look: BarLook, text: Binding<String>? = nil, onFilter: @escaping () -> Void = {}, onAdd: @escaping () -> Void = {}) -> some View {
        modifier(Says(bar: PageBar(look: look, onType: { text?.wrappedValue = $0 }, onFilter: onFilter, onAdd: onAdd)))
    }
}

private struct Says: ViewModifier {
    let bar: PageBar
    @Environment(\.barKey) private var key
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        content
            .onChange(of: bar.look, initial: true) { navigator.say(bar, for: key) }
            .onAppear { navigator.say(bar, for: key) }  // when the page over it goes, that may have been the same one
    }
}

// MARK: the shape

/// The bar in numbers, so that any two bars can flow into each other. All from the left end of the row, which is 60 high.
struct BarShape: VectorArithmetic {
    private var n: SIMD8<Double>

    /// 1: the left part is as wide as the tabs; 0: it is the round button back.
    var tabs: Double { n[0] }
    /// 1: there is a round button at the right.
    var button: Double { n[1] }
    /// What that button shows: 0 the scanner, 1 a +.
    var plus: Double { n[2] }
    /// The part in the middle. When there is none it hides exactly under the left part.
    var x: Double { n[3] }
    var width: Double { n[4] }
    var height: Double { n[5] }
    /// How far the middle floats above the row.
    var up: Double { n[6] }
    /// How high the page fades out under the bar.
    var fade: Double { n[7] }

    static let row = 60.0, gap = 10.0

    /// `place` is how wide the words of `.place` are.
    init(_ look: BarLook, tabs: Bool, typing: Bool, total: Double, place: Double) {
        let end = Self.row + Self.gap  // a round button and the gap beside it
        n = .zero
        n[0] = tabs ? 1 : 0
        n[1] = tabs || look.adds ? 1 : 0
        n[2] = tabs ? 0 : 1
        (n[4], n[5], n[7]) = (tabs ? total - end : Self.row, Self.row, tabs ? 120 : 130)
        switch look.middle {
        case .nothing: break
        case .search where tabs: (n[4], n[6], n[7]) = (total, typing ? 0 : 70, 200)
        case .search: (n[3], n[4]) = (end, total - end - (look.adds ? end : 0))
        case .place: (n[3], n[4], n[5]) = ((total - place) / 2, place, 48)
        }
    }

    private init(_ n: SIMD8<Double>) { self.n = n }
    static let zero = BarShape(.zero)
    static func + (a: Self, b: Self) -> Self { Self(a.n + b.n) }
    static func - (a: Self, b: Self) -> Self { Self(a.n - b.n) }
    mutating func scale(by factor: Double) { n *= factor }
    var magnitudeSquared: Double { (n * n).sum() }
    func toward(_ other: Self, _ part: Double) -> Self { Self(n + (other.n - n) * part) }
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

private func clamp(_ value: Double) -> Double { min(1, max(0, value)) }

// MARK: the bar

/// The bar over all pages. It follows the page in front, and your finger while you swipe back.
struct FlowBar: View {
    let navigator: Navigator
    let onScan: () -> Void
    @State private var place = 120.0
    @Environment(\.screen) private var screen
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let under = navigator.barBehind, front = navigator.swipe == .leaving ? under : navigator.barInFront
        let part = navigator.swipe?.part, look = navigator.look(front), typing = navigator.typing
        let total = Double(screen.width - 2 * Screen.margin)
        let shape = { (key: BarKey) in BarShape(navigator.look(key), tabs: key.route == nil, typing: typing, total: total, place: place) }
        let now = part.map { shape(front).toward(shape(under), still ? $0.rounded() : $0) } ?? shape(front)
        let pieces = part.map { [Piece(key: front, look: look, shown: clamp(1 - 2.2 * $0)), Piece(key: under, look: navigator.look(under), shown: clamp(2.2 * $0 - 1.2))] } ?? [Piece(key: front, look: look, shown: 1)]

        // the field back into the tabs is two moves after each other, which take longer
        let motion = navigator.switched && look.search == nil ? Patient(spring: Spring(duration: 0.65, bounce: 0.24)) : Patient()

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
    /// How the middle gets from one shape to the next. They only differ on the way, so this may change while nothing moves.
    private enum Way {
        case straight
        /// To the tab with the field: that rises out of the tab as a drop, comes loose and spreads.
        case rise
        /// To a tab without it: the field draws together, and then sinks into that tab as a drop.
        case sink
        /// From the field above the tabs to a page: it draws together first and then comes down, clear of the left part.
        case arc
    }

    var shape: BarShape
    let total: Double
    let pieces: [Piece]
    let front: BarKey, look: BarLook
    let typing: Bool, swiping: Bool
    let navigator: Navigator
    let onScan: () -> Void
    @State private var way = Way.straight
    /// The tab a drop comes out of or goes into.
    @State private var source = Tab.home
    @Binding var place: Double
    /// The first drawing of the necks takes the phone a good while, so that is done when the app starts, where you can't see it.
    @State private var warm = false
    @Environment(\.screen) private var screen

    var animatableData: BarShape {
        get { shape }
        set { shape = newValue }
    }

    private var tabs: Bool { front.route == nil }
    /// Closes faster than the rest moves, so that the middle comes loose from it on the way and not at the very end.
    private var left: CGRect {
        CGRect(x: 0, y: 0, width: 60 + (total - 130) * pow(max(0, shape.tabs), way == .arc ? 4 : 3) + 50 * min(0, shape.tabs), height: 60)
    }
    private var middle: CGRect {
        var (x, width, height, up) = (shape.x, shape.width, shape.height, shape.up)
        switch way {
        case .straight: break
        case .arc:
            let part = clamp(1 - shape.tabs), end = (total - x - width) * (2 - part)
            x *= 2 - part
            width = total - x - end
            if up > 0 { up *= 1 + part }
        case .rise, .sink:
            // all of it on the tabs, less as they go
            let part = clamp(spread), much = clamp(shape.tabs)
            let tab = (total - 78) / Double(Tab.allCases.count), from = 4 + tab * (Double(Tab.allCases.firstIndex(of: source) ?? 0) + 0.5)
            let size = 64 + (width - 64) * open, center = from + (x + width / 2 - from) * open
            x += (center - size / 2 - x) * much
            width += (size - width) * much
            height += (56 + 4 * open - height) * much
            // on its way down it stays up until it has drawn together
            let float = way == .rise ? up * (1 + 1.8 * (1 - part)) : 70 * (1 - pow(1 - part, 5)) + 30 * part * (1 - part) + max(0, up - 70)
            up += (float - up) * much
        }
        return CGRect(x: x, y: (60 - height) / 2 - up, width: max(40, width), height: height)
    }
    /// Between two tabs: 0 without a field, 1 with it.
    private var spread: Double { (shape.width - (total - 70)) / 70 }
    /// Between two tabs: 0 while the field is a drop, 1 when it is as wide as it gets.
    private var open: Double {
        let start = way == .rise ? 0.5 : 0.2, wide = clamp((spread - start) / (1 - start))
        return wide * wide * (3 - 2 * wide)
    }
    /// 0 at rest, 1 half-way: how much the parts stick together.
    private var sticky: Double {
        switch way {
        case .straight: clamp(4 * shape.tabs * (1 - shape.tabs))
        case .rise: clamp(5 * spread * (1 - spread))
        case .sink: clamp(5 * spread * (1 - spread)) * (1 - open)
        case .arc: 0
        }
    }
    /// The middle is somewhere else than hidden under the left part.
    private var apart: Double { (way == .rise || way == .sink) && tabs ? clamp(shape.up / 4) : clamp((abs(middle.minX) + abs(middle.width - left.width) + abs(middle.minY) + abs(60 - middle.height)) / 8) }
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
            guard resting else { return }  // half-way it goes on, or back, the way it came
            source = new.tab
            way = new.route != nil ? (old.route == nil && shape.up > 0 ? .arc : .straight) : old.route == nil ? (shape.up > 0 ? .sink : .rise) : .straight
        }
        .onChange(of: swiping) { if swiping, resting { way = .straight } }
    }

    /// Near enough to a shape where all ways meet.
    private var resting: Bool { abs(shape.tabs - 0.5) > 0.47 && abs(shape.up - 35) > 30 }

    private var row: some View {
        ZStack(alignment: .topLeading) {
            blob(middle).opacity(apart)
            blob(left).modifier(Gone(hidden: hidden))
            if sticky > 0.02 || !warm { necks.opacity(warm ? 1 : 0.02) }
            // what is on its way out no longer follows the middle, so it is cut off here
            contents.frame(width: total, height: 60, alignment: .topLeading).mask { Blob(box: middle) }
            tabRow.modifier(Gone(hidden: hidden))
            back
            button.modifier(Gone(hidden: hidden))
        }
        .frame(width: total, height: 60, alignment: .topLeading)
    }

    private func blob(_ box: CGRect) -> some View {
        Blob(box: box).fill(Color.floating).strokeBorder(Color.hairline.opacity(1 - sticky)).shadow(color: .black.opacity(0.45), radius: 12, y: 8)
    }

    /// Two drops that are blurred and then cut off at half their strength grow a neck where they are close.
    private var necks: some View {
        let room = CGSize(width: 40, height: 110)
        return Canvas { canvas, _ in
            canvas.translateBy(x: room.width, y: room.height)
            canvas.addFilter(.alphaThreshold(min: 0.5, color: Color(hex: 0x251D18)))
            canvas.addFilter(.blur(radius: warm ? 11 * sticky : 8))
            canvas.drawLayer { drops in
                for box in [left, middle] { drops.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(.black)) }
            }
        }
        .frame(width: total + 2 * room.width, height: 60 + 2 * room.height).offset(x: -room.width, y: -room.height).allowsHitTesting(false)
    }

    // MARK: what is on it

    private var contents: some View {
        ZStack(alignment: .topLeading) {
            ForEach(pieces) { piece in
                Group {
                    switch piece.look.middle {
                    case .nothing: EmptyView()
                    case .search(let text, let filters): BarField(key: piece.key, text: text, filters: filters, live: piece.key == front, navigator: navigator)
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
                .opacity(piece.shown * room(for: piece))
                .allowsHitTesting(piece.key == front).accessibilityHidden(piece.key != front || look.away)
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.06)), removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
        }
    }

    /// What is in the middle only shows once that has come out from under the left part.
    private func room(for piece: Piece) -> Double {
        piece.key.route != nil ? clamp(1.8 - 2.6 * shape.tabs) : typing ? 1 : way == .rise || way == .sink ? clamp((middle.width / total - 0.6) / 0.3) : clamp(shape.up / 35 - 1)
    }

    private var tabRow: some View {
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
        .frame(width: max(left.width, (total - 70) * 0.55), height: 60).frame(width: left.width, alignment: .leading).clipShape(.capsule)
        .opacity(clamp(2.4 * shape.tabs - 1.4))
        .allowsHitTesting(tabs)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isTabBar).accessibilityHidden(noTabs)
    }

    private var back: some View {
        let shown = clamp(1 - 2.4 * shape.tabs)
        return Button { navigator.back() } label: {
            Icon.back.view(23, line: 2).scaleEffect(0.6 + 0.4 * shown).frame(width: 60, height: 60).contentShape(.circle)
        }
        .frame(width: left.width, height: 60)
        .opacity(shown).allowsHitTesting(!tabs).accessibilityLabel("Back").accessibilityHidden(noBack)
    }

    private var button: some View {
        let turn = clamp(shape.plus), size = max(0.001, shape.button)
        return Button { if tabs { onScan() } else { navigator.bars[front]?.onAdd() } } label: {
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
    let navigator: Navigator
    @FocusState private var focus: Bool

    var body: some View {
        HStack(spacing: 0) {
            SearchField(text: Binding { text } set: { navigator.typed($0, for: key) }, focus: $focus)
            if let filters {
                Button {
                    navigator.typing = false
                    navigator.bars[key]?.onFilter()
                } label: {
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
        .onChange(of: focus) { if live { navigator.typing = focus } }
        .onChange(of: navigator.typing) { if live, focus != navigator.typing { focus = navigator.typing } }
        .task {
            guard live, navigator.typing else { return }
            focus = true
            // the page opened with its keyboard; if that didn't work, the bar goes back down
            if (try? await Task.sleep(for: .milliseconds(500))) != nil, live { navigator.typing = focus }
        }
    }
}

// MARK: swiping back

/// Hears how far a page has been swiped away. iOS moves the page; this only lets the bar go along with it.
@MainActor
final class BackSwipe: NSObject {
    static let shared = BackSwipe()
    weak var navigator: Navigator?
    private weak var watched: AnyObject?

    @objc func swiped(_ finger: UIGestureRecognizer) {
        guard let navigator, let finger = finger as? UIPanGestureRecognizer, let view = finger.view, let pages = view.next as? UINavigationController else { return }
        // without one, no page is moving; the bar then simply changes once the page has gone
        guard navigator.barInFront.route != nil, let moving = pages.transitionCoordinator else {
            if finger.state != .began, finger.state != .changed, navigator.swipe != .leaving { navigator.swipe = nil }
            return
        }
        if watched !== moving {
            watched = moving
            moving.notifyWhenInteractionChanges { [weak navigator] now in navigator?.swipe = now.isCancelled ? nil : .leaving }
            _ = moving.animate(alongsideTransition: nil) { [weak self, weak navigator] end in
                self?.watched = nil
                if end.isCancelled {
                    navigator?.swipe = nil
                    return
                }
                // the path says it too, now or in a moment, and that ends it (Navigator.paths); this is only in case it never does
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    if self?.watched == nil { navigator?.swipe = nil }
                }
            }
        }
        if finger.state == .began || finger.state == .changed, navigator.swipe != .leaving { navigator.swipe = .dragging(clamp(finger.translation(in: view).x / view.bounds.width)) }
    }
}

/// Swiping back from the edge also works without Apple's bar at the top.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
        interactivePopGestureRecognizer?.addTarget(BackSwipe.shared, action: #selector(BackSwipe.swiped))
        if #available(iOS 26, *) { interactiveContentPopGestureRecognizer?.addTarget(BackSwipe.shared, action: #selector(BackSwipe.swiped)) }
    }

    public func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}
