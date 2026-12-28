import CoreImage
import UIKit

/// A photo of a card, taken while it lay still.
struct CardPhoto: @unchecked Sendable {
    let id: UUID
    let jpeg: Data
    let outline: CardOutline?
    var thumbnail: CGImage?
    var lens = ""
    /// Since the card came into view.
    var milliseconds = 0.0
}

/// Looks at each camera picture and takes a photo when a new card lies still. Which card it is, is found out later, so the
/// next card can be laid down at once. Runs on the queue of the camera's pictures.
final class Spotter: @unchecked Sendable {
    var onSeen: (@Sendable (Seen) -> Void)?
    var onCard: (@Sendable (CardPhoto) -> Void)?
    /// The same card once more, while it still lies there: for when the first photo wasn't clear.
    var onMore: (@Sendable (CardPhoto) -> Void)?

    private static let extraPhotos = 2, between = 0.3  // seconds
    /// With nothing going on, this often is enough; it keeps the phone cooler.
    private static let calm = 0.15

    private let scanner: CardScanner
    private let images = CIContext()
    private let lock = NSLock()
    private var wantsAgain = false
    private var last: Seen?
    private var lastLook = 0.0, cameIntoView: Double?
    private var card: (id: UUID, photos: Int, at: Double)?

    init(scanner: CardScanner) { self.scanner = scanner }

    /// Takes the card that lies there for a new one.
    func scanAgain() { lock.withLock { wantsAgain = true } }

    func use(_ picture: CVPixelBuffer, lens: String) {
        let now = CACurrentMediaTime()
        if last != .moving, last != nil, now - lastLook < Self.calm { return }
        lastLook = now
        if lock.withLock({ defer { wantsAgain = false }; return wantsAgain }) {
            scanner.scanAgain()
            cameIntoView = now
        }
        let seen = scanner.look(picture)
        if seen != last { onSeen?(seen) }
        last = seen
        switch seen {
        case .nothing, .tooFar, .aside, .sameCard: cameIntoView = nil
        case .moving, .scan: cameIntoView = cameIntoView ?? now
        @unknown default: break
        }
        if seen == .scan {
            let id = UUID()
            guard var photo = photo(picture, id) else { return scanner.scanAgain() }
            photo.lens = lens
            photo.thumbnail = thumbnail(picture)
            photo.milliseconds = (CACurrentMediaTime() - (cameIntoView ?? now)) * 1000
            card = (id, 0, now)
            onCard?(photo)
        } else if scanner.sameAgain, let same = card, same.photos < Self.extraPhotos, now - same.at > Self.between, let photo = photo(picture, same.id) {
            card = (same.id, same.photos + 1, now)
            onMore?(photo)
        }
    }

    private func photo(_ picture: CVPixelBuffer, _ id: UUID) -> CardPhoto? {
        images.jpegRepresentation(of: CIImage(cvPixelBuffer: picture), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.85])
            .map { CardPhoto(id: id, jpeg: $0, outline: scanner.outline) }
    }

    /// The card alone, small.
    private func thumbnail(_ picture: CVPixelBuffer) -> CGImage? {
        let box = scanner.outline.box
        guard !box.isEmpty else { return nil }
        let whole = CIImage(cvPixelBuffer: picture), size = whole.extent  // CIImage counts from the bottom
        let card = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height)
        let small = whole.cropped(to: card).transformed(by: CGAffineTransform(scaleX: 200 / card.width, y: 200 / card.width))
        return images.createCGImage(small, from: small.extent.integral)
    }
}
