import SwiftUI

/// Fetches cards from Scryfall and prices from Cardmarket, and has the catalogue read them.
@MainActor @Observable
final class Updates {
    enum What: String { case needed, everything, links }
    /// See UpdateState in web/src/api/types.ts.
    enum State: Encodable, Equatable {
        /// `done`: what came of reading your own files.
        case idle(error: String?, done: String? = nil)
        /// `part` of 1 when it is known how long the step takes.
        case running(step: String, part: Double?)

        /// "Getting today's prices 40%"
        var words: String? { if case .running(let step, let part) = self { step + (part.map { " \(Int($0 * 100))%" } ?? "") } else { nil } }
        var step: String? { if case .running(let step, _) = self { step } else { nil } }
        var error: String? { if case .idle(let error, _) = self { error } else { nil } }
        var done: String? { if case .idle(_, let done) = self { done } else { nil } }

        private enum Keys: CodingKey { case step, part, error, done }
        func encode(to encoder: any Encoder) throws {
            var out = encoder.container(keyedBy: Keys.self)
            try out.encode(step, forKey: .step)
            switch self {
            case .idle(let error, let done):
                try out.encode(error, forKey: .error)
                try out.encode(done, forKey: .done)
            case .running(_, let part): try out.encode(part, forKey: .part)
            }
        }
    }

    private(set) var state = State.idle(error: nil)
    /// The scanner's card list has changed.
    @ObservationIgnored var onNewCards: (() -> Void)?
    @ObservationIgnored var onDone: (() -> Void)?

    @ObservationIgnored private let vault: Vault
    /// Match cards and prices once more after what runs now, because you picked another printing meanwhile.
    @ObservationIgnored private var linksAsked = false
    @ObservationIgnored private var lastTry = Date.distantPast
    private nonisolated static let cardmarket = "https://downloads.s3.cardmarket.com/productCatalog/"
    private nonisolated static let cardsStayFresh: TimeInterval = 7 * 24 * 3600, tryAgainAfter: TimeInterval = 3 * 3600

    init(vault: Vault) { self.vault = vault }

    /// Nothing is fetched by itself before the first start has been completed, or twice within a few hours.
    func daily() {
        guard Date.now.timeIntervalSince(lastTry) > Self.tryAgainAfter, let known = try? Known(vault), known.listings > 0, known.pricesOld || known.cardsOld else { return }
        start(.needed)
    }

    func start(_ what: What) {
        guard state.step == nil else {
            linksAsked = linksAsked || what == .links
            return
        }
        begin(what == .links ? "Matching cards and prices" : "Looking for new cards and prices") { .idle(error: try await self.run(what)) }
    }

    /// Reads price guides you kept, also zips of them.
    func importPrices(_ files: [URL]) throws {
        guard state.step == nil else { throw Problem("The app is getting new prices. Try again when it's done.") }
        begin("Reading price guides") { [vault] in
            // a hundred files take a minute, and the phone would go to sleep
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            return .idle(error: nil, done: try await Task.detached(priority: .userInitiated) {
                let allowed = files.filter { $0.startAccessingSecurityScopedResource() }
                defer { for file in allowed { file.stopAccessingSecurityScopedResource() } }
                // a file that is only in the cloud comes to the phone first
                for file in files { NSFileCoordinator().coordinate(readingItemAt: file, error: nil) { _ in } }
                let read = try vault.importPrices(files.map(\.path)) { done, all in
                    Task { @MainActor in self.state = .running(step: "Reading price guides", part: Double(done) / Double(all)) }
                }
                try vault.update(CardFiles()) { step in Task { @MainActor in self.state = .running(step: step, part: nil) } }
                return try Self.told(read)
            }.value)
        }
    }

