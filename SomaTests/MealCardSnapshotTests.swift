@testable import Soma
import SwiftData
import XCTest

final class MealCardSnapshotTests: XCTestCase {
    private var container: ModelContainer?

    @MainActor
    func testHistoricalSnapshotKeepsOriginalPortionAfterMealUpdate() throws {
        let context = try makeContext()
        let turnID = UUID()
        let message = CoachMessage(
            sessionID: UUID(),
            isFromCoach: true,
            text: "已记下早餐",
            turnID: turnID
        )
        context.insert(message)
        try context.save()

        let created = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .createMeal,
                arguments: AgentToolArguments(
                    mealType: "早餐",
                    title: "早餐",
                    items: [
                        AgentMealItemInput(
                            name: "吐司",
                            portionDescription: "一片",
                            calories: 80
                        )
                    ]
                )
            ),
            sourceText: "早餐一片吐司",
            sourceTurnID: turnID,
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
        XCTAssertTrue(created.ok, created.message)
        let meal = try XCTUnwrap(context.fetch(FetchDescriptor<MealEntry>()).first)
        XCTAssertEqual(message.mealCardSnapshot(for: meal.businessID ?? 0)?.items.first?.portionDescription, "一片")

        let updateTurnID = UUID()
        let updateMessage = CoachMessage(
            sessionID: message.sessionID,
            isFromCoach: true,
            text: "已改成两片",
            turnID: updateTurnID
        )
        context.insert(updateMessage)
        try context.save()

        let updated = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .updateMeal,
                arguments: AgentToolArguments(
                    items: [
                        AgentMealItemInput(
                            name: "吐司",
                            portionDescription: "两片",
                            calories: 160
                        )
                    ],
                    recordID: meal.businessID
                )
            ),
            sourceText: "刚才早餐改成两片吐司",
            sourceTurnID: updateTurnID,
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
        XCTAssertTrue(updated.ok, updated.message)
        XCTAssertEqual(meal.items.first?.portionDescription, "两片")
        XCTAssertEqual(meal.items.first?.calories, 160)
        XCTAssertEqual(try context.fetch(FetchDescriptor<MealEntry>()).count, 1)
        XCTAssertEqual(message.mealCardSnapshot(for: meal.businessID ?? 0)?.items.first?.portionDescription, "一片")
        XCTAssertEqual(message.mealCardSnapshot(for: meal.businessID ?? 0)?.items.first?.calories, 80)
        XCTAssertEqual(updateMessage.mealCardSnapshot(for: meal.businessID ?? 0)?.items.first?.portionDescription, "两片")
    }

    @MainActor
    func testRetryDoesNotReplaceOriginalMealSnapshot() throws {
        let context = try makeContext()
        let turnID = UUID()
        let message = CoachMessage(isFromCoach: true, text: "已记下", turnID: turnID)
        context.insert(message)
        let meal = MealEntry(
            mealType: .breakfast,
            title: "吐司",
            calories: 80,
            items: [MealItem(name: "吐司", portionDescription: "一片", calories: 80)]
        )
        meal.businessID = 7
        context.insert(meal)
        try context.save()

        MealCardSnapshotStore.capture(meal, turnID: turnID, replacingExisting: false, in: context)
        meal.items = [MealItem(name: "吐司", portionDescription: "两片", calories: 160)]
        MealCardSnapshotStore.capture(meal, turnID: turnID, replacingExisting: false, in: context)

        XCTAssertEqual(message.mealCardSnapshot(for: 7)?.items.first?.portionDescription, "一片")
        XCTAssertEqual(message.mealCardSnapshot(for: 7)?.items.first?.calories, 80)
    }

    @MainActor
    func testDailyCardKeepsHistoryAfterRecordsAreDeleted() async throws {
        let harness = try ConversationHarness([ConversationHarness.tool("show_daily_meals", ["date": "2026-05-06"]), .text(["在这里"])])
        let noon = try XCTUnwrap(ConversationRecorder.parsedOccurredAt("2026-05-06T12:00:00+08:00"))
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        harness.session.setBusinessDate(noon, timeZone: zone)
        for (index, offset) in [3600.0, -3600, 86400].enumerated() {
            let meal = MealEntry(date: noon.addingTimeInterval(offset), mealType: .lunch, title: "餐\(index)", calories: index == 0 ? 300 : nil)
            meal.businessID = Int64(index + 1)
            harness.context.insert(meal)
        }
        try harness.context.save()
        try await harness.send("看看那天吃了什么")

        for meal in try harness.store.all(MealEntry.self) {
            harness.context.delete(meal)
        }
        try harness.context.save()
        let reply = try XCTUnwrap(harness.store.all(CoachMessage.self).first(where: \.isFromCoach))
        guard case let .dailyMeals(payload)? = CoachToolCard.cards(in: reply.agentTurnItems).first else { return XCTFail("缺少卡片") }
        XCTAssertEqual(payload.recordIDs, [2, 1])
        XCTAssertEqual(payload.totalCalories, 300)
        XCTAssertFalse(payload.caloriesComplete)
        let rows = payload.rows(from: reply.mealCardSnapshots)
        XCTAssertEqual(rows.map(\.title), ["餐1", "餐0"])
        XCTAssertEqual(rows.first?.occurredAt, noon.addingTimeInterval(-3600))
    }

    @MainActor
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        self.container = container
        return container.mainContext
    }
}
