import XCTest

final class LockerRoomUITests: XCTestCase {
    @MainActor func testReplyCanBeSelectedAndCancelledWithoutPosting() {
        let app = XCUIApplication()
        app.launchArguments = ["--locker-preview"]
        app.launch()
        let reply = app.buttons["Reply to Player"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()
        XCTAssertTrue(app.staticTexts["Replying to Player"].waitForExistence(timeout: 3))
        app.buttons["Cancel reply"].tap()
        XCTAssertFalse(app.staticTexts["Replying to Player"].exists)
        XCTAssertTrue(app.buttons["Attach photo from your phone"].isHittable)
    }
}
