import Foundation

/// Gets Scryfall's daily card file and turns it into the scanner's card list, on the phone.
enum CardListStore {
    static let folder = URL.applicationSupportDirectory.appending(path: "cards", directoryHint: .isDirectory)
    static let list = folder.appending(path: "cards.tsv")

    struct Report {
        var printings = 0, downloadSeconds = 0.0, readSeconds = 0.0, megabytes = 0.0
    }

    static var exists: Bool { FileManager.default.fileExists(atPath: list.path) }
    static var date: Date? { try? list.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }

    static func update(progress: @escaping @Sendable (Double) -> Void) async throws -> Report {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var report = Report()
        var start = Date.now
        let (index, _) = try await URLSession.shared.data(for: request("https://api.scryfall.com/bulk-data"))
        guard let file = try JSONDecoder().decode(BulkFiles.self, from: index).data.first(where: { $0.type == "default_cards" }) else {
            throw Problem(errorDescription: "Scryfall's file list has no card file.")
        }
        let watcher = ProgressWatcher(total: Double(file.compressed_size), progress: progress)
        let (temporary, response) = try await URLSession.shared.download(for: request(file.jsonl_download_uri), delegate: watcher)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(errorDescription: "Scryfall didn't send the card file.") }
        report.megabytes = Double(file.compressed_size) / 1e6
        report.downloadSeconds = Date.now.timeIntervalSince(start)

        start = .now
        // a new file first, so a failure keeps the old list
        let fresh = folder.appending(path: "cards.new")
        report.printings = try await Task.detached { try CardScanner.writeCardList(from: temporary.path, to: fresh.path).intValue }.value
        _ = try FileManager.default.replaceItemAt(list, withItemAt: fresh)
        report.readSeconds = Date.now.timeIntervalSince(start)
        return report
    }

    private static func request(_ address: String) -> URLRequest {
        var request = URLRequest(url: URL(string: address)!)
        request.setValue("FortMox/0.1", forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        return request
    }

    private struct BulkFiles: Decodable {
        struct File: Decodable {
            let type, jsonl_download_uri: String
            let compressed_size: Int
        }
        let data: [File]
    }
}

struct Problem: LocalizedError {
    var errorDescription: String?
}

private final class ProgressWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let total: Double
    private let progress: @Sendable (Double) -> Void
    private var watch: NSKeyValueObservation?

    init(total: Double, progress: @escaping @Sendable (Double) -> Void) {
        self.total = total
        self.progress = progress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watch = task.observe(\.countOfBytesReceived) { [total, progress] task, _ in
            progress(min(1, Double(task.countOfBytesReceived) / total))
        }
    }
}
