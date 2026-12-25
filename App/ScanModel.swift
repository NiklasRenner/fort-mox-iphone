import AVFoundation
import SwiftUI

/// The scanner. A card counts the moment its photo is taken: it is saved, shown, and you can lay down the next one. Which card
/// it is follows a little later, one photo after the other, also after the scanner has been closed.
@MainActor @Observable
final class ScanModel {
    enum Stage: Equatable { case closed, preparing, ready, failed(String) }

    /// A card scanned since the scanner was opened.
    struct Item: Identifiable {
        enum State {
            case looking
            case known(ScanRecord, finishes: [String], finish: String)
            case notFound
            case removed
        }
        let id: UUID
        let photo: CGImage?
        var state = State.looking
    }

    private(set) var stage = Stage.closed
    private(set) var hint = ""
    private(set) var items: [Item] = []
    /// The card you tapped; without one, the newest is shown.
    var chosen: UUID?
    private(set) var session = ""
    private(set) var count = 0
    private(set) var settings = Camera.Settings()
    /// Something that couldn't be saved or changed.
    private(set) var trouble: String?

    var shown: Item? { items.last { $0.id == chosen } ?? items.last }

    let camera = Camera()
    private let vault: Vault
    private var loading: Task<SendableScanner, Error>?
    private var spotter: Spotter?
    private var work: [Work] = []
    private var recognizing = false
    private var records: [ScanRecord] = []

    /// A card whose photo is still to be recognised.
    private struct Work {
        let id: UUID
        var photos: [CardPhoto]
        let since = Date.now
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
    func forget() {
        loading = nil
        spotter = nil
    }

    /// Reading the models and the cards takes a second or two.
    func scanner() async throws -> CardScanner {
        guard Files.exists(Files.cardList) else { throw Problem("The scanner needs the cards first. Get them under Settings, Update.") }
        let task = loading ?? Task.detached(priority: .userInitiated) { try SendableScanner.make() }
        loading = task
        do { return try await task.value.value } catch {
            loading = nil
            throw error
        }
    }

