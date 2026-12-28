import Foundation

// How the bar flows from one shape into the next, in numbers only: FlowBar.swift draws them. The movement is as designed (version 0.9): a
// change here is a change of the design.

/// The bar in numbers, so that any two bars can flow into each other. All from the left end of the row, which is 60 high.
struct BarShape: Equatable {
    private var n: SIMD16<Double>

    /// 1: the left part is as wide as the tabs; 0: it is the round button back.
    var tabs: Double { n[0] }
    /// 1: there is a round button at the right.
    var button: Double { n[1] }
    /// What that button shows: 0 the scanner, 1 a +, -1 "Add 7", for which it is wider.
    var plus: Double { n[2] }
    /// The part in the middle. When there is none it hides exactly under the left part.
    var x: Double { n[3] }
    var width: Double { n[4] }
    var height: Double { n[5] }
    /// How far the middle floats above the row.
    var up: Double { n[6] }
    /// How high the page fades out under the bar.
    var fade: Double { n[7] }
    /// 1: the button at the right lies over the whole row, as the button of the window with the filters.
    var wide: Double { n[8] }
    /// 1: you type on a page without tabs, and the field lies over the whole row.
    var over: Double { n[9] }

    enum Middle: Equatable {
        case nothing, search, place
        /// What you can do with the cards you selected, on a tab's first page or on one on top of that.
        case actions(onTab: Bool)
        /// The scanner, over all pages. `adds`: there are cards to add.
        case scanner(adds: Bool)
        /// The page of a scan session: the same, with a page under it.
        case session(adds: Bool)
        /// The window with the filters is open. `line`: the order of the cards is above its button, and not hidden behind it.
        case filters(line: Bool)
    }

    static let row = 60.0, gap = 10.0
    /// How wide the button is that adds what you scanned.
    static let addWidth = 104.0

    /// `tabs`: they show. `place`: how wide the words of `.place` are.
    init(_ middle: Middle, tabs: Bool, adds: Bool, typing: Bool, total: Double, place: Double) {
        let end = Self.row + Self.gap  // a round button and the gap beside it
        n = .zero
        n[0] = tabs ? 1 : 0
        n[1] = tabs || adds ? 1 : 0
        n[2] = tabs ? 0 : 1
        (n[4], n[5], n[7]) = (tabs ? total - end : Self.row, Self.row, tabs ? 120 : 130)
        switch middle {
        case .nothing: break
        case .search where tabs: (n[4], n[6], n[7]) = (total, typing ? 0 : 70, 200)
        case .search where typing: (n[1], n[4], n[9]) = (0, total, 1)
        case .search: (n[3], n[4]) = (end, total - end - (adds ? end : 0))
        case .place: (n[3], n[4], n[5]) = ((total - place) / 2, place, 48)
        // the button at the right goes as what it was, and the actions take its room
        case .actions(let onTab): (n[2], n[3], n[4], n[7]) = (onTab ? 0 : 1, end, total - end, 230)
        // over the camera and its list, so it stays low
        case .scanner(let adds): (n[1], n[2], n[3], n[4], n[7]) = (adds ? 1 : 0, -1, end, total - end - (adds ? Self.addWidth + Self.gap : 0), 96)
        case .filters(let line): (n[1], n[3], n[4], n[5], n[6], n[7], n[8]) = (1, 0, total, 46, line ? 66 : 0, 0, 1)
        case .session(let adds): (n[1], n[2], n[3], n[4]) = (adds ? 1 : 0, -1, end, total - end - (adds ? Self.addWidth + Self.gap : 0))
        }
    }

    private init(_ n: SIMD16<Double>) { self.n = n }
    static let zero = BarShape(.zero)
    static func + (a: Self, b: Self) -> Self { Self(a.n + b.n) }
    static func - (a: Self, b: Self) -> Self { Self(a.n - b.n) }
    /// 0 while the button at the right is round, 1 when there is room for "Add 7" on it. The bounce of the other two doesn't count.
    var words: Double { max(0, (-plus - 0.1) / 0.9) }
    mutating func scale(by factor: Double) { n *= factor }
    var magnitudeSquared: Double { (n * n).sum() }
    func toward(_ other: Self, _ part: Double) -> Self { Self(n + (other.n - n) * part) }
}

func clamp(_ value: Double) -> Double { min(1, max(0, value)) }

/// How the middle gets from one shape to the next. They only differ on the way, so this may change while nothing moves.
enum BarWay: Equatable {
    case straight
    /// To the tab with the field: that rises out of the tab as a drop, comes loose and spreads.
    case rise(from: Int)
    /// To a tab without it: the field draws together, and then sinks into that tab as a drop.
    case sink(into: Int)
    /// From the field above the tabs to a bar without tabs: it draws together first and then comes down, clear of the left part.
    case arc
    /// You begin or end typing. On a tab the field lies over the tabs and has taken them in, and they come out of it when it lifts off.
    /// On another page it does the same with the way back beside it.
    case lift
    /// The window with the filters opens or closes: the button at the right grows over the row, and the field becomes the line above it.
    case grow