    /// "95 days added, 21 July 2026 to 25 December 2026. 27 files were of days that were already there."
    private nonisolated static func told(_ read: [String: Any]) throws -> String {
        let days = read["days"] as? Int ?? 0, known = read["known"] as? Int ?? 0, unread = read["unread"] as? [String] ?? []
        func day(_ key: String) -> String {
            guard let text = read[key] as? String, let date = try? Date(text, strategy: .iso8601.year().month().day()) else { return "" }
            return date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: "en_GB"), timeZone: .gmt))
        }
        var said: [String] = []
        if days > 0 { said.append(days == 1 ? "\(day("first")) added." : "\(days) days added, \(day("first")) to \(day("last")).") }
        if known > 0 { said.append(known == 1 ? "1 file was of a day that was already there." : "\(known) files were of days that were already there.") }
        if !unread.isEmpty {
            let names = unread.prefix(3).joined(separator: ", ") + (unread.count > 3 ? " and \(unread.count - 3) more" : "")
            said.append("Not a price guide, or damaged: \(names).")
        }
        if said.isEmpty { said.append("There were no files in it.") }
        guard days + known > 0 else { throw Problem(said.joined(separator: " ")) }
        return said.joined(separator: " ")
    }

    /// One thing at a time.
    private func begin(_ step: String, _ work: @escaping () async throws -> State) {
        state = .running(step: step, part: nil)
        Task {
            // so that it can finish when you leave the app for a moment
            let time = UIApplication.shared.beginBackgroundTask()
            defer { UIApplication.shared.endBackgroundTask(time) }
            let end: State
            do { end = try await work() } catch { end = .idle(error: error.localizedDescription) }
            state = end
            onDone?()
            if linksAsked {
                linksAsked = false
                start(.links)
            }
        }
    }

    /// Returns what went wrong when it could go on without it.
    private func run(_ what: What) async throws -> String? {
        let files = CardFiles()
        var missed: String?
        if what != .links {
            lastTry = .now
            try Files.make(Files.downloads)
            let known = try Known(vault), first = known.listings == 0
            func attempt(_ work: () async throws -> Void) async throws {
                do { try await work() } catch {
                    if first { throw error }
                    missed = error.localizedDescription
                }
            }
            if first || what == .everything || known.cardsOld {
                try await attempt {
                    let lists = try await scryfallFiles()
                    if let cards = lists["default_cards"], cards.updated_at != known.cardsMade {
                        files.cards = try await download(cards.jsonl_download_uri, as: "cards", "Getting every card from Scryfall", size: cards.compressed_size)
                        files.cardsMade = cards.updated_at
                    }
                    if let tags = lists["oracle_tags"], tags.updated_at != known.tagsMade {
                        files.tags = try await download(tags.jsonl_download_uri, as: "tags", "Getting what cards do from Scryfall", size: tags.compressed_size)
                        files.tagsMade = tags.updated_at
                    }
                }
                try await attempt {
                    files.products = try await download(Self.cardmarket + "productList/products_singles_1.json", as: "products", "Getting Cardmarket's list of cards")
                }
            }
            if first || what == .everything || known.pricesOld {
                try await attempt { files.prices = try await download(Self.cardmarket + "priceGuide/price_guide_1.json", as: "prices", "Getting today's prices") }
            }
        }
        defer { for file in [files.cards, files.tags, files.products, files.prices].compactMap({ $0 }) { try? FileManager.default.removeItem(atPath: file) } }
        let vault = vault
        try await Task.detached(priority: .userInitiated) {
            try vault.update(files) { step in Task { @MainActor in self.state = .running(step: step, part: nil) } }
            if files.cards != nil || !Files.exists(Files.cardList) {
                let fresh = Files.data.appending(path: "cards.new")
                try vault.writeCardList(fresh.path)
                _ = try FileManager.default.replaceItemAt(Files.cardList, withItemAt: fresh)
                await self.onNewCards?()
            }
        }.value
        return missed
    }

    /// What the phone has now.
    private struct Known {
        var listings = 0, latestPrices: String?, cardsMade: String?, tagsMade: String?

        init(_ vault: Vault) throws {
            let row = try vault.rows("""
                SELECT (SELECT COUNT(*) FROM cm_product) AS listings, (SELECT MAX(guide_date) FROM price_snapshot) AS prices,
                       (SELECT value FROM app_state WHERE key = 'cards.made') AS cards, (SELECT value FROM app_state WHERE key = 'tags.made') AS tags
                """).first ?? [:]
            listings = row["listings"] as? Int ?? 0
            latestPrices = row["prices"] as? String
            cardsMade = row["cards"] as? String
            tagsMade = row["tags"] as? String
        }

        var pricesOld: Bool { (latestPrices ?? "") < Date.now.formatted(.iso8601.year().month().day()) }
        var cardsOld: Bool {
            guard let made = cardsMade.flatMap({ try? Date(String($0.prefix(10)), strategy: .iso8601.year().month().day()) }) else { return true }
            return Date.now.timeIntervalSince(made) > Updates.cardsStayFresh
        }
    }

    private struct ScryfallFile: Decodable {
        let type, updated_at, jsonl_download_uri: String
        let compressed_size: Double
    }

    private func scryfallFiles() async throws -> [String: ScryfallFile] {
        struct List: Decodable { let data: [ScryfallFile] }
        let (data, _) = try await URLSession.shared.data(for: Self.request("https://api.scryfall.com/bulk-data"))
        return Dictionary(uniqueKeysWithValues: try JSONDecoder().decode(List.self, from: data).data.map { ($0.type, $0) })
    }

    /// Downloads to a file and returns its path.
    private func download(_ address: String, as name: String, _ step: String, size: Double? = nil) async throws -> String {
        state = .running(step: step, part: size == nil ? nil : 0)
        let watcher = ProgressWatcher(total: size) { part in Task { @MainActor in if self.state.step == step { self.state = .running(step: step, part: part) } } }
        let (temporary, response) = try await URLSession.shared.download(for: Self.request(address), delegate: watcher)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Problem("\(step) failed: \(URL(string: address)?.host() ?? "the site") answered \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        let file = Files.downloads.appending(path: name)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temporary, to: file)
        return file.path
    }

    nonisolated static func request(_ address: String) -> URLRequest {
        var request = URLRequest(url: URL(string: address)!)
        request.setValue("FortMox/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "")", forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        return request
    }
}

/// Tells how far a download is, when the site or the caller knows its size.
private final class ProgressWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let total: Double?
    private let progress: @Sendable (Double) -> Void
    private var watch: NSKeyValueObservation?

    init(total: Double?, progress: @escaping @Sendable (Double) -> Void) {
        self.total = total
        self.progress = progress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watch = task.observe(\.countOfBytesReceived) { [total, progress] task, _ in
            guard let all = total ?? (task.countOfBytesExpectedToReceive > 0 ? Double(task.countOfBytesExpectedToReceive) : nil) else { return }
            progress(min(1, Double(task.countOfBytesReceived) / all))
        }
    }
}
