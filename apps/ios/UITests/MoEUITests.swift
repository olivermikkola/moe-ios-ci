import XCTest

final class MoEUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// What the screen showed is the first thing to know about a failure.
    override func tearDown() {
        if (testRun?.totalFailureCount ?? 0) > 0, app != nil { shot("failed-\(name.filter(\.isLetter))") }
        super.tearDown()
    }

    private func launch(_ arguments: [String], light: Bool = false) {
        app = XCUIApplication()
        app.launchArguments = arguments + [light ? "-mo-light" : "-mo-dark"]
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

        app.buttons["workspace-toggle"].tap()
        XCTAssertTrue(app.staticTexts["empty_input.rs"].waitForExistence(timeout: 5), "New files are listed beside the diff")
        XCTAssertTrue(app.staticTexts["return Err(ParseError::Empty);"].exists || app.staticTexts["        return Err(ParseError::Empty);"].exists)
        shot("24-changes")
        app.buttons["Done"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()

        app.tabBars.buttons["Library"].tap()
        XCTAssertTrue(app.buttons["new-page"].waitForExistence(timeout: 10))
        shot("03-library")

        let firstPage = app.descendants(matching: .any)["page-row-fixture-page-1"].firstMatch
        XCTAssertTrue(firstPage.waitForExistence(timeout: 5))
        firstPage.tap()
        XCTAssertTrue(app.textFields["page-title-input"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["quick-edit"].exists)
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

    func testProjectHoldsChatsFromEveryAgentAndStartsNewOnes() {
        launch(["-mo-fixture"])
        let tab = app.tabBars.buttons["Projects"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        tab.tap()
        let project = app.descendants(matching: .any)["project-row-moe"].firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        shot("20-projects")
        project.tap()

        // Claude works in the project folder and Codex in a separate copy of it.
        let claude = app.descendants(matching: .any)["project-thread-fixture-thread-1"].firstMatch
        XCTAssertTrue(claude.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["project-thread-fixture-thread-3"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["project-thread-fixture-thread-2"].firstMatch.exists)
        shot("21-project")

        app.buttons["project-new-chat"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["project-fixed"].firstMatch.waitForExistence(timeout: 5))
        let input = app.descendants(matching: .any)["composer-input"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Tidy the docs")
        let copy = app.buttons["project-copy"]
        XCTAssertTrue(copy.exists)
        copy.tap()
        app.buttons["Always its own copy"].tap()
        XCTAssertTrue(app.staticTexts["Own copy"].waitForExistence(timeout: 5) || copy.label.contains("Own copy"))
        shot("22-new-chat-in-project")
        app.buttons["composer-send"].tap()
        XCTAssertTrue(app.buttons["thread-stop"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let created = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "project-thread-fixture-new-"))
        XCTAssertTrue(created.firstMatch.waitForExistence(timeout: 5))
        shot("23-project-with-new-chat")
    }

    func testHandOverStartsAnotherAgentOnTheChat() {
        launch(["-mo-fixture"])
        let row = app.descendants(matching: .any)["thread-row-fixture-thread-3"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let more = app.buttons["thread-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let handOver = app.buttons["hand-over"]
        XCTAssertTrue(handOver.waitForExistence(timeout: 5))
        handOver.tap()
        let note = app.descendants(matching: .any)["hand-over-note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap()
        note.typeText("Check the deploy")
        shot("24-hand-over")
        app.buttons["hand-over-confirm"].tap()

        // The new chat opens, already working, with the other agent.
        XCTAssertTrue(app.buttons["thread-stop"].waitForExistence(timeout: 10))
        let status = app.descendants(matching: .any)["thread-status"].firstMatch
        XCTAssertTrue(status.label.contains("Claude"), status.label)
        shot("25-handed-over")
        let agent = app.buttons["model-select"].value as? String ?? ""
        XCTAssertTrue(agent.contains("Claude"), "A follow-up goes to the new agent, not to \(agent)")
    }

    func testPickedPhotoIsAttachedToTheMessage() {
        launch(["-mo-fixture"])
        let row = app.descendants(matching: .any)["thread-row-fixture-thread-3"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let attach = app.buttons["attach-photo"]
        XCTAssertTrue(attach.waitForExistence(timeout: 5))
        attach.tap()
        let library = app.buttons["Photo Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 5))
        library.tap()

        // The simulator comes with sample photos. The picker belongs to iOS, so
        // its cells are found by what iOS calls them.
        let photos = app.images.matching(NSPredicate(
            format: "identifier == 'PXGGridLayout-Info' OR label BEGINSWITH 'Photo,'"))
        if !photos.firstMatch.waitForExistence(timeout: 60) {
            shot("17-picker-without-photos")
            XCTFail("No photo to pick:\n\(app.debugDescription)")
            return
        }
        shot("17-photo-picker")
        let cell = photos.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? photos.firstMatch
        cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let remove = app.buttons["remove-attachment"]
        XCTAssertTrue(remove.waitForExistence(timeout: 20), "A picked photo should appear above the message box")
        XCTAssertTrue(app.buttons["composer-send"].isEnabled, "A photo on its own can be sent")
        shot("18-photo-attached")
        app.buttons["composer-send"].tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["See the attached image."].waitForExistence(timeout: 5))
        shot("19-photo-sent")
    }

    func testStepsOpenAndTheQuestionStaysOneTapAway() {
        launch(["-mo-fixture"])
        let row = app.descendants(matching: .any)["thread-row-fixture-thread-1"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let allow = app.buttons["approve-once"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        let steps = app.buttons["steps-toggle"].firstMatch
        XCTAssertTrue(steps.waitForExistence(timeout: 5))
        XCTAssertTrue(steps.label.contains("Read a file, searched the project"))
        steps.tap()
        shot("25-steps-open")
        let jump = app.buttons["jump-to-end"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        jump.tap()
        XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
        XCTAssertTrue(allow.isHittable)
    }

    func testChoosingAnAgentForANewChat() {
        launch(["-mo-fixture"])
        let newChat = app.buttons["new-chat"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 10))
        newChat.tap()
        let keel = app.buttons["agent-keel"]
        XCTAssertTrue(keel.waitForExistence(timeout: 5))
        keel.tap()
        XCTAssertTrue(keel.isSelected)
        shot("26-new-chat-other-agent")
    }

    func testLightModeAndLargeText() {
        launch(["-mo-fixture"], light: true)
        let row = app.descendants(matching: .any)["thread-row-fixture-thread-1"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shot("30-light-chats")
        row.tap()
        XCTAssertTrue(app.buttons["approve-once"].waitForExistence(timeout: 10))
        shot("31-light-thread")
        app.terminate()

        launch(["-mo-fixture", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shot("32-large-text-chats")
        row.tap()
        let allow = app.buttons["approve-once"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        XCTAssertTrue(allow.isHittable, "You can still answer with large text")
        XCTAssertTrue(app.buttons["approve-deny"].isHittable)
        shot("33-large-text-thread")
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
        app.buttons["page-done"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        shot("08-page-saved")
    }

    func testTableOpensNativeTableScreen() {
        launch(["-mo-fixture"])
        let row = app.descendants(matching: .any)["thread-row-fixture-thread-2"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        let expand = app.buttons["expand-table"]
        XCTAssertTrue(expand.waitForExistence(timeout: 10))
        shot("16-inline-table")
        expand.tap()
        XCTAssertTrue(app.buttons["Rows"].waitForExistence(timeout: 5))
        app.buttons["Rows"].tap()
        XCTAssertTrue(app.staticTexts["The Odyssey"].waitForExistence(timeout: 5))
        shot("17-table-screen")
        app.buttons["table-done"].tap()
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
    }
}
