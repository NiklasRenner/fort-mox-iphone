import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// Scryfall's pictures: each is downloaded once, then read from the phone.
enum Pictures {
    private static let session = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpMaximumConnectionsPerHost = 6
        settings.timeoutIntervalForRequest = 20
        return URLSession(configuration: settings)
    }()
    nonisolated(unsafe) private static let ready = {  // NSCache may be used from anywhere
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 150_000_000
        return cache
    }()

    static func file(_ address: String) async throws -> Data {
        guard let url = URL(string: address), url.scheme == "https", url.host()?.hasSuffix(".scryfall.io") == true else { throw Problem("not a card picture") }
        let name = SHA256.hash(data: Data(address.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let folder = Files.pictures.appending(path: String(name.prefix(2)), directoryHint: .isDirectory), file = folder.appending(path: name)
        if let data = try? Data(contentsOf: file) { return data }
        let (data, response) = try await session.data(for: Updates.request(address))
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { throw Problem("no picture") }
        try? Files.make(folder)
        try? data.write(to: file, options: .atomic)
        return data
    }

    private static func key(_ address: String, _ width: CGFloat) -> NSString { "\(Int(width)) \(address)" as NSString }

    /// If it has been shown in this size before.
    static func known(_ address: String?, width: CGFloat) -> UIImage? { address.flatMap { ready.object(forKey: key($0, width)) } }

    #if targetEnvironment(simulator)
    /// What the phone does by itself when memory runs low.
    static func forget() { ready.removeAllObjects() }
    #endif

    /// Read in the size it is shown in, `width` points wide, which takes far less memory than the whole picture.
    static func image(_ address: String, width: CGFloat) async throws -> UIImage {
        if let known = known(address, width: width) { return known }
        let data = try await file(address)
        let image = try await Task.detached(priority: .userInitiated) {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: width * 3 * 1.4,  // a card is that much higher than wide
            ] as CFDictionary
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { throw Problem("no picture") }
            return UIImage(cgImage: image)
        }.value
        ready.setObject(image, forKey: key(address, width), cost: Int(image.size.width * image.size.height) * 4)
        return image
    }
}

/// Fills its frame with a picture, once that is there.
struct Picture: View {
    let address: String?
    let width: CGFloat
    @State private var loaded: (address: String, image: UIImage)?

    var body: some View {
        let image = loaded.flatMap { $0.address == address ? $0.image : nil } ?? Pictures.known(address, width: width)
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) }
        }
        .task(id: address) {
            guard let address else { return }
            // also kept here when it is known: what is known is forgotten when memory runs low, as after scanning, and then it went blank
            let fades = Pictures.known(address, width: width) == nil
            guard let image = try? await Pictures.image(address, width: width), !Task.isCancelled else { return }
            withAnimation(fades ? .easeOut(duration: 0.15) : nil) { loaded = (address, image) }
        }
    }
}

/// A whole card, `width` points wide.
struct CardPicture: View {
    let address: String?
    let width: CGFloat
    /// Shown when there is no picture.
    var name = ""

