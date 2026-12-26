import SwiftUI

/// A price or value on a day.
struct ChartPoint: Equatable {
    /// yyyy-MM-dd
    let day: String
    let cents: Int
    /// There was no price that day; it lies on the line between its neighbours.
    var estimated = false
}

enum ChartRange: Int, CaseIterable {
    case month = 30, quarter = 90, year = 365, all = 0
    var name: String {
        switch self {
        case .month: "30d"
        case .quarter: "90d"
        case .year: "1y"
        case .all: "All"
        }
    }
    /// Points come one a day.
    func of(_ points: [ChartPoint]) -> [ChartPoint] { self == .all ? points : Array(points.suffix(rawValue + 1)) }
}

/// A line over the whole width of the screen. Drag along it to read a day.
struct PriceChart: View {
    let points: [ChartPoint]
    var height: CGFloat = 192
    /// A dashed line, e.g. for what you paid.
    var paid: Int?
    var color = Color.ember
    /// The day under your finger, as its place in `points`.
    @Binding var at: Int?

    var body: some View {
        GeometryReader { box in
            let shape = Geometry(points: points, paid: paid, size: box.size)
            ZStack(alignment: .topLeading) {
                shape.area.fill(LinearGradient(colors: [color.opacity(0.26), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                if let paid { paidLine(paid, y: shape.y(paid), width: box.size.width) }
                shape.line.stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                marker(shape)
                words(shape)
            }
            .contentShape(.rect)
            .gesture(SidewaysDrag { x in at = shape.nearest(x) } ended: { at = nil })
        }
        .frame(height: height)
        .sensoryFeedback(.selection, trigger: at) { $1 != nil }
        .accessibilityElement()
        .accessibilityLabel("Price over time")
        .accessibilityValue(points.last.map { "\(Format.money($0.cents)) on \(Format.day($0.day)), between \(Format.money(points.map(\.cents).min())) and \(Format.money(points.map(\.cents).max()))" } ?? "")
    }

    @ViewBuilder private func marker(_ shape: Geometry) -> some View {
        let i = at.map { min($0, points.count - 1) } ?? points.count - 1
        if points.indices.contains(i) {
            let spot = CGPoint(x: shape.x(i), y: shape.y(points[i].cents))
            if at != nil { Color.ink.opacity(0.6).frame(width: 1, height: height - 38).position(x: spot.x, y: 14 + (height - 38) / 2) }
            Circle().fill(color).stroke(Color.ground, lineWidth: 2).frame(width: 9, height: 9).position(spot)
        }
    }

    private func paidLine(_ cents: Int, y: CGFloat, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: width, y: y)) }.stroke(Color.quiet, style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
            Text("You paid \(Format.money(cents))").offset(x: Screen.margin, y: y - 19)
        }
        .font(.geist(12)).foregroundStyle(Color.quiet)
    }

    private func words(_ shape: Geometry) -> some View {
        VStack(spacing: 4) {
            Text(Format.money(points.map(\.cents).max())).frame(maxWidth: .infinity, alignment: .trailing)
            Spacer()
            if paid == nil { Text(Format.money(points.map(\.cents).min())).frame(maxWidth: .infinity, alignment: .leading) }
            HStack {
                if let first = points.first, let last = points.last {
                    Text(Format.day(first.day, year: false))
                    Spacer()
                    if points.count > 2 { Text(Format.day(points[points.count / 2].day, year: false)) }
                    Spacer()
                    Text(Format.day(last.day, year: false))
                }
            }
        }
        .font(.geist(12)).monospacedDigit().foregroundStyle(Color.quiet).padding(.horizontal, Screen.margin).padding(.bottom, 2)
    }

    /// Where everything lies.
    private struct Geometry {
        let points: [ChartPoint], size: CGSize
        private let low: Int, high: Int, below: CGFloat
        private static let above: CGFloat = 26, right = Screen.margin + 5  // the last dot ends where the words do

        init(points: [ChartPoint], paid: Int?, size: CGSize) {
            (self.points, self.size) = (points, size)
            let all = points.map(\.cents) + (paid.map { [$0] } ?? [])
            (low, high) = (all.min() ?? 0, all.max() ?? 0)
            below = paid == nil ? 48 : 30
        }

        func y(_ cents: Int) -> CGFloat {
            let part = high == low ? 0.5 : CGFloat(cents - low) / CGFloat(high - low)
            return Self.above + (size.height - Self.above - below) * (1 - part)
        }
        func x(_ i: Int) -> CGFloat { points.count < 2 ? size.width - Self.right : CGFloat(i) * (size.width - Self.right) / CGFloat(points.count - 1) }
        func nearest(_ x: CGFloat) -> Int { max(0, min(points.count - 1, Int((x / max(1, size.width - Self.right) * CGFloat(points.count - 1)).rounded()))) }

        var line: Path {
            Path { path in
                for (i, point) in points.enumerated() {
                    let spot = CGPoint(x: x(i), y: y(point.cents))
                    if i == 0 { path.move(to: spot) } else { path.addLine(to: spot) }
                }
            }
        }
        var area: Path {
            guard points.count > 1 else { return Path() }
            var path = line
            path.addLine(to: CGPoint(x: x(points.count - 1), y: size.height))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            path.closeSubpath()
            return path
        }
    }
}

struct RangePicker: View {
    @Binding var range: ChartRange

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ChartRange.allCases, id: \.self) { option in
                Button { range = option } label: {
                    Text(option.name).font(.geist(14, .medium)).padding(.horizontal, 14).padding(.vertical, 6)
                        .background(option == range ? Color.chosen : .clear, in: .capsule)
                        .frame(maxWidth: .infinity).frame(height: 44).contentShape(.rect)
                }
                .accessibilityAddTraits(option == range ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8).padding(.top, 10)
    }
}

/// A drag that only counts when it goes sideways, so that the page still scrolls when you start on it.
private struct SidewaysDrag: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void
    let ended: () -> Void

    init(_ moved: @escaping (CGFloat) -> Void, ended: @escaping () -> Void) { (self.moved, self.ended) = (moved, ended) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let speed = (recognizer as? UIPanGestureRecognizer)?.velocity(in: recognizer.view) else { return true }
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: moved(context.converter.localLocation.x)
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}
