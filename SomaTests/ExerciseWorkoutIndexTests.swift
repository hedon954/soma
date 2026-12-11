@testable import Soma
import SwiftData
import XCTest

@MainActor
final class ExerciseWorkoutIndexTests: XCTestCase {
    func testRecordMaintainsChronologicalOrderIncludingBackdatedInsert() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let bench = try ExerciseLibraryStore.resolveOrCreateExact(
            canonicalName: "杠铃卧推",
            in: context
        )
        XCTAssertTrue(bench.hasWorkoutEntryIndex)
        XCTAssertEqual(bench.workoutEntryIDs, [])

        let day2 = WorkoutEntry(
            date: Date(timeIntervalSince1970: 2000),
            exercise: bench.canonicalName,
            exerciseID: bench.id,
            setEntries: [WorkoutSetEvidence(reps: 8, externalWeightKG: 60)]
        )
        let day3 = WorkoutEntry(
            date: Date(timeIntervalSince1970: 3000),
            exercise: bench.canonicalName,
            exerciseID: bench.id,
            setEntries: [WorkoutSetEvidence(reps: 8, externalWeightKG: 62.5)]
        )
        let day1Backdated = WorkoutEntry(
            date: Date(timeIntervalSince1970: 1000),
            exercise: bench.canonicalName,
            exerciseID: bench.id,
            setEntries: [WorkoutSetEvidence(reps: 8, externalWeightKG: 55)]
        )

        for entry in [day2, day3, day1Backdated] {
            context.insert(entry)
            entry.exerciseDefinition = bench
            ExerciseWorkoutIndex.record(entry, on: bench, in: context)
        }
        try context.save()

