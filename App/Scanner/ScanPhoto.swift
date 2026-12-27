import SwiftUI

/// Your own photo of a scanned card: the card alone where the scanner could cut that out, else what lay in the frame.
struct ScanPhoto: View {
    /// The photo's name.
    let uuid: String
    let width: CGFloat
    @State private var loaded: UIImage?
    @State private var missing = false

    var body: some View {
        Color.button
            .overlay { if let loaded { Image(uiImage: loaded).resizable().scaledToFill() } else if missing { Text(verbatim: "?").font(.grenze(width / 2)).foregroundStyle(Color.quiet) } }
            .frame(width: width, height: CardShape.height(width)).clipShape(.rect(cornerRadius: CardShape.corner(width)))
            .task(id: uuid) {
                loaded = await Self.read(uuid, width: width)
                missing = loaded == nil
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Your photo").accessibilityAddTraits(.isImage)
    }

    private static func read(_ uuid: String, width: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            func small(_ file: URL, _ width: CGFloat) -> CGImage? {
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: width * 3 * 1.4] as CFDictionary
                return CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }
            }
            if let card = small(ScanLog.card(uuid), width) { return UIImage(cgImage: card) }
            let guide = CardScanner.guide
            guard let whole = small(ScanLog.photo(uuid), width / guide.width) else { return nil }
            let size = CGSize(width: whole.width, height: whole.height)
            return whole.cropping(to: CGRect(x: guide.minX * size.width, y: guide.minY * size.height, width: guide.width * size.width, height: guide.height * size.height)).map { UIImage(cgImage: $0) }
        }.value
    }
}

/// The photo with a button that shows it over the whole screen, with all that lay around the card.
struct ScanPhotoButton: View {
    let uuid: String, width: CGFloat
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            ScanPhoto(uuid: uuid, width: width)
                .overlay(alignment: .bottomTrailing) { Icon.enlarge.view(16).foregroundStyle(Color.ink).frame(width: 34, height: 34).background(Color.overPicture, in: .circle).padding(6) }
        }
        .accessibilityHint("Shows it larger")
        .fullScreenCover(isPresented: $open) {
            Color.black.overlay { if let photo = UIImage(contentsOfFile: ScanLog.photo(uuid).path) { Image(uiImage: photo).resizable().scaledToFit() } }.ignoresSafeArea()
                .overlay(alignment: .topTrailing) { RoundButton(.close, "Close") { open = false }.padding(.trailing, Screen.margin).padding(.top, 4) }
                .onTapGesture { open = false }.preferredColorScheme(.dark)
        }
    }
}

/// The lower left corner of a card, large enough to read its number and to see a stamp.
struct CornerStrip<Card: View>: View {
    let width: CGFloat
    /// The card, in the width it is asked for.
    @ViewBuilder let card: (CGFloat) -> Card

    var body: some View {
        Color.clear.frame(width: width, height: 38).overlay(alignment: .bottomLeading) { card(width * 1.8) }.clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true)
    }
}

/// The card, or your photo until it is known.
struct ScannedPicture: View {
    let card: ScannedCard, width: CGFloat
    /// While the photo is still in memory.
    var photo: CGImage?

    var body: some View {
        if let image = card.image { CardPicture(address: image, width: width, name: card.name ?? "") } else {
            Group {
                if let photo {
                    Image(decorative: photo, scale: 1).resizable().scaledToFill().frame(width: width, height: CardShape.height(width)).clipShape(.rect(cornerRadius: CardShape.corner(width)))
                } else { ScanPhoto(uuid: card.uuid, width: width) }
            }
            .opacity(card.state == .reading ? 0.6 : 1)
            .overlay { if card.state == .reading { ProgressView().tint(.ink).controlSize(.small) } }
        }
    }
}

extension ScanState {
    /// Nothing can be added until you have looked at it.
    var needsYou: Bool {
        switch self {
        case .card, .printing, .unsold: true
        case .reading, .ready: false
        }
    }
}

extension ScannedCard {
    var title: String { state == .reading ? "Reading" : name ?? "Not recognised" }
    /// What is to be done about it, else its price.
    var about: String? {
        switch state {
        case .reading: nil
        case .card: "To check"
        case .printing: "Which printing?"
        case .unsold: "Not sold on Cardmarket"
        case .ready: valueCents.map { Format.money($0) }
        }
    }
}
