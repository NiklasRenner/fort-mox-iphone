#if targetEnvironment(simulator)
import SwiftUI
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
        try await wait("there is a window") { window != nil }
        print("\(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? "?"), window \(window?.bounds.size ?? .zero), edges \(window?.safeAreaInsets ?? .zero)")
        try await Task.sleep(for: .seconds(1))
        try photograph("00-welcome")
        if everything { print(await Task.detached { SelfTest.run() }.value) }
        try await update(times: everything ? 2 : 1)
        try await Task.sleep(for: .seconds(2))
        try photograph("00-welcome-empty")
        try fillCollection()
        try await rules()
        do { try await fillHistory() } catch { Self.failed.append(error.localizedDescription) }
        do { try await importPrices() } catch { Self.failed.append(error.localizedDescription) }
        // each of these is done even if another fails: a run is too dear to learn only one thing from it
        var wrong: [String] = []
        for part in [screens, cloud, scan, webPages] + (everything ? [killPages, backup] : []) {
            do { try await part() } catch { wrong.append(error.localizedDescription) }
        }
        try check(wrong.isEmpty, wrong.joined(separator: "; "))
    }

    private func check(_ good: Bool, _ what: @autoclosure () throws -> String) throws { if !good { throw Problem(try what()) } }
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

    /// Made-up prices of the past ten weeks for your cards, and of a week ago for many others, so that there are graphs and movers.
    private func fillHistory() async throws {
        func made(_ day: String) -> String {
            let prices = ["low", "trend", "avg", "avg1", "avg7", "avg30", "low_foil", "trend_foil", "avg_foil", "avg1_foil", "avg7_foil", "avg30_foil"]
            let part = "(100 + (p.id_product % 41 - 20) * \(day) / 70 + (p.id_product * 7 + \(day) * \(day) * 13) % 9 - 4) / 100"
            return "SELECT p.id_product, DATE(p.guide_date, '-' || \(day) || ' days'), " + prices.map { "p.\($0) * \(part)" }.joined(separator: ", ")
        }
        try shell.vault.change([
            ("WITH RECURSIVE d(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM d WHERE n < 70) INSERT OR IGNORE INTO price_history \(made("d.n")) FROM d CROSS JOIN price_point p WHERE p.id_product IN (SELECT id_product FROM copy)", [:]),
            ("INSERT OR IGNORE INTO price_point \(made("7")) FROM price_point p WHERE p.id_product % 9 = 0", [:]),
            ("INSERT INTO price_snapshot SELECT DATE(guide_date, '-7 days'), created_at, source_file_id, product_count FROM price_snapshot", [:]),
        ])
        shell.updates.start(.links)
        try await wait("prices are worked out again", seconds: 60) { shell.updates.state.step == nil }
        try check(shell.updates.state.error == nil, shell.updates.state.error ?? "")
    }

    /// A price guide of 60 days ago, one of a day that is known, and something else.
    private func importPrices() async throws {
        let folder = FileManager.default.temporaryDirectory
        func guide(_ day: String, _ name: String) throws -> URL {
            let lines = try shell.vault.rows("SELECT id_product AS id, low, trend FROM price_point WHERE guide_date = (SELECT MAX(guide_date) FROM price_snapshot)").compactMap { row in
                (row["trend"] as? Int).map { #"{"idProduct":\#(row["id"] as? Int ?? 0),"low":\#(Double(row["low"] as? Int ?? $0) / 100),"trend":\#(Double($0) / 100)}"# }
            }
            let file = folder.appending(path: name)
            try Data(#"{"version":1,"createdAt":"\#(day)T02:44:58+0200","priceGuides":[\#(lines.joined(separator: ","))]}"#.utf8).write(to: file)
            return file
        }
        let days = try shell.vault.rows("SELECT MAX(guide_date) AS last, DATE(MAX(guide_date), '-60 days') AS old FROM price_snapshot").first ?? [:]
        let other = folder.appending(path: "other.json")
        try Data("{}".utf8).write(to: other)
        let files = try [guide(days["old"] as? String ?? "", "old.json"), guide(days["last"] as? String ?? "", "known.json"), other]
        let start = Date.now
        try shell.updates.importPrices(files)
        try await wait("the price guides are read", seconds: 60) { shell.updates.state.step == nil }
        print("Price guides: \(Self.seconds(start)), \(shell.updates.state.done ?? shell.updates.state.error ?? "nothing said")")
        try check(try number("SELECT COUNT(*) FROM past_price o JOIN past_guide g ON g.guide = o.guide WHERE g.guide_date = '\(days["old"] ?? "")'") > 50_000, "the old price guide wasn't kept")
        try check(shell.updates.state.done?.contains("other.json") == true, "nothing was said about the other file")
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
        let owned = try await timed("your cards") { try await rules.cards(.usual).cards }
        try check(owned.map(\.copies).reduce(0, +) == 2500 && owned.allSatisfy { ($0.value ?? 0) > 0 }, "the collection is wrong")
        _ = try await timed("your cards again") { try await rules.cards(.usual) }
        let found = try await timed("search") { try await rules.search(Search(q: "t:goblin", unique: true, sort: .price, limit: 60)) }
        try check(found.cards.count == 60 && found.count > 400, "\(found.count) goblins")
        let card = try await timed("card") { try await rules.cardView(owned[0].idProduct) }
        try check(card.idProduct == owned[0].idProduct, "the card page has another card")
        let movers = try await timed("movers") { try await rules.movers(MoversAsked()) }
        try check(!movers.to.isEmpty, "no dates for the movers")
        let deck = try await timed("deck") { try await rules.deckPage(1, by: .type, sort: .name) }
        try check(deck.cards == 100, "the deck has \(deck.cards) cards")

        do {
            _ = try await rules.changeDeckCard(99, cardId: 1, to: DeckCardChange(quantity: 1))
            throw Problem("a deck that isn't there was changed")
        } catch { try check(error.localizedDescription == "No such card in this deck", error.localizedDescription) }

        let before = shell.revision
        let made = try await rules.makePlace(.deck, name: "Made natively")
        try await wait("pages hear of a change") { shell.revision > before }
        try await rules.deletePlace(.deck, id: made.id)
        // many at once must neither mix up nor block each other
        let names = try await withThrowingTaskGroup(of: (Int, Int).self) { group in
            for entry in owned.prefix(50) { group.addTask { (entry.idProduct, try await rules.cardView(entry.idProduct).idProduct) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        try check(names.count == 50 && names.allSatisfy { $0.0 == $0.1 }, "answers were mixed up")
    }

    // MARK: screens

    private static var failed: [String] = []
    private var failed: [String] {
        get { Self.failed }
        nonmutating set { Self.failed = newValue }
    }
    private var window: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }

    /// Opens every native page and takes pictures of it.
    private func screens() async throws {
        let navigator = shell.navigator, rules = shell.rules
        // a second collection and a list, as if you had made them on the pages
        let all = try await rules.cards(.usual).cards, some = Array(all.dropFirst(60).prefix(14))
        let binder = PlaceKey(kind: .collection, id: try await rules.makePlace(.collection, name: "Binder").id), wants = PlaceKey(kind: .list, id: try await rules.makePlace(.list, name: "Wishlist").id)
        let moved = try await rules.moveCards(some.flatMap(\.nos), to: binder.id)
        try await rules.undo(moved.undo)
        try check(try await rules.placeView(.collection, id: binder.id).cards == 0, "a move wasn't taken back")
        _ = try await rules.moveCards(some.flatMap(\.nos), to: binder.id)
        _ = try await rules.addCards(.list, id: wants.id, cards: all.dropFirst(100).prefix(5).enumerated().map { i, tile in CardToAdd(idProduct: tile.idProduct, finish: i < 3 ? .any : .nonfoil, quantity: 1, anyPrinting: i < 3) })
        let home = try await rules.home()
        try check(home.collections.map(\.cards).reduce(0, +) == 2500 && home.collections[1].cards >= 14 && home.lists[0].cards == 5, "Home counts \(home.collections.map(\.cards)) and \(home.lists.map(\.cards))")
        let whole = PlaceKey(kind: .collection, id: home.collections[0].id), shelf = CardList(home.collections[0], of: whole)
        let start = Date.now, newest = try await rules.cards(.newest(of: whole)).cards
        print("All \(newest.count) cards behind a shelf: \(Self.seconds(start))")
        try check(shelf.newestOf == whole && shelf.count == newest.count && Array(newest.prefix(shelf.tiles.count)) == shelf.tiles, "a shelf isn't the start of its collection")
        try await look("01-last-of-shelf") { navigator.show(.home, [.card(shelf.tiles.last!.idProduct, foil: shelf.tiles.last!.foil, in: shelf)]) }
        try await look("01-home", also: 500) { navigator.show(.home, []) }
        UserDefaults.standard.set("lists", forKey: "home.shows")
        try await look("01-home-lists") { navigator.show(.home, []) }
        UserDefaults.standard.set("collections", forKey: "home.shows")
        try await look("01-collection", also: 500) { navigator.push(.place(binder)) }
        try check(navigator.target == binder, "adding doesn't start on the collection you are in")
        navigator.bar.typing(true, in: navigator.barInFront)
        try await Task.sleep(for: .seconds(1.5))
        try photograph("01-collection-typing")
        navigator.bar.endTyping()
        try await look("01-list") { navigator.show(.home, [.place(wants)]) }
        try await look("01-adding") { navigator.show(.home, [.place(wants), .adding(wants)]) }
        navigator.notice = Notice(text: "Added to Wishlist", action: .undo("[]"))
        try await Task.sleep(for: .seconds(1))
        try photograph("01-notice")
        navigator.notice = nil
        let marked = TileActions(selected: Set(some.prefix(3).map(\.id)), onToggle: { _ in }, onHold: { _ in })
        try await look("02-selecting", over: ScrollView { TileGrid(list: CardList("Binder", some), actions: marked) }.sheetLook())
        try await look("02-cards", also: 900) { navigator.show(.cards, []) }
        var asked = CardsAsked.usual
        (asked.mine, asked.q) = (false, "t:werewolf")
        try await look("03-search") { navigator.push(.cards(asked)) }
        if let window, let field = Self.field(in: window) {
            field.becomeFirstResponder()
            try await Task.sleep(for: .seconds(1.5))
            try photograph("03-typing")
            field.resignFirstResponder()
        } else { failed.append("no search field") }
        let found = try await rules.cards(.usual)
        try check(found.count > 1000 && found.cards.count == found.count, "the Cards page has \(found.count) cards")
        let list = CardList("Your cards", found.cards)
        try await look("04-card", also: 560, 1250, 2000) { navigator.show(.cards, [.card(found.cards[4].idProduct, foil: found.cards[4].foil, in: list)]) }
        try await look("05-card-of-set") { navigator.show(.cards, [.card(found.cards[40].idProduct, foil: false)]) }
        let first = found.cards[0], only = CardList("One card", [first])
        try await look("05-first-card") { navigator.show(.cards, [.card(first.idProduct, foil: first.foil, in: list)]) }
        try await look("05-only-card") { navigator.show(.cards, [.card(first.idProduct, foil: first.foil, in: only)]) }
        // two sides, two halves, and a creature with a spell
        for (name, sides, parts) in [("Valki, God of Lies", 2, 1), ("Fire // Ice", 1, 2), ("Bonecrusher Giant", 1, 2)] {
            guard let card = try await shell.rules.search(Search(q: name, unique: true, sort: .price, limit: 1)).cards.first else { throw Problem("no \(name)") }
            let said = try await shell.rules.cardView(card.idProduct).sides
            try check(said.count == sides && said.allSatisfy { $0.parts.count == parts }, "\(name) says \(said)")
            try await look("05-card-\(name.prefix(5).filter(\.isLetter))", also: 430) { navigator.show(.cards, [.card(card.idProduct, foil: false)]) }
        }
        try await look("06-decks") { navigator.show(.decks, []) }
        // as when the scanner needed the memory: a deck that changed then still has its picture
        Pictures.forget()
        try shell.vault.change([("UPDATE deck SET name = name || ' 2' WHERE id = 1", [:])])
        try await look("06-decks-changed") {}
        try shell.vault.change([("UPDATE deck SET name = REPLACE(name, ' 2', '') WHERE id = 1", [:])])
        try await look("07-deck", also: 700) { navigator.push(.deck(1)) }
        try await look("07-deck-add") { navigator.push(.adding(PlaceKey(kind: .deck, id: 1))) }
        if let window, let field = Self.field(in: window) {
            field.becomeFirstResponder()
            field.insertText("llanowar")
            try await Task.sleep(for: .seconds(2))
            try photograph("07-deck-add-found")
            field.resignFirstResponder()
        } else { failed.append("no search field for a deck") }
        var elves = CardsAsked.all
        elves.q = "llanowar"
        try check(try await rules.deckFinds(1, asked: elves).count > 3, "nothing found for a deck")
        try await look("08-market", also: 500) { navigator.show(.market, []) }
        let page = try await rules.deckPage(1, by: .type, sort: .name)
        try await look("09-deck-stats", over: ScrollView { DeckStats(page: page) }.sheetLook())
        var narrow = CardsAsked.all
        (narrow.colors, narrow.types, narrow.fromMana, narrow.toMana) = ("B", ["Creature", "Enchantment"], 2, 4)
        let narrowed = try await rules.cards(narrow), sets = try await rules.cardSets()
        try check(narrowed.count > 1000 && sets.count > 500, "\(narrowed.count) black creatures and enchantments for 2 to 4 mana")
        try await look("09-filtered") { navigator.show(.cards, [.cards(narrow)]) }
        for (name, open) in [("09-filters", { navigator.show(.cards, [.cards(narrow)]) }), ("09-filters-tab", { navigator.show(.cards, []) }), ("09-filters-yours", { navigator.show(.home, [.place(binder)]) })] {
            open()
            try await Task.sleep(for: .seconds(1.5))
            navigator.bar.filter(navigator.barInFront)
            try await Task.sleep(for: .seconds(1.5))
            try photograph(name)
            navigator.bar.filter(navigator.barInFront)
        }
        try await look("10-deck-card", over: DeckCardSheet(deckId: 1, page: page, cardId: page.sections[0].rows[0].id))
        try await look("12-deck-import", over: DeckImportSheet(into: nil))
        for (i, place) in [binder, wants, PlaceKey(kind: .deck, id: 1)].enumerated() {
            navigator.added(to: place)
            try await look("13-add-\(place.kind.word)", over: AddSheet(idProduct: found.cards[4 + i].idProduct, foil: false))
        }
        try await look("13-add-given", over: AddSheet(idProduct: found.cards[5].idProduct, foil: false, into: wants))
        for tile in found.cards[20..<26].reversed() { navigator.saw(CardSeen(idProduct: tile.idProduct, foil: tile.foil)) }
        try check(try await rules.tiles(navigator.seen).count >= 6, "the cards you looked at aren't found")
        try await look("16-home-seen", also: 800) { navigator.show(.home, []) }
        navigator.added(to: binder)
        try await look("14-add-many", over: AddManySheet(picks: some.prefix(5).map { Pick($0) }))
        try await look("15-move", over: CollectionSheet(title: "Move 3 cards to") { _ in })
        try await look("15-cover", over: CoverSheet(place: binder, tiles: some))
        navigator.show(.home, [])
        try check(failed.isEmpty, failed.joined(separator: "; "))
    }

    /// Goes somewhere, waits until that page has read what it shows, and takes a picture: at its top, and scrolled to each of `also`.
    private func look(_ name: String, also: CGFloat..., open: () -> Void) async throws {
        var read = false, troubles: [String] = []
        shell.onRead = { if let trouble = $0 { troubles.append(trouble) } else { read = true } }
        defer { shell.onRead = nil }
        shell.changed()
        open()
        let start = Date.now
        while !read, troubles.isEmpty, Date.now.timeIntervalSince(start) < 15 { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .seconds(2.5))  // for the card pictures
        if !read || !troubles.isEmpty { failed.append("\(name): \(troubles)") }
        try photograph(name)
        guard !also.isEmpty else { return }
        guard let window, let page = Self.page(in: window) else { return failed.append("\(name) doesn't scroll") }
        if page.contentSize.width > window.bounds.width + 1 { failed.append("\(name) is wider than the screen: \(page.contentSize)") }
        for (i, y) in also.enumerated() {
            page.setContentOffset(CGPoint(x: 0, y: min(y, max(0, page.contentSize.height - page.bounds.height + page.adjustedContentInset.bottom)) - page.adjustedContentInset.top), animated: false)
            try await Task.sleep(for: .seconds(1.5))
            try photograph("\(name)-\(i + 1)")
        }
    }

    /// The scrolling page you see.
    private static func page(in view: UIView) -> UIScrollView? {
        if view.isHidden || view.alpha < 0.01 || view.layer.opacity < 0.01 { return nil }
        if let page = view as? UIScrollView, page.bounds.height > 600, page.contentSize.height > page.bounds.height { return page }
        return view.subviews.reversed().lazy.compactMap { Self.page(in: $0) }.first
    }

    private static func field(in view: UIView) -> UITextField? {
        if view.isHidden || view.alpha < 0.01 || view.layer.opacity < 0.01 { return nil }
        return view as? UITextField ?? view.subviews.reversed().lazy.compactMap { Self.field(in: $0) }.first
    }

    /// A sheet by itself, as nothing here can tap the button that opens it.
    private func look(_ name: String, over sheet: some View) async throws {
        let host = UIHostingController(rootView: Color.clear.sheet(isPresented: .constant(true)) { sheet }.environment(shell).environment(shell.navigator).buttonStyle(Pressed()))
        host.view.backgroundColor = .clear
        host.modalPresentationStyle = .overFullScreen
        window?.rootViewController?.present(host, animated: false)
        try await Task.sleep(for: .seconds(2))
        try photograph(name)
        window?.rootViewController?.dismiss(animated: false)
        try await Task.sleep(for: .seconds(0.5))
    }

    private func webPages() async throws {
        for (text, path, name) in [("Cards and prices", "/settings/data", "31-data"), ("Save a copy", "/settings/backup", "32-backup"), ("Card scanner", "/settings/licences", "33-licences")] {
            try await waitFor(text, at: path, name)
        }
        shell.navigator.cover = nil
        try await Task.sleep(for: .seconds(1))
    }

    @discardableResult private func javaScript(_ code: String) async -> String? { try? await shell.web.view.evaluateJavaScript(code) as? String }

    /// Opens a page, waits for a text on it, and takes a picture.
    private func waitFor(_ text: String, at path: String, _ picture: String) async throws {
        shell.navigator.cover = WebPage(path: path)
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
            (() => { const page = document.querySelector('.page'); if (!page) return 'fine'
              const wrong = []
              const scroller = document.querySelector('.scroller')
              if (Math.max(document.documentElement.scrollWidth, scroller.scrollWidth) > innerWidth) wrong.push('wider than the screen')
              if (getComputedStyle(page).paddingLeft !== '16px') wrong.push('margin ' + getComputedStyle(page).paddingLeft)
              return wrong.join(', ') || 'fine' })()
            """)
        try check(layout == "fine", "\(path) looks wrong: \(layout ?? "?")")
        try await Task.sleep(for: .seconds(2))  // for the card pictures
        try photograph(picture)
    }

    /// The phone stops web pages when memory runs short; also in the middle of saving.
    private func killPages() async throws {
        for round in 0..<20 {
            if round % 2 == 0 {
                await javaScript("""
                    for (let i = 0; i < 40; i++) window.webkit.messageHandlers.shell.postMessage(['change', JSON.stringify({ id: 'kill \(round) ' + i, steps: ['a', 'b'].map((part) => ({
                      sql: "INSERT INTO copy (id_product, condition, acquired_on, added_at, note, language) VALUES (1, 'NM', '2026-01-01', '2026-01-01', :note, :part)",
                      params: { note: 'kill \(round) ' + i, part } })) })]); 'sent'
                    """)
                try await Task.sleep(for: .milliseconds(Int.random(in: 0...40)))
            }
            shell.web.view.perform(NSSelectorFromString("_killWebContentProcess"))
            let start = Date.now
            while await javaScript("document.querySelector('.shell') ? 'here' : ''") != "here" {
                try check(Date.now.timeIntervalSince(start) < 20, "the page didn't come back after kill \(round)")
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        let saved = try number("SELECT COUNT(DISTINCT note) FROM copy WHERE note LIKE 'kill%'")
        let odd = try number("SELECT COUNT(*) FROM (SELECT 1 FROM copy WHERE note LIKE 'kill%' GROUP BY note HAVING COUNT(*) <> 2 OR COUNT(DISTINCT language) <> 2)")
        print("Page stopped 20 times, 10 while saving: \(saved) changes saved, \(odd) of them not exactly once")
        try check(saved > 0 && odd == 0, "changes were lost or doubled")
        try shell.vault.change([("DELETE FROM copy WHERE note LIKE 'kill%'", [:])])
    }

    // MARK: cloud backup

    /// With the git server that scripts/run-in-simulator.sh starts: the real key, server check, first choice and saving.
    private func cloud() async throws {
        let cloud = shell.cloud, surroundings = ProcessInfo.processInfo.environment
        guard let address = surroundings["GIT_SERVER"], let keys = surroundings["GIT_KEYS"] else { throw Problem("no git server to try") }
        shell.navigator.show(.home, [.cloud])
        try await wait("the cloud page is read") { cloud.stage != nil }
        try await Task.sleep(for: .seconds(1))
        try photograph("18-cloud-off")
        await cloud.connect(address)
        guard case .trust(_, let print) = cloud.stage else { throw Problem("the server wasn't new: \(cloud.trouble ?? "")") }
        try await Task.sleep(for: .seconds(1))
        try photograph("18-cloud-trust")
        await cloud.connect(address, trusted: print)
        try check(cloud.trouble?.contains("doesn't know this phone's key") == true, "let in without a key: \(cloud.trouble ?? "")")
        try Data(try await cloud.key().utf8).write(to: URL(filePath: keys))
        let start = Date.now
        await cloud.connect(address, trusted: print)
        guard case .on = cloud.stage, cloud.trouble == nil else { throw Problem("no backup was made: \(cloud.trouble ?? "")") }
        Swift.print("Cloud backup, first: \(Self.seconds(start))")
        try await Task.sleep(for: .seconds(1))
        try photograph("18-cloud-on")
        let again = Date.now
        await cloud.sync()
        try check(cloud.trouble == nil, cloud.trouble ?? "")
        Swift.print("Cloud backup, nothing new: \(Self.seconds(again))")

        let cards = try number("SELECT COUNT(*) FROM owned_item")
        await cloud.leave()
        await cloud.connect(address, trusted: print)
        guard case .choosing(_, let found?) = cloud.stage else { throw Problem("it doesn't ask what to do with the backup: \(cloud.trouble ?? "")") }
        try check(found.cards == cards, "\(found.cards) of \(cards) cards in the backup")
        try await Task.sleep(for: .seconds(1))
        try photograph("18-cloud-choosing")
        await cloud.choose(.both)
        try check(cloud.trouble == nil, cloud.trouble ?? "")
        try check(try number("SELECT COUNT(*) FROM owned_item") == cards, "cards were counted twice")
        UserDefaults.standard.set("cloud", forKey: "home.shows")
        try await look("18-home-cloud") { shell.navigator.show(.home, []) }
        UserDefaults.standard.set("collections", forKey: "home.shows")
        await cloud.leave()
    }

    // MARK: scanner

    private var model: ScanModel { shell.scanner }
    private static let waiting = "SELECT COUNT(*) FROM scan WHERE state IN ('new', 'pending')"

    /// Lays drawn cards under the camera one after the other, and closes the scanner while the last ones are still unknown.
    private func scan() async throws {
        let scanner = try await model.scanner()
        shell.navigator.scanning = true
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
        try check(try number(Self.waiting) == Self.cards.count, "the scanner counts \(try number(Self.waiting)) cards")
        try await Task.sleep(for: .seconds(1))
        try photograph("20-scanner")
        try await wait("every card is known", seconds: 90) { try number("SELECT COUNT(*) FROM scan WHERE state = 'new'") == 0 }
        for (item, card) in zip(model.items, Self.cards) {
            guard let r = model.records.first(where: { $0.id == item.id }) else { throw Problem("nothing was seen of \(card)") }
            let found = r.versions.map { "\($0.set) \($0.number)" }, wanted = "\(card.0) \(card.1)"
            print("\(wanted): \(r.verdict), found \(found), asks \(r.askVersion), \(r.milliseconds.mapValues(Int.init).sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")) ms")
            try check(r.verdict == .sure && found.contains(wanted) && (r.askVersion || found.first == wanted), "wrong answer for \(wanted)")
        }
        try await Task.sleep(for: .seconds(2))  // for the card pictures
        try photograph("21-scanner-known")
        shell.navigator.bar.tapped(.scanner)
        try await Task.sleep(for: .seconds(1))
        try photograph("21-scanner-list")
        let scanned = try await shell.rules.scanned()
        try check(scanned.cards.count == Self.cards.count && scanned.session?.ready == Self.cards.count && scanned.session?.name == "Session 1" && scanned.session?.valueCents ?? 0 > 0, "the scanner's sheet has \(scanned)")
        let bear = model.items[2].id  // mh3 226 comes in foil too
        func row(_ id: UUID) throws -> ScannedCard {
            guard let card = scanned.cards.first(where: { $0.uuid == id.uuidString }) else { throw Problem("a scan isn't on the sheet") }
            return card
        }
        try await shell.rules.chooseCard(row(bear).id, printingId: row(bear).printingId!, finish: .foil)
        try check(try number("SELECT COUNT(*) FROM scan WHERE uuid = '\(bear.uuidString)' AND finish = 'foil'") == 1, "the finish wasn't saved")
        try await shell.rules.removeScans([row(model.items[5].id).id])
        try check(try number(Self.waiting) == 5, "a removed card still counts")
        let twice = CardPhoto(id: UUID(), jpeg: try Data(contentsOf: ScanLog.photo(bear.uuidString)), outline: nil)
        model.take(twice)
        model.take(twice)
        try check(try number("SELECT COUNT(*) FROM scan") == 7, "a photo sent twice was saved twice")
        try await Task.sleep(for: .seconds(1))
        shell.navigator.show(.cards)
        shell.navigator.bar.add(.scanner)
        guard case .session = shell.navigator.paths[.home]?.last, !shell.navigator.scanning else { throw Problem("adding doesn't lead to the session") }
        try await wait("the scanner closes") { model.stage == .closed }
        try await wait("a card is recognised after the scanner closed", seconds: 30) { try number("SELECT COUNT(*) FROM scan WHERE state = 'new'") == 0 }

        // as after the phone stopped the app: one with its photo, one without
        let left = UUID(), lost = UUID()
        try FileManager.default.copyItem(at: ScanLog.photo(bear.uuidString), to: ScanLog.photo(left.uuidString))
        for id in [left, lost] {
            try shell.vault.change([("INSERT INTO scan (uuid, session_id, taken_at, state) VALUES (:id, (SELECT MAX(id) FROM scan_session), '2026-01-01T10:00:00Z', 'new')", ["id": id.uuidString])])
        }
        model.finishWaiting()
        try await wait("the cards that were left are looked at", seconds: 30) { try number("SELECT COUNT(*) FROM scan WHERE state = 'new'") == 0 }
        try check(try number("SELECT COUNT(*) FROM scan WHERE uuid = '\(left.uuidString)' AND printing_id IS NOT NULL") == 1, "the card that was left isn't known")
        try check(try number("SELECT COUNT(*) FROM scan WHERE uuid = '\(lost.uuidString)' AND printing_id IS NULL") == 1, "a card without a photo got a name")
        try check(try number("SELECT COUNT(*) FROM scan_session") == 1, "the scans are in more than one session")
        try check(model.trouble == nil, model.trouble ?? "")
        try await sessions(unknown: lost)
        print(model.report)
    }

    /// From scans to a collection and a deck, with one the scanner doesn't know and one that could be two printings.
    private func sessions(unknown: UUID) async throws {
        let rules = shell.rules, navigator = shell.navigator
        guard let first = try await rules.scanned().session, let lost = try await rules.scanned().cards.first(where: { $0.uuid == unknown.uuidString }) else { throw Problem("the session is gone") }
        // a page that opens again at once would keep what it showed
        func close() async throws {
            navigator.show(.home, [])
            try await Task.sleep(for: .seconds(0.8))
        }
        let two = first.id, both = try printing("jou", "65") + "," + printing("plst", "JOU-65")
        try shell.vault.change([("INSERT OR REPLACE INTO scan_guess (scan_id, printings, name) VALUES (:id, :both, NULL)", ["id": lost.id, "both": both])])
        for file in [ScanLog.photo, ScanLog.card] { try FileManager.default.copyItem(at: file(model.items[4].id.uuidString), to: file(unknown.uuidString)) }
        try await look("22-session") { navigator.show(.home, [.session(two, ready: first.ready)]) }
        try await look("24-check-card") { navigator.push(.checking(session: two)) }
        try shell.vault.change([("DELETE FROM scan_guess WHERE scan_id = :id", ["id": lost.id])])
        try await close()
        try await look("24-check-nothing") { navigator.push(.checking(session: two)) }
        let known = try await rules.scanned().cards.first { $0.name != nil }!
        try shell.vault.change([("INSERT INTO scan_guess (scan_id, printings, name) VALUES (:id, '', :name)", ["id": lost.id, "name": known.name!])])
        try await close()
        try await look("24-check-search") { navigator.push(.checking(session: two)) }
        try shell.vault.change([("UPDATE scan SET printing_id = :first, version_options = :both WHERE id = :id", ["id": lost.id, "first": try printing("jou", "65"), "both": both])])
        try await close()
        try await look("24-check-printing") { navigator.push(.checking(session: two)) }

        // a second session, from the third card on
        let split = try await rules.splitScanSession(rules.sessionPage(two)!.cards[2].id).id
        try await rules.renameScanSession(split, name: "Elves")
        let all = try await rules.scanned().sessions
        try check(all.count == 2 && all.reduce(0) { $0 + $1.cards } == first.cards, "splitting made \(all)")
        try await look("22-home-sessions") { navigator.show(.home, []) }
        try await look("22-scanner-sessions") { navigator.scanning = true }
        navigator.scanning = false
        try await rules.joinScanSessions(split, into: two)

        guard let page = try await rules.sessionPage(two) else { throw Problem("joining lost the session") }
        try check(page.cards.count == first.cards && page.session.toCheck == 1, "joined to \(page.session)")
        let scans = page.cards.map(\.id), card = page.cards.first { $0.state == .ready }!
        try await look("23-scan-sheet", over: ScanSheet(card: card, session: two, after: 3))
        try await look("23-add-scans", over: AddScansSheet(page: page, scans: scans))
        try await look("23-add-scans-deck", over: AddScansSheet(page: page, scans: scans, decks: true))
        let into = try await rules.places().last { $0.kind == .collection }!, how = ScansHow(repeatsToo: true, owned: .again)
        let plan = try await rules.scanPlan(scans, how: how)
        let done = try await rules.acceptScans(scans, how: how, into: ScansInto(collection: into.id, condition: "GD"), deck: ScansDeck(name: "Scanned", format: DeckFormat.modern.rawValue, commanders: []))
        let now = try await rules.places().first { $0.key == into.key }?.cards
        try check(done.added == page.session.ready && done.added == plan.adds && now == into.cards + done.added, "\(done.added) scans went into a collection that has \(now ?? 0)")
        guard let deck = done.deckId else { throw Problem("no deck was made") }
        try check(try number("SELECT SUM(quantity) FROM deck_card WHERE deck_id = \(deck)") == done.added, "the deck misses cards")
        try await rules.deletePlace(.deck, id: deck)
        // the one to check is left, and fixing it makes it ready
        try await rules.chooseCard(lost.id, printingId: printing("jou", "65"), finish: nil)
        try check(try await rules.sessionPage(two)?.session.ready == 1, "the card that was fixed isn't ready")
    }

    private func printing(_ set: String, _ number: String) throws -> String {
        guard let id = try shell.vault.rows("SELECT id FROM scryfall_card WHERE set_code = :set AND collector_number = :number", ["set": set, "number": number]).first?["id"] as? String else { throw Problem("no \(set) \(number)") }
        return id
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
        guard let window else { throw Problem("no window") }
        try Files.make(URL.documentsDirectory.appending(path: "screenshots"))
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        try picture.pngData()?.write(to: URL.documentsDirectory.appending(path: "screenshots/\(name).png"))
    }

    // MARK: backup

    private func backup() async throws {
        let count = "SELECT (SELECT COUNT(*) FROM copy) * 1000000 + (SELECT COUNT(*) FROM deck_card) * 1000 + (SELECT COUNT(*) FROM scan) + (SELECT COUNT(*) FROM copy_place) * 7 + (SELECT COUNT(*) FROM list_card) * 100000", cards = try number("SELECT COUNT(*) FROM collection_item")
        let before = try number(count), file = try await shell.backups.temporaryCopy()
        try shell.vault.change([("DELETE FROM scan", [:]), ("DELETE FROM copy", [:]), ("DELETE FROM deck", [:]), ("DELETE FROM card_list", [:]), ("DELETE FROM collection", [:])])
        let found = try await shell.backups.take(file.url)
        try check(found.copies == cards && found.decks == 1, "the backup holds \(found)")
        try await shell.backups.restore()
        try check(try number(count) == before, "the backup didn't bring everything back")
        print("Backup: \((try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) / 1000) kB, everything back")
    }
}
#endif
