import XCTest

final class GameUITests: XCTestCase {
    func testComputerMatchAndNativeBoard() throws {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchArguments = ["-side", "1", "-difficulty", "1", "-symbols", "NO", "-3d", "NO"]
        app.launch()
        let start = app.buttons["Start game"]
        let enabled = NSPredicate(format: "exists == true AND enabled == true")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: enabled, object: start)], timeout: 45), .completed, app.debugDescription)
        app.buttons["Start game"].tap()
        let first = app.buttons["square-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 25))
        XCTAssertTrue(first.label.contains("black"))
        first.tap()
        let target = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "legal destination")).firstMatch
        XCTAssertTrue(target.exists)
        target.tap()
        XCTAssertTrue(app.staticTexts["Your turn"].waitForExistence(timeout: 35))
        let symbols = app.switches["Symbols"]
        if !symbols.isHittable { app.swipeUp() }
        symbols.tap()
        app.switches["3D view"].tap()
        let reset = app.buttons["Reset view"]
        if !reset.isHittable { app.swipeUp() }
        reset.tap()
        app.buttons["End game"].tap()
        app.buttons["Leave"].tap()
        XCTAssertTrue(app.buttons["Start game"].waitForExistence(timeout: 10))
    }
}
