import XCTest

final class GameUITests: XCTestCase {
    func testComputerMatchAndNativeBoard() throws {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchArguments = ["-side", "1", "-difficulty", "1"]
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
        for label in ["Symbols", "3D view"] {
            let toggle = app.switches[label]
            if !toggle.isHittable { app.swipeUp() }
            if toggle.value as? String != "1" {
                toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
            }
            XCTAssertEqual(toggle.value as? String, "1", label)
        }
        let reset = app.buttons["Reset view"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        if !reset.isHittable { app.swipeUp() }
        reset.tap()
        app.buttons["End game"].tap()
        app.buttons["Leave"].tap()
        XCTAssertTrue(app.buttons["Start game"].waitForExistence(timeout: 10))
    }
}
