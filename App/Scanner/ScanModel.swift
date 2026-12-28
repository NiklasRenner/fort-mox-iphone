import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The scanner. A card counts the moment its photo is taken: it is saved, shown, and you can lay down the next one. Which card
/// it is follows a little later, first one photo of every card, then the others of the unclear ones, also after the scanner has been closed.
///
/// A scan is a row in the database: this makes it (`new`) and says once what it saw (`pending`). Everything after that, and also
/// removing one that is still `new`, goes through the rules (web/src/phone/scans.ts). So look there for how a scan is now.
@MainActor @Observable
final class ScanModel {
    enum Stage: Equatable { case closed, preparing, ready, failed(String) }

    /// A photo taken since the scanner was opened.
    struct Item: Identifiable {
        let id: UUID
        let photo: CGImage?
        /// Where the card lay, as fractions of the camera's picture.
        let place: CGRect
    }

    private(set) var stage = Stage.closed
    private(set) var seen = Seen.nothing
    private(set) var items: [Item] = []
    /// Goes up when something about the scanned cards was saved.
    private(set) var changes = 0
    private(set) var settings = Camera.Settings()
    /// Something that couldn't be saved.
    private(set) var trouble: String?

    let camera = Camera()
    private let vault: Vault
    private var loading: Task<SendableScanner, Error>?
    private var spotter: Spotter?
    private var work: [Work] = []
    private var recognizing = false
    /// What the scanner saw, for the report.
    private(set) var records: [ScanRecord] = []

    /// A card whose photo is still to be recognised.
    private struct Work {
        let id: UUID
        var photos: [CardPhoto]
        let since = Date.now
        /// How many of the photos were looked at.
        var tried = 0
        /// The best answer so far, and the photo it came from.
        var best: (result: ScanResult, photo: CardPhoto)?

        var isDone: Bool { best?.result.isClear == true || tried >= photos.count }
    }

    init(vault: Vault) {
        self.vault = vault
        records = ScanLog.load()
        camera.onSettings = { [weak self] now, problem in
            Task { @MainActor in
                self?.settings = now
                self?.trouble = problem
            }
        }
    }

    /// There is a new card list: the scanner reads it the next time it is needed.
    func forget() { loading = nil }

    /// Reading the models and the cards takes a second or two.
    func scanner() async throws -> CardScanner {
        guard Files.exists(Files.cardList) else { throw Problem("The scanner needs the cards first. Get them on Home, under the gear.") }
        let task = loading ?? Task.detached(priority: .userInitiated) { try SendableScanner.make() }
        loading = task
        do { return try await task.value.value } catch {
            loading = nil
            throw error
        }
    }

    func open() async {
        (stage, seen, items, trouble) = (.preparing, .nothing, [], nil)
        records = ScanLog.tidy(records, waiting: Set(((try? vault.rows("SELECT uuid FROM scan WHERE state IN ('new', 'pending')")) ?? []).compactMap { $0["uuid"] as? String }))
        do {
            let scanner = try await scanner()
            let spotter = Spotter(scanner: scanner)
            spotter.onSeen = { [weak self] seen in Task { @MainActor in self?.saw(seen) } }
            spotter.onCard = { [weak self] photo in Task { @MainActor in self?.take(photo) } }
            spotter.onMore = { [weak self] photo in Task { @MainActor in self?.takeMore(photo) } }
            camera.onPicture = { [camera] in spotter.use($0, lens: camera.lens) }
            self.spotter = spotter
            try Task.checkCancellation()
            #if !targetEnvironment(simulator)
            try await camera.start()
            #endif
            guard !Task.isCancelled else { return camera.stop() }  // closed meanwhile
            stage = .ready
            resume()
        } catch is CancellationError {
        } catch {
            stage = .failed(error.localizedDescription)
        }
    }

    func close() {
        stage = .closed
        camera.stop()
    }

