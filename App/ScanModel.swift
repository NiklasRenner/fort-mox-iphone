import AVFoundation
import CoreImage
import SwiftUI

/// Runs the scanner on the camera's pictures and keeps the results.
@MainActor @Observable
final class ScanModel {
    enum Stage: Equatable { case needsCards, downloading(Double), preparing, ready, failed(String) }

    private(set) var stage = Stage.needsCards
    private(set) var setUpReport = ""
    private(set) var hint = ""
    private(set) var records: [ScanRecord] = []
    var zoom = 2.0 { didSet { camera.setZoom(zoom) } }
    var light = false { didSet { camera.setLight(light) } }

    let camera = Camera()
    private var worker: ScanWorker?

    init() { records = ScanLog.load() }

    func prepare() async {
        guard worker == nil, stage != .preparing else { return }
        guard CardListStore.exists else { return stage = .needsCards }
        stage = .preparing
        do {
            let start = Date.now
            let scanner = try await Task.detached(priority: .userInitiated) { try SendableScanner.make() }.value
            setUpReport += "Ready in \(Date.now.timeIntervalSince(start).formatted(.number.precision(.fractionLength(1)))) s: \(scanner.value.printings) printings, \(scanner.value.fingerprints) fingerprints\n"
            let worker = ScanWorker(scanner: scanner.value)
            worker.onSeen = { [weak self] seen in Task { @MainActor in self?.show(seen) } }
            worker.onScan = { [weak self] scan in Task { @MainActor in self?.add(scan) } }
            camera.onPicture = { [camera] in worker.use($0, lens: camera.lens) }
            self.worker = worker
            stage = .ready
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    func downloadCards() async {
        stage = .downloading(0)
        do {
            let r = try await CardListStore.update { part in Task { @MainActor in
                if case .downloading = self.stage { self.stage = .downloading(part) }
            } }
            setUpReport = "Card list: \(r.printings) printings, \(Int(r.megabytes)) MB in \(r.downloadSeconds.formatted(.number.precision(.fractionLength(1)))) s, read in \(r.readSeconds.formatted(.number.precision(.fractionLength(1)))) s\n"
            worker = nil
            stage = .needsCards
            await prepare()
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    func startCamera() async {
        do { try await camera.start(zoom: zoom) } catch { stage = .failed(error.localizedDescription) }
    }

    func stopCamera() {
        light = false
        camera.stop()
    }

    func scanAgain() { worker?.scanAgain() }

    func mark(_ id: UUID, _ mark: ScanRecord.Mark) { change(id) { $0.mark = $0.mark == mark ? .none : mark } }
    func pick(_ id: UUID, _ version: ScanRecord.Version) { change(id) { $0.picked = version } }

    func deleteAll() {
        records = []
        ScanLog.deleteAll()
    }

    var report: String { setUpReport + ScanLog.report(records, about: Self.phone) }

    private static var phone: String {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(model), iOS \(UIDevice.current.systemVersion), build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")"
    }

    private func change(_ id: UUID, _ work: (inout ScanRecord) -> Void) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        work(&records[i])
        save()
    }

    private func add(_ scan: ScanWorker.Scan) {
        let r = scan.result
        records.append(ScanRecord(
            id: scan.id, date: .now, verdict: r.verdict == .sure ? "sure" : r.verdict == .maybe ? "check" : "none",
            versions: r.versions.map { .init(key: $0.key, name: $0.name, set: $0.set, number: $0.number, address: $0.address) },
            askVersion: r.askVersion, nameDisagrees: r.nameDisagrees, namesRead: r.namesRead,
            milliseconds: r.milliseconds.mapValues(\.doubleValue), picturesChecked: r.picturesChecked, picturesDownloaded: r.picturesDownloaded,
            zoom: zoom, lens: scan.lens, heat: scan.heat, megabytes: scan.megabytes))
        save()
        let clear = r.verdict == .sure && !r.askVersion
        UINotificationFeedbackGenerator().notificationOccurred(clear ? .success : r.verdict == .none ? .error : .warning)
        AudioServicesPlaySystemSound(clear ? 1057 : 1053)
    }

    private func save() {
        do { try ScanLog.save(records) } catch { stage = .failed("The scans can't be saved: \(error.localizedDescription)") }
    }

    private func show(_ seen: Seen) {
        hint = switch seen {
        case .nothing: "Put a card in the frame"
        case .outsideGuide: "Fill the frame with the card"
        case .moving: "Hold still"
        case .sameCard: "Next card"
        case .scan: "Scanning…"
        @unknown default: ""
        }
    }
}

/// The scanner is only used from one queue at a time, so it can be handed over.
struct SendableScanner: @unchecked Sendable {
    let value: CardScanner

    static func make() throws -> SendableScanner {
        let models = Bundle.main.resourceURL!.appending(path: "Models").path
        let pictures = URL.cachesDirectory.appending(path: "pictures").path
        return SendableScanner(value: try CardScanner(models: models, cardList: CardListStore.list.path, pictures: pictures))
    }
}

/// Looks at each camera picture and scans when a new card lies still. Runs on the camera's queue.
final class ScanWorker: @unchecked Sendable {
    struct Scan: @unchecked Sendable {
        let id: UUID
        let result: ScanResult
        let lens, heat: String
        let megabytes: Int
    }
    var onSeen: ((Seen) -> Void)?
    var onScan: ((Scan) -> Void)?

    private let scanner: CardScanner
    private let images = CIContext()
    private let lock = NSLock()
    private var last: Seen?
    private var wantsAgain = false
    private var retries = 0

    init(scanner: CardScanner) { self.scanner = scanner }

    func scanAgain() { lock.withLock { wantsAgain = true } }

    func use(_ picture: CVPixelBuffer, lens: String) {
        let again = lock.withLock { () -> Bool in
            defer { wantsAgain = false }
            return wantsAgain
        }
        if again { scanner.scanAgain() }
        let seen = scanner.look(picture)
        if seen != last { onSeen?(seen) }
        last = seen
        if seen == .nothing { retries = 0 }
        guard seen == .scan, let result = try? scanner.scan(picture) else { return }
        // the camera may still have been focusing: try once more before saying that nothing was found
        if result.verdict == .none, retries == 0 {
            retries = 1
            return scanner.scanAgain()
        }
        retries = 0
        let id = UUID()
        try? FileManager.default.createDirectory(at: ScanLog.folder, withIntermediateDirectories: true)
        try? images.writeJPEGRepresentation(of: CIImage(cvPixelBuffer: picture), to: ScanLog.photo(id), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.85])
        onScan?(Scan(id: id, result: result, lens: lens, heat: Self.heat, megabytes: Self.megabytes))
    }

    private static var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "normal"
        case .fair: "warm"
        case .serious: "hot"
        case .critical: "too hot"
        @unknown default: "?"
        }
    }

    private static var megabytes: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_000_000) : 0
    }
}
