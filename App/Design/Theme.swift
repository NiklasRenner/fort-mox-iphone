import SwiftUI

extension Color {
    /// Another colour on a sheet, which is lighter than a page: iOS calls what lies over a page elevated.
    init(hex: UInt32, opacity: Double, onSheet: UInt32) {
        let page = UIColor(Color(hex: hex, opacity: opacity)), sheet = UIColor(Color(hex: onSheet))
        self.init(uiColor: UIColor { $0.userInterfaceLevel == .elevated ? sheet : page })
    }

    init(hex: UInt32, opacity: Double = 1) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: opacity)
    }

    static let ground = Color(hex: 0x12100E), sheet = Color(hex: 0x211915)
    static let ink = Color(hex: 0xF5EBE0), quiet = Color(hex: 0xBCAB9B)
    /// Buttons, fields and the switch around its choices.
    static let button = Color(hex: 0x382A22, opacity: 0.94, onSheet: 0x4A382D), field = Color(hex: 0x241B16, opacity: 0.92, onSheet: 0x43332A), floating = Color(hex: 0x251D18, opacity: 0.97)
    static let chosen = Color(hex: 0x623921, opacity: 1, onSheet: 0x8A5230)
    /// The one thing to do here, and what is written on it.
    static let ember = Color(hex: 0xE08A4A), onEmber = Color(hex: 0x1B0F07)
    static let up = Color(hex: 0x6DBF85), down = Color(hex: 0xE98A73), foil = Color(hex: 0x9DB9E8)
    static let hairline = Color(hex: 0xFFE2C8, opacity: 0.1)
    /// Behind words and marks that lie on a picture.
    static let overPicture = Color(hex: 0x1B1410, opacity: 0.85)

    static func change(_ value: Double) -> Color { abs(value) < 0.05 ? .quiet : value > 0 ? .up : .down }
}

extension Font {
    enum Weight3: String { case regular = "Geist-Regular", medium = "Geist-Medium", semibold = "Geist-SemiBold" }
    static func geist(_ size: CGFloat, _ weight: Weight3 = .regular) -> Font { .custom(weight.rawValue, size: size, relativeTo: .body) }
    /// For names and titles.
    static func grenze(_ size: CGFloat) -> Font { .custom("Grenze-Medium", size: size, relativeTo: .title) }
}

extension View {
    /// A title in a row of buttons. The letters of Grenze lie low in their line, so without this they look lower than the buttons.
    func besideButtons(_ size: CGFloat) -> some View { font(.grenze(size)).offset(y: -size * 0.09) }
}

extension View {
    /// Of what floats over the pages.
    func floatingShadow() -> some View { shadow(color: .black.opacity(0.45), radius: 12, y: 8) }
}

/// The shape of a Magic card.
enum CardShape {
    static func height(_ width: CGFloat) -> CGFloat { (width * 88 / 63).rounded() }
    static func corner(_ width: CGFloat) -> CGFloat { width * 0.046 }
}

/// The screen the pages lie on.
struct Screen: Equatable {
    var width: CGFloat = 402, height: CGFloat = 874
    /// Room that the clock and the home bar take.
    var top: CGFloat = 59, bottom: CGFloat = 34
    static let margin: CGFloat = 16
    /// Between one field of a sheet and the next.
    static let fieldGap: CGFloat = 16
    /// What a page leaves free at its end for the floating bar.
    static let barRoom: CGFloat = 104
    /// From the bottom of the screen to the bar.
    var underBar: CGFloat { bottom - min(bottom - 10, 8) }
}

extension EnvironmentValues {
    @Entry var screen = Screen()
    /// Behind the choices and fields here.
    @Entry var field = Color.field
}

// MARK: icons

