import XCTest

final class MoEUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
    }

    private func reveal(_ element: XCUIElement, swipes: Int = 6) {
        var count = 0
        while !element.exists && count < swipes {
            app.swipeUp()
            count += 1
        }
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPairingScreen() {
        launch(["-mo-pairing"])
        XCTAssertTrue(app.textFields["pair-address"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["pair-code"].exists)
        XCTAssertTrue(app.buttons["pair-submit"].exists)
        shot("00-pairing")
    }

    func testRetryingFirstMessageReusesTheCreatedChat() {
        launch(["-mo-fixture", "-mo-reject-first-send"])
        let newChat = app.buttons["new-chat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 10))
        newChat.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        shot("05-new-chat")

        let draft = "Retry this message"
        let input = app.descendants(matching: .any)["composer-input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText(draft)
        let send = app.buttons["composer-send"]
        send.tap()

        XCTAssertTrue(app.staticTexts["MoE couldn’t send this message. Try again."].waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, draft)
        shot("10-first-message-retained")

        send.tap()
        XCTAssertTrue(app.buttons["workspace-toggle"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.scrollViews.staticTexts[draft].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["thread-stop"].exists)
        shot("11-first-message-sent")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(newChat.waitForExistence(timeout: 5))

        let createdChats = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "thread-row-fixture-new-"))
        reveal(createdChats.firstMatch)
        XCTAssertEqual(createdChats.count, 1)
    }

    func testEveryTabAndNativeScreens() {
        launch(["-mo-fixture"])
        XCTAssertTrue(app.buttons["new-chat"].waitForExistence(timeout: 15))
        shot("01-chats")

        let firstThread = app.descendants(matching: .any)["thread-row-fixture-thread-1"].firstMatch
        XCTAssertTrue(firstThread.waitForExistence(timeout: 5))
        firstThread.tap()
        let approve = app.buttons["approve-once"]
        reveal(approve)
        XCTAssertTrue(approve.waitForExistence(timeout: 10))
        shot("02-thread-with-approval")

        XCTAssertTrue(app.buttons["workspace-toggle"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.buttons["new-page"].waitForExistence(timeout: 10))
        shot("03-library")

        let firstPage = app.descendants(matching: .any)["page-row-fixture-page-1"].firstMatch
        XCTAssertTrue(firstPage.waitForExistence(timeout: 5))
        firstPage.tap()
        XCTAssertTrue(app.textFields["page-title-input"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["page-save"].exists)
        shot("04-page")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["notifications-allow"].waitForExistence(timeout: 10))
        shot("06-settings")
    }

    func testChatOpensAtTheNewestMessageAndSendsInstantly() {
        launch(["-mo-fixture"])
        let row = app.descendants(matching: .any)["thread-row-fixture-thread-3"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let newest = app.staticTexts["Deploy the shell to the Beelink."]
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        XCTAssertTrue(newest.isHittable, "A long chat should open at its newest message")
        XCTAssertFalse(app.tabBars.firstMatch.isHittable)
        shot("12-long-chat-opens-at-end")

        app.swipeDown(velocity: .fast)
        let jump = app.buttons["jump-to-end"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        shot("13-scrolled-back")
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
        XCTAssertTrue(newest.isHittable)

        let input = app.descendants(matching: .any)["composer-input"].firstMatch
        input.tap()
        input.typeText("Ship it")
        shot("14-composer-with-keyboard")
        app.buttons["composer-send"].tap()
        let sent = app.staticTexts["Ship it"]
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        XCTAssertTrue(sent.isHittable)
        XCTAssertTrue(app.buttons["thread-stop"].waitForExistence(timeout: 5))
        shot("15-sent")
    }

    func testCanQueueMessageWhileAgentWorks() {
        launch(["-mo-fixture"])
        let row = app.descendants(matching: .any)["thread-row-fixture-thread-2"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.buttons["thread-stop"].waitForExistence(timeout: 10))

        let input = app.descendants(matching: .any)["composer-input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Queue this follow-up")
        app.buttons["composer-send"].tap()

        XCTAssertTrue(app.staticTexts["Queued · sends when done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Queue this follow-up"].exists)
        XCTAssertTrue(app.buttons["thread-stop"].exists)
        shot("16-queued-while-busy")
    }

    func testApprovalCanBeApprovedOnce() {
        launch(["-mo-fixture"])
        let row = app.descendants(matching: .any)["thread-row-fixture-thread-1"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let allow = app.buttons["approve-once"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        allow.tap()
        XCTAssertTrue(allow.waitForNonExistence(timeout: 5))
        shot("07-approved")
    }

    func testPlainEditorOpens() {
        launch(["-mo-fixture"])
        app.tabBars.buttons["Library"].tap()
        let page = app.descendants(matching: .any)["page-row-fixture-page-1"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        page.tap()
        let edit = app.buttons["quick-edit"]
        reveal(edit)
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        XCTAssertTrue(app.textViews["plain-editor"].waitForExistence(timeout: 10))
        shot("09-plain-editor")
        app.buttons["Cancel"].tap()
    }

    func testPageCanBeSaved() {
        launch(["-mo-fixture"])
        app.tabBars.buttons["Library"].tap()
        let page = app.descendants(matching: .any)["page-row-fixture-page-1"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        page.tap()
        let title = app.textFields["page-title-input"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        title.typeText(" updated")
        app.swipeDown()
        app.buttons["page-save"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        shot("08-page-saved")
    }
}
