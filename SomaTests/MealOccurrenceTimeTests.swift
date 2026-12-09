@testable import Soma
import SwiftData
import XCTest

/// PRD 033：饮食记录的时间是钟点，不是当天零点；餐次按记录发生时刻推断。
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

    /// 夜里补记昨天午餐时，钟点跟着业务日，餐次不能被现在的时间带成夜宵。
    func testBackdatedRecordKeepsClockTimeAndInfersMealTypeFromIt() throws {
        let turnSentAt = try date(2026, 8, 20, 12, 30)
        let businessDate = try date(2026, 8, 19, 0, 0)

        let resolved = BusinessDateResolver.defaultOccurredAt(
            turnSentAt: turnSentAt,
            businessDate: businessDate,
            timeZone: timeZone
        )

        let components = calendar().dateComponents(
            [.day, .hour, .minute],
            from: resolved
        )
        XCTAssertEqual(components.day, 19)
        XCTAssertEqual(components.hour, 12)
        XCTAssertEqual(components.minute, 30)
    }

    @MainActor
    func testInferredMealTypeFollowsRecordTimeNotWallClock() throws {
        // 推断使用设备本地时区，样本钟点必须采用相同日历。
        XCTAssertEqual(
            try ConversationRecorder.inferredMealType(at: date(2026, 8, 20, 8, 0, in: .current)),
            .breakfast
        )
        XCTAssertEqual(
            try ConversationRecorder.inferredMealType(at: date(2026, 8, 20, 12, 30, in: .current)),
            .lunch
        )
        XCTAssertEqual(
            try ConversationRecorder.inferredMealType(at: date(2026, 8, 20, 15, 30, in: .current)),
            .afternoonSnack
        )
        XCTAssertEqual(
            try ConversationRecorder.inferredMealType(at: date(2026, 8, 20, 19, 15, in: .current)),
            .dinner
        )
        XCTAssertEqual(
            try ConversationRecorder.inferredMealType(at: date(2026, 8, 20, 23, 40, in: .current)),
            .snack
        )
    }

    @MainActor
    func testLocalClockInferenceWinsUnlessUserExplicitlyNamesMealType() throws {
        let suiteName = "MealOccurrenceTimeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let spaces = DataSpaceController(defaults: defaults, isStoredInMemoryOnly: true)
        let context = spaces.personalContainer.mainContext

        let inferredDinner = try ConversationRecorder.recordMeal(
            AgentToolArguments(
                mealType: MealType.lunch.rawValue,
                title: "虚构傍晚餐"
            ),
            sourceText: "记录刚吃的这份餐",
            sourceDate: date(2026, 8, 20, 18, 0, in: .current),
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
        let explicitLunch = try ConversationRecorder.recordMeal(
            AgentToolArguments(
                mealType: MealType.dinner.rawValue,
                title: "虚构补记午餐"
            ),
            sourceText: "补记今天的午餐",
            sourceDate: date(2026, 8, 20, 18, 5, in: .current),
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )

        XCTAssertTrue(inferredDinner.ok)
        XCTAssertTrue(explicitLunch.ok)
        let meals = try context.fetch(FetchDescriptor<MealEntry>(
            sortBy: [SortDescriptor(\.date)]
        ))
        XCTAssertEqual(meals.map(\.mealType), [.dinner, .lunch])
    }

    @MainActor
    func testColloquialMealTypesAndUpdateMealPersistRequestedMealType() throws {
        XCTAssertEqual(ConversationRecorder.explicitMealType(in: "早饭吃了两个鸡蛋"), .breakfast)
        XCTAssertEqual(ConversationRecorder.explicitMealType(in: "中饭点了鸡胸肉沙拉"), .lunch)
        XCTAssertEqual(ConversationRecorder.explicitMealType(in: "下午4点提前吃晚饭"), .dinner)
        XCTAssertEqual(ConversationRecorder.explicitMealType(in: "夜宵喝了蛋白粉"), .snack)
        XCTAssertEqual(ConversationRecorder.explicitMealType(in: "不是下午茶，改成晚饭"), .dinner)

        let container = try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let createdResult = try ConversationRecorder.recordMeal(
            AgentToolArguments(title: "牛肉面"),
            sourceText: "刚吃了一碗牛肉面",
            sourceDate: date(2026, 8, 20, 16, 10, in: .current),
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
        XCTAssertTrue(createdResult.ok)
        let meal = try XCTUnwrap(context.fetch(FetchDescriptor<MealEntry>()).first)
        XCTAssertEqual(meal.mealType, .afternoonSnack)

        // Cross-turn confirmation where sourceText does not repeat the meal type keyword.
        let updatedResult = ConversationRecorder.updateMeal(
            AgentToolArguments(
                mealType: MealType.dinner.rawValue,
                recordID: meal.businessID
            ),
            sourceText: "是的，按刚才说的改",
            mediaKind: .none,
            mediaPath: nil,
            mediaAttachments: [],
            in: context
        )
        XCTAssertTrue(updatedResult.ok)
        XCTAssertEqual(meal.mealType, .dinner)
        XCTAssertEqual(meal.mealTypeConfirmed, true)
    }
}
