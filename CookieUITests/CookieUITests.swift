import XCTest

/// Exercises native navigation and recovery using synthetic, in-process responses.
@MainActor
final class CookieUITests: XCTestCase {
    private func launch(signedIn: Bool = true, emptyToday: Bool = false, largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing"]
        if signedIn { app.launchArguments.append("-ui-testing-signed-in") }
        if emptyToday { app.launchArguments.append("-ui-testing-empty-today") }
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        return app
    }

    func testSignInAndSignOutReturnToTheSignInScreen() {
        let app = launch(signedIn: false)
        let signIn = app.buttons["signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        signIn.tap()

        let account = app.buttons["accountMenu"]
        XCTAssertTrue(account.waitForExistence(timeout: 5))
        account.tap()
        app.buttons["Sign out"].tap()

        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
    }

    func testClosedDrawerKeepsTabsAndSidebarInteractive() {
        let app = launch()
        let other = app.buttons["mailbox-tab-other"]
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        other.tap()
        XCTAssertTrue(other.isSelected)
        let important = app.buttons["mailbox-tab-important"]
        important.tap()
        XCTAssertTrue(important.isSelected)
        select("Sent", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["message-fixture-sent"].waitForExistence(timeout: 5))
    }

    func testReaderShowsRemoteContentActionAndSendsReply() {
        let app = launch()
        let message = app.descendants(matching: .any)["message-fixture-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()

        let showContent = app.buttons["showRemoteContent"]
        XCTAssertTrue(showContent.waitForExistence(timeout: 5))
        waitForRenderedBody(in: app)
        let reply = app.buttons["toggleReply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()
        let input = app.descendants(matching: .any)["replyText"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("A fixture reply")
        app.buttons["sendReply"].tap()

        XCTAssertTrue(app.staticTexts["Reply sent to Jordan."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["replyText"].exists)
    }

    func testReplyButtonOpensAFocusedComposerAndClosingKeepsTheDraft() {
        let app = launch()
        let reply = openFixtureReader(in: app)
        XCTAssertEqual(reply.label, "Reply to Jordan")
        reply.tap()
        assertComposerIsFocusedBelowReplyButton(in: app)
        XCTAssertEqual(reply.label, "Close reply")

        let input = app.descendants(matching: .any)["replyText"]
        app.typeText("Kept draft")
        reply.tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))

        reply.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "Kept draft")
    }

    func testRapidReplyTapsSettleOnTheLastState() {
        let app = launch()
        let reply = openFixtureReader(in: app)
        let point = reply.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        point.tap()
        point.tap()
        XCTAssertTrue(app.descendants(matching: .any)["replyText"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(reply.label, "Reply to Jordan")
        reply.tap()
        assertComposerIsFocusedBelowReplyButton(in: app)
    }

    func testHardwareKeyboardOpensClosesAndSendsAReply() {
        let app = launch()
        _ = openFixtureReader(in: app)
        let input = app.descendants(matching: .any)["replyText"]
        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        app.typeText("Typed reply")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))

        app.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "Typed reply")
        app.typeKey(.return, modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Reply sent to Jordan."].waitForExistence(timeout: 5))
    }

    func testReplyWorksWithReduceMotion() {
        setReduceMotion(true)
        addTeardownBlock { @MainActor in self.setReduceMotion(false) }
        let app = launch()
        let reply = openFixtureReader(in: app)
        reply.tap()
        assertComposerIsFocusedBelowReplyButton(in: app)
        reply.tap()
        XCTAssertTrue(app.descendants(matching: .any)["replyText"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(reply.label, "Reply to Jordan")
    }

    func testSentMessageReplyNamesTheRecipient() {
        let app = launch()
        select("Sent", in: app)
        let message = app.descendants(matching: .any)["message-fixture-sent"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        let reply = app.buttons["toggleReply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        reply.tap()

        XCTAssertTrue(app.descendants(matching: .any)["replyText"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["replyText"].placeholderValue, "Reply to Jordan")
    }

    func testEmptyTodayShowsRateLimitFeedback() {
        let app = launch(emptyToday: true)
        select("AI Today", in: app)
        XCTAssertTrue(app.staticTexts["No triage yet"].waitForExistence(timeout: 5))
        app.buttons["Refresh"].tap()

        XCTAssertTrue(app.staticTexts["Too many refreshes. Try again shortly."].waitForExistence(timeout: 5))
    }

    func testTodayReferenceOpensTheReaderAndReturnsWithNativeBack() {
        let app = launch()
        select("AI Today", in: app)
        let item = app.descendants(matching: .any)["triage-fixture-message"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        XCTAssertTrue(app.buttons["toggleReply"].waitForExistence(timeout: 5))
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(item.waitForExistence(timeout: 5))
    }

    func testLargeTextKeepsReaderActionsAccessible() {
        let app = launch(largeText: true)
        let message = app.descendants(matching: .any)["message-fixture-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        let showContent = app.buttons["showRemoteContent"]
        XCTAssertTrue(showContent.waitForExistence(timeout: 5))
        XCTAssertTrue(showContent.isHittable)
        waitForRenderedBody(in: app)
        let reply = app.buttons["toggleReply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        let reader = app.scrollViews["readerScroll"]
        for _ in 0..<5 {
            let frame = reply.frame
            if frame.minY >= reader.frame.minY, frame.maxY <= reader.frame.maxY { break }
            reader.swipeUp()
        }
        XCTAssertTrue(reply.frame.minY >= reader.frame.minY && reply.frame.maxY <= reader.frame.maxY)
        XCTAssertTrue(reply.isHittable)
        reply.tap()
        assertComposerIsFocusedBelowReplyButton(in: app)
    }

    private func openFixtureReader(in app: XCUIApplication) -> XCUIElement {
        let message = app.descendants(matching: .any)["message-fixture-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        waitForRenderedBody(in: app)
        let reply = app.buttons["toggleReply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        return reply
    }

    private func assertComposerIsFocusedBelowReplyButton(in app: XCUIApplication) {
        let input = app.descendants(matching: .any)["replyText"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let reply = app.buttons["toggleReply"]
        let settled = expectation(
            for: NSPredicate { _, _ in reply.isHittable && reply.frame.maxY <= input.frame.minY }, evaluatedWith: nil)
        wait(for: [settled], timeout: 5)
    }

    /// Uses the real system setting: SwiftUI's Reduce Motion value is read-only.
    private func setReduceMotion(_ enabled: Bool) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        for title in ["Accessibility", "Motion"] {
            let row = settings.staticTexts[title].firstMatch
            for _ in 0..<5 where !(row.exists && row.isHittable) { settings.swipeUp() }
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.tap()
        }
        let toggle = settings.switches["Reduce Motion"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let expected = enabled ? "1" : "0"
        if toggle.value as? String != expected {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        }
        let changed = expectation(for: NSPredicate(format: "value == %@", expected), evaluatedWith: toggle)
        wait(for: [changed], timeout: 5)
        settings.terminate()
    }

    /// The body renders in WebKit's own process, which starts cold with every
    /// launch, so it reaches the accessibility tree seconds after native views.
    private func waitForRenderedBody(in app: XCUIApplication) {
        let body = app.webViews.firstMatch.staticTexts["Fixture body visible."]
        XCTAssertTrue(body.waitForExistence(timeout: 20))
    }

    private func select(_ folder: String, in app: XCUIApplication) {
        let sidebar = app.buttons["openSidebar"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
        sidebar.tap()
        let destination = app.buttons[folder]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        destination.tap()
    }
}
