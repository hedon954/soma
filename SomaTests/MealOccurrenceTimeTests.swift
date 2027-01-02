@testable import Soma
import SwiftData
import XCTest

/// PRD 033：饮食记录的时间是钟点，不是当天零点；餐次由模型决定（ADR 0178）。
final class MealOccurrenceTimeTests: XCTestCase {
    private let timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

    private func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int,
        _ minute: Int,
        in calendar: Calendar? = nil
    ) throws -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return try XCTUnwrap((calendar ?? self.calendar()).date(from: components))
    }

    func testDefaultOccurredAtKeepsSendClockTimeOnTheBusinessDay() throws {
        let turnSentAt = try date(2026, 8, 20, 12, 41)
        let businessDate = try date(2026, 8, 20, 0, 0)

        let resolved = BusinessDateResolver.defaultOccurredAt(
            turnSentAt: turnSentAt,
            businessDate: businessDate,
            timeZone: timeZone
        )

        let components = calendar().dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: resolved
        )
        XCTAssertEqual(components.hour, 12)
        XCTAssertEqual(components.minute, 41)
        XCTAssertEqual(components.day, 20)
    }

    @MainActor
    func testMealTypeComesOnlyFromTheArgument() throws {
        let store = try ToolHarness()
        let evening = try date(2026, 8, 20, 18, 0)
        for type in [nil, "夜宵"] {
            let result = ConversationRecorder.recordMeal(
                AgentToolArguments(mealType: type, title: "酸奶"), sourceText: "晚饭", sourceDate: evening, mediaKind: .none, mediaPath: nil, in: store.context
            )
            XCTAssertEqual(result.code, "invalid_argument")
        }
        XCTAssertTrue(try store.all(MealEntry.self).isEmpty)

        try store.run(.createMeal, ["title": "酸奶", "meal_type": "下午点心"], text: "晚饭前喝了杯酸奶", date: evening)
        let meal = try XCTUnwrap(store.all(MealEntry.self).first)
        XCTAssertEqual(meal.mealType, .afternoonSnack)
        let id = try XCTUnwrap(meal.businessID)
        try store.run(.updateMeal, ["record_id": id, "occurred_at": "2026-08-20T08:00:00+08:00"], text: "早餐那会儿")
        XCTAssertEqual(meal.mealType, .afternoonSnack)
        try store.run(.updateMeal, ["record_id": id, "meal_type": "加餐"])
        XCTAssertEqual(meal.mealType, .snack)
    }

    @MainActor
    func testToolTimestampsCarryLocalOffset() throws {
        let store = try ToolHarness()
        let moment = try date(2026, 5, 6, 17, 20)
        let result = try AgentTimestamp.$timeZone.withValue(timeZone) {
            try store.run(.createMeal, ["title": "酸奶", "meal_type": "加餐"], date: moment)
        }
        XCTAssertEqual(result.data?["date"]?.stringValue, "2026-05-06T17:20:00+08:00")
        XCTAssertEqual(ConversationRecorder.parsedOccurredAt(AgentTimestamp.string(moment, in: timeZone)), moment)
    }

    @MainActor
    func testBackfillTargetSurvivesClarification() async throws {
        let harness = try ConversationHarness([
            ConversationHarness.ask(), ConversationHarness.tool("create_meal", ["title": "粥", "meal_type": "早餐"]), .text(["好"])
        ])
        let day = Calendar.current.startOfDay(for: Date.now.addingTimeInterval(-3 * 86400))
        let target = MealBackfillTarget(day: day, meal: .breakfast)
        var processing = harness.processing
        processing.mealBackfill = target
        XCTAssertTrue(harness.processor.submitPersisted(
            text: "补一下", attachments: [], context: processing, includeLocation: false,
            locationService: LocationContextService(), selectedShortcutID: nil, forceLocal: true
        ))
        try await harness.settle()
        let job = try await harness.answer("a")
        XCTAssertEqual(job.contextSnapshot?.mealBackfill, target)
        let meal = try XCTUnwrap(harness.store.all(MealEntry.self).first)
        XCTAssertTrue(Calendar.current.isDate(meal.date, inSameDayAs: day))
    }

    @MainActor
    func testClearingDraftDropsBackfillTarget() {
        let composer = CoachComposerState()
        let target = MealBackfillTarget(day: .now, meal: .lunch)
        composer.prepareMealBackfill(target)
        composer.draft += "面"
        XCTAssertEqual(composer.mealBackfill, target)
        composer.draft = ""
        XCTAssertNil(composer.mealBackfill)
    }
}
