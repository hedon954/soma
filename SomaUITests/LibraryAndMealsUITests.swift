import XCTest

final class LibraryAndMealsUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testMealPrefixesAndLibraryFiltersInBothThemes() {
        for appearance in ["light", "dark"] {
            let app = launch(appearance)
            app.buttons["progress-intake-breakdown"].tap()
            let breakdown = app.scrollViews["progress-energy-breakdown-list"]
            XCTAssertTrue(breakdown.waitForExistence(timeout: 5))
            XCTAssertTrue(breakdown.staticTexts["早餐 · 虚构餐食 0"].exists)
            XCTAssertTrue(breakdown.staticTexts["晚餐 · 虚构餐食 3"].exists)
            keep(app, "meal-types-\(appearance)")
            app.tapCoordinate(x: 0.5, y: 0.15)
            openLibrary(app)
            let search = app.textFields["exercise-library-search"]
            search.tap()
            search.typeText("分类")
            keep(app, "library-search-keyboard-\(appearance)")
            app.buttons["exercise-category-region-胸部"].tap()
            let press = app.buttons["exercise-link-分类推举"]
            XCTAssertTrue(press.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["exercise-link-分类深蹲"].exists)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            app.buttons["exercise-category-region-muscle-胸大肌"].tap()
            keep(app, "library-sidebar-\(appearance)")
            press.tap()
            XCTAssertTrue(app.navigationBars["分类推举"].waitForExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.buttons["exercise-category-region-muscle-胸大肌"].isSelected)
            app.buttons["exercise-category-all"].tap()
            XCTAssertTrue(app.buttons["exercise-link-分类深蹲"].waitForExistence(timeout: 5))
            app.buttons["exercise-category-region-颈部"].tap()
            XCTAssertTrue(app.staticTexts["没有符合条件的动作"].waitForExistence(timeout: 5))
            keep(app, "library-empty-\(appearance)")
            app.buttons["重置搜索与筛选"].tap()
            XCTAssertTrue(app.buttons["exercise-category-all"].isSelected)
            app.terminate()
        }
    }

    func testHistoricalMealBackfillSupportsSkipUndoAndDatedDraft() {
        for appearance in ["light", "dark"] {
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .distantPast
            let date = Calendar.current.dateComponents([.year, .month, .day], from: yesterday)
            let visibleDate = "\(date.month ?? 0)月\(date.day ?? 0)日"
            let app = XCUIApplication()
            app.launchEnvironment = [
                "SOMA_UI_TEST_PROCESS": "1", "SOMA_UI_TEST_MEAL_BACKFILL": "1", "SOMA_UI_TEST_APPEARANCE": appearance
            ]
            if appearance == "dark" {
                app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            }
            app.launch()
            let recentMeals = app.buttons["coach-meal-backfill-history"]
            XCTAssertTrue(recentMeals.waitForExistence(timeout: 15))
            XCTAssertTrue(recentMeals.label.contains("过去 2 天"))
            XCTAssertTrue(recentMeals.label.contains("4 餐待补"))
            keep(app, "meal-backfill-reminder-\(appearance)")
            recentMeals.tap()
            let title = app.navigationBars["过去几天的饮食"]
            XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
            let dinner = app.buttons["记录\(visibleDate)的晚餐"]
            let skip = app.buttons["标记\(visibleDate)的晚餐没吃"]
            XCTAssertTrue(dinner.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertFalse(app.buttons["记录\(visibleDate)的早餐"].exists)
            XCTAssertFalse(app.buttons["记录\(visibleDate)的午餐"].exists)
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "核对餐次")).firstMatch.exists)
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "补充热量")).firstMatch.exists)
            XCTAssertTrue(skip.isHittable)
            for action in [dinner, skip] {
                XCTAssertGreaterThanOrEqual(action.frame.width + 0.01, 44)
                XCTAssertGreaterThanOrEqual(action.frame.height + 0.01, 44)
            }
            skip.tap()
            let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: dinner)
            XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed)
            // ADR 0159: 撤回改为聊天时间线持久化事件卡，关闭历史弹层后在时间线原位撤回。
            let doneButton = app.navigationBars["过去几天的饮食"].buttons["完成"]
            XCTAssertTrue(doneButton.waitForExistence(timeout: 5))
            doneButton.tap()
            let sheetClosed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: title)
            XCTAssertEqual(XCTWaiter.wait(for: [sheetClosed], timeout: 5), .completed)
            let undo = app.buttons["meal-skip-revert-button"].firstMatch
            XCTAssertTrue(undo.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(undo.isHittable, app.debugDescription)
            undo.tap()
            keep(app, "meal-backfill-timeline-reverted-\(appearance)")
            XCTAssertTrue(recentMeals.waitForExistence(timeout: 5))
            recentMeals.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertTrue(dinner.waitForExistence(timeout: 5))
            keep(app, "meal-backfill-history-\(appearance)")
            dinner.tap()
            let composer = app.textViews["coach-message-input"]
            let prompt = "帮我记录\(date.year ?? 0)年\(date.month ?? 0)月\(date.day ?? 0)日的晚餐："
            let draft = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", prompt), object: composer)
            XCTAssertEqual(XCTWaiter.wait(for: [draft], timeout: 5), .completed)
            XCTAssertFalse(title.exists)
            keep(app, "meal-backfill-dated-draft-\(appearance)")
            app.terminate()
        }
    }

    func testTodaysMealBackfillFocusesAfterAgentReply() {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchEnvironment = [
                "SOMA_UI_TEST_PROCESS": "1",
                "SOMA_UI_TEST_MEAL_BACKFILL": "1",
                "SOMA_UI_TEST_APPEARANCE": appearance,
                "SOMA_UI_PERFORMANCE_FIXTURE": "long-stream-production-completion",
                "SOMA_UI_PERFORMANCE_FAST_STREAM": "1"
            ]
            app.launch()
            let breakfast = app.buttons["记录今天的早餐"]
            XCTAssertTrue(breakfast.waitForExistence(timeout: 15), app.debugDescription)
            let phase = app.descendants(matching: .any)["performance-fixture-phase"]
            let completed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value BEGINSWITH %@", "completed"), object: phase)
            XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 20), .completed)

            breakfast.tap()
            let input = app.textViews["coach-message-input"]
            let today = Calendar.current.dateComponents([.year, .month, .day], from: .now)
            let prompt = "帮我记录\(today.year ?? 0)年\(today.month ?? 0)月\(today.day ?? 0)日的早餐："
            let draft = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", prompt), object: input)
            XCTAssertEqual(XCTWaiter.wait(for: [draft], timeout: 5), .completed)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            input.typeText("粥")
            XCTAssertEqual(input.value as? String, prompt + "粥")
            keep(app, "meal-backfill-after-reply-\(appearance)")
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertEqual(input.value as? String, prompt + "粥")
            app.terminate()
        }
    }

    func testMealBackfillReturnsOnReentryUntilAllDueMealsAreResolved() {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "SOMA_UI_TEST_PROCESS": "1",
            "SOMA_UI_TEST_MEAL_BACKFILL": "1",
            "SOMA_UI_TEST_APPEARANCE": "dark",
            "SOMA_UI_PERFORMANCE_FIXTURE": "long-stream-production-completion",
            "SOMA_UI_PERFORMANCE_FAST_STREAM": "1"
        ]
        app.launch()
        let close = app.buttons["关闭补餐提醒"]
        let breakfast = app.buttons["记录今天的早餐"]
        XCTAssertTrue(breakfast.waitForExistence(timeout: 15))
        close.tap()
        XCTAssertTrue(breakfast.waitForNonExistence(timeout: 5))
        app.tabBars.buttons["进展"].tap()
        app.tabBars.buttons["教练"].tap()
        XCTAssertTrue(breakfast.waitForExistence(timeout: 5))

        close.tap()
        XCTAssertTrue(breakfast.waitForNonExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(breakfast.waitForExistence(timeout: 5))
        app.buttons["标记今天的早餐没吃"].tap()

        app.buttons["coach-meal-backfill-history"].tap()
        let calendar = Calendar.current
        for (daysAgo, meals) in [(1, ["晚餐"]), (2, ["早餐", "午餐", "晚餐"])] {
            guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: .now) else {
                XCTFail("无法构造补餐测试日期")
                return
            }
            let date = "\(calendar.component(.month, from: day))月\(calendar.component(.day, from: day))日"
            for meal in meals {
                let skip = app.buttons["标记\(date)的\(meal)没吃"]
                XCTAssertTrue(skip.waitForExistence(timeout: 5))
                skip.tap()
            }
        }
        app.navigationBars["过去几天的饮食"].buttons["完成"].tap()
        XCTAssertFalse(close.exists)
        app.tabBars.buttons["进展"].tap()
        app.tabBars.buttons["教练"].tap()
        XCTAssertFalse(close.exists)
    }

    func testSendingThreePhotosFromTheFocusedComposerAfterAgentReply() {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchEnvironment = [
                "SOMA_UI_TEST_PROCESS": "1",
                "SOMA_UI_TEST_SEND_PHOTOS": "1",
                "SOMA_UI_TEST_MEAL_BACKFILL": appearance == "light" ? "1" : "0",
                "SOMA_UI_TEST_APPEARANCE": appearance,
                "SOMA_UI_PERFORMANCE_FIXTURE": "long-stream-production-completion",
                "SOMA_UI_PERFORMANCE_FAST_STREAM": "1"
            ]
            app.launchArguments = ["-conversation.locationPreference", "disabled", "-agent.remote.enabled", "NO"]
            app.launch()
            let phase = app.descendants(matching: .any)["performance-fixture-phase"]
            let completed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "completed"), object: phase)
            XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 20), .completed)
            XCTAssertEqual(app.buttons["记录今天的早餐"].exists, appearance == "light")

            app.buttons["快捷按钮：记录饮食"].tap()
            app.buttons["添加照片或视频，可多选"].tap()
            let previews = app.buttons.matching(identifier: "移除图片")
            XCTAssertTrue(previews.firstMatch.waitForExistence(timeout: 5))
            XCTAssertEqual(previews.count, 3)
            let input = app.textViews["coach-message-input"]
            input.tap()
            input.typeText("虚构试吃 100 克\n另两份各 25 克")
            XCTAssertTrue(app.keyboards.firstMatch.exists)
            XCTAssertTrue(app.buttons["发送"].isEnabled)
            app.buttons["发送"].tap()

            let config = app.navigationBars["LLM 配置"]
            XCTAssertTrue(config.waitForExistence(timeout: 10), app.debugDescription)
            config.buttons.element(boundBy: 0).tap()
            app.navigationBars["设置"].buttons["完成"].tap()
            XCTAssertTrue(app.staticTexts["已暂存，等待队首处理"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["展开 3 个媒体附件"].exists)
            XCTAssertEqual(previews.count, 0)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            keep(app, "coach-three-photos-staged-\(appearance)")
            app.terminate()
        }
    }

    func testCoachShortcutChipsSupportFullTapTargetsAndSelectionInBothThemes() {
        for appearance in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchEnvironment = ["SOMA_UI_TEST_PROCESS": "1", "SOMA_UI_TEST_APPEARANCE": appearance]
            app.launch()
            let meal = app.buttons["快捷按钮：记录饮食"]
            let workout = app.buttons["快捷按钮：训练记录"]
            let review = app.buttons["快捷按钮：近期分析"]
            XCTAssertTrue(meal.waitForExistence(timeout: 10))
            for button in [meal, workout, review] {
                XCTAssertTrue(button.isHittable)
                XCTAssertGreaterThanOrEqual(button.frame.height + 0.01, 44)
                XCTAssertGreaterThanOrEqual(button.frame.width + 0.01, 44)
                XCTAssertEqual(button.value as? String, "未选择")
            }
            keep(app, "coach-shortcuts-outline-\(appearance)")
            meal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
            XCTAssertEqual(meal.value as? String, "已选择")
            XCTAssertTrue(meal.isSelected)
            workout.tap()
            XCTAssertEqual(meal.value as? String, "未选择")
            XCTAssertEqual(workout.value as? String, "已选择")
            keep(app, "coach-shortcuts-selected-\(appearance)")
            workout.tap()
            XCTAssertEqual(workout.value as? String, "未选择")
            app.terminate()
        }
    }

    func testMealShareCanIncludePhotoAndHideDateInBothThemes() {
        for appearance in ["light", "dark"] {
            let app = launch(appearance)
            let meal = app.staticTexts["虚构餐食 0"].firstMatch
            for _ in 0 ..< 10 where !meal.isHittable {
                app.scrollViews["insights-content"].swipeUp()
            }
            XCTAssertTrue(meal.isHittable)
            meal.tap()
            let share = app.buttons["分享饮食记录"]
            XCTAssertTrue(share.waitForExistence(timeout: 5))
            share.tap()
            let preview = app.images["饮食分享预览，虚构餐食 0"]
            XCTAssertTrue(preview.waitForExistence(timeout: 5))
            let initialHeight = preview.frame.height
            keep(app, "meal-share-no-photo-\(appearance)")
            let photo = app.switches["显示餐图"]
            XCTAssertEqual(photo.value as? String, "0")
            photo.tap()
            waitForFrame(of: preview) { $0.height > initialHeight + 100 }
            keep(app, "meal-share-photo-\(appearance)")
            let date = app.switches["显示日期"]
            XCTAssertEqual(date.value as? String, "1")
            date.tap()
            XCTAssertEqual(date.value as? String, "0")
            let systemShare = app.navigationBars["分享饮食"].buttons["分享"]
            XCTAssertTrue(systemShare.waitForExistence(timeout: 5))
            systemShare.tap()
            let saveImage = app.descendants(matching: .any)["保存图像"].firstMatch
            XCTAssertTrue(saveImage.waitForExistence(timeout: 5), app.debugDescription)
            keep(app, "meal-share-system-\(appearance)")
            app.tapCoordinate(x: 0.5, y: 0.88)
            XCTAssertFalse(saveImage.exists)
            app.navigationBars["分享饮食"].buttons["关闭"].tap()
            XCTAssertTrue(share.waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    func testExerciseTrendsSwitchUnitsAndOpenSelectedRecordInBothThemes() {
        for appearance in ["light", "dark"] {
            let app = launch(appearance)
            openLibrary(app)
            app.buttons["exercise-category-region-胸部"].tap()
            let exercise = app.buttons["exercise-link-分类推举"]
            XCTAssertTrue(exercise.waitForExistence(timeout: 5))
            exercise.tap()
            let metric = app.segmentedControls["exercise-trend-metric"]
            for _ in 0 ..< 8 where !metric.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(metric.buttons["容量"].isSelected)
            let capacityChart = app.descendants(matching: .any)["exercise-capacity-trend"].firstMatch
            for _ in 0 ..< 3 where capacityChart.frame.midY >= app.tabBars.firstMatch.frame.minY {
                app.swipeUp()
            }
            capacityChart.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.42)).tap()
            let selected = app.descendants(matching: .any)["exercise-trend-selected-record"].firstMatch
            XCTAssertTrue(selected.waitForExistence(timeout: 5), capacityChart.debugDescription)
            let chart = app.descendants(matching: .any)["exercise-effort-trend"].firstMatch
            for (title, unit) in [("重量", "kg"), ("次数", "次"), ("时长", "秒")] {
                metric.buttons[title].tap()
                XCTAssertTrue(chart.waitForExistence(timeout: 5))
                XCTAssertEqual(chart.label, "训练\(title)趋势，单位\(unit)")
                XCTAssertFalse(selected.exists)
            }
            for _ in 0 ..< 3 where chart.frame.midY >= app.tabBars.firstMatch.frame.minY {
                app.swipeUp()
            }
            chart.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.42)).tap()
            XCTAssertTrue(selected.waitForExistence(timeout: 5), chart.debugDescription)
            keep(app, "exercise-trend-selection-\(appearance)")
            selected.tap()
            XCTAssertTrue(app.staticTexts["训练数据"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    private func waitForFrame(of element: XCUIElement, matching condition: @escaping (CGRect) -> Bool) {
        let predicate = NSPredicate { _, _ in element.exists && condition(element.frame) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: 5), .completed)
    }

    private func openLibrary(_ app: XCUIApplication) {
        let link = app.buttons["动作库"].firstMatch
        for _ in 0 ..< 15 {
            if link.exists, link.isHittable {
                break
            }
            app.scrollViews["insights-content"].swipeUp()
        }
        XCTAssertTrue(link.isHittable)
        link.tap()
        XCTAssertTrue(app.scrollViews["exercise-library-categories"].waitForExistence(timeout: 5))
    }

    private func launch(_ appearance: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "SOMA_UI_TEST_PROCESS": "1", "SOMA_UI_PROGRESS_FIXTURE": "1",
            "SOMA_UI_LIBRARY_MEALS_FIXTURE": "1", "SOMA_UI_TEST_APPEARANCE": appearance
        ]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15))
        app.tabBars.buttons["进展"].tap()
        XCTAssertTrue(app.buttons["progress-intake-breakdown"].waitForExistence(timeout: 10))
        return app
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private extension XCUIApplication {
    func tapCoordinate(x: CGFloat, y: CGFloat) {
        coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }
}
