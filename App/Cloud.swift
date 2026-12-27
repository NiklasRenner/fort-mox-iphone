import SwiftUI

/// The cloud backup: when it happens, and what came of it. What it does is decided by web/src/phone/cloud.
@MainActor @Observable
final class Cloud {
    enum Stage: Equatable {
        /// `address` is what you typed last.
        case off(address: String)
        /// Is this the server's fingerprint?
        case trust(address: String, fingerprint: String)
        /// There was a backup already; `found` once it is known what is in it.
        case choosing(CloudView, found: CloudStep?)
        case on(CloudView)
    }

    /// Nil until it has been read.
    private(set) var stage: Stage?
    /// The server is being asked.
    private(set) var busy = false
    /// Being without a connection is only trouble when you asked for something.
    private(set) var trouble: String?
    /// When both sides were last the same.
    private(set) var last: Date? = UserDefaults.standard.object(forKey: "cloud.last") as? Date { didSet { UserDefaults.standard.set(last, forKey: "cloud.last") } }
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let updates: Updates
    @ObservationIgnored private let backups: Backups
    /// Its own, so that pages don't wait while two versions are put together.
    @ObservationIgnored private let rules: Rules
    @ObservationIgnored private var soon: Task<Void, Never>?
    private static let wait = Duration.seconds(15), fresh: TimeInterval = 60

    init(vault: Vault, updates: Updates, backups: Backups) {
        (self.updates, self.backups) = (updates, backups)
        let line = GitLine()
        rules = Rules(vault: vault) { try line.ask($0) }
        rules.onChange = { [weak self] in self?.onChange?() }
    }

    /// The line that a server has to know this phone by.
    func key() async throws -> String { try await Task.detached { try PhoneKey.this().shown }.value }

    /// Where an address leads to, or nil while it isn't one.
    func look(_ address: String) async -> CloudView? { try? await rules.cloudAt(address) }

    // MARK: by itself

    /// The app came to the front.
    func opened() {
        Task {
            await read()
            if case .on = stage, Date.now.timeIntervalSince(last ?? .distantPast) > Self.fresh { await sync(asked: false) }
        }
    }

    /// Something of yours changed: that goes to the backup once it has been quiet for a moment.
    func changed() {
        guard stage != nil else { return }
        soon?.cancel()
        soon = Task {
            guard (try? await Task.sleep(for: Self.wait)) != nil else { return }
            await saveChanges()
        }
    }

    /// The app is left. What changed just now still goes out.
    func left() {
        guard soon != nil else { return }
        soon?.cancel()
        Task { await saveChanges() }
    }

    private func saveChanges() async {
        soon = nil
        let time = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(time) }
        // a backup file may have been put back
        await read()
        if case .on = stage, (try? await rules.cloudWaits()) == true { await sync(asked: false) }
    }

    private func read() async {
        do {
            let view = try await rules.cloud()
            switch view.state {
            // what you are typing stays
            case .off: switch stage { case .off, .trust: break; case nil, .choosing, .on: stage = .off(address: "") }
            case .choosing: if case .choosing = stage {} else { stage = .choosing(view, found: nil) }
            case .on: stage = .on(view)
            }
        } catch { trouble = error.localizedDescription }
    }

    // MARK: what you ask

    func connect(_ address: String, trusted: String? = nil) async {
        stage = .off(address: address)
        await ask { try await $0.cloudConnect(address, trusted: trusted) }
    }

    func dontTrust() { if case .trust(let address, _) = stage { stage = .off(address: address) } }

    func choose(_ choice: CloudChoice) async {
        await ask { [backups] rules in
            try await backups.keep(before: "the cloud backup")
            return try await rules.cloudChoose(choice)
        }
    }

    func sync(asked: Bool = true) async { await ask(asked) { try await $0.cloudSync() } }

    func leave() async {
        do {
            try await rules.cloudLeave()
            (stage, last, trouble) = (.off(address: ""), nil, nil)
        } catch { trouble = error.localizedDescription }
    }

    private func ask(_ asked: Bool = true, _ work: (Rules) async throws -> CloudStep) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let step = try await work(rules)
            trouble = nil
            switch step.step {
            case .trust: if case .off(let address) = stage { stage = .trust(address: address, fingerprint: step.fingerprint ?? "") }
            case .choose: stage = .choosing(try await rules.cloud(), found: step)
            case .away: if asked { trouble = "The server can't be reached." }
            case .done:
                last = .now
                await read()
                if step.rematch { updates.start(.links) }
            }
        } catch { trouble = error.localizedDescription }
    }
}

/// The repository on this phone, opened when it is first needed. The rules ask one thing at a time.
private final class GitLine: @unchecked Sendable {
    private var open: Repository?

    func ask(_ request: String) throws -> String {
        // the phone may have cleared it
        if open == nil || !Files.exists(Files.repository) {
            try Files.make(Files.repository)
            open = try Repository(folder: Files.repository.path)
        }
        return try open!.ask(request, key: PhoneKey.this().secret)
    }
}

/// This phone's own key for git servers. It is made once and never leaves the phone: not in a backup, not to another phone.
private struct PhoneKey: Codable {
    let secret: String, shown: String

    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: PhoneKey?

    static func this() throws -> PhoneKey {
        lock.lock()
        defer { lock.unlock() }
        if let known { return known }
        let key = try saved() ?? make()
        known = key
        return key
    }

    private static let entry: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "cloud backup", kSecAttrAccount: "key"]

    private static func saved() throws -> PhoneKey? {
        var found: CFTypeRef?
        let result = SecItemCopyMatching(entry.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        switch result {
        case errSecSuccess: return try JSONDecoder().decode(PhoneKey.self, from: found as? Data ?? Data())
        case errSecItemNotFound: return nil
        default:
            if noKeychain(result) { return nil }
            throw Problem("This phone's key can't be read (\(result)).")
        }
    }

    private static func make() throws -> PhoneKey {
        let made = try Repository.makeKey()
        let key = PhoneKey(secret: made[0], shown: made[1])
        // also while the phone is locked, as the app may still be saving then
        let result = SecItemAdd(entry.merging([kSecValueData: try JSONEncoder().encode(key), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
        guard result == errSecSuccess || noKeychain(result) else { throw Problem("This phone's key can't be kept (\(result)).") }
        return key
    }

    /// An app that isn't signed, as in the simulator, has no keychain: there the key lasts until the app stops.
    private static func noKeychain(_ result: OSStatus) -> Bool {
        #if targetEnvironment(simulator)
            result == errSecMissingEntitlement
        #else
            false
        #endif
    }
}
