import WebKit

/// What GitHub's Mac runs in a simulator: the real app, with today's real cards and prices. "--self-test" checks everything,
/// before a build may go out; "--pages" only the pages, for work on those in a fraction of the time.
@MainActor
struct SimulatorCheck {
    private static let cards = [("ltr", "322"), ("5ed", "388"), ("mh3", "226"), ("aer", "175"), ("jou", "65"), ("dom", "241")]
    let shell: Shell

    static func runIfAsked(_ shell: Shell) {
        let everything = CommandLine.arguments.contains("--self-test")
        guard everything || CommandLine.arguments.contains("--pages") else { return }
        Task {
            do {
                try await SimulatorCheck(shell: shell).run(everything)
                print("SELF-TEST END")
                exit(0)
            } catch {
                print("Failed: \(error.localizedDescription)\nSELF-TEST END")
                exit(1)
            }
        }
    }

    private func run(_ everything: Bool) async throws {
        print("SELF-TEST")
        let window = shell.view.window, edges = window?.safeAreaInsets ?? .zero
        print("\(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "?"), window \(window?.bounds.size ?? .zero), page \(shell.view.bounds.size), edges \(edges)")
        try await waitFor("Get the cards", at: "/", "0-welcome")
        if everything { print(await Task.detached { SelfTest.run() }.value) }
        try await update(times: everything ? 2 : 1)
        try fillCollection()
        try await rules()
        if everything { try await scan() }
        try await screens()
        guard everything else { return }
        try await killPages()
        try await backup()
    }

    private func check(_ good: Bool, _ what: @autoclosure () -> String) throws { if !good { throw Problem(what()) } }
    private func number(_ sql: String) throws -> Int { try shell.vault.rows("SELECT (\(sql)) AS n").first?["n"] as? Int ?? -1 }

    // MARK: cards and prices