    /// `old` and `new`: the tab whose first page it is; nil where the bar has no tabs. `field`: the bar has its field above the tabs now.
    init(from old: Int?, to new: Int?, field: Bool) {
        self = switch (old, new) {
        case (nil, _): .straight
        case (_?, nil): field ? .arc : .straight
        case (_?, let tab?): field ? .sink(into: tab) : .rise(from: tab)
        }
    }

    /// The tab a drop comes out of or goes into.
    var drop: Int? {
        switch self {
        case .rise(let tab), .sink(let tab): tab
        case .straight, .arc, .lift, .grow: nil
        }
    }
}

/// Where the parts of the bar are, for one shape on its way.
struct BarParts {
    let shape: BarShape, way: BarWay
    /// The bar goes to, or is at, one with tabs.
    let tabs: Bool
    let total: Double, tabCount: Int

    /// Closes faster than the rest moves, so that the middle comes loose from it on the way and not at the very end.
    var left: CGRect {
        CGRect(x: 0, y: 0, width: 60 + (total - 130) * pow(max(0, shape.tabs), way == .arc ? 4 : 3) + 50 * min(0, shape.tabs), height: 60)
    }
    var middle: CGRect {
        var (x, width, height, up) = (shape.x, shape.width, shape.height, shape.up)
        switch way {
        case .straight, .lift, .grow: break
        case .arc:
            let part = clamp(1 - shape.tabs), end = (total - x - width) * (2 - part)
            x *= 2 - part
            width = total - x - end
            if up > 0 { up *= 1 + part }
        case .rise(let drop), .sink(let drop):
            // all of it on the tabs, less as they go
            let part = clamp(spread), much = clamp(shape.tabs)
            let tab = (total - 78) / Double(tabCount), from = 4 + tab * (Double(drop) + 0.5)
            let size = 64 + (width - 64) * open, center = from + (x + width / 2 - from) * open
            x += (center - size / 2 - x) * much
            width += (size - width) * much
            height += (56 + 4 * open - height) * much
            // on its way down it stays up until it has drawn together
            let float = if case .rise = way { up * (1 + 1.8 * (1 - part)) } else { 70 * (1 - pow(1 - part, 5)) + 30 * part * (1 - part) + max(0, up - 70) }
            up += (float - up) * much
        }
        return CGRect(x: x, y: (60 - height) / 2 - up, width: max(40, width), height: height)
    }
    /// Between two tabs: 0 without a field, 1 with it.
    private var spread: Double { (shape.width - (total - 70)) / 70 }
    /// Between two tabs: 0 while the field is a drop, 1 when it is as wide as it gets.
    private var open: Double {
        let start = if case .rise = way { 0.5 } else { 0.2 }, wide = clamp((spread - start) / (1 - start))
        return wide * wide * (3 - 2 * wide)
    }
    /// 0 at rest, 1 half-way: how much the parts stick together.
    var sticky: Double {
        switch way {
        case .straight: clamp(4 * shape.tabs * (1 - shape.tabs))
        case .rise: clamp(5 * spread * (1 - spread))
        case .sink: clamp(5 * spread * (1 - spread)) * (1 - open)
        case .arc, .grow: 0
        case .lift: tabs ? clamp(5 * lifted * (1 - lifted)) : clamp(5 * shape.over * (1 - shape.over))
        }
    }
    /// 0 while the field lies over the tabs, 1 when it floats above them; the bounce goes past that.
    private var lifted: Double { shape.up / 70 }
    /// The tabs and the button beside them while they come out of the field; nil when the field has nothing to do with them.
    var comingOut: (blob: Double, icons: Double, size: Double)? {
        way == .lift && tabs ? (clamp(8 * lifted), clamp(2.5 * lifted - 1.4), max(0.001, 0.3 + 0.7 * lifted)) : nil
    }
    /// The middle is somewhere else than hidden under the left part.
    var apart: Double {
        // while you type the field isn't up, only wide
        if way.drop != nil, tabs { return clamp(max(shape.up / 4, 4 * spread)) }
        let middle = middle, sides: Double = abs(middle.minX) + abs(middle.width - left.width)
        let heights: Double = abs(middle.minY) + abs(60 - middle.height)
        return clamp((sides + heights) / 8)
    }
    /// The button at the right. It hardly bounces when it is wide: there is no room for that beside it.
    var button: Double {
        let wide = max(0, min(shape.wide, 1) + 0.2 * max(0, shape.wide - 1))
        return 60 + (BarShape.addWidth - 60) * shape.words + (total - 60) * wide
    }
    /// How much shows of the tabs or the way back while that button, or the field, comes over them.
    var beside: Double { clamp(1 - 2.2 * shape.wide) * clamp(1 - 2.2 * shape.over) }
    /// How much shows of what is in the middle: only once that has come out from under the left part. `tabs`: it belongs to a bar with tabs.
    func room(tabs: Bool, typing: Bool) -> Double {
        !tabs ? clamp(1.8 - 2.6 * shape.tabs) : typing || way == .lift || way == .grow ? 1 : way.drop != nil ? clamp((middle.width / total - 0.6) / 0.3) : clamp(shape.up / 35 - 1)
    }
}

extension BarShape {
    /// Near enough to a shape where all ways meet: another way may begin.
    var resting: Bool { abs(tabs - 0.5) > 0.47 && abs(up - 35) > 30 }
}