    func set(zoom: Double) { camera.change { $0.zoom = zoom } }
    func set(light: Bool) { camera.change { $0.light = light } }

    // MARK: a card is seen

    /// Saves the card before the screen shows it. The id keeps one that is sent twice from counting twice.
    func take(_ photo: CardPhoto) {
        guard !work.contains(where: { $0.id == photo.id }), !items.contains(where: { $0.id == photo.id }) else { return }
        var lost: String?
        do {
            try Files.make(ScanLog.folder)
            try photo.jpeg.write(to: ScanLog.photo(photo.id.uuidString))
        } catch { lost = "The photo wasn't saved: \(error.localizedDescription)" }
        let now = Date.now
        save(id: "scan \(photo.id.uuidString)", [
            ("INSERT INTO scan_session (name, started_at) SELECT :name, :now WHERE NOT EXISTS (SELECT 1 FROM scan_session WHERE ended_at IS NULL)",
             ["name": "", "now": now.ISO8601Format()]),
            ("INSERT INTO scan (uuid, session_id, taken_at, state) VALUES (:uuid, (SELECT MAX(id) FROM scan_session WHERE ended_at IS NULL), :now, 'new')",
             ["uuid": photo.id.uuidString, "now": now.ISO8601Format()]),
        ])
        if let lost { trouble = lost }
        items.append(Item(id: photo.id, photo: photo.thumbnail, place: photo.outline?.box ?? .zero))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        AudioServicesPlaySystemSound(1057)
        work.append(Work(id: photo.id, photos: [photo]))
        recognizeWaiting()
    }

    /// Too late once the card is known.
    private func takeMore(_ photo: CardPhoto) {
        if let i = work.firstIndex(where: { $0.id == photo.id }) { work[i].photos.append(photo) }
    }

    func scanAgain() { spotter?.scanAgain() }

    /// It sees a card, but can't take it like this.
    var needsHelp: Bool { stage == .ready && (seen == .tooFar || seen == .aside) }

    /// Asked many times a second, so the screen only hears of it when it is something else.
    private func saw(_ now: Seen) { if now != seen { seen = now } }

    var hint: String {
        switch seen {
        case .nothing: "Point at a card"
        case .tooFar: "Move closer"
        case .aside: "Put the whole card in the middle"
        case .moving: "Hold still"
        case .sameCard, .scan: "Got it. Next card"
        @unknown default: ""
        }
    }

    // MARK: which card it is

    /// Goes on with cards that were photographed but not recognised when the app was closed.
    func resume() {
        let rows = (try? vault.rows("SELECT uuid FROM scan WHERE state = 'new' ORDER BY id")) ?? []
        for id in rows.compactMap({ ($0["uuid"] as? String).flatMap(UUID.init) }) where !work.contains(where: { $0.id == id }) {
            work.append(Work(id: id, photos: (try? Data(contentsOf: ScanLog.photo(id.uuidString))).map { [CardPhoto(id: id, jpeg: $0, outline: nil)] } ?? []))
        }
        recognizeWaiting()
    }

    /// When the app opens: loads the scanner only if something waits for it.
    func finishWaiting() {
        if work.isEmpty, (try? vault.rows("SELECT 1 FROM scan WHERE state = 'new' LIMIT 1"))?.isEmpty == false { resume() }
    }

    private func recognizeWaiting() {
        guard !recognizing, !work.isEmpty else { return }
        recognizing = true
        Task {
            defer { recognizing = false }
            guard let scanner = try? await scanner() else { return }  // they stay `new`, and are tried again the next time
            // an unclear card doesn't keep the others waiting
            while let next = work.first(where: { $0.tried == 0 }) ?? work.first {
                guard waits(next.id) else {
                    work.removeAll { $0.id == next.id }
                    continue
                }
                await lookAtNextPhoto(of: next, SendableScanner(value: scanner))
                guard let i = work.firstIndex(where: { $0.id == next.id }), work[i].isDone else { continue }
                let done = work[i]  // it stays in the list until it is saved, so that it isn't taken up twice
                let card = await cutOut(done.best)
                settle(done.id, done.best?.result, card, done.photos.first, after: Date.now.timeIntervalSince(done.since) * 1000)
                work.removeAll { $0.id == done.id }
            }
        }
    }

