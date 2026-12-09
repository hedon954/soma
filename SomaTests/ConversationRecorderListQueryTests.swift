import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class ConversationRecorderListQueryTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    private func items(from result: AgentToolResult) -> [[String: AgentJSONValue]] {
        guard case let .object(root)? = result.data,
              case let .array(items)? = root["items"]
        else { return [] }
        return items.compactMap {
            if case let .object(dict) = $0 {
                return dict
            }
            return nil
        }
    }

    func testListWorkoutsOversamplesDailyActivityAndPaginatesWithCursor() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let baseDay = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000))

        let backExercise = ExerciseDefinition(
            canonicalName: "高位下拉",
            primaryMuscles: [MuscleGroup.upperBack.rawValue],
            secondaryMuscles: [MuscleGroup.biceps.rawValue]
        )
        let chestExercise = ExerciseDefinition(
            canonicalName: "平板卧推",
            primaryMuscles: [MuscleGroup.chest.rawValue],
            secondaryMuscles: [MuscleGroup.triceps.rawValue]
        )
        context.insert(backExercise)
        context.insert(chestExercise)

        let session = WorkoutSession(
            startedAt: baseDay,
            programNameSnapshot: "背部拉力课"
        )
        context.insert(session)

        // Insert 28 daily-activity rows interleaved with 15 real workouts.
        var dailySummaries: [DailyActivitySummary] = []
        for offset in 0 ..< 28 {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: -offset, to: baseDay))
            var summary = DailyActivitySummary(key: DailyActivityDayKey(date: day, calendar: calendar))
            summary[.steps].replace(value: 8000 + Double(offset), readAt: day)
            dailySummaries.append(summary)
        }
        try DailyActivityRecordStore.replace(dailySummaries, in: context)

        for idx in 0 ..< 15 {
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: -idx * 2, to: baseDay))
            let isBack = idx % 2 == 0
            let def = isBack ? backExercise : chestExercise
            let entry = WorkoutEntry(
                date: date,
                exercise: def.canonicalName,
                exerciseID: def.id,
                sourceWorkoutSessionID: isBack ? session.id : nil
            )
            entry.exerciseDefinition = def
            entry.setEntries = [WorkoutSetEvidence(logicalSetIndex: 1, side: WorkoutEffortSide.none, targetKind: .repetitions, reps: 10, externalWeightKG: 50)]
            context.insert(entry)
        }
        try context.save()

        let page1 = ConversationRecorder.typedList(
            scope: "workouts",
            arguments: AgentToolArguments(limit: 10),
            in: context
        )
        XCTAssertTrue(page1.ok)
        let page1Items = items(from: page1)
        XCTAssertEqual(page1Items.count, 10)
        XCTAssertNotNil(page1.page?.nextCursor)
        XCTAssertEqual(page1Items.first?["program_name"], .string("背部拉力课"))
        if case let .array(primary)? = page1Items.first?["primary_muscles"] {
            XCTAssertEqual(primary, [.string("上背")])
        } else {
            XCTFail("Expected primary_muscles in workout list summary")
        }

        let page2 = ConversationRecorder.typedList(
            scope: "workouts",
            arguments: AgentToolArguments(limit: 10, cursor: page1.page?.nextCursor),
            in: context
        )
        XCTAssertTrue(page2.ok)
        XCTAssertEqual(items(from: page2).count, 5)
        XCTAssertNil(page2.page?.nextCursor)

        // Filter by muscle_group across mixed rows.
        let backOnly = ConversationRecorder.typedList(
            scope: "workouts",
            arguments: AgentToolArguments(limit: 20, muscleGroup: "upper-back"),
            in: context
        )
        XCTAssertTrue(backOnly.ok)
        let backItems = items(from: backOnly)
        XCTAssertEqual(backItems.count, 8)
        XCTAssertTrue(backItems.allSatisfy { $0["title"] == .string("高位下拉") })

        // Sort oldest must return ascending order rather than reversed.
        let oldest = ConversationRecorder.typedList(
            scope: "workouts",
            arguments: AgentToolArguments(sort: "oldest", limit: 2),
            in: context
        )
        let oldestDates = items(from: oldest).compactMap { item -> String? in
            if case let .string(date) = item["date"] {
                return date
            }
            return nil
        }
        XCTAssertEqual(oldestDates.count, 2)
        XCTAssertLessThan(oldestDates[0], oldestDates[1])
    }

    func testListMealsFiltersByMealTypeQueryAndReturnsItems() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let day1 = Date(timeIntervalSince1970: 1_780_000_000)
        let day2 = day1.addingTimeInterval(86400)

        let latte = MealEntry(
            date: day1,
            mealType: .afternoonSnack,
            title: "瑞幸生椰拿铁",
            calories: 210,
            protein: 4,
            carbs: 24,
            fat: 10,
            items: [
                MealItem(name: "生椰拿铁（不额外加糖）", portionDescription: "大杯 480ml", calories: 210, protein: 4, carbs: 24, fat: 10)
            ]
        )
        let dinner = MealEntry(
            date: day2,
            mealType: .dinner,
            title: "鸡胸肉沙拉配荞麦面",
            calories: 520,
            protein: 42,
            carbs: 55,
            fat: 12,
            items: [
                MealItem(name: "煎鸡胸肉", portionDescription: "150g", calories: 240, protein: 35, carbs: 0, fat: 9),
                MealItem(name: "荞麦面", portionDescription: "100g", calories: 280, protein: 7, carbs: 55, fat: 3)
            ]
        )
        context.insert(latte)
        context.insert(dinner)
        try context.save()

        let byQuery = ConversationRecorder.typedList(
            scope: "meals",
            arguments: AgentToolArguments(query: "生椰拿铁", includeItems: true),
            in: context
        )
        XCTAssertTrue(byQuery.ok)
        let queryItems = items(from: byQuery)
        XCTAssertEqual(queryItems.count, 1)
        XCTAssertEqual(queryItems[0]["title"], .string("瑞幸生椰拿铁"))
        if case let .array(mealItems)? = queryItems[0]["items"] {
            XCTAssertEqual(mealItems.count, 1)
        } else {
            XCTFail("Expected items when include_items is true")
        }

        let byMealType = ConversationRecorder.typedList(
            scope: "meals",
            arguments: AgentToolArguments(mealType: MealType.dinner.rawValue, includeItems: true),
            in: context
        )
        XCTAssertTrue(byMealType.ok)
        let dinnerItems = items(from: byMealType)
        XCTAssertEqual(dinnerItems.count, 1)
        XCTAssertEqual(dinnerItems[0]["meal_type"], .string(MealType.dinner.rawValue))
        if case let .array(subItems)? = dinnerItems[0]["items"] {
            XCTAssertEqual(subItems.count, 2)
        } else {
            XCTFail("Expected dinner items when include_items is true")
        }
    }

    func testListToolSchemasExposeCursorAndFilters() {
        let workoutsProps = AgentToolName.listWorkouts.chatTool.function.parameters?.properties ?? [:]
        XCTAssertNotNil(workoutsProps["cursor"])
        XCTAssertNotNil(workoutsProps["muscle_group"])
        XCTAssertNotNil(workoutsProps["limit"])

        let mealsProps = AgentToolName.listMeals.chatTool.function.parameters?.properties ?? [:]
        XCTAssertNotNil(mealsProps["cursor"])
        XCTAssertNotNil(mealsProps["meal_type"])
        XCTAssertNotNil(mealsProps["query"])
        XCTAssertNotNil(mealsProps["include_items"])

        let bodyProps = AgentToolName.listBodyEntries.chatTool.function.parameters?.properties ?? [:]
        XCTAssertNotNil(bodyProps["cursor"])
    }
}
