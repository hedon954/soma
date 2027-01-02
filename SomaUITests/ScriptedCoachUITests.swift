import XCTest

/// 用脚本化模型响应验证教练链路。截图在设置 SOMA_SHOT_DIR 时另存到该目录。
final class ScriptedCoachUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testSentMessageStaysVisibleWhileWaitingForReply() {
        let reply = (1 ... 14).map { "第 \($0) 段虚构回复内容，用来观察流式增长时的跟随。" }.joined(separator: "\n\n") + "\n\n回复结束标记"
        let app = launch(script: [["text": reply, "delay": 4]], history: 12)
        send("虚构的新消息", in: app)
        let sent = app.staticTexts["虚构的新消息"]
        XCTAssertTrue(sent.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        keep("coach-waiting")
        let input = app.descendants(matching: .any)["coach-message-input"]
        XCTAssertLessThan(sent.frame.maxY, input.frame.minY - 40, "等待首字时刚发出的消息被输入区挡住")
        XCTAssertGreaterThan(sent.frame.minY, 100)
        let list = app.scrollViews["coach-message-list"]
        let done = NSPredicate(format: "value CONTAINS 'streaming=false' AND value CONTAINS 'nearBottom=true'")
        expectation(for: done, evaluatedWith: list)
        waitForExpectations(timeout: 20)
        Thread.sleep(forTimeInterval: 1)
        keep("coach-replied")
    }

    func testWebSearchConsentAndSources() {
        let search: [String: Any] = ["tool": "web_search", "arguments": ["query": "虚构器械 用法"]]
        let app = launch(script: [search, search, ["text": "先调好座椅再开始。来源：示例健身站。"]], environment: ["SOMA_UI_SEARCH_KEY": "1"])
        send("这台虚构器械怎么用", in: app)
        let allow = app.buttons["question-option-soma_web_search_consent-allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 15))
        keep("search-consent")
        app.buttons["question-option-soma_web_search_consent-configure"].tap()
        let toggle = app.switches["web-search-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        keep("search-settings")
        let test = app.buttons["web-search-test"]
        app.swipeUp()
        XCTAssertTrue(test.waitForExistence(timeout: 5))
        test.tap()
        XCTAssertTrue(app.descendants(matching: .any)["web-search-source"].firstMatch.waitForExistence(timeout: 5))
        app.swipeUp()
        keep("search-tested")
        app.swipeDown()
        app.swipeDown()
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '联网搜索'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 2)
        card.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '示例百科'")).firstMatch.waitForExistence(timeout: 5))
        keep("search-sources")
    }

    func testExerciseEditorSavesFromNavigationBarAndReturns() {
        let app = launch(script: [])
        openResource("动作库", in: app)
        let (name, other) = ("杠铃深蹲", "高位下拉")
        let link = app.buttons["exercise-link-\(name)"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        link.tap()
        app.buttons["编辑与管理"].tap()
        app.buttons["编辑动作"].tap()
        let field = app.textFields["动作名称"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let save = app.buttons["exercise-editor-save"]
        XCTAssertFalse(save.exists)

        replace(field, from: name, to: other)
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons.firstMatch.tap()
        XCTAssertEqual(field.value as? String, other)

        replace(field, from: other, to: "虚构改名动作")
        keep("exercise-editor")
        save.tap()
        XCTAssertTrue(app.navigationBars["虚构改名动作"].waitForExistence(timeout: 5))
    }

    func testHistoryDrawerFitsContent() {
        let app = launch(script: [], environment: ["SOMA_UI_DRAWER": "grow"])
        app.buttons["历史对话"].tap()
        let list = app.descendants(matching: .any)["coach-session-history"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        let limit = min(340, app.frame.width * 0.84)
        let initial = list.frame.width
        XCTAssertLessThan(initial, limit - 20)
        keep("drawer-compact")

        let more = app.buttons["加载更早对话"]
        for _ in 0 ..< 6 where !more.isHittable {
            list.swipeUp()
        }
        more.tap()
        list.swipeUp()
        XCTAssertGreaterThan(list.frame.width, initial)
        XCTAssertLessThanOrEqual(list.frame.width, limit + 1)
        keep("drawer-wide")

        app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))
    }

    // MARK: - Helpers

    func openResource(_ title: String, in app: XCUIApplication) {
        app.tabBars.buttons["进展"].tap()
        let content = app.scrollViews["insights-content"]
        XCTAssertTrue(content.waitForExistence(timeout: 15))
        let link = app.buttons[title].firstMatch
        for _ in 0 ..< 15 where !(link.exists && link.isHittable) {
            content.swipeUp()
        }
        link.tap()
    }

    func replace(_ field: XCUIElement, from old: String, to new: String) {
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count + 2) + new)
    }

    var appearance: String {
        ProcessInfo.processInfo.environment["SOMA_APPEARANCE"] ?? "light"
    }

    func launch(script: [[String: Any]], history: Int = 0, environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SOMA_UI_TEST_PROCESS"] = "1"
        app.launchEnvironment["SOMA_UI_TEST_APPEARANCE"] = appearance
        let data = (try? JSONSerialization.data(withJSONObject: script)) ?? Data("[]".utf8)
        app.launchEnvironment["SOMA_UI_SCRIPTED_MODEL"] = String(bytes: data, encoding: .utf8)
        app.launchEnvironment["SOMA_UI_SCRIPTED_HISTORY"] = String(history)
        app.launchEnvironment.merge(environment) { $1 }
        app.launchArguments += ["-conversation.locationPreference", "disabled", "-data.activeSpace", "demo"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["coach-message-input"].waitForExistence(timeout: 20))
        return app
    }

    func send(_ text: String, in app: XCUIApplication) {
        let input = app.descendants(matching: .any)["coach-message-input"]
        input.tap()
        input.typeText(text)
        let button = app.buttons["发送"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.tap()
    }

    func keep(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "\(name)-\(appearance)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SOMA_SHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(directory)/\(name)-\(appearance).png"))
        }
    }
}
