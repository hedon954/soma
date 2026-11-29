import XCTest

final class AgentStageFeedbackUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testReceivedAndModelRunningUseTheSameActivityCard() {
        for (stage, label) in [
            ("received", "已收到，正在准备处理…"),
            ("model", "正在处理请求…")
        ] {
            let app = launch(stage: stage)
            let activity = app.activityIndicators["agent-activity-item"].firstMatch
            XCTAssertTrue(activity.waitForExistence(timeout: 15))
            XCTAssertEqual(activity.label, label)
            keepScreenshot(of: app, named: "agent-stage-\(stage)")
            app.terminate()
        }
    }

    func testToolAndSkillStagesRenderAsStableOperationCards() {
        let fixtures: [(stage: String, identifier: String, visibleText: String)] = [
            ("preparing", "agent-operation-preparing", "准备执行"),
            ("running", "agent-operation-running", "正在执行"),
            ("waiting", "agent-operation-waitingForDevice", "等待在本机执行"),
            ("completed", "agent-operation-completed", "虚构训练记录已保存。"),
            ("failed", "agent-operation-failed", "虚构参数错误"),
            ("skill", "agent-operation-preparing", "准备加载")
        ]
        for fixture in fixtures {
            let app = launch(stage: fixture.stage)
            XCTAssertTrue(
                app.descendants(matching: .any)[fixture.identifier]
                    .waitForExistence(timeout: 15)
            )
            XCTAssertTrue(app.staticTexts[fixture.visibleText].exists)
            XCTAssertFalse(app.descendants(matching: .any)["agent-activity-item"].exists)
            keepScreenshot(of: app, named: "agent-stage-\(fixture.stage)")
            app.terminate()
        }
    }

    func testReasoningIsExpandedWhileRunningAndCollapsedAfterCompletion() {
        let running = launch(stage: "reasoning-running")
        XCTAssertTrue(
            running.descendants(matching: .any)["agent-reasoning-running"]
                .waitForExistence(timeout: 15)
        )
        XCTAssertTrue(running.staticTexts["先核对训练事实，再组织最终答复。"].exists)
        keepScreenshot(of: running, named: "agent-reasoning-running")
        running.terminate()

        let completed = launch(stage: "reasoning-completed")
        XCTAssertTrue(
            completed.descendants(matching: .any)["agent-reasoning-succeeded"]
                .waitForExistence(timeout: 15)
        )
        XCTAssertFalse(completed.staticTexts["先核对训练事实，再组织最终答复。"].exists)
        let disclosure = completed.buttons["思考过程"]
        XCTAssertTrue(disclosure.exists)
        XCTAssertEqual(disclosure.value as? String, "已收起")
        disclosure.tap()
        XCTAssertTrue(completed.staticTexts["先核对训练事实，再组织最终答复。"].exists)
        keepScreenshot(of: completed, named: "agent-reasoning-completed-expanded")
    }

    func testCompactionCardsRenderRunningCollapsedAndExpandedInBothThemes() throws {
        let outputDir = URL(fileURLWithPath: "/tmp/soma-compaction-qa", isDirectory: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        for appearance in ["light", "dark"] {
            let running = launch(stage: "compaction-running", appearance: appearance)
            XCTAssertTrue(
                running.descendants(matching: .any)["agent-compaction-running"]
                    .waitForExistence(timeout: 15)
            )
            XCTAssertTrue(running.staticTexts["正在压缩更早对话…"].exists)
            try saveScreenshot(of: running, to: outputDir.appendingPathComponent("compaction-running-\(appearance).png"))
            running.terminate()

            let completed = launch(stage: "compaction-completed", appearance: appearance)
            XCTAssertTrue(
                completed.descendants(matching: .any)["agent-compaction-succeeded"]
                    .waitForExistence(timeout: 15)
            )
            XCTAssertFalse(completed.descendants(matching: .any)["agent-compaction-summary-body"].exists)
            try saveScreenshot(of: completed, to: outputDir.appendingPathComponent("compaction-collapsed-\(appearance).png"))

            let expandButton = completed.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@", "已压缩更早对话")
            ).firstMatch
            XCTAssertTrue(expandButton.waitForExistence(timeout: 5))
            XCTAssertEqual(expandButton.value as? String, "已收起")
            expandButton.tap()

            XCTAssertTrue(
                completed.staticTexts["当前压缩摘要"]
                    .waitForExistence(timeout: 5)
            )
            XCTAssertEqual(expandButton.value as? String, "已展开")
            try saveScreenshot(of: completed, to: outputDir.appendingPathComponent("compaction-expanded-\(appearance).png"))

            if appearance == "light" {
                let traceLink = completed.buttons["查看这次压缩的执行日志"].firstMatch
                XCTAssertTrue(traceLink.waitForExistence(timeout: 5))
                traceLink.tap()
                XCTAssertTrue(completed.navigationBars["调用详情"].waitForExistence(timeout: 5))
                XCTAssertTrue(completed.staticTexts["入参"].waitForExistence(timeout: 5))
                try saveScreenshot(of: completed, to: outputDir.appendingPathComponent("compaction-trace-detail-light.png"))
            }
            completed.terminate()
        }

        let mediaPrune = launch(stage: "compaction-media-prune", appearance: "light")
        XCTAssertTrue(
            mediaPrune.descendants(matching: .any)["agent-compaction-succeeded"]
                .waitForExistence(timeout: 15)
        )
        let mediaExpandButton = mediaPrune.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "已裁减更早历史媒体")
        ).firstMatch
        XCTAssertTrue(mediaExpandButton.waitForExistence(timeout: 5))
        mediaExpandButton.tap()
        XCTAssertTrue(
            mediaPrune.staticTexts["裁减说明"]
                .waitForExistence(timeout: 5)
        )
        try saveScreenshot(of: mediaPrune, to: outputDir.appendingPathComponent("compaction-media-prune-light.png"))
        mediaPrune.terminate()
    }

    private func launch(stage: String, appearance: String = "dark") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["SOMA_UI_TEST_PROCESS"] = "1"
        app.launchEnvironment["SOMA_UI_PERFORMANCE_FIXTURE"] = "agent-stages"
        app.launchEnvironment["SOMA_UI_AGENT_STAGE"] = stage
        app.launchEnvironment["SOMA_UI_TEST_APPEARANCE"] = appearance
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        return app
    }

    private func keepScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func saveScreenshot(of app: XCUIApplication, to url: URL) throws {
        let screenshot = app.screenshot()
        try screenshot.pngRepresentation.write(to: url)
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = url.deletingPathExtension().lastPathComponent
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
