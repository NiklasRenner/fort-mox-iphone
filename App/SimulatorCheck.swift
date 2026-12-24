import WebKit

/// What GitHub's Mac runs in a simulator before a build may go out: the real app, with today's real cards and prices.
@MainActor
struct SimulatorCheck {
    private static let cards = [("ltr", "322"), ("5ed", "388"), ("mh3", "226"), ("aer", "175"), ("jou", "65"), ("dom", "241")]
    let shell: Shell

    static func runIfAsked(_ shell: Shell) {
        guard CommandLine.arguments.contains("--self-test") else { return }
        Task {
            do {
                try await SimulatorCheck(shell: shell).run()
                print("SELF-TEST END")
                exit(0)
            } catch {
                print("Failed: \(error.localizedDescription)\nSELF-TEST END")
                exit(1)
            }
        }
    }

    private func run() async throws {
        print("SELF-TEST")
        let window = shell.view.window, edges = window?.safeAreaInsets ?? .zero
        print("\(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "?"), window \(window?.bounds.size ?? .zero), page \(shell.view.bounds.size), edges \(edges)")
        try await waitFor("Get the cards", at: "/", "0-welcome")
        print(await Task.detached { SelfTest.run() }.value)
        try await updateEverything()
        try fillCollection()
        try await screens()
        try await killPages()
        try await scan()
        try await backup()
    }

    private func check(_ good: Bool, _ what: @autoclosure () -> String) throws { if !good { throw Problem(what()) } }
    private func number(_ sql: String) throws -> Int { try shell.vault.rows("SELECT (\(sql)) AS n").first?["n"] as? Int ?? -1 }

    // MARK: cards and prices

