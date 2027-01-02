import XCTest

extension ScriptedCoachUITests {
    func testClarificationContinuesIntoRecordCard() {
        let app = launch(script: [
            ["tool": "ask_user_questions", "arguments": ["questions": [[
                "id": "meal", "question": "这碗面算哪一餐？", "allows_custom_input": true,
                "options": [["id": "lunch", "text": "算午餐"], ["id": "dinner", "text": "算晚餐"]]
            ]]]],
            ["tool": "create_meal", "arguments": ["meal_type": "午餐", "title": "虚构牛肉面", "items": [["name": "虚构牛肉面", "calories": 560, "protein": 32, "carbs": 70, "fat": 16]]]],
            ["text": "已记为午餐。"]
        ])
        send("吃了一碗虚构牛肉面", in: app)
        let option = app.buttons["question-option-meal-lunch"]
        XCTAssertTrue(option.waitForExistence(timeout: 15))
        keep("clarify-question")
        option.tap()
        XCTAssertTrue(app.buttons["添加菜品"].waitForExistence(timeout: 15))
        settle()
        keep("clarify-record")
    }

    func testDailyMealsCardIsEditable() {
        let app = launch(script: [["tool": "show_daily_meals", "arguments": [:]], ["text": "这是今天的饮食。"]], environment: ["SOMA_UI_COACH_DATA": "meals"])
        send("看看我今天都吃了啥", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS '午餐' AND label CONTAINS '鸡胸肉杂粮饭'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        settle()
        keep("daily-meals")
        row.tap()
        settle()
        keep("daily-meals-editing")
        let deletes = app.buttons.matching(NSPredicate(format: "label == '删除'"))
        let delete = deletes.element(boundBy: deletes.count - 1)
        XCTAssertTrue(delete.isHittable)
        delete.tap()
        app.buttons["删除记录"].tap()
        XCTAssertTrue(element(containing: "1 餐", in: app).waitForExistence(timeout: 5))
    }

    func testTrainingComparisonAndHistoryFilter() {
        let app = launch(script: [["tool": "show_training_day", "arguments": ["day_type": "下肢"]], ["text": "这是上次常规的下肢训练。"]], environment: ["SOMA_UI_COACH_DATA": "training"])
        let entry = app.buttons["coach-training-comparison"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertTrue(app.frame.contains(entry.frame))
        XCTAssertTrue(entry.label.contains("下肢"))
        XCTAssertTrue(entry.label.contains("预计"))
        let shortcut = app.buttons["快捷按钮：近期分析"]
        XCTAssertTrue(shortcut.isHittable)
        XCTAssertLessThanOrEqual(entry.frame.maxY, shortcut.frame.minY + 1)
        settle()
        keep("training-choice-predicted")
        entry.tap()
        let legs = app.buttons["training-day-type-下肢"]
        XCTAssertTrue(legs.waitForExistence(timeout: 5))
        legs.tap()
        XCTAssertTrue(element(containing: "已跳过更近的减载日", in: app).waitForExistence(timeout: 5))
        keep("training-panel")
        app.buttons["查看减载日"].tap()
        XCTAssertTrue(app.buttons["回到默认"].waitForExistence(timeout: 5))
        app.buttons["完成"].tap()

        send("上次练腿练了什么", in: app)
        XCTAssertTrue(element(containing: "已跳过更近的减载日", in: app).waitForExistence(timeout: 15))
        settle()
        keep("training-chat-card")

        openResource("全部训练", in: app)
        let filter = app.buttons["training-day-type-推"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["training-day-type-全部类型"].frame.minX, app.buttons["筛选全部"].frame.minX, accuracy: 1)
        keep("training-history")
        filter.tap()
        XCTAssertTrue(element(containing: "杠铃卧推", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element(containing: "杠铃深蹲", in: app).waitForNonExistence(timeout: 5))
        keep("training-history-filtered")
        app.buttons["training-day-tags"].firstMatch.tap()
        let deload = app.buttons["减载"]
        XCTAssertTrue(deload.waitForExistence(timeout: 5))
        deload.tap()
        XCTAssertTrue(app.navigationBars.buttons["保存"].waitForExistence(timeout: 3))
        keep("training-index-editor")
        app.navigationBars.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["training-day-menu"].waitForExistence(timeout: 5))
        app.buttons["training-day-menu"].tap()
        app.buttons["训练安排"].tap()
        XCTAssertTrue(app.staticTexts["下周减载"].waitForExistence(timeout: 5))
    }

    func testTrainingChoiceFromPanelAndCoach() {
        let today = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let app = launch(script: [["tool": "save_training_arrangement", "arguments": ["day_type": "下肢", "date_from": today]],
                                  ["text": "好，今天练下肢。"]], environment: ["SOMA_UI_COACH_DATA": "training-unknown"])
        let entry = app.buttons["coach-training-comparison"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        XCTAssertEqual(entry.label, "过往训练")
        keep("training-choice-unknown")
        entry.tap()
        let push = app.buttons["training-day-type-推"]
        XCTAssertTrue(push.waitForExistence(timeout: 5))
        keep("training-choice-picker")
        push.tap()
        let choose = app.buttons["training-day-choose"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        keep("training-choice-browse")
        app.buttons["完成"].tap()
        XCTAssertTrue(push.waitForNonExistence(timeout: 5))
        XCTAssertEqual(entry.label, "过往训练")

        app.buttons["coach-training-quick-推"].tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        choose.tap()
        XCTAssertTrue(choose.waitForNonExistence(timeout: 5))
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'coach-training-comparison' AND label BEGINSWITH '上次推'")).firstMatch.waitForExistence(timeout: 5))
        keep("training-choice-chosen")

        send("改主意了，今天练下肢", in: app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'coach-training-comparison' AND label BEGINSWITH '上次下肢'")).firstMatch.waitForExistence(timeout: 15))
        settle()
        keep("training-choice-coach")
    }

    func testGuidedComparisonKeepsTimerAndProgress() throws {
        let app = launch(script: [], environment: ["SOMA_UI_COACH_DATA": "guided"])
        app.tabBars.buttons["训练"].tap()
        let resume = app.descendants(matching: .any)["training-resume-card"].firstMatch
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        resume.tap()
        let entry = app.buttons["guided-training-comparison"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        let prepare = app.buttons["准备本动作"]
        XCTAssertTrue(prepare.waitForExistence(timeout: 10))
        keep("guided-entry")
        prepare.tap()

        let complete = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '完成：'")).firstMatch
        XCTAssertTrue(complete.waitForExistence(timeout: 20))
        let progress = app.descendants(matching: .any)["训练进度"].firstMatch
        let before = try XCTUnwrap(progress.value as? String)
        let target = complete.label
        let started = try XCTUnwrap(clocks(in: app).min())
        openAndCloseComparison(entry, in: app, shot: "guided-comparison")
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        XCTAssertEqual(complete.label, target)
        XCTAssertEqual(progress.value as? String, before)
        XCTAssertGreaterThan(try XCTUnwrap(clocks(in: app).min()), started + 1)
        XCTAssertTrue(app.buttons["暂停训练"].exists)

        complete.tap()
        XCTAssertTrue(app.buttons["跳过休息"].waitForExistence(timeout: 15))
        let resting = try XCTUnwrap(progress.value as? String)
        XCTAssertNotEqual(resting, before)
        let rest = try XCTUnwrap(clocks(in: app).max())
        openAndCloseComparison(entry, in: app, shot: nil)
        XCTAssertTrue(app.buttons["跳过休息"].waitForExistence(timeout: 5))
        XCTAssertEqual(progress.value as? String, resting)
        XCTAssertLessThan(try XCTUnwrap(clocks(in: app).max()), rest - 1)
        keep("guided-after")
    }

    private func openAndCloseComparison(_ entry: XCUIElement, in app: XCUIApplication, shot: String?) {
        entry.tap()
        let type = app.buttons["training-day-type-推"]
        XCTAssertTrue(type.waitForExistence(timeout: 5))
        XCTAssertTrue(type.isSelected)
        if let shot {
            keep(shot)
        }
        app.buttons["training-day-type-下肢"].tap()
        Thread.sleep(forTimeInterval: 3)
        app.buttons["完成"].tap()
        XCTAssertTrue(type.waitForNonExistence(timeout: 5))
    }

    /// 页面上所有 mm:ss 读数，单位秒。
    private func clocks(in app: XCUIApplication) -> [Int] {
        app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]{2}:[0-9]{2}'")).allElementsBoundByIndex.compactMap {
            let parts = $0.label.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
        }
    }

    func testTrainingBackfill() {
        let app = launch(script: [], environment: ["SOMA_UI_COACH_DATA": "training", "SOMA_UI_TRAINING_BACKFILL": "1"])
        let entry = app.buttons["coach-training-comparison"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        let start = app.buttons["training-day-backfill-start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        keep("training-backfill")
        start.tap()
        XCTAssertTrue(app.buttons["training-day-type-全身"].waitForExistence(timeout: 20))
    }

    func testMemorySettings() {
        let app = launch(script: [], environment: ["SOMA_UI_COACH_DATA": "memory"])
        app.tabBars.buttons["设置"].tap()
        let link = app.buttons["settings-coach-memory"]
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        keep("settings-root")
        link.tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS '拉船指哪个动作'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        keep("memory-list")
        row.tap()
        XCTAssertTrue(app.staticTexts["相关记录已删除"].waitForExistence(timeout: 5))
        keep("memory-detail")
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "value == '拉船指哪个动作'")).firstMatch
        field.tap()
        field.typeText("呢")
        let save = app.navigationBars.buttons["保存"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()
        XCTAssertTrue(app.navigationBars["教练记忆"].waitForExistence(timeout: 5))
        let other = app.buttons.matching(NSPredicate(format: "label CONTAINS '蛋白粉'")).firstMatch
        other.swipeLeft()
        app.buttons["删除"].tap()
        XCTAssertTrue(other.waitForNonExistence(timeout: 5))
    }

    func testWebSearchSettingsFromRoot() {
        let app = launch(script: [])
        app.tabBars.buttons["设置"].tap()
        let link = app.buttons["settings-web-search"]
        for _ in 0 ..< 4 where !(link.exists && link.isHittable) {
            app.swipeUp()
        }
        link.tap()
        let tavily = app.buttons["web-search-provider-tavily"]
        XCTAssertTrue(tavily.waitForExistence(timeout: 5))
        tavily.tap()
        let key = app.secureTextFields["web-search-key"]
        key.tap()
        key.typeText("fixture")
        keep("search-settings-editing")
        app.buttons["web-search-save"].tap()
        XCTAssertTrue(link.waitForExistence(timeout: 5))
    }

    private func element(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func settle() {
        Thread.sleep(forTimeInterval: 1.5)
    }
}