    var body: some View {
        Color.button
            .overlay {
                if address == nil { Text(name).font(.geist(13)).foregroundStyle(Color.quiet).multilineTextAlignment(.center).padding(8) } else { Picture(address: address, width: width) }
            }
            .frame(width: width, height: CardShape.height(width))
            .clipShape(.rect(cornerRadius: CardShape.corner(width)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityAddTraits(.isImage)
    }
}

/// A card that turns over to its back.
struct Turning: View {
    let front: String?
    /// The large picture, laid over the one that was there already.
    var sharp: String?
    let back: String?
    let turned: Bool
    let name: String
    let width: CGFloat

    var body: some View {
        ZStack {
            CardPicture(address: front, width: width, name: name)
                .overlay { if let sharp, sharp != front { Picture(address: sharp, width: width).clipShape(.rect(cornerRadius: CardShape.corner(width))) } }
                .modifier(Side(angle: turned ? 180 : 0))
            if let back { CardPicture(address: back, width: width, name: "\(name), back").modifier(Side(angle: turned ? 0 : -180)) }
        }
        .contentShape(.rect)
    }

    /// Only the side that faces you is there.
    private struct Side: ViewModifier, Animatable {
        var angle: Double
        var animatableData: Double {
            get { angle }
            set { angle = newValue }
        }
        func body(content: Content) -> some View {
            content.rotation3DEffect(.degrees(angle), axis: (0, 1, 0), perspective: 0.4).opacity(abs(angle) < 90 ? 1 : 0).accessibilityHidden(abs(angle) >= 90)
        }
    }
}

/// The art of a card, cut to the frame it gets.
struct ArtPicture: View {
    let address: String?
    let width: CGFloat, height: CGFloat

    var body: some View {
        Color.button.overlay(alignment: .top) { Picture(address: address, width: width) }
            .frame(width: width, height: height).clipped()
            .accessibilityHidden(true)
    }
}

// MARK: mana symbols

/// Scryfall's drawings of the mana symbols, each read once.
@MainActor @Observable
final class Symbols {
    static let shared = Symbols()
    private var drawings: [String: Drawing] = [:]
    @ObservationIgnored private var asked: Set<String> = []
    @ObservationIgnored private var images: [String: UIImage] = [:]

    /// `symbol` is what stands between the braces: "2", "U", "W/B". nil until it has been fetched.
    func image(_ symbol: String, size: CGFloat) -> UIImage? {
        let key = "\(symbol) \(size)"
        if let known = images[key] { return known }
        guard let drawing = drawings[symbol] else {
            fetch(symbol)
            return nil
        }
        let made = Self.draw(drawing, size)
        images[key] = made
        return made
    }

    private func fetch(_ symbol: String) {
        guard asked.insert(symbol).inserted else { return }
        Task {
            let name = symbol.replacingOccurrences(of: "/", with: "").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? symbol
            if let data = try? await Pictures.file("https://svgs.scryfall.io/card-symbols/\(name).svg"), let drawing = Drawing(svg: data) { drawings[symbol] = drawing } else {
                try? await Task.sleep(for: .seconds(10))
                asked.remove(symbol)  // asked again by the next page that shows it
            }
        }
    }

    private static func draw(_ drawing: Drawing, _ size: CGFloat) -> UIImage {
        let scale = size / drawing.height
        return UIGraphicsImageRenderer(size: CGSize(width: drawing.width * scale, height: size)).image { context in
            context.cgContext.scaleBy(x: scale, y: scale)
            for shape in drawing.shapes {
                context.cgContext.setFillColor(UIColor(Color(hex: shape.color)).cgColor)
                context.cgContext.addPath(Path(shape.steps).cgPath)
                context.cgContext.fillPath(using: shape.evenOdd ? .evenOdd : .winding)
            }
        }
    }

    /// The symbols of "{2}{U}{U}".
    static func names(_ cost: String) -> [String] { cost.split(whereSeparator: { "{}".contains($0) }).map(String.init) }

    /// A text with its symbols among the words, e.g. "{T}: Add {G}."
    func text(_ text: String, size: CGFloat) -> Text {
        var out = Text(verbatim: ""), rest = Substring(text)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            let symbol = String(rest[rest.index(after: open)..<close])
            let picture = image(symbol, size: size).map { Text(Image(uiImage: $0)).baselineOffset(-size * 0.16).accessibilityLabel(symbol) } ?? Text(verbatim: "{\(symbol)}")
            out = Text("\(out)\(Text(verbatim: String(rest[..<open])))\(picture)")
            rest = rest[rest.index(after: close)...]
        }
        return Text("\(out)\(Text(verbatim: String(rest)))")
    }
}

/// "{2}{U}{U}" as symbols; the faces of a split card with a stroke between them.
struct ManaCost: View {
    let cost: String?
    var size: CGFloat = 15

    var body: some View {
        if let cost, !cost.isEmpty {
            HStack(spacing: 2) {
                ForEach(Array(Symbols.names(cost).enumerated()), id: \.offset) { _, symbol in
                    if symbol.contains("//") { Text(verbatim: "//").foregroundStyle(Color.quiet).padding(.horizontal, 3) } else if let image = Symbols.shared.image(symbol, size: size) { Image(uiImage: image) } else {
                        Circle().fill(Color.button).frame(width: size, height: size)
                    }
                }
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cost.replacingOccurrences(of: "}{", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: "{}")))
        }
    }
}
