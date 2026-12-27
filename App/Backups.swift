import Foundation

/// Copies of everything of yours, as one file each.
@MainActor
final class Backups {
    struct Contents: Encodable, Sendable {
        var copies: Int?, decks: Int?, orders: Int?, savedAt: String?
    }
    nonisolated static let type = "fortmox", daysKept = 7

    private let vault: Vault
    private var chosen: URL?

    init(vault: Vault) { self.vault = vault }

    /// One copy a day in the Files app, the last week's.
    func daily() {
        let vault = vault
        _ = Task.detached(priority: .utility) {
            let file = Files.backups.appending(path: "Fort Mox \(Self.day).\(Self.type)")
            guard !Files.exists(file), try vault.rows("SELECT 1 FROM copy UNION ALL SELECT 1 FROM deck LIMIT 1").count > 0 else { return }
            try Files.make(Files.backups)
            try Self.write(vault, to: file)
            let old = try FileManager.default.contentsOfDirectory(at: Files.backups, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.wholeMatch(of: /Fort Mox \d{4}-\d\d-\d\d\.fortmox/) != nil }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }.dropFirst(Self.daysKept)
            for file in old { try FileManager.default.removeItem(at: file) }
        }
    }

    /// A copy to hand to the window that asks where it should go.
    func temporaryCopy() async throws -> BackupFile {
        let vault = vault
        return try await Task.detached {
            let file = FileManager.default.temporaryDirectory.appending(path: "Fort Mox \(Self.day).\(Self.type)")
            try Self.write(vault, to: file)
            return BackupFile(url: file, copies: try Self.look(file).cards)
        }.value
    }

    /// Fetches the chosen file into the app and says what is in it.
    func take(_ file: URL) async throws -> Contents {
        let copy = FileManager.default.temporaryDirectory.appending(path: "chosen.\(Self.type)")
        chosen = nil
        let found = try await Task.detached {
            let allowed = file.startAccessingSecurityScopedResource()
            defer { if allowed { file.stopAccessingSecurityScopedResource() } }
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: file, to: copy)
            var contents = Contents()
            let found = try Self.look(copy)
            (contents.copies, contents.decks, contents.orders) = (found.cards, found.decks, found.orders)
            contents.savedAt = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.ISO8601Format()
            return contents
        }.value
        chosen = copy
        return found
    }

    /// Puts the file from `take` in place of what the phone has, after saving that.
    func restore() async throws {
        guard let chosen else { throw Problem("Choose a file first.") }
        let vault = vault
        try await Task.detached {
            try Self.keep(vault, before: "restoring")
            try vault.restore(chosen.path)
        }.value
        self.chosen = nil
        try? FileManager.default.removeItem(at: chosen)
    }

    /// A copy of what the phone has, before something else takes its place.
    func keep(before what: String) async throws {
        let vault = vault
        try await Task.detached { try Self.keep(vault, before: what) }.value
    }

    private nonisolated static func keep(_ vault: Vault, before what: String) throws {
        try Files.make(Files.backups)
        let time = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits)", timeZone: .current, calendar: .init(identifier: .gregorian)))
        try write(vault, to: Files.backups.appending(path: "Fort Mox before \(what) \(time).\(type)"))
    }

    private nonisolated static var day: String { Date.now.formatted(.iso8601.year().month().day()) }

    /// Never leaves half a file under the final name.
    private nonisolated static func write(_ vault: Vault, to file: URL) throws {
        let half = file.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: half)
        try vault.save(half.path)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: half)
    }

    private nonisolated static func look(_ file: URL) throws -> (cards: Int, decks: Int, orders: Int) {
        let found = try Vault.look(file.path)
        return (found["cards"]?.intValue ?? 0, found["decks"]?.intValue ?? 0, found["orders"]?.intValue ?? 0)
    }
}

struct BackupFile: Sendable {
    let url: URL, copies: Int
}
