import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The part of SVG that icons and Scryfall's mana symbols use: filled paths and circles.
struct Drawing: Sendable {
    struct Point: Equatable, Sendable { var x = 0.0, y = 0.0 }
    enum Step: Sendable {
        case move(Point), line(Point), curve(Point, Point, to: Point), close
    }
    struct Shape: Sendable {
        var steps: [Step]
        /// RGB
        var color: UInt32
        var evenOdd: Bool
    }
    private(set) var shapes: [Shape] = []
    private(set) var width = 100.0, height = 100.0

    /// A symbol's file; nil when it can't be read.
    init?(svg: Data) {
        let reader = Reader(), parser = XMLParser(data: svg)
        parser.delegate = reader
        guard parser.parse(), !reader.shapes.isEmpty else { return nil }
        (shapes, width, height) = (reader.shapes, reader.width, reader.height)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        private struct Look { var fill: String? = "#000", evenOdd = false, dx = 0.0, dy = 0.0 }
        private var looks = [Look()]
        var shapes: [Shape] = [], width = 100.0, height = 100.0

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            if let box = attributes["viewBox"]?.split(separator: " ").compactMap({ Double($0) }), box.count == 4, box[2] > 0, box[3] > 0 { (width, height) = (box[2], box[3]) }
            var look = looks.last!
            if let fill = attributes["fill"] { look.fill = fill == "none" ? nil : fill }
            if let rule = attributes["fill-rule"] { look.evenOdd = rule == "evenodd" }
            if let moved = attributes["transform"]?.split(whereSeparator: { "( ,)".contains($0) }), moved.first == "translate" {
                look.dx += moved.count > 1 ? Double(moved[1]) ?? 0 : 0
                look.dy += moved.count > 2 ? Double(moved[2]) ?? 0 : 0
            }
            looks.append(look)
            guard let fill = look.fill else { return }
            var steps: [Step] = []
            if name == "path", let path = attributes["d"] { steps = Drawing.steps(path) }
            if name == "circle", let x = Double(attributes["cx"] ?? "0"), let y = Double(attributes["cy"] ?? "0"), let r = Double(attributes["r"] ?? "") {
                steps = Drawing.steps("M\(x - r) \(y)a\(r) \(r) 0 1 0 \(2 * r) 0a\(r) \(r) 0 1 0 \(-2 * r) 0z")
            }
            if look.dx != 0 || look.dy != 0 { steps = steps.map { $0.moved(look.dx, look.dy) } }
            if !steps.isEmpty { shapes.append(Shape(steps: steps, color: Self.color(fill), evenOdd: look.evenOdd)) }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { looks.removeLast() }

        private static func color(_ text: String) -> UInt32 {
            let digits = text.dropFirst()
            return UInt32(digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits), radix: 16) ?? 0
        }
    }

    // MARK: paths

    /// A path's "d".
    static func steps(_ path: String) -> [Step] {
        var text = Scanner(path), steps: [Step] = []
        var at = Point(), start = Point(), command: UInt8 = 0
        /// The last curve's second handle, for the commands that go on from it.
        var handle: (point: Point, cubic: Bool)?
        while let next = text.command(after: command) {
            command = next
            let relative = command >= 97, kind = relative ? command - 32 : command
            func point(_ x: Double, _ y: Double) -> Point { relative ? Point(x: at.x + x, y: at.y + y) : Point(x: x, y: y) }
            func read() -> Point? { text.number().flatMap { x in text.number().map { point(x, $0) } } }
            var newHandle: (Point, Bool)?
            switch kind {
            case UInt8(ascii: "Z"):
                steps.append(.close)
                at = start
            case UInt8(ascii: "M"):
                guard let to = read() else { return steps }
                (at, start) = (to, to)
                steps.append(.move(to))
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")  // more points after it are lines
            case UInt8(ascii: "L"):
                guard let to = read() else { return steps }
                at = to
                steps.append(.line(to))
            case UInt8(ascii: "H"), UInt8(ascii: "V"):
                guard let value = text.number() else { return steps }
                if kind == UInt8(ascii: "H") { at.x = relative ? at.x + value : value } else { at.y = relative ? at.y + value : value }
                steps.append(.line(at))
            case UInt8(ascii: "C"), UInt8(ascii: "S"):
                let first = kind == UInt8(ascii: "C") ? read() : handle.flatMap { $0.cubic ? mirrored($0.point, at) : nil } ?? at
                guard let first, let second = read(), let to = read() else { return steps }
                steps.append(.curve(first, second, to: to))
                (at, newHandle) = (to, (second, true))
            case UInt8(ascii: "Q"), UInt8(ascii: "T"):
                let middle = kind == UInt8(ascii: "Q") ? read() : handle.flatMap { $0.cubic ? nil : mirrored($0.point, at) } ?? at
                guard let middle, let to = read() else { return steps }
                steps.append(.curve(between(at, middle, 2 / 3), between(to, middle, 2 / 3), to: to))
                (at, newHandle) = (to, (middle, false))
            case UInt8(ascii: "A"):
                guard let rx = text.number(), let ry = text.number(), let turn = text.number(), let large = text.flag(), let sweep = text.flag(), let to = read() else { return steps }
                steps += arc(from: at, to: to, rx: abs(rx), ry: abs(ry), turn: turn * .pi / 180, large: large, sweep: sweep)
                at = to
            default: return steps
            }
            handle = newHandle.map { ($0.0, $0.1) }
        }
        return steps
    }

    private static func mirrored(_ p: Point, _ middle: Point) -> Point { Point(x: 2 * middle.x - p.x, y: 2 * middle.y - p.y) }
    private static func between(_ a: Point, _ b: Point, _ part: Double) -> Point { Point(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part) }

    /// As curves of at most a quarter turn; the formulas are SVG's own (implementation notes, B.2.4).
    private static func arc(from a: Point, to b: Point, rx: Double, ry: Double, turn: Double, large: Bool, sweep: Bool) -> [Step] {
        guard a != b else { return [] }
        guard rx > 0, ry > 0 else { return [.line(b)] }
        let (sinT, cosT) = (sin(turn), cos(turn))
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x = cosT * dx + sinT * dy, y = cosT * dy - sinT * dx
        let grow = max(1, sqrt(x * x / (rx * rx) + y * y / (ry * ry))), rx = rx * grow, ry = ry * grow
        let below = rx * rx * y * y + ry * ry * x * x
        let k = (large == sweep ? -1.0 : 1.0) * sqrt(max(0, (rx * rx * ry * ry - below) / below))
        let cx = k * rx * y / ry, cy = -k * ry * x / rx
        let center = Point(x: cosT * cx - sinT * cy + (a.x + b.x) / 2, y: sinT * cx + cosT * cy + (a.y + b.y) / 2)
        let from = atan2((y - cy) / ry, (x - cx) / rx)
        var angle = atan2((-y - cy) / ry, (-x - cx) / rx) - from
        if sweep, angle < 0 { angle += 2 * .pi }
        if !sweep, angle > 0 { angle -= 2 * .pi }
        func point(_ u: Double, _ v: Double) -> Point { Point(x: center.x + cosT * rx * u - sinT * ry * v, y: center.y + sinT * rx * u + cosT * ry * v) }
        let parts = max(1, Int((abs(angle) / (.pi / 2)).rounded(.up))), step = angle / Double(parts), reach = 4 / 3 * tan(step / 4)
        return (0..<parts).map { i in
            let p = from + Double(i) * step, q = p + step
            return .curve(point(cos(p) - reach * sin(p), sin(p) + reach * cos(p)), point(cos(q) + reach * sin(q), sin(q) - reach * cos(q)),
                          to: i == parts - 1 ? b : point(cos(q), sin(q)))
        }
    }

    /// Numbers may follow each other without a space: "1.5.5-2", and flags even without anything: "a1 1 0 01.5 2".
    private struct Scanner {
        private let text: [UInt8]
        private var i = 0
        init(_ path: String) { text = Array(path.utf8) }

        private mutating func skip() { while i < text.count, text[i] <= 32 || text[i] == UInt8(ascii: ",") { i += 1 } }

        /// The next command, or the same one again when only numbers follow.
        mutating func command(after last: UInt8) -> UInt8? {
            skip()
            guard i < text.count else { return nil }
            let c = text[i]
            guard (65...90).contains(c) || (97...122).contains(c) else { return last == 0 || last | 32 == UInt8(ascii: "z") ? nil : last }
            i += 1
            return c
        }

        mutating func flag() -> Bool? {
            skip()
            guard i < text.count, text[i] == 48 || text[i] == 49 else { return nil }
            i += 1
            return text[i - 1] == 49
        }

        mutating func number() -> Double? {
            skip()
            let start = i
            var dot = false
            if i < text.count, text[i] == UInt8(ascii: "-") || text[i] == UInt8(ascii: "+") { i += 1 }
            while i < text.count {
                let c = text[i]
                if c == UInt8(ascii: "."), !dot { dot = true } else if c | 32 == UInt8(ascii: "e"), i > start {
                    if i + 1 < text.count, text[i + 1] == UInt8(ascii: "-") { i += 1 }
                } else if !(48...57).contains(c) { break }
                i += 1
            }
            return Double(String(decoding: text[start..<i], as: UTF8.self))
        }
    }
}

private extension Drawing.Step {
    func moved(_ dx: Double, _ dy: Double) -> Self {
        func m(_ p: Drawing.Point) -> Drawing.Point { .init(x: p.x + dx, y: p.y + dy) }
        return switch self {
        case .move(let p): .move(m(p))
        case .line(let p): .line(m(p))
        case .curve(let a, let b, let to): .curve(m(a), m(b), to: m(to))
        case .close: .close
        }
    }
}
