import Foundation

/// Where the app keeps things.
enum Files {
    /// Your cards and the catalogue; part of the iPhone's own backup, except the catalogue.
    static let data = URL.applicationSupportDirectory.appending(path: "data", directoryHint: .isDirectory)
    static let cardList = data.appending(path: "cards.tsv")
    /// Downloads and pictures: the phone may clear these when it runs out of space.
    static let downloads = URL.cachesDirectory.appending(path: "downloads", directoryHint: .isDirectory)
    static let pictures = URL.cachesDirectory.appending(path: "images", directoryHint: .isDirectory)
    /// A copy of the cloud backup's repository. It is fetched again when it is gone.
    static let repository = URL.cachesDirectory.appending(path: "cloud.git", directoryHint: .isDirectory)
    /// In Documents, so they show in the Files app.
    static let backups = URL.documentsDirectory.appending(path: "Backups", directoryHint: .isDirectory)
    static let scans = URL.documentsDirectory.appending(path: "scans", directoryHint: .isDirectory)

    static func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }
    static func make(_ folder: URL) throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    /// Opens the databases, which are made on the first start.
    static func openVault() throws -> Vault {
        try make(data)
        let vault = try Vault(folder: data.path, sql: Bundle.main.resourceURL!.appending(path: "sql").path)
        // what can be downloaded again doesn't belong in the iPhone's backup
        var skip = URLResourceValues()
        skip.isExcludedFromBackup = true
        for var file in [data.appending(path: "catalog.db"), cardList] where exists(file) { try? file.setResourceValues(skip) }
        return vault
    }
}

struct Problem: LocalizedError {
    var errorDescription: String?
    init(_ why: String) { errorDescription = why }
}

extension Vault {
    /// Rows as dictionaries, by column name.
    func rows(_ sql: String, _ params: [String: Any] = [:]) throws -> [[String: Any]] {
        struct Unreadable: Error {}
        let request = try JSONSerialization.data(withJSONObject: ["sql": sql, "params": params])
        let answer = try JSONSerialization.jsonObject(with: Data(query(String(decoding: request, as: UTF8.self)).utf8)) as? [String: Any]
        guard let columns = answer?["columns"] as? [String], let rows = answer?["rows"] as? [[Any]] else { throw Unreadable() }
        return rows.map { Dictionary(uniqueKeysWithValues: zip(columns, $0)) }
    }

    /// All steps or none; done once, however often it is sent with this id. Says how many rows each step changed.
    @discardableResult
    func change(id: String = UUID().uuidString, _ steps: [(sql: String, params: [String: Any])]) throws -> [Int] {
        struct Done: Decodable { let count: Int }
        let request = try JSONSerialization.data(withJSONObject: ["id": id, "steps": steps.map { ["sql": $0.sql, "params": $0.params] }])
        return try JSONDecoder().decode([Done].self, from: Data(change(String(decoding: request, as: UTF8.self)).utf8)).map(\.count)
    }
}
