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

    // MARK: - Helpers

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
