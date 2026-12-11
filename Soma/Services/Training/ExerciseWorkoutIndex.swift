import Foundation
import SwiftData

/// 维护 `WorkoutEntry.exerciseID` 与 `ExerciseDefinition.workoutEntryIDs` 的双向索引。
/// 列表按训练发生时间 `(date, id)` 升序保存，使 `.last` 始终指向该动作最近一条训练记录，
/// 教练输入框联想可直接按 ID 定位最近记录，无需全表扫描 `WorkoutEntry`。
enum ExerciseWorkoutIndex {
    /// 将单条训练记录写入目标动作的索引，必要时按时间重排该动作自己的列表。
    static func record(
        _ workout: WorkoutEntry,
        on exercise: ExerciseDefinition,
        in context: ModelContext
    ) {
        guard !workout.isDailyActivity else { return }

        guard exercise.hasWorkoutEntryIndex else {
            rebuild(for: exercise, in: context, including: [workout])
            return
        }

        var ids = exercise.workoutEntryIDs
        if ids.isEmpty {
            exercise.workoutEntryIDs = [workout.id]
            return
        }

        if ids.last == workout.id {
            guard ids.count >= 2 else { return }
            let previousID = ids[ids.count - 2]
            if let previous = fetchWorkout(id: previousID, in: context),
               !previous.isDailyActivity,
               isOrderedBeforeOrEqual(previous, workout)
            {
                return
            }
            rebuild(for: exercise, in: context, including: [workout])
            return
        }

        if let lastID = ids.last,
           let lastWorkout = fetchWorkout(id: lastID, in: context),
           !lastWorkout.isDailyActivity,
           isOrderedBeforeOrEqual(lastWorkout, workout)
        {
            ids.removeAll { $0 == workout.id }
            ids.append(workout.id)
            exercise.workoutEntryIDs = ids
            return
        }

        rebuild(for: exercise, in: context, including: [workout])
    }

    /// 训练记录修改动作归属或日期后同步双向索引。
    static func sync(
        _ workout: WorkoutEntry,
        previousExerciseID: UUID?,
        in context: ModelContext
    ) {
        if let previousExerciseID, previousExerciseID != workout.exerciseID {
            remove(
                workoutID: workout.id,
                fromExerciseID: previousExerciseID,
                in: context
            )
        }
        guard !workout.isDailyActivity, let exerciseID = workout.exerciseID else {
            return
        }
        if let linked = workout.exerciseDefinition, linked.id == exerciseID {
            record(workout, on: linked, in: context)
            return
        }
        if let definition = fetchExercise(id: exerciseID, in: context) {
            record(workout, on: definition, in: context)
        }
    }

    /// 删除训练记录前从对应动作的索引列表移除其 ID。
    static func remove(
        workoutID: UUID,
        fromExerciseID exerciseID: UUID?,
        exercise: ExerciseDefinition? = nil,
        in context: ModelContext
    ) {
        let target: ExerciseDefinition? = if let exercise, exercise.id == exerciseID {
            exercise
        } else if let exerciseID {
            fetchExercise(id: exerciseID, in: context)
        } else {
            nil
        }
        guard let target, target.hasWorkoutEntryIndex else { return }
        var ids = target.workoutEntryIDs
        guard ids.contains(workoutID) else { return }
        ids.removeAll { $0 == workoutID }
        target.workoutEntryIDs = ids
    }

    /// 仅针对单个动作按时间升序重建 `workoutEntryIDs`（用于补记历史日期、合并或撤销合并）。
    static func rebuild(
        for exercise: ExerciseDefinition,
        in context: ModelContext,
        including extra: [WorkoutEntry] = [],
        excluding excludedIDs: Set<UUID> = []
    ) {
        let exerciseID = exercise.id
        let fetched = (
            try? context.fetch(
                FetchDescriptor<WorkoutEntry>(
                    predicate: #Predicate { $0.exerciseID == exerciseID },
                    sortBy: [SortDescriptor(\.date, order: .forward)]
                )
            )
        ) ?? []

        var byID: [UUID: WorkoutEntry] = [:]
        byID.reserveCapacity(fetched.count + extra.count)
        for workout in fetched where !workout.isDailyActivity && !excludedIDs.contains(workout.id) {
            byID[workout.id] = workout
        }
        for workout in extra
            where !workout.isDailyActivity
            && workout.exerciseID == exerciseID
            && !excludedIDs.contains(workout.id)
        {
            byID[workout.id] = workout
        }

        let ordered = byID.values.sorted(by: isOrderedBefore)
        exercise.workoutEntryIDs = ordered.map(\.id)
    }

    /// 启动幂等回填：只要所有动作都已建立索引，不扫描 `WorkoutEntry`。
    static func backfillIfNeeded(in context: ModelContext) throws {
        let definitions = try context.fetch(FetchDescriptor<ExerciseDefinition>())
        guard definitions.contains(where: { !$0.hasWorkoutEntryIndex }) else {
            return
        }
        try rebuildAll(definitions: definitions, in: context)
        if context.hasChanges {
            try context.save()
        }
    }

    /// 全量重建所有动作的 `workoutEntryIDs`（用于迁移与备份恢复）。
    static func rebuildAll(in context: ModelContext) throws {
        let definitions = try context.fetch(FetchDescriptor<ExerciseDefinition>())
        try rebuildAll(definitions: definitions, in: context)
    }

    private static func rebuildAll(
        definitions: [ExerciseDefinition],
        in context: ModelContext
    ) throws {
        guard !definitions.isEmpty else { return }
        let workouts = try context.fetch(
            FetchDescriptor<WorkoutEntry>(
                predicate: #Predicate { $0.exerciseID != nil }
            )
        )
        var grouped: [UUID: [WorkoutEntry]] = [:]
        grouped.reserveCapacity(definitions.count)
        for workout in workouts where !workout.isDailyActivity {
            guard let exerciseID = workout.exerciseID else { continue }
            grouped[exerciseID, default: []].append(workout)
        }
        for definition in definitions {
            let entries = (grouped[definition.id] ?? []).sorted(by: isOrderedBefore)
            definition.workoutEntryIDs = entries.map(\.id)
        }
    }

    private static func isOrderedBefore(_ lhs: WorkoutEntry, _ rhs: WorkoutEntry) -> Bool {
        if lhs.date != rhs.date {
            return lhs.date < rhs.date
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func isOrderedBeforeOrEqual(_ lhs: WorkoutEntry, _ rhs: WorkoutEntry) -> Bool {
        if lhs.date != rhs.date {
            return lhs.date < rhs.date
        }
        return lhs.id.uuidString <= rhs.id.uuidString
    }

    private static func fetchWorkout(id: UUID, in context: ModelContext) -> WorkoutEntry? {
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private static func fetchExercise(id: UUID, in context: ModelContext) -> ExerciseDefinition? {
        var descriptor = FetchDescriptor<ExerciseDefinition>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }
}