        XCTAssertEqual(bench.workoutEntryIDs, [day1Backdated.id, day2.id, day3.id])
        XCTAssertEqual(bench.workoutEntryIDs.last, day3.id)
    }

    func testSyncHandlesDateMoveExerciseReassignmentAndDeletion() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let bench = try ExerciseLibraryStore.resolveOrCreateExact(canonicalName: "卧推", in: context)
        let squat = try ExerciseLibraryStore.resolveOrCreateExact(canonicalName: "深蹲", in: context)

        let older = WorkoutEntry(
            date: Date(timeIntervalSince1970: 1000),
            exercise: bench.canonicalName,
            exerciseID: bench.id,
            setEntries: [WorkoutSetEvidence(reps: 8, externalWeightKG: 50)]
        )
        let newer = WorkoutEntry(
            date: Date(timeIntervalSince1970: 2000),
            exercise: bench.canonicalName,
            exerciseID: bench.id,
            setEntries: [WorkoutSetEvidence(reps: 8, externalWeightKG: 60)]
        )
        for entry in [older, newer] {
            context.insert(entry)
            entry.exerciseDefinition = bench
            ExerciseWorkoutIndex.record(entry, on: bench, in: context)
        }
        try context.save()
        XCTAssertEqual(bench.workoutEntryIDs, [older.id, newer.id])

        // 把最新一条改期到更早，.last 自动切回原 older。
        newer.date = Date(timeIntervalSince1970: 500)
        ExerciseWorkoutIndex.sync(newer, previousExerciseID: bench.id, in: context)
        XCTAssertEqual(bench.workoutEntryIDs, [newer.id, older.id])
        XCTAssertEqual(bench.workoutEntryIDs.last, older.id)

        // 把 older 换绑到深蹲，两边索引同步更新。
        older.exerciseID = squat.id
        older.exerciseDefinition = squat
        older.exercise = squat.canonicalName
        ExerciseWorkoutIndex.sync(older, previousExerciseID: bench.id, in: context)
        XCTAssertEqual(bench.workoutEntryIDs, [newer.id])
        XCTAssertEqual(squat.workoutEntryIDs, [older.id])

        // 删除后索引同步移除。
        try GuidedWorkoutRecordStore.delete(older, in: context)
        XCTAssertEqual(squat.workoutEntryIDs, [])
        XCTAssertEqual(bench.workoutEntryIDs, [newer.id])
    }

    func testMergeAndUndoRebuildBothExercisesIndexes() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let source = try ExerciseLibraryStore.resolveOrCreateExact(canonicalName: "平板卧推", in: context)
        let target = try ExerciseLibraryStore.resolveOrCreateExact(canonicalName: "杠铃卧推", in: context)

        let sourceWorkout = WorkoutEntry(
            date: Date(timeIntervalSince1970: 3000),
            exercise: source.canonicalName,
            exerciseID: source.id,
            setEntries: [WorkoutSetEvidence(reps: 6, externalWeightKG: 70)]
        )
        let targetWorkout = WorkoutEntry(
            date: Date(timeIntervalSince1970: 2000),
            exercise: target.canonicalName,
            exerciseID: target.id,
            setEntries: [WorkoutSetEvidence(reps: 8, externalWeightKG: 60)]
        )
        context.insert(sourceWorkout)
        sourceWorkout.exerciseDefinition = source
        ExerciseWorkoutIndex.record(sourceWorkout, on: source, in: context)

        context.insert(targetWorkout)
        targetWorkout.exerciseDefinition = target
        ExerciseWorkoutIndex.record(targetWorkout, on: target, in: context)
        try context.save()

        let mergeRecord = try ExerciseLibraryStore.merge(source: source, into: target, in: context)
        XCTAssertEqual(source.workoutEntryIDs, [])
        XCTAssertEqual(target.workoutEntryIDs, [targetWorkout.id, sourceWorkout.id])
        XCTAssertEqual(target.workoutEntryIDs.last, sourceWorkout.id)

        try ExerciseLibraryStore.undo(mergeRecord, in: context)
        XCTAssertEqual(source.workoutEntryIDs, [sourceWorkout.id])
        XCTAssertEqual(target.workoutEntryIDs, [targetWorkout.id])
    }

    func testBackfillIndexesLegacyExercisesAndIgnoresDailyActivity() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let legacyWithWorkouts = ExerciseDefinition(canonicalName: "虚构旧划船")
        let legacyEmpty = ExerciseDefinition(canonicalName: "虚构零记录动作")
        let w1 = WorkoutEntry(
            date: Date(timeIntervalSince1970: 100),
            exercise: legacyWithWorkouts.canonicalName,
            exerciseID: legacyWithWorkouts.id,
            setEntries: [WorkoutSetEvidence(reps: 10, externalWeightKG: 30)]
        )
        let w2 = WorkoutEntry(
            date: Date(timeIntervalSince1970: 200),
            exercise: legacyWithWorkouts.canonicalName,
            exerciseID: legacyWithWorkouts.id,
            setEntries: [WorkoutSetEvidence(reps: 10, externalWeightKG: 35)]
        )
        let dailyActivity = WorkoutEntry(
            date: Date(timeIntervalSince1970: 300),
            exercise: "每日活动",
            exerciseID: legacyWithWorkouts.id,
            externalID: "daily:2026-12-12"
        )
        context.insert(legacyWithWorkouts)
        context.insert(legacyEmpty)
        context.insert(w1)
        context.insert(w2)
        context.insert(dailyActivity)
        try context.save()

        XCTAssertFalse(legacyWithWorkouts.hasWorkoutEntryIndex)
        XCTAssertFalse(legacyEmpty.hasWorkoutEntryIndex)

        try ExerciseWorkoutIndex.backfillIfNeeded(in: context)

        XCTAssertTrue(legacyWithWorkouts.hasWorkoutEntryIndex)
        XCTAssertTrue(legacyEmpty.hasWorkoutEntryIndex)
        XCTAssertEqual(legacyWithWorkouts.workoutEntryIDs, [w1.id, w2.id])
        XCTAssertEqual(legacyEmpty.workoutEntryIDs, [])
    }

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }
}
