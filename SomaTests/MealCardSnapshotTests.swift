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
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        self.container = container
        return container.mainContext
    }
}
