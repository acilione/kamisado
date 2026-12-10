import XCTest

final class GameUITests: XCTestCase {
    func testComputerMatchAndNativeBoard() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Start game"].waitForExistence(timeout: 20))
        app.buttons["Match settings"].tap()
        // The match runs entirely on-device, so choose the first move deterministically.
        app.buttons["Your side"].tap()
        app.buttons["Black"].tap()
        app.buttons["Match settings"].tap()
        app.buttons["Start game"].tap()
        let first = app.buttons["square-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 25))
        XCTAssertTrue(first.label.contains("black"))
        first.tap()
        let target = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "legal destination")).firstMatch
        XCTAssertTrue(target.exists)
        target.tap()
        XCTAssertTrue(app.staticTexts["Your turn"].waitForExistence(timeout: 35))
        app.switches["Symbols"].tap()
        app.switches["3D view"].tap()
        app.buttons["Reset view"].tap()
        app.buttons["End game"].tap()
        app.buttons["Leave"].tap()
        XCTAssertTrue(app.buttons["Start game"].waitForExistence(timeout: 10))
    }
}