    private func updateEverything() async throws {
        for what in [Updates.What.everything, .everything] {
            var step: String?, since = Date.now
            let start = Date.now
            shell.updates.start(what)
            while let now = shell.updates.state.step {
                if now != step {
                    if let step { print("  \(step): \(Self.seconds(since))") }
                    (step, since) = (now, .now)
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            if let step { print("  \(step): \(Self.seconds(since))") }
            if let error = shell.updates.state.error { throw Problem(error) }
            print("Update: \(Self.seconds(start)), \(try number("SELECT COUNT(*) FROM scryfall_card")) printings, \(try number("SELECT COUNT(*) FROM product")) listings, \(try number("SELECT COUNT(*) FROM current_price")) with a price")
        }
        try check(try number("SELECT COUNT(*) FROM product WHERE link_certain = 1") > 80_000, "too few listings matched for certain")
    }

    private static func seconds(_ since: Date) -> String { "\(Date.now.timeIntervalSince(since).formatted(.number.precision(.fractionLength(2)))) s" }

    /// About as many cards as a real collection.
    private func fillCollection() throws {
        try shell.vault.change([
            ("""
             INSERT INTO copy (id_product, condition, unit_price_cents, acquired_on, added_at)
             SELECT p.id_product, 'NM', 100, '2026-01-01', '2026-01-01T10:00:00Z' FROM product p JOIN current_price c ON c.id_product = p.id_product
             WHERE p.is_mtg = 1 AND p.hidden = 0 AND c.value > 100 ORDER BY p.id_product LIMIT 2500
             """, [:]),
            ("INSERT INTO deck (name, created_at, updated_at) VALUES ('Test deck', '2026-01-01T10:00:00Z', '2026-01-01T10:00:00Z')", [:]),
            ("""
             INSERT INTO deck_card (deck_id, board, scryfall_id, quantity, added_at)
             SELECT (SELECT MAX(id) FROM deck), 'main', printing_id, 1, '2026-01-01T10:00:00Z' FROM product WHERE printing_id IS NOT NULL GROUP BY oracle_id LIMIT 100
             """, [:]),
        ])
        try check(try number("SELECT COUNT(*) FROM owned_item") == 2500, "the collection wasn't filled")
    }

    // MARK: screens

    private func screens() async throws {
        let card = try number("SELECT id_product FROM copy LIMIT 1")
        for (text, path, name) in [("Collection value", "/", "1-home"), ("2500 copies", "/cards", "2-cards"), ("cards", "/cards?scope=all&q=t:goblin", "3-search"),
                                   ("Prices", "/card/\(card)", "4-card"), ("Test deck", "/decks", "5-decks"), ("/100", "/decks/1", "6-deck"), ("Market movers", "/market", "7-market"),
                                   ("Cards and prices", "/settings/data", "8-data"), ("Save a copy", "/settings/backup", "9-backup")] {
            try await waitFor(text, at: path, name)
        }
    }

    @discardableResult private func javaScript(_ code: String) async -> String? { try? await shell.view.evaluateJavaScript(code) as? String }

    /// Opens a page, waits for a text on it, and takes a picture.
    private func waitFor(_ text: String, at path: String, _ picture: String) async throws {
        shell.view.load(URLRequest(url: URL(string: path, relativeTo: WebFiles.start)!))
        let start = Date.now
        var page = ""
        while !page.contains(text) {
            try check(Date.now.timeIntervalSince(start) < 20, "\(path) doesn't show \"\(text)\" but: \(page.prefix(600))")
            try await Task.sleep(for: .milliseconds(20))
            page = await javaScript("document.querySelector('.error') ? 'ERROR ' + document.body.innerText : document.body.innerText") ?? ""
            try check(!page.hasPrefix("ERROR"), "\(path) shows an error: \(page.prefix(600))")
        }
        print("\(path): \(Self.seconds(start))")
        try await Task.sleep(for: .seconds(2))  // for the card pictures
        let folder = URL.documentsDirectory.appending(path: "screenshots")
        try Files.make(folder)
        try await shell.view.takeSnapshot(configuration: nil).pngData()?.write(to: folder.appending(path: "\(picture).png"))
    }

    /// The phone stops web pages when memory runs short; also in the middle of saving.
    private func killPages() async throws {
        #if targetEnvironment(simulator)
        for round in 0..<20 {
            if round % 2 == 0 {
                await javaScript("""
                    for (let i = 0; i < 40; i++) window.webkit.messageHandlers.shell.postMessage(['change', JSON.stringify({ id: 'kill \(round) ' + i, steps: ['a', 'b'].map((part) => ({
                      sql: "INSERT INTO copy (id_product, condition, acquired_on, added_at, note, language) VALUES (1, 'NM', '2026-01-01', '2026-01-01', :note, :part)",
                      params: { note: 'kill \(round) ' + i, part } })) })]); 'sent'
                    """)
                try await Task.sleep(for: .milliseconds(Int.random(in: 0...40)))
            }
            shell.view.perform(NSSelectorFromString("_killWebContentProcess"))
            let start = Date.now
            while await javaScript("document.querySelector('.nav') ? 'here' : ''") != "here" {
                try check(Date.now.timeIntervalSince(start) < 20, "the page didn't come back after kill \(round)")
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        let saved = try number("SELECT COUNT(DISTINCT note) FROM copy WHERE note LIKE 'kill%'")
        let odd = try number("SELECT COUNT(*) FROM (SELECT 1 FROM copy WHERE note LIKE 'kill%' GROUP BY note HAVING COUNT(*) <> 2 OR COUNT(DISTINCT language) <> 2)")
        print("Page stopped 20 times, 10 while saving: \(saved) changes saved, \(odd) of them not exactly once")
        try check(saved > 0 && odd == 0, "changes were lost or doubled")
        try shell.vault.change([("DELETE FROM copy WHERE note LIKE 'kill%'", [:])])
        #endif
    }

    // MARK: scanner

    private func scan() async throws {
        let scanner = try await Task.detached { try SendableScanner.make() }.value
        for (set, number) in Self.cards {
            let r = try scanner.value.scanDrawnPhoto(of: set, number: number)
            let found = r.versions.map { "\($0.set) \($0.number)" }
            print("\(set) \(number): sure \(r.verdict == .sure), found \(found), asks \(r.askVersion), \(Int(truncating: r.milliseconds["total"] ?? 0)) ms, \(r.picturesDownloaded) downloads")
            try check(r.verdict == .sure && found.contains("\(set) \(number)") && (r.askVersion || found.first == "\(set) \(number)"), "wrong answer for \(set) \(number)")
            shell.scanner.add(.init(id: UUID(), result: r))
        }
        try await scannerScreen(scanner)
        try await waitFor("6 cards waiting", at: "/scan", "10-scan")
        try await waitFor("6 scans picked", at: "/scan/add", "11-scan-add")
        let start = Date.now, r = try scanner.value.scanDrawnPhoto(of: "ltr", number: "322")
        for _ in 0..<100 {
            let scan = ScanWorker.Scan(id: UUID(), result: r)
            shell.scanner.add(scan)
            shell.scanner.add(scan)  // sent twice, saved once
        }
        print("100 scans saved behind the page: \(Self.seconds(start))")
        try check(shell.scanner.trouble == nil, shell.scanner.trouble ?? "")
        try check(try number("SELECT COUNT(*) FROM scan") == 106, "not every scan was saved exactly once")
        try check(try number("SELECT COUNT(*) FROM scan_session") == 1, "the scans are in more than one session")
    }

    /// Opens the scanner as the Scan page does, changes the finish of the last card, and closes it again.
    private func scannerScreen(_ scanner: SendableScanner) async throws {
        await javaScript("window.webkit.messageHandlers.shell.postMessage(['scan']).then(() => { window.scannerClosed = 'closed' }); ''")
        let start = Date.now
        while shell.scanner.stage != .ready {
            try check(Date.now.timeIntervalSince(start) < 20, "the scanner doesn't open: \(shell.scanner.stage)")
            try await Task.sleep(for: .milliseconds(50))
        }
        let id = UUID()
        shell.scanner.add(.init(id: id, result: try scanner.value.scanDrawnPhoto(of: "mh3", number: "226")))
        shell.scanner.setFinish("foil")
        try await Task.sleep(for: .seconds(2))
        if let window = shell.view.window {
            let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try picture.pngData()?.write(to: URL.documentsDirectory.appending(path: "screenshots/12-scanner.png"))
        }
        try check(try number("SELECT COUNT(*) FROM scan WHERE uuid = '\(id.uuidString)' AND finish = 'foil'") == 1, "the finish wasn't saved")
        shell.scanner.remove()
        try shell.vault.change([("DELETE FROM scan WHERE uuid = :id AND state = 'skipped'", ["id": id.uuidString])])
        shell.showsScanner = false
        try await Task.sleep(for: .seconds(2))
        try check(await javaScript("window.scannerClosed") == "closed", "the page wasn't told that the scanner closed")
    }

    // MARK: backup

    private func backup() async throws {
        let count = "SELECT (SELECT COUNT(*) FROM copy) * 1000000 + (SELECT COUNT(*) FROM deck_card) * 1000 + (SELECT COUNT(*) FROM scan)"
        let before = try number(count), file = try await shell.backups.temporaryCopy()
        try shell.vault.change([("DELETE FROM scan", [:]), ("DELETE FROM copy", [:]), ("DELETE FROM deck", [:])])
        let found = try await shell.backups.take(file.url)
        try check(found.copies == 2500 && found.decks == 1, "the backup holds \(found)")
        try await shell.backups.restore()
        try check(try number(count) == before, "the backup didn't bring everything back")
        print("Backup: \((try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) / 1000) kB, everything back")
    }
}
