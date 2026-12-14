import XCTest

final class LockerRoomUITests: XCTestCase {
    @MainActor func testPreviewReplySendsAndReactionsToggleLocally() {
        let app = XCUIApplication()
        app.launchArguments = ["--locker-preview"]
        app.launch()
        let reply = app.buttons["Reply to Player"].firstMatch
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        app.buttons["Add 🔥 reaction"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove 🔥 reaction"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["Remove 🔥 reaction"].firstMatch.tap()
        reply.tap()
        let composer = app.descendants(matching: .any).matching(identifier: "locker-composer").firstMatch
        composer.tap()
        composer.typeText("Testing a local reply")
        let send = app.buttons["Send post"]
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(app.staticTexts["Testing a local reply"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Reply to Player"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Cancel reply"].exists)
    }

    @MainActor func testNewTrafficDoesNotInterruptReadingEarlierMessages() {
        let app = XCUIApplication()
        app.launchArguments = ["--locker-preview", "--locker-scroll-preview"]
        app.launch()
        let incoming = app.buttons["Simulate message"]
        XCTAssertTrue(incoming.waitForExistence(timeout: 5))
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<3 { scroll.swipeDown() }
        incoming.tap()
        let jump = app.buttons["New messages"]
        XCTAssertTrue(jump.waitForExistence(timeout: 3))
        jump.tap()
        XCTAssertTrue(app.staticTexts["New incoming test message"].waitForExistence(timeout: 3))
        XCTAssertFalse(jump.exists)
    }

    @MainActor func testCustomEmojiReactionPickerCanBeOpenedAndCancelled() {
        let app = XCUIApplication()
        app.launchArguments = ["--locker-preview"]
        app.launch()
        let more = app.buttons["Choose another emoji reaction"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        XCTAssertTrue(app.textFields["locker-reaction-input"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Add reaction"].isEnabled)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(more.waitForExistence(timeout: 3))
    }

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
