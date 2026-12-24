import AVFoundation
import CoreImage
import SwiftUI

/// Runs the scanner on the camera's pictures and saves every card it sees, to be added to your collection later.
@MainActor @Observable
final class ScanModel {
    enum Stage: Equatable { case preparing, ready, failed(String) }

    /// The card scanned last, with what you may still change about it.
    struct Last {
        let scan: ScanRecord
        var finishes: [String]
        var finish: String
        var removed = false
    }

    private(set) var stage = Stage.preparing
    private(set) var hint = ""
    private(set) var last: Last?
    private(set) var session = ""
    private(set) var count = 0
    /// A scan or change that couldn't be saved.
    private(set) var trouble: String?
    var zoom = 2.0 { didSet { camera.setZoom(zoom) } }
    var light = false { didSet { camera.setLight(light) } }

    let camera = Camera()
    private let vault: Vault
    private var worker: ScanWorker?
    private var records: [ScanRecord] = []

    init(vault: Vault) { self.vault = vault }

    /// There is a new card list: the next time the scanner opens, it reads that.
    func forget() { worker = nil }

    func open() async {
        last = nil
        trouble = nil
        records = ScanLog.tidy(ScanLog.load(), waiting: Set(((try? vault.rows("SELECT uuid FROM scan WHERE state = 'pending'")) ?? []).compactMap { $0["uuid"] as? String }))
        countCards()
        do {
            if worker == nil {
                stage = .preparing
                guard Files.exists(Files.cardList) else { throw Problem("The scanner needs the cards first. Get them under Settings, Import.") }
                let worker = ScanWorker(scanner: try await Task.detached(priority: .userInitiated) { try SendableScanner.make() }.value.value)
                worker.onSeen = { [weak self] seen in Task { @MainActor in self?.show(seen) } }
                worker.onScan = { [weak self] scan in Task { @MainActor in self?.add(scan) } }
                camera.onPicture = { [camera] in worker.use($0, lens: camera.lens) }
                self.worker = worker
            }
            #if !targetEnvironment(simulator)  // which has no camera
            try await camera.start(zoom: zoom)
            #endif
            stage = .ready
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    func close() {
        light = false
        camera.stop()
    }

    func scanAgain() { worker?.scanAgain() }

    // MARK: the card scanned last

    func pick(_ version: ScanRecord.Version) {
        guard let id = last?.scan.id, let printing = version.printing else { return }
        save([("UPDATE scan SET printing_id = :printing, finish = NULL, version_options = NULL WHERE uuid = :uuid AND state = 'pending'",
               ["printing": printing, "uuid": id.uuidString])])
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        records[i].picked = version
        last = known(records[i])
        saveLog()
    }

    func setFinish(_ finish: String) {
        guard let id = last?.scan.id else { return }
        save([("UPDATE scan SET finish = :finish WHERE uuid = :uuid AND state = 'pending'", ["finish": finish, "uuid": id.uuidString])])
        last?.finish = finish
    }

    func remove() {
        guard let id = last?.scan.id else { return }
        save([("UPDATE scan SET state = 'skipped' WHERE uuid = :uuid AND state = 'pending'", ["uuid": id.uuidString])])
        last?.removed = true
        countCards()
    }

    // MARK: saving

    /// The scan is in the database before the screen shows it. `id` keeps one that is sent twice from counting twice.
    func add(_ scan: ScanWorker.Scan) {
        let r = scan.result
        let record = ScanRecord(
            id: scan.id, date: .now, verdict: r.verdict == .sure ? "sure" : r.verdict == .maybe ? "check" : "none",
            versions: r.versions.map { .init(key: $0.key, name: $0.name, set: $0.set, number: $0.number, address: $0.address, printing: $0.printing) },
            askVersion: r.askVersion, nameDisagrees: r.nameDisagrees, namesRead: r.namesRead,
            milliseconds: r.milliseconds.mapValues(\.doubleValue), picturesChecked: r.picturesChecked, picturesDownloaded: r.picturesDownloaded,
            zoom: zoom, lens: scan.lens, heat: scan.heat, megabytes: scan.megabytes)
        var options: [String] = []
        for case let id? in record.versions.map(\.printing) where record.askVersion && !options.contains(id) { options.append(id) }
        let now = Date.now.ISO8601Format()
        save(id: "scan \(record.id.uuidString)", [
            ("INSERT INTO scan_session (name, started_at) SELECT :name, :now WHERE NOT EXISTS (SELECT 1 FROM scan_session WHERE ended_at IS NULL)",
             ["name": "Scan session \(Date.now.formatted(.dateTime.day().month().hour().minute()))", "now": now]),
            ("""
             INSERT INTO scan (uuid, session_id, taken_at, printing_id, version_options)
             VALUES (:uuid, (SELECT MAX(id) FROM scan_session WHERE ended_at IS NULL), :now, :printing, :options)
             """,
             ["uuid": record.id.uuidString, "now": now, "printing": record.versions.first?.printing ?? NSNull(),
              "options": options.count > 1 ? options.joined(separator: ",") : NSNull()]),
        ])
        records.append(record)
        saveLog()
        last = known(record)
        countCards()
        let clear = record.verdict == "sure" && !record.askVersion
        UINotificationFeedbackGenerator().notificationOccurred(clear ? .success : record.verdict == "none" ? .error : .warning)
        AudioServicesPlaySystemSound(clear ? 1057 : 1053)
    }

    private func save(id: String = UUID().uuidString, _ steps: [(sql: String, params: [String: Any])]) {
        do {
            try vault.change(id: id, steps)
            trouble = nil
        } catch {
            trouble = "Not saved: \(error.localizedDescription)"
        }
    }

    private func known(_ scan: ScanRecord) -> Last {
        let row = scan.answer?.printing.flatMap { try? vault.rows("SELECT finishes FROM scryfall_card WHERE id = :id", ["id": $0]).first }
        let comesIn = (row?["finishes"] as? String ?? "").split(separator: ",").map(String.init)
        let finishes = ["nonfoil", "foil", "etched"].filter(comesIn.contains)
        return Last(scan: scan, finishes: finishes, finish: finishes.first ?? "nonfoil")
    }

    private func countCards() {
        let row = try? vault.rows("""
            SELECT s.name, COUNT(c.id) AS cards FROM scan_session s LEFT JOIN scan c ON c.session_id = s.id AND c.state <> 'skipped'
            WHERE s.ended_at IS NULL GROUP BY s.id ORDER BY s.id DESC LIMIT 1
            """).first
        session = row?["name"] as? String ?? ""
        count = row?["cards"] as? Int ?? 0
    }

    private func saveLog() { try? ScanLog.save(records) }

    // MARK: report

    /// How the scans went. A card you changed later, here or on Add scanned cards, counts as one the scanner had wrong.
    var report: String {
        var now: [String: (printing: String, name: String)] = [:]
        for row in (try? vault.rows("SELECT s.uuid, s.printing_id, c.name FROM scan s JOIN scryfall_card c ON c.id = s.printing_id")) ?? [] {
            if let uuid = row["uuid"] as? String, let printing = row["printing_id"] as? String, let name = row["name"] as? String { now[uuid] = (printing, name) }
        }
        let checked = records.map { scan in
            var scan = scan
            if scan.mark == .none, let real = now[scan.id.uuidString], let said = scan.answer, let printing = said.printing, printing != real.printing {
                scan.mark = said.name == real.name ? .wrongVersion : .wrongCard
            }
            return scan
        }
        return ScanLog.report(checked, about: Self.phone)
    }

    private static var phone: String {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(model), iOS \(UIDevice.current.systemVersion), build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")"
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
        return SendableScanner(value: try CardScanner(models: models, cardList: Files.cardList.path, pictures: pictures))
    }
}

/// Looks at each camera picture and scans when a new card lies still. Runs on the camera's queue.
final class ScanWorker: @unchecked Sendable {
    struct Scan: @unchecked Sendable {
        let id: UUID
        let result: ScanResult
        var lens = "", heat = ""
        var megabytes = 0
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

    fileprivate static var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "normal"
        case .fair: "warm"
        case .serious: "hot"
        case .critical: "too hot"
        @unknown default: "?"
        }
    }

    fileprivate static var megabytes: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_000_000) : 0
    }
}