    private func update(times: Int) async throws {
        for _ in 0..<times {
            var step: String?, since = Date.now
            let start = Date.now
            shell.updates.start(.everything)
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

    // MARK: rules

    /// Native pages get from the rules what web pages do, at a bearable speed, and each hears of the other's changes.
    private func rules() async throws {
        let rules = shell.rules
        func timed<Answer>(_ what: String, _ ask: () async throws -> Answer) async throws -> Answer {
            let start = Date.now
            let answer = try await ask()
            print("Rules, \(what): \(Self.seconds(start))")
            return answer
        }
        let status = try await timed("start and status") { try await rules.status() }
        try check(status.collectionCards == 2500, "the rules count \(status.collectionCards) cards")
        let owned = try await timed("collection") { try await rules.collection() }
        try check(owned.map(\.quantity).reduce(0, +) == 2500 && owned.allSatisfy { ($0.valueCents ?? 0) > 0 }, "the collection is wrong")
        _ = try await timed("collection again") { try await rules.collection() }
        let found = try await timed("search") { try await rules.search(Search(q: "t:goblin", unique: true, sort: .priceDesc, limit: 60)) }
        try check(found.cards.count == 60 && found.count > 400, "\(found.count) goblins")
        let card = try await timed("card") { try await rules.card(owned[0].card.idProduct) }
        try check(card.card == owned[0].card, "the card page has another card")
        let movers = try await timed("movers") { try await rules.movers(MoversAsked()) }
        try check(!movers.to.isEmpty, "no dates for the movers")
        let deck = try await timed("deck") { try await rules.deck(1) }
        try check(deck.summary.cards == 100, "the deck has \(deck.summary.cards) cards")

        do {
            _ = try await rules.changeDeckCard(99, cardId: 1, to: DeckCardChange(quantity: 1))
            throw Problem("a deck that isn't there was changed")
        } catch { try check(error.localizedDescription == "No such card in this deck", error.localizedDescription) }

        try await waitFor("Test deck", at: "/decks", "5-decks")
        let made = try await rules.createDeck("Made natively", format: "modern")
        try await wait("the web page shows a deck made natively", until: "Made natively")
        try await rules.deleteDeck(made.id)
        // many at once must neither mix up nor block each other
        let names = try await withThrowingTaskGroup(of: (Int, Int).self) { group in
            for entry in owned.prefix(50) { group.addTask { (entry.card.idProduct, try await rules.card(entry.card.idProduct).card.idProduct) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        try check(names.count == 50 && names.allSatisfy { $0.0 == $0.1 }, "answers were mixed up")
    }

    private func wait(_ what: String, until text: String) async throws {
        let start = Date.now
        while await javaScript("document.body.innerText")?.contains(text) != true {
            try check(Date.now.timeIntervalSince(start) < 10, "it takes too long until \(what)")
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: screens

    private func screens() async throws {
        let card = try number("SELECT id_product FROM copy LIMIT 1")
        for (text, path, name) in [("Collection value", "/", "1-home"), ("2.500 copies", "/cards", "2-cards"), ("cards", "/cards?scope=all&q=t:goblin", "3-search"),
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
        let layout = await javaScript("""
            (() => { const page = document.querySelector('.page'), grid = document.querySelector('.grid'); if (!page) return 'fine'
              const wrong = []
              const scroller = document.querySelector('.scroller'), tabs = document.querySelector('.nav')
              scroller.scrollTo(0, 600)
              if (scrollY || Math.abs(tabs.getBoundingClientRect().bottom - innerHeight) > 1) wrong.push('the tabs move along')
              scroller.scrollTo(0, 0)
              if (Math.max(document.documentElement.scrollWidth, scroller.scrollWidth) > innerWidth) wrong.push('wider than the screen')
              if (getComputedStyle(page).paddingLeft !== '16px') wrong.push('margin ' + getComputedStyle(page).paddingLeft)
              if (grid && getComputedStyle(grid).gridTemplateColumns.split(' ').length !== 2) wrong.push('not two cards in a row')
              return wrong.join(', ') || 'fine' })()
            """)
        try check(layout == "fine", "\(path) looks wrong: \(layout ?? "?")")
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

    private var model: ScanModel { shell.scanner }

    /// Lays drawn cards under the camera one after the other, and closes the scanner while the last ones are still unknown.
    private func scan() async throws {
        let scanner = try await model.scanner()
        await javaScript("window.webkit.messageHandlers.shell.postMessage(['scan']).then(() => { window.scannerClosed = 'closed' }); ''")
        try await wait("the scanner opens") { model.stage == .ready }
        model.set(zoom: 3)
        model.set(light: true)
        try await wait("zoom and light change") { model.settings == .init(zoom: 3, light: true) }
        model.set(light: false)
        guard let table = scanner.drawnTable(with: nil, number: nil) else { throw Problem("no table drawn") }
        for (i, card) in Self.cards.enumerated() {
            guard let picture = scanner.drawnTable(with: card.0, number: card.1) else { throw Problem("\(card) wasn't drawn") }
            let start = Date.now
            try await show(picture) { model.items.count == i + 1 }
            print("\(card.0) \(card.1): photographed after \(Self.seconds(start)), \(try number("SELECT COUNT(*) FROM scan WHERE state = 'new'")) not known yet")
            for _ in 0..<3 {
                await model.camera.show(table)
                try await Task.sleep(for: .milliseconds(160))
            }
        }
        try check(model.items.count == Self.cards.count, "\(model.items.count) cards were taken")
        try check(model.count == Self.cards.count, "the scanner counts \(model.count) cards")
        try await Task.sleep(for: .seconds(1))
        try Files.make(URL.documentsDirectory.appending(path: "screenshots"))
        try photograph("12-scanner")
        try await wait("every card is known", seconds: 90) { try number("SELECT COUNT(*) FROM scan WHERE state = 'new'") == 0 }
        for (item, card) in zip(model.items, Self.cards) {
            guard case .known(let r, let finishes, _) = item.state else { throw Problem("\(card) ended as \(item.state)") }
            let found = r.versions.map { "\($0.set) \($0.number)" }, wanted = "\(card.0) \(card.1)"
            print("\(wanted): \(r.verdict), found \(found), asks \(r.askVersion), \(finishes), \(r.milliseconds.mapValues(Int.init).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")) ms")
            try check(r.verdict == .sure && found.contains(wanted) && (r.askVersion || found.first == wanted), "wrong answer for \(wanted)")
        }
        try await Task.sleep(for: .seconds(2))  // for the card pictures
        try photograph("13-scanner-known")
        model.chosen = model.items[2].id
        try await Task.sleep(for: .seconds(1))
        try photograph("14-scanner-open")

        let bear = model.items[2].id  // mh3 226 comes in foil too
        model.setFinish("foil", for: bear)
        try check(try number("SELECT COUNT(*) FROM scan WHERE uuid = '\(bear.uuidString)' AND finish = 'foil'") == 1, "the finish wasn't saved")
        model.remove(model.items[5].id)
        try check(model.count == 5, "a removed card still counts")
        let twice = CardPhoto(id: UUID(), jpeg: try Data(contentsOf: ScanLog.photo(bear)), outline: nil)
        model.take(twice)
        model.take(twice)
        try check(try number("SELECT COUNT(*) FROM scan") == 7, "a photo sent twice was saved twice")
        shell.closeScanner()
        try await wait("the scanner closes") { model.stage == .closed }
        try await wait("a card is recognised after the scanner closed", seconds: 30) { try number("SELECT COUNT(*) FROM scan WHERE state = 'new'") == 0 }
        try await Task.sleep(for: .seconds(1))
        try check(await javaScript("window.scannerClosed") == "closed", "the page wasn't told that the scanner closed")

        // as after the phone stopped the app: one with its photo, one without
        let left = UUID(), lost = UUID()
        try FileManager.default.copyItem(at: ScanLog.photo(bear), to: ScanLog.photo(left))
        for id in [left, lost] {
            try shell.vault.change([("INSERT INTO scan (uuid, session_id, taken_at, state) VALUES (:id, (SELECT MAX(id) FROM scan_session), '2026-01-01T10:00:00Z', 'new')", ["id": id.uuidString])])
        }
        model.finishWaiting()
        try await wait("the cards that were left are looked at", seconds: 30) { try number("SELECT COUNT(*) FROM scan WHERE state = 'new'") == 0 }
        try check(try number("SELECT COUNT(*) FROM scan WHERE uuid = '\(left.uuidString)' AND printing_id IS NOT NULL") == 1, "the card that was left isn't known")
        try check(try number("SELECT COUNT(*) FROM scan WHERE uuid = '\(lost.uuidString)' AND printing_id IS NULL") == 1, "a card without a photo got a name")
        try check(try number("SELECT COUNT(*) FROM scan_session") == 1, "the scans are in more than one session")
        try check(model.trouble == nil, model.trouble ?? "")
        try await waitFor("8 cards to add", at: "/scan", "10-scan")
        try await waitFor("Which card?", at: "/scan/add", "11-scan-add")
        print(model.report)
    }

    /// The same picture again and again, as a camera above a card that lies still.
    private func show(_ picture: CVPixelBuffer, until done: () -> Bool) async throws {
        let start = Date.now
        while !done() {
            try check(Date.now.timeIntervalSince(start) < 15, "the card isn't seen: \(model.hint)")
            await model.camera.show(picture)
            try await Task.sleep(for: .milliseconds(33))
        }
    }

    private func wait(_ what: String, seconds: Double = 20, until done: () throws -> Bool) async throws {
        let start = Date.now
        while try !done() {
            try check(Date.now.timeIntervalSince(start) < seconds, "it takes too long until \(what)")
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func photograph(_ name: String) throws {
        guard let window = shell.view.window else { return }
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try picture.pngData()?.write(to: URL.documentsDirectory.appending(path: "screenshots/\(name).png"))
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
