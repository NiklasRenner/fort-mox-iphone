import Foundation

// How the bar flows from one shape into the next, in numbers only: FlowBar.swift draws them. The movement is as designed (version 0.9): a
// change here is a change of the design.

/// The bar in numbers, so that any two bars can flow into each other. All from the left end of the row, which is 60 high.
struct BarShape: Equatable {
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

    enum Middle { case nothing, search, place }

    static let row = 60.0, gap = 10.0

    /// `place` is how wide the words of `.place` are.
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
        case .search: (n[3], n[4]) = (end, total - end - (adds ? end : 0))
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

func clamp(_ value: Double) -> Double { min(1, max(0, value)) }

/// How the middle gets from one shape to the next. They only differ on the way, so this may change while nothing moves.
enum BarWay: Equatable {
    case straight
    /// To the tab with the field: that rises out of the tab as a drop, comes loose and spreads.
    case rise(from: Int)
    /// To a tab without it: the field draws together, and then sinks into that tab as a drop.
    case sink(into: Int)
    /// From the field above the tabs to a page: it draws together first and then comes down, clear of the left part.
    case arc

    /// `tab`: which tab a first page belongs to; nil for a page on top of one. `field`: the bar has its field above the tabs now.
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
        case .straight, .arc: nil
        }
    }
}

/// Where the parts of the bar are, for one shape on its way.
struct BarParts {
    let shape: BarShape, way: BarWay
    /// The bar goes to, or is at, a tab's first page.
    let tabs: Bool
    let total: Double, tabCount: Int

    /// Closes faster than the rest moves, so that the middle comes loose from it on the way and not at the very end.
    var left: CGRect {
        CGRect(x: 0, y: 0, width: 60 + (total - 130) * pow(max(0, shape.tabs), way == .arc ? 4 : 3) + 50 * min(0, shape.tabs), height: 60)
    }
    var middle: CGRect {
        var (x, width, height, up) = (shape.x, shape.width, shape.height, shape.up)
        switch way {
        case .straight: break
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
        case .arc: 0
        }
    }
    /// The middle is somewhere else than hidden under the left part.
    var apart: Double {
        if way.drop != nil, tabs { return clamp(shape.up / 4) }
        let middle = middle, sides: Double = abs(middle.minX) + abs(middle.width - left.width)
        let heights: Double = abs(middle.minY) + abs(60 - middle.height)
        return clamp((sides + heights) / 8)
    }
    /// How much shows of what is in the middle: only once that has come out from under the left part. `page`: it is that of a page on a tab.
    func room(page: Bool, typing: Bool) -> Double {
        page ? clamp(1.8 - 2.6 * shape.tabs) : typing ? 1 : way.drop != nil ? clamp((middle.width / total - 0.6) / 0.3) : clamp(shape.up / 35 - 1)
    }
}

extension BarShape {
    /// Near enough to a shape where all ways meet: another way may begin.
    var resting: Bool { abs(tabs - 0.5) > 0.47 && abs(up - 35) > 30 }
}