/// The design's own line icons, drawn in a square of 24.
enum Icon: String {
    case home = "M6 20.5 7.5 10 5 8V3.5h3.5V6H11V3.5h2V6h2.5V3.5H19V8l-2.5 2L18 20.5zM12 11l2 3-2 3-2-3z"
    case cards = "M7 7.5h10.5a1 1 0 0 1 1 1V20a1 1 0 0 1-1 1H9.5a1 1 0 0 1-1-1V7.5M15 7.5V4a1 1 0 0 0-1-1H6a1 1 0 0 0-1 1v11.5a1 1 0 0 0 1 1h2.5"
    case scan = "M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M9 7.5h6v9H9z"
    case decks = "M4 8.5 12 4l8 4.5-8 4.5zM4 12.5l8 4.5 8-4.5M4 16.5l8 4.5 8-4.5"
    case market = "M4 17l5.5-6 4 3.5L20 7M15 7h5v5"
    case search = "M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM16.2 16.2 21 21"
    case back = "M15 5l-7 7 7 7"
    case down = "M6 9l6 6 6-6"
    case forward = "M9 5l7 7-7 7"
    case arrow = "M12 5v14M6.5 13.5 12 19l5.5-5.5"
    case grid = "M5 4h5v7H5zM14 4h5v7h-5zM5 14h5v6H5zM14 14h5v6h-5z"
    case rows = "M4 6.5h16M4 12h16M4 17.5h16"
    case next = "M4 12h16M13 5l7 7-7 7"
    case enlarge = "M14 4h6v6M20 4l-7 7M10 20H4v-6M4 20l7-7"
    case split = "M4 6h16M4 12h3M10.5 12h3M17 12h3M4 18h16"
    case pencil = "M4 20l1-4L16.5 4.5l3 3L8 19z"
    case more = "M5 12h.01M12 12h.01M19 12h.01"
    case plus = "M12 5v14M5 12h14"
    case close = "M6 6l12 12M18 6 6 18"
    case light = "M8 3h8v4l-2 3v11h-4V10L8 7zM8 7h8M12 13v2"
    case filter = "M4 7h16M7 12h10M10 17h4"
    case check = "M5 12.5l4.5 4.5L19 7.5"
    case out = "M7 17 17 7M9 7h8v8"
    case turn = "M4 12a8 8 0 0 1 13.7-5.6L20 8.7M20 4v4.7h-4.7M20 12a8 8 0 0 1-13.7 5.6L4 15.3M4 20v-4.7h4.7"
    case warning = "M12 4 21 19.5H3zM12 10v4.5M12 17h.01"
    case brush = "M4 20c3 0 5-1 5-3.5a2.5 2.5 0 0 0-5 0C4 18 3.5 19 3 19.5zM8.5 13.5 18 4a1.8 1.8 0 0 1 2.5 2.5L11 16"
    case trash = "M5 7h14M10 7V4.5h4V7M7 7l1 13h8l1-13M10.5 11v5M13.5 11v5"
    case move = "M4 7h9M4 12h6M4 17h9M14 12h7M18 9l3 3-3 3"
    case section = "M8 5v14M5 16l3 3 3-3M16 19V5M13 8l3-3 3 3"
    case gear = """
        M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1\
        a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 \
        1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1\
        a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z
        """

    @MainActor private static var paths: [Icon: Path] = [:]
    @MainActor var path: Path {
        if let known = Self.paths[self] { return known }
        let made = Path(Drawing.steps(rawValue))
        Self.paths[self] = made
        return made
    }

    @MainActor func view(_ size: CGFloat = 22, line: CGFloat = 1.8) -> some View {
        path.stroke(style: StrokeStyle(lineWidth: self == .more ? 3 : line, lineCap: .round, lineJoin: .round))
            .frame(width: 24, height: 24)
            .scaleEffect(size / 24)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The tower of the app's name.
struct Logo: View {
    let size: CGFloat
    private static let path = Path(Drawing.steps("M16 58 L20 30 L14 25 V8 H22.5 V14 H28 V8 H36 V14 H41.5 V8 H50 V25 L44 30 L48 58 Z M32 27 L40 38.5 L32 51 L24 38.5 Z M32 31 L36.8 38 H27.2 Z"))

    var body: some View {
        Self.path.fill(style: FillStyle(eoFill: true))
            .frame(width: 64, height: 64)
            .scaleEffect(size / 64)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension Path {
    init(_ steps: [Drawing.Step]) {
        self.init()
        func at(_ p: Drawing.Point) -> CGPoint { CGPoint(x: p.x, y: p.y) }
        for step in steps {
            switch step {
            case .move(let p): move(to: at(p))
            case .line(let p): addLine(to: at(p))
            case .curve(let a, let b, let to): addCurve(to: at(to), control1: at(a), control2: at(b))
            case .close: closeSubpath()
            }
        }
    }
}
