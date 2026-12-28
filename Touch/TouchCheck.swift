import XCTest

/// Uses the app the way a finger does, for what App/Check/SimulatorCheck.swift can't: taps, swipes and how things move.
/// scripts/touch-in-simulator.sh films it; the times printed here say where to look.
final class TouchCheck: XCTestCase {
    private let app = XCUIApplication()

    /// The first start fetches the cards. By itself, so that this isn't in the film.
    func testStart() {
        app.launch()
        let start = app.buttons["Get the cards"]
        XCTAssert(start.waitForExistence(timeout: 30), "no first start")
        start.tap()
        XCTAssert(app.buttons["Scan cards"].waitForExistence(timeout: 300), "the cards never came")
    }

    func testBar() {
        continueAfterFailure = true  // the film shows the rest
        app.launch()
        let tab = { (name: String) in self.app.buttons[name].firstMatch }
        XCTAssert(tab("Scan cards").waitForExistence(timeout: 30), "no tabs")

        step("to cards") { tab("Cards").tap() }
        let field = app.textFields.firstMatch
        step("tap beside the words of the field") { field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 23)).tap() }
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 3) && !tab("Back").isHittable, "a tap at the edge of the field opens the card under it")
        search("t:werewolf")
        step("filters") { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Filters'")).firstMatch.tap() }
        step("mana value 2") { app.descendants(matching: .any)["Mana value 2"].firstMatch.tap() }
        step("up to 4") { app.descendants(matching: .any)["Mana value 4"].firstMatch.tap() }
        step("sort by") { tab("Sort by").tap() }
        step("by value") { tab("Value").tap() }
        step("turn round") { tab("Turn the order round").tap() }
        step("tags") { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tags'")).firstMatch.tap() }
        step("out of tags") { app.buttons.matching(NSPredicate(format: "label == 'Back'")).allElementsBoundByIndex.last { $0.isHittable }?.tap() }
        step("show") { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Show '")).firstMatch.tap() }
        XCTAssert(tab("Decks").isHittable, "the tabs aren't back after the filters")
        step("filters again") { app.buttons["Filters, 1 on"].tap() }
        XCTAssertFalse(tab("Decks").isHittable, "the tabs are still there under the filters")
        step("clear") { tab("Clear").tap() }
        step("pull the filters down") { at(0.5, 0.14).press(forDuration: 0.05, thenDragTo: at(0.5, 0.8)) }
        XCTAssert(tab("Decks").isHittable && !tab("Clear the search").exists, "pulling doesn't close the filters, or not everything is cleared")
        search("t:werewolf")
        step("into a card") { at(0.25, 0.4).tap() }
        XCTAssert(tab("Back").waitForExistence(timeout: 5), "no way back from a card")
        step("turn the card") { at(0.5, 0.35).tap() }
        step("add the card") { tab("Add cards").tap() }
        step("add it") { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add to '")).firstMatch.tap() }
        step("swipe a bit and let go") { swipeBack(to: 0.35) }
        XCTAssert(tab("Back").isHittable && !tab("Decks").isHittable, "the bar doesn't belong to the card, which is still there")
        step("swipe back") { swipeBack(to: 0.8) }
        XCTAssert(tab("Decks").isHittable, "the bar doesn't belong to the Cards page")
        step("into a card again") { at(0.25, 0.4).tap() }
        step("flick back") { at(0, 0.6).press(forDuration: 0.02, thenDragTo: at(0.8, 0.6), withVelocity: .fast, thenHoldForDuration: 0) }
        XCTAssert(tab("Decks").isHittable, "a flick doesn't bring the tabs back; Back is \(tab("Back").exists)")

        step("home") { tab("Home").tap() }
        let mine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'My collection'")).firstMatch
        XCTAssert(mine.waitForExistence(timeout: 5), "Home has no collection")
        step("into a collection") { mine.tap() }
        // the second time round it has the name that the first gave it
        let name = app.buttons["My collection 2"].exists ? "My collection 2" : "My collection"
        step("rename by the name") { app.buttons.matching(identifier: name).allElementsBoundByIndex.last { $0.isHittable }?.tap() }
        app.typeText(" 2\n")
        XCTAssert(app.buttons["\(name) 2"].waitForExistence(timeout: 3), "a tap on the name doesn't change it")
        step("hold a card") { at(0.25, 0.42).press(forDuration: 0.8) }
        XCTAssert(app.descendants(matching: .any)["1 card selected"].exists, "holding a card doesn't select it")
        // tests also find what is hidden from VoiceOver, so this asks what a finger can reach
        XCTAssertFalse(tab("Add cards").isHittable, "the page's own bar is still there while you select")
        step("stop selecting") { tab("Stop selecting").tap() }
        step("type in a collection") { app.textFields.firstMatch.tap() }
        XCTAssertFalse(tab("Back").isHittable || tab("Add cards").isHittable, "the field doesn't go over what is beside it")
        step("back while typing") { swipeBack(to: 0.8) }
        XCTAssert(tab("Decks").isHittable, "the bar is gone after going back while typing")
        step("into a collection again") { mine.tap() }
        step("add to it") { tab("Add cards").tap() }
        search("llanowar")
        step("back") { tab("Back").tap() }
        step("back home") { tab("Back").tap() }
        XCTAssert(tab("Decks").isHittable, "the tabs aren't back")
        step("to cards again") { tab("Cards").tap() }
        step("home again") { tab("Home").tap() }
        step("to cards from home") { tab("Cards").tap() }
        step("to decks") { tab("Decks").tap() }
        step("to cards from decks") { tab("Cards").tap() }
        step("into a card from cards") { at(0.25, 0.4).tap() }
        step("back to cards") { tab("Back").tap() }
        step("hold a card on cards") { at(0.25, 0.4).press(forDuration: 0.8) }
        XCTAssert(tab("Stop selecting").isHittable && !tab("Decks").isHittable, "the tabs are still there while you select")
        step("select all") { tab("Select all").tap() }
        XCTAssert(tab("Add to").isHittable, "nothing to do with the selected cards")
        step("stop selecting on cards") { tab("Stop selecting").tap() }
        XCTAssert(tab("Decks").isHittable, "the tabs aren't back after selecting")
        step("scan from cards") { tab("Scan cards").tap() }
        XCTAssert(tab("Close").isHittable && !tab("Decks").isHittable, "the bar isn't the scanner's")
        step("out of the scanner to cards") { tab("Close").tap() }
        XCTAssert(tab("Decks").isHittable, "the tabs aren't back after the scanner")
        step("to market") { tab("Market").tap() }
        step("scan from market") { tab("Scan cards").tap() }
        step("out of the scanner to market") { tab("Close").tap() }
    }

    private func at(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    private func swipeBack(to x: Double) { at(0, 0.6).press(forDuration: 0.05, thenDragTo: at(x, 0.6), withVelocity: 250, thenHoldForDuration: 0.5) }

    private func search(_ words: String) {
        step("type") {
            app.textFields.firstMatch.tap()
            app.textFields.firstMatch.typeText(words)
            Thread.sleep(forTimeInterval: 0.5)
            app.textFields.firstMatch.typeText("\n")
        }
        XCTAssertEqual(app.textFields.firstMatch.value as? String, words)
    }

    private func step(_ name: String, _ work: () -> Void) {
        print("TOUCH \(Date.now.timeIntervalSince1970) \(name)")
        fflush(stdout)
        work()
        Thread.sleep(forTimeInterval: 1.2)
    }
}