    /// You haven't removed it.
    private func waits(_ id: UUID) -> Bool { (try? vault.rows("SELECT 1 FROM scan WHERE uuid = :uuid AND state = 'new'", ["uuid": id.uuidString]))?.isEmpty == false }

    private func lookAtNextPhoto(of card: Work, _ scanner: SendableScanner) async {
        let photo = card.photos.dropFirst(card.tried).first
        let found = await Task.detached(priority: .userInitiated) { Recognized(result: photo.flatMap { try? scanner.value.recognize($0.jpeg, outline: $0.outline) }) }.value
        guard let i = work.firstIndex(where: { $0.id == card.id }) else { return }
        work[i].tried += 1
        guard let photo, let result = found.result else { return }
        if work[i].best.map({ result.isBetter(than: $0.result) }) ?? true { work[i].best = (result, photo) }
    }

    /// The card cut out of the photo, as a JPEG.
    private func cutOut(_ best: (result: ScanResult, photo: CardPhoto)?) async -> Data? {
        guard let best else { return nil }
        let answer = Recognized(result: best.result), jpeg = best.photo.jpeg
        return await Task.detached(priority: .userInitiated) { answer.result?.cardAlone(in: jpeg) }.value
    }

    /// Nothing happens when you removed the card meanwhile.
    private func settle(_ id: UUID, _ result: ScanResult?, _ card: Data?, _ photo: CardPhoto?, after milliseconds: Double) {
        let record = ScanRecord(id, result, photo, settings, answered: milliseconds)
        let sure = record.verdict == .sure, options = sure ? record.choices : [], guesses = sure ? [] : result?.closest ?? []
        func listed(_ printings: [String]) -> Any { printings.isEmpty ? NSNull() : printings.joined(separator: ",") }
        try? card?.write(to: ScanLog.card(id.uuidString))
        let changed = save(id: "known \(id.uuidString)", [
            ("UPDATE scan SET state = 'pending', printing_id = :printing, version_options = :options WHERE uuid = :uuid AND state = 'new'",
             ["uuid": id.uuidString, "printing": listed(sure ? [record.versions.first?.printing].compactMap { $0 } : []), "options": listed(options)]),
            // what it isn't sure of is yours to say, but it helps
            ("INSERT OR IGNORE INTO scan_guess (scan_id, printings, name) SELECT id, :guesses, :name FROM scan WHERE uuid = :uuid AND state = 'pending' AND :sure = 0",
             ["uuid": id.uuidString, "guesses": listed(guesses), "name": result?.namesRead.first ?? NSNull(), "sure": sure ? 1 : 0]),
        ])
        guard changed?.first == 1 else { return }
        records.append(record)
        try? ScanLog.save(records)
        if !record.isClear, stage == .ready { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    /// How many rows each step changed; nil when it wasn't saved.
    @discardableResult
    private func save(id: String, _ steps: [(sql: String, params: [String: Any])]) -> [Int]? {
        do {
            let changed = try vault.change(id: id, steps)
            changes += 1
            trouble = nil
            return changed
        } catch {
            trouble = "Not saved: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: report

    /// How the scans went. A card you changed later, here or while adding, counts as one the scanner had wrong.
    var report: String {
        struct Now { let printing, name: String, asks: Bool }
        var now: [String: Now] = [:]
        for row in (try? vault.rows("SELECT s.uuid, s.printing_id, s.version_options, c.name FROM scan s JOIN scryfall_card c ON c.id = s.printing_id")) ?? [] {
            if let uuid = row["uuid"] as? String, let printing = row["printing_id"] as? String, let name = row["name"] as? String { now[uuid] = Now(printing: printing, name: name, asks: row["version_options"] is String) }
        }
        let checked = records.map { scan in now[scan.id.uuidString].map { scan.judged(printing: $0.printing, name: $0.name, asks: $0.asks) } ?? scan }
        let states = (try? vault.rows("SELECT state, COUNT(*) AS n FROM scan GROUP BY state ORDER BY state")) ?? []
        return ScanLog.report(checked, about: Self.phone)
            + "\nIn the app: " + states.map { "\($0["state"] ?? "") \($0["n"] ?? 0)" }.joined(separator: ", ")
            + "\nCamera now: zoom \(settings.zoom.formatted())x, light \(settings.light ? "on" : "off")\(trouble.map { ", " + $0 } ?? "")"
    }

    private static var phone: String {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(model), iOS \(UIDevice.current.systemVersion), build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")"
    }
}

/// The scanner may be handed between queues: `look:` and `recognize:` may run at the same time, neither twice.
struct SendableScanner: @unchecked Sendable {
    let value: CardScanner

    static func make() throws -> SendableScanner {
        let models = Bundle.main.resourceURL!.appending(path: "Models").path
        let pictures = URL.cachesDirectory.appending(path: "pictures").path
        return SendableScanner(value: try CardScanner(models: models, cardList: Files.cardList.path, pictures: pictures))
    }
}

private struct Recognized: @unchecked Sendable {
    let result: ScanResult?
}

private extension ScanResult {
    var isClear: Bool { verdict == .sure && !askVersion && !nameDisagrees }

    /// Only the card, as if you looked at it from straight above.
    func cardAlone(in photo: Data) -> Data? {
        guard corners.count == 4, let picture = CIImage(data: photo) else { return nil }
        let at = corners.map(\.cgPointValue).map { CGPoint(x: $0.x, y: picture.extent.height - $0.y) }  // CIImage counts from the bottom
        let cut = CIFilter.perspectiveCorrection()
        (cut.inputImage, cut.topLeft, cut.topRight, cut.bottomRight, cut.bottomLeft) = (picture, at[0], at[1], at[2], at[3])
        guard let card = cut.outputImage, let colours = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CIContext().jpegRepresentation(of: card, colorSpace: colours)
    }

    /// Another photo may settle which version it is, but not overrule a card that was sure.
    func isBetter(than other: ScanResult) -> Bool {
        if other.verdict == .sure, verdict == .sure, versions.first?.name != other.versions.first?.name { return false }
        if verdict != other.verdict { return verdict.rawValue > other.verdict.rawValue }
        if nameDisagrees != other.nameDisagrees { return other.nameDisagrees }
        return versions.count < other.versions.count && (askVersion || other.askVersion)
    }
}

extension ScanRecord {
    init(_ id: UUID, _ result: ScanResult?, _ photo: CardPhoto?, _ settings: Camera.Settings, answered: Double) {
        var times = result?.milliseconds.mapValues(\.doubleValue) ?? [:]
        times["until answered"] = answered
        if let photo, photo.milliseconds > 0 { times["until photographed"] = photo.milliseconds }
        let verdict: Verdict = switch result?.verdict {
        case .sure: .sure
        case .maybe: .check
        default: .none
        }
        self.init(
            id: id, date: .now, verdict: verdict,
            versions: result?.versions.map { .init(key: $0.key, name: $0.name, set: $0.set, number: $0.number, address: $0.address, printing: $0.printing) } ?? [],
            askVersion: result?.askVersion ?? false, nameDisagrees: result?.nameDisagrees ?? false, namesRead: result?.namesRead ?? [],
            milliseconds: times, picturesChecked: result?.picturesChecked ?? 0, picturesDownloaded: result?.picturesDownloaded ?? 0,
            zoom: settings.zoom, lens: photo?.lens ?? "", heat: Self.heat, megabytes: Self.megabytes)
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
