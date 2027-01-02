import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class AgentTrainingSummaryTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    func testClosedWindowExcludesFutureRecordsAndCountsLogicalSetsWithoutDoubling() throws {
        let container = try makeContainer()
        let context = container.mainContext
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
        let businessDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 10)))
        let earlierDay = try XCTUnwrap(calendar.date(byAdding: .day, value: -10, to: businessDay))
        let futureDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 3, to: businessDay))
        let beforeWindowDay = try XCTUnwrap(calendar.date(byAdding: .day, value: -35, to: businessDay))

        let alternatingExercise = ExerciseDefinition(
            canonicalName: "单臂哑铃划船",
            primaryMuscles: [MuscleGroup.upperBack.rawValue],
            secondaryMuscles: [MuscleGroup.biceps.rawValue]
        )
        alternatingExercise.laterality = .both
        let unlabeledExercise = ExerciseDefinition(canonicalName: "自创动作")
        context.insert(alternatingExercise)
        context.insert(unlabeledExercise)

        // 3 logical sets × (left + right) = 6 effort rows, must count as 3 logical sets.
        let alternatingWorkout = WorkoutEntry(
            date: earlierDay,
            exercise: alternatingExercise.canonicalName,
            exerciseID: alternatingExercise.id
        )
        alternatingWorkout.exerciseDefinition = alternatingExercise
        alternatingWorkout.setEntries = [1, 2, 3].flatMap { index in
            [
                WorkoutSetEvidence(logicalSetIndex: index, side: .left, targetKind: .repetitions, reps: 10, externalWeightKG: 20),
                WorkoutSetEvidence(logicalSetIndex: index, side: .right, targetKind: .repetitions, reps: 10, externalWeightKG: 20)
            ]
        }
        context.insert(alternatingWorkout)

        let unlabeledWorkout = WorkoutEntry(
            date: businessDay,
            exercise: unlabeledExercise.canonicalName,
            exerciseID: unlabeledExercise.id
        )
        unlabeledWorkout.exerciseDefinition = unlabeledExercise
        unlabeledWorkout.setEntries = [
            WorkoutSetEvidence(logicalSetIndex: 1, side: WorkoutEffortSide.none, targetKind: .repetitions, reps: 12, externalWeightKG: 0),
            WorkoutSetEvidence(logicalSetIndex: 2, side: WorkoutEffortSide.none, targetKind: .repetitions, reps: 12, externalWeightKG: 0)
        ]
        context.insert(unlabeledWorkout)

        // Future workout & out-of-window workout must both be excluded from default 28-day window.
        let futureWorkout = WorkoutEntry(date: futureDay, exercise: "未来训练")
        futureWorkout.setEntries = [WorkoutSetEvidence(logicalSetIndex: 1, side: WorkoutEffortSide.none, targetKind: .repetitions, reps: 8, externalWeightKG: 80)]
        context.insert(futureWorkout)

        let oldWorkout = WorkoutEntry(date: beforeWindowDay, exercise: "更早训练")
        oldWorkout.setEntries = [WorkoutSetEvidence(logicalSetIndex: 1, side: WorkoutEffortSide.none, targetKind: .repetitions, reps: 8, externalWeightKG: 80)]
        context.insert(oldWorkout)

        // Daily activity row must not count as a training day.
        var daily = DailyActivitySummary(key: DailyActivityDayKey(date: earlierDay.addingTimeInterval(86400), calendar: calendar))
        daily[.steps].replace(value: 9500, readAt: earlierDay)
        try DailyActivityRecordStore.replace([daily], in: context)
        try context.save()

        let result = AgentTrainingSummaryTool.execute(
            AgentToolArguments(),
            defaultEndDate: businessDay,
            calendar: calendar,
            in: context
        )
        XCTAssertTrue(result.ok)
        guard case let .object(root)? = result.data else {
            return XCTFail("Expected object payload")
        }
        XCTAssertEqual(root["training_days"], .number(2))
        XCTAssertEqual(root["total_logical_sets"], .number(5))
        XCTAssertEqual(root["unlabeled_sets"], .number(2))
        XCTAssertEqual(root["active_schedule_hint"], .null)

        guard case let .array(muscles)? = root["muscle_sets"] else {
            return XCTFail("Expected muscle_sets array")
        }
        XCTAssertEqual(muscles.count, 2)
        let byID = Dictionary(uniqueKeysWithValues: muscles.compactMap { entry -> (String, [String: AgentJSONValue])? in
            guard case let .object(dict) = entry, case let .string(id) = dict["muscle_id"] else { return nil }
            return (id, dict)
        })
        XCTAssertEqual(byID[MuscleGroup.upperBack.rawValue]?["primary_logical_sets"], .number(3))
        XCTAssertEqual(byID[MuscleGroup.upperBack.rawValue]?["secondary_logical_sets"], .number(0))
        XCTAssertEqual(byID[MuscleGroup.biceps.rawValue]?["primary_logical_sets"], .number(0))
        XCTAssertEqual(byID[MuscleGroup.biceps.rawValue]?["secondary_logical_sets"], .number(3))
    }

    func testContextPackEnforcesBusinessDateUpperBoundAndOmitsTruncatedMuscleDistribution() throws {
        let container = try makeContainer()
        let context = container.mainContext
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600) ?? .current
        let historicalDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 12)))
        let futureDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 5, to: historicalDay))

        let def = ExerciseDefinition(
            canonicalName: "平板卧推",
            primaryMuscles: [MuscleGroup.chest.rawValue]
        )
        context.insert(def)

        let pastWorkout = WorkoutEntry(date: historicalDay.addingTimeInterval(-86400), exercise: "平板卧推", exerciseID: def.id)
        pastWorkout.exerciseDefinition = def
        pastWorkout.setEntries = [WorkoutSetEvidence(logicalSetIndex: 1, side: WorkoutEffortSide.none, targetKind: .repetitions, reps: 8, externalWeightKG: 60)]
        context.insert(pastWorkout)

        let futureWorkout = WorkoutEntry(date: futureDay, exercise: "未来深蹲")
        context.insert(futureWorkout)
        context.insert(MealEntry(date: futureDay, mealType: .lunch, title: "未来午餐", calories: 600))
        context.insert(BodyEntry(date: futureDay, weight: 99.9))
        try context.save()

        let pack = AgentContextPackBuilder.build(
            gyms: [],
            equipment: [],
            in: context,
            businessDate: historicalDay,
            timeZone: calendar.timeZone
        )
        XCTAssertTrue(pack.contains("平板卧推"))
        XCTAssertFalse(pack.contains("未来深蹲"))
        XCTAssertFalse(pack.contains("未来午餐"))
        XCTAssertFalse(pack.contains("99.9"))
        XCTAssertFalse(pack.contains("近28天肌群组数"))
        XCTAssertTrue(pack.contains("get_training_summary"))
    }
}