    func open() async {
        (stage, hint, items, chosen, trouble) = (.preparing, "", [], nil, nil)
        records = ScanLog.tidy(records, waiting: Set(((try? vault.rows("SELECT uuid FROM scan WHERE state IN ('new', 'pending')")) ?? []).compactMap { $0["uuid"] as? String }))
        countCards()
        do {
            let scanner = try await scanner()
            if spotter == nil {
                let spotter = Spotter(scanner: scanner)
                spotter.onSeen = { [weak self] seen in Task { @MainActor in self?.show(seen) } }
                spotter.onCard = { [weak self] photo in Task { @MainActor in self?.take(photo) } }
                spotter.onMore = { [weak self] photo in Task { @MainActor in self?.takeMore(photo) } }
                camera.onPicture = { [camera] in spotter.use($0, lens: camera.lens) }
                self.spotter = spotter
            }
            try Task.checkCancellation()
            #if !targetEnvironment(simulator)
            try await camera.start(.init(zoom: settings.zoom))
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
        settings.light = false
        camera.stop()
    }

    func set(zoom: Double) { camera.set(.init(zoom: zoom, light: settings.light)) }
    func set(light: Bool) { camera.set(.init(zoom: settings.zoom, light: light)) }

    // MARK: a card is seen

    /// Saves the card before the screen shows it. The id keeps one that is sent twice from counting twice.
    func take(_ photo: CardPhoto) {
        guard !work.contains(where: { $0.id == photo.id }), !items.contains(where: { $0.id == photo.id }) else { return }
        do {
            try Files.make(ScanLog.folder)
            try photo.jpeg.write(to: ScanLog.photo(photo.id))
        } catch { trouble = "The photo wasn't saved: \(error.localizedDescription)" }
        let now = Date.now
        save(id: "scan \(photo.id.uuidString)", [
            ("INSERT INTO scan_session (name, started_at) SELECT :name, :now WHERE NOT EXISTS (SELECT 1 FROM scan_session WHERE ended_at IS NULL)",
             ["name": now.formatted(.dateTime.day().month().hour().minute().locale(Locale(identifier: "da_DK"))), "now": now.ISO8601Format()]),
            ("INSERT INTO scan (uuid, session_id, taken_at, state) VALUES (:uuid, (SELECT MAX(id) FROM scan_session WHERE ended_at IS NULL), :now, 'new')",
             ["uuid": photo.id.uuidString, "now": now.ISO8601Format()]),
        ])
        items.append(Item(id: photo.id, photo: photo.thumbnail))
        chosen = nil
        countCards()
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

    private func show(_ seen: Seen) {
        hint = switch seen {
        case .nothing: "Put a card in the frame"
        case .outsideGuide: "Fill the frame with the card"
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
            work.append(Work(id: id, photos: (try? Data(contentsOf: ScanLog.photo(id))).map { [CardPhoto(id: id, jpeg: $0, outline: nil)] } ?? []))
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
            while let next = work.first {
                let found = await recognize(next.id, SendableScanner(value: scanner))
                // it is gone when you removed it meanwhile
                guard let i = work.firstIndex(where: { $0.id == next.id }) else { continue }
                let done = work.remove(at: i)
                settle(done.id, found, done.photos.first, after: Date.now.timeIntervalSince(done.since) * 1000)
            }
        }
    }

    /// Looks at the photos of a card until one is clear, else takes the best answer.
    private func recognize(_ id: UUID, _ scanner: SendableScanner) async -> ScanResult? {
        var best: ScanResult?, tried = 0
        while let photo = work.first(where: { $0.id == id })?.photos.dropFirst(tried).first {
            tried += 1
            let result = await Task.detached(priority: .userInitiated) { SendableResult(value: try? scanner.value.recognize(photo.jpeg, outline: photo.outline)) }.value.value
            guard let result else { continue }
            if best.map({ result.isBetter(than: $0) }) ?? true { best = result }
            if best!.isClear { break }
        }
        return best
    }

    private func settle(_ id: UUID, _ result: ScanResult?, _ photo: CardPhoto?, after milliseconds: Double) {
        let record = ScanRecord(id, result, photo, settings, answered: milliseconds)
        var options: [String] = []
        for case let printing? in record.versions.map(\.printing) where record.askVersion && !options.contains(printing) { options.append(printing) }
        save(id: "known \(id.uuidString)", [
            ("UPDATE scan SET state = 'pending', printing_id = :printing, version_options = :options WHERE uuid = :uuid AND state = 'new'",
             ["uuid": id.uuidString, "printing": record.answer?.printing ?? NSNull(), "options": options.count > 1 ? options.joined(separator: ",") : NSNull()]),
        ])
        records.append(record)
        saveLog()
        update(id) { $0 = known(record) }
        if !record.isClear, stage == .ready { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    private func known(_ record: ScanRecord) -> Item.State {
        guard let printing = record.answer?.printing else { return .notFound }
        let row = try? vault.rows("SELECT finishes FROM scryfall_card WHERE id = :id", ["id": printing]).first
        let comesIn = (row?["finishes"] as? String ?? "").split(separator: ",").map(String.init)
        let finishes = ["nonfoil", "foil", "etched"].filter(comesIn.contains)
        return .known(record, finishes: finishes, finish: finishes.first ?? "nonfoil")
    }

    private func update(_ id: UUID, _ change: (inout Item.State) -> Void) {
        if let i = items.firstIndex(where: { $0.id == id }) { change(&items[i].state) }
    }

    // MARK: putting it right

    func pick(_ version: ScanRecord.Version, for id: UUID) {
        guard let printing = version.printing, let i = records.firstIndex(where: { $0.id == id }),
              save([("UPDATE scan SET printing_id = :printing, finish = NULL, version_options = NULL WHERE uuid = :uuid AND state = 'pending'",
                     ["printing": printing, "uuid": id.uuidString])]) else { return }
        records[i].picked = version
        saveLog()
        update(id) { $0 = known(records[i]) }
    }

    func setFinish(_ finish: String, for id: UUID) {
        guard save([("UPDATE scan SET finish = :finish WHERE uuid = :uuid AND state = 'pending'", ["finish": finish, "uuid": id.uuidString])]) else { return }
        update(id) { if case .known(let record, let finishes, _) = $0 { $0 = .known(record, finishes: finishes, finish: finish) } }
    }

    func remove(_ id: UUID) {
        guard save([("UPDATE scan SET state = 'skipped' WHERE uuid = :uuid AND state IN ('new', 'pending')", ["uuid": id.uuidString])]) else { return }
        work.removeAll { $0.id == id }
        update(id) { $0 = .removed }
        countCards()
    }

    @discardableResult
    private func save(id: String = UUID().uuidString, _ steps: [(sql: String, params: [String: Any])]) -> Bool {
        do {
            try vault.change(id: id, steps)
            trouble = nil
            return true
        } catch {
            trouble = "Not saved: \(error.localizedDescription)"
            return false
        }
    }

    private func countCards() {
        let row = try? vault.rows("""
            SELECT s.name, COUNT(c.id) AS cards FROM scan_session s LEFT JOIN scan c ON c.session_id = s.id AND c.state IN ('new', 'pending')
            WHERE s.ended_at IS NULL GROUP BY s.id
            """).first
        session = row?["name"] as? String ?? ""
        count = row?["cards"] as? Int ?? 0
    }

    private func saveLog() { try? ScanLog.save(records) }

    // MARK: report

    /// How the scans went. A card you changed later, here or while adding, counts as one the scanner had wrong.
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

private struct SendableResult: @unchecked Sendable { let value: ScanResult? }

private extension ScanResult {
    var isClear: Bool { verdict == .sure && !askVersion && !nameDisagrees }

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
