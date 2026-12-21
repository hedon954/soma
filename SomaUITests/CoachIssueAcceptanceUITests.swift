import XCTest

final class CoachIssueAcceptanceUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testCoachReplyRendersMarkdownTablesInLightAndDark() {
        for appearance in ["light", "dark"] {
            let app = launch(appearance: appearance, tableFixture: true)
            XCTAssertTrue(app.staticTexts["甲"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["项目"].exists)
            XCTAssertTrue(app.staticTexts["更换"].exists)
            XCTAssertTrue(app.staticTexts["汇总"].exists || app.staticTexts["**汇总**"].exists)
            XCTAssertTrue(app.staticTexts["类别"].exists)
            XCTAssertTrue(app.staticTexts["示例"].exists)
            XCTAssertFalse(
                app.staticTexts["| 项目 | 计划 | 实际 | 变化 |"].exists,
                "Table rows should render as columns, not as a collapsed paragraph"
            )
            keepScreenshot("coach-markdown-tables-\(appearance)")

            app.terminate()
            let relaunched = launch(appearance: appearance, tableFixture: true)
            XCTAssertTrue(relaunched.staticTexts["甲"].waitForExistence(timeout: 15))
            XCTAssertTrue(relaunched.staticTexts["更换"].exists)
            relaunched.terminate()
        }
    }

    func testComposerKeepsFoodSuggestionsWhenAttachmentIsPresent() {
        for appearance in ["light", "dark"] {
            let app = launch(
                appearance: appearance,
                suggestionFixture: true,
                seedAttachment: true
            )
            XCTAssertTrue(
                app.descendants(matching: .any)["coach-attachment-strip"]
                    .waitForExistence(timeout: 15)
            )
            let input = app.descendants(matching: .any)["coach-message-input"]
            XCTAssertTrue(input.waitForExistence(timeout: 5))
            input.tap()
            input.typeText("示例燕")
            XCTAssertTrue(
                app.descendants(matching: .any)["coach-suggestion-strip"]
                    .waitForExistence(timeout: 5)
            )
            XCTAssertTrue(app.staticTexts["示例燕麦片"].waitForExistence(timeout: 15))
            keepScreenshot("coach-attachment-and-suggestions-\(appearance)")

            app.buttons["移除图片"].tap()
            XCTAssertTrue(
                app.descendants(matching: .any)["coach-attachment-strip"]
                    .waitForNonExistence(timeout: 5)
            )
            XCTAssertTrue(
                app.descendants(matching: .any)["coach-suggestion-strip"]
                    .waitForExistence(timeout: 5)
            )
            app.terminate()
        }
    }

    private func launch(
        appearance: String,
        tableFixture: Bool = false,
        suggestionFixture: Bool = false,
        seedAttachment: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SOMA_UI_TEST_PROCESS"] = "1"
        app.launchEnvironment["SOMA_UI_TEST_APPEARANCE"] = appearance
        if tableFixture {
            app.launchEnvironment["SOMA_UI_COACH_TABLE_FIXTURE"] = "1"
        }
        if suggestionFixture {
            app.launchEnvironment["SOMA_UI_COACH_SUGGESTION_FIXTURE"] = "1"
        }
        if seedAttachment {
            app.launchEnvironment["SOMA_UI_COMPOSER_SEED_ATTACHMENT"] = "1"
        }
        app.launch()
        return app
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
