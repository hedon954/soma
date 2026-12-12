import Foundation
import SwiftData

struct CoachSuggestionSnapshot: Equatable, Sendable {
    let exercises: [ExerciseInputSuggestionBuilder.ExerciseInput]
    let recentCapacities: [ExerciseInputSuggestionBuilder.RecentCapacityInput]
    let latestCapacitiesByExerciseID: [UUID: ExerciseInputSuggestionBuilder.RecentCapacityInput]
    let latestWorkoutExerciseName: String?
    let foodProfiles: [FoodProfileSuggestionInput]
    let foodCanonicalNameCounts: [String: Int]

    init(
        exercises: [ExerciseInputSuggestionBuilder.ExerciseInput],
        recentCapacities: [ExerciseInputSuggestionBuilder.RecentCapacityInput],
        latestWorkoutExerciseName: String?,
        foodProfiles: [FoodProfileSuggestionInput] = []
    ) {
        self.exercises = exercises
        self.recentCapacities = recentCapacities
        latestCapacitiesByExerciseID = ExerciseInputSuggestionBuilder.indexLatestCapacities(
            recentCapacities
        )
        self.latestWorkoutExerciseName = latestWorkoutExerciseName
        self.foodProfiles = foodProfiles
        foodCanonicalNameCounts = CoachInputSuggestionBuilder.canonicalNameCounts(
            for: foodProfiles
        )
    }

    static let empty = CoachSuggestionSnapshot(
        exercises: [],
        recentCapacities: [],
        latestWorkoutExerciseName: nil,
        foodProfiles: []
    )
}

/// 输入建议是次要内容。它不能让教练根页面持有数千个 SwiftData 模型，
/// 也不能在任意 SwiftUI body 更新时重新做 Set/Dictionary/grouping 聚合。
/// ADR 0161：动作先从全量未归档动作库读取，再通过 `ExerciseDefinition.workoutEntryIDs.last`
/// 直接按 ID 定位每个动作的最近一条训练记录，不再翻页扫描全量 `WorkoutEntry`。
@ModelActor
actor CoachSuggestionSnapshotLoader {
    private static let idBatchSize = 200
    private static let guidedSessionLimit = 20

    func load() throws -> CoachSuggestionSnapshot {
        try Task.checkCancellation()

        let definitions = try activeDefinitions()
        let activeIDs = Set(definitions.map(\.id))
        let namesByID = Dictionary(
            uniqueKeysWithValues: definitions.map { ($0.id, $0.canonicalName) }
        )

        let indexedFacts = try loadMaterializedFactsViaIndex(
            definitions: definitions,
            namesByID: namesByID
        )
        let materializedDates = Dictionary(
            indexedFacts.map { ($0.exerciseID, $0.date) },
            uniquingKeysWith: max
        )
        let guidedFacts = try loadUnprojectedGuidedFacts(
            activeIDs: activeIDs,
            namesByID: namesByID,
            materializedDates: materializedDates
        )

        let recentCapacities = ExerciseSuggestionHistory.latestCapacities(
            activeExerciseIDs: activeIDs,
            facts: indexedFacts + guidedFacts
        )
        let latestWorkoutExerciseName = try resolveLatestWorkoutExerciseName(
            from: recentCapacities,
            namesByID: namesByID
        )

        var foodProfileDescriptor = FetchDescriptor<FoodProfile>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        foodProfileDescriptor.fetchLimit = 500
        let storedFoodProfiles = (try? modelContext.fetch(foodProfileDescriptor)) ?? []
        let foodProfiles = storedFoodProfiles.map {
            FoodProfileSuggestionInput(
                id: $0.id,
                canonicalName: $0.canonicalName,
                variantSpec: $0.variantSpec,
                aliases: $0.aliases,
                updatedAt: $0.updatedAt
            )
        }

        let exercises = definitions.map { definition in
            ExerciseInputSuggestionBuilder.ExerciseInput(
                id: definition.id,
                name: definition.canonicalName,
                aliases: BundledExerciseCatalog.aliases(forName: definition.canonicalName),
                isArchived: false
            )
        }

        return CoachSuggestionSnapshot(
            exercises: exercises,
            recentCapacities: recentCapacities,
            latestWorkoutExerciseName: latestWorkoutExerciseName,
            foodProfiles: foodProfiles
        )
    }

    private func activeDefinitions() throws -> [ExerciseDefinition] {
        let descriptor = FetchDescriptor<ExerciseDefinition>(
            predicate: #Predicate { $0.archivedAt == nil },
            sortBy: [SortDescriptor(\.canonicalName)]
        )
        return try modelContext.fetch(descriptor)
    }

    /// 优先用每个动作的 `workoutEntryIDs.last` 一次性批量按 ID 取出最新记录；
    /// 仅当某动作最新一条记录缺少有效组数/时长（或 ID 已悬空）时，才沿该动作自己的 ID 列表向前回退。
    private func loadMaterializedFactsViaIndex(
        definitions: [ExerciseDefinition],
        namesByID: [UUID: String]
    ) throws -> [ExerciseSuggestionHistory.TrainingFact] {
        var facts: [ExerciseSuggestionHistory.TrainingFact] = []
        facts.reserveCapacity(definitions.count)

        let indexedDefinitions = definitions.filter(\.hasWorkoutEntryIndex)
        let unindexedDefinitions = definitions.filter { !$0.hasWorkoutEntryIndex }

        let latestIDs = Array(Set(indexedDefinitions.compactMap(\.workoutEntryIDs.last)))
        let latestWorkoutsByID = try fetchWorkoutsByIDs(latestIDs)

        for definition in indexedDefinitions {
            try Task.checkCancellation()
            let ids = definition.workoutEntryIDs
            guard let lastID = ids.last else { continue }
            let canonicalName = namesByID[definition.id] ?? definition.canonicalName

            var fallbackFact: ExerciseSuggestionHistory.TrainingFact?
            if let lastWorkout = latestWorkoutsByID[lastID],
               !lastWorkout.isDailyActivity,
               let summary = ExerciseSuggestionHistory.composerSummary(
                   evidence: lastWorkout.setEntries,
                   fallbackRestSeconds: lastWorkout.restSeconds,
                   durationMinutes: lastWorkout.durationMinutes
               )
            {
                let fact = Self.workoutFact(
                    lastWorkout,
                    exerciseID: definition.id,
                    exerciseName: canonicalName
                )
                if summary.hasConcreteValues {
                    facts.append(fact)
                    continue
                }
                fallbackFact = fact
            }

            if let olderFact = try resolveOlderIndexedFact(
                for: definition.id,
                exerciseName: canonicalName,
                olderIDsReversed: Array(ids.dropLast().reversed())
            ) {
                facts.append(olderFact)
            } else if let fallbackFact {
                facts.append(fallbackFact)
            }
        }

        // 未建索引的兜底路径（仅用于旧测试直接 insert 且未跑启动迁移的场景），同样只按单动作 ID 查询。
        for definition in unindexedDefinitions {
            try Task.checkCancellation()
            let exerciseID = definition.id
            var descriptor = FetchDescriptor<WorkoutEntry>(
                predicate: #Predicate { $0.exerciseID == exerciseID },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
            descriptor.fetchLimit = 5
            let rows = try modelContext.fetch(descriptor).filter { !$0.isDailyActivity }
            let canonicalName = namesByID[exerciseID] ?? definition.canonicalName
            for workout in rows {
                facts.append(Self.workoutFact(
                    workout,
                    exerciseID: exerciseID,
                    exerciseName: canonicalName
                ))
            }
        }

        return facts
    }

    private func resolveOlderIndexedFact(
        for exerciseID: UUID,
        exerciseName: String,
        olderIDsReversed: [UUID]
    ) throws -> ExerciseSuggestionHistory.TrainingFact? {
        guard !olderIDsReversed.isEmpty else { return nil }
        var fallbackFact: ExerciseSuggestionHistory.TrainingFact?
        var index = 0
        let stepSize = 10
        while index < olderIDsReversed.count {
            try Task.checkCancellation()
            let end = min(index + stepSize, olderIDsReversed.count)
            let slice = Array(olderIDsReversed[index ..< end])
            let fetched = try fetchWorkoutsByIDs(slice)
            for id in slice {
                guard let workout = fetched[id],
                      !workout.isDailyActivity,
                      let summary = ExerciseSuggestionHistory.composerSummary(
                          evidence: workout.setEntries,
                          fallbackRestSeconds: workout.restSeconds,
                          durationMinutes: workout.durationMinutes
                      )
                else {
                    continue
                }
                let fact = Self.workoutFact(
                    workout,
                    exerciseID: exerciseID,
                    exerciseName: exerciseName
                )
                if summary.hasConcreteValues {
                    return fact
                }
                if fallbackFact == nil {
                    fallbackFact = fact
                }
            }
            index = end
        }
        return fallbackFact
    }

    private func fetchWorkoutsByIDs(_ ids: [UUID]) throws -> [UUID: WorkoutEntry] {
        guard !ids.isEmpty else { return [:] }
        var result: [UUID: WorkoutEntry] = [:]
        result.reserveCapacity(ids.count)
        var start = 0
        while start < ids.count {
            try Task.checkCancellation()
            let end = min(start + Self.idBatchSize, ids.count)
            let batch = Array(ids[start ..< end])
            let descriptor = FetchDescriptor<WorkoutEntry>(
                predicate: #Predicate { batch.contains($0.id) }
            )
            for workout in try modelContext.fetch(descriptor) {
                result[workout.id] = workout
            }
            start = end
        }
        return result
    }

    /// 仅遍历最近会话的关系图（不扫描全局 Performance/Set 表），补齐尚未物化成 WorkoutEntry、
    /// 且比已有记录更新的已完成带练组。
    private func loadUnprojectedGuidedFacts(
        activeIDs: Set<UUID>,
        namesByID: [UUID: String],
        materializedDates: [UUID: Date]
    ) throws -> [ExerciseSuggestionHistory.TrainingFact] {
        var sessionDescriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        sessionDescriptor.fetchLimit = Self.guidedSessionLimit
        let sessions = try modelContext.fetch(sessionDescriptor)
        try Task.checkCancellation()

        let performances = sessions
            .flatMap(\.performances)
            .sorted { lhs, rhs in lhs.order < rhs.order }
        let sets = performances
            .flatMap(\.workoutSets)
            .sorted { lhs, rhs in lhs.order < rhs.order }
        try Task.checkCancellation()

        let sessionsByID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        let setsByPerformanceID = Dictionary(grouping: sets, by: \.performanceID)

        var facts: [ExerciseSuggestionHistory.TrainingFact] = []
        for performance in performances {
            guard activeIDs.contains(performance.exerciseID),
                  !performance.workoutProjectionSuppressed,
                  performance.projectedWorkout == nil,
                  let session = sessionsByID[performance.sessionID]
            else {
                continue
            }
            if let materializedDate = materializedDates[performance.exerciseID],
               session.startedAt <= materializedDate
            {
                continue
            }
            if try isProjected(performance) {
                continue
            }
            let evidence = WorkoutHistoryFormatter.completedEvidence(
                setsByPerformanceID[performance.id] ?? []
            )
            guard !evidence.isEmpty else { continue }
            facts.append(ExerciseSuggestionHistory.TrainingFact(
                exerciseID: performance.exerciseID,
                exerciseName: namesByID[performance.exerciseID] ?? performance.exerciseName,
                date: session.startedAt,
                evidence: evidence,
                fallbackRestSeconds: nil,
                durationMinutes: nil,
                isMaterializedRecord: false
            ))
        }
        return facts
    }

    private func isProjected(_ performance: ExercisePerformance) throws -> Bool {
        let performanceID = performance.id
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.sourcePerformanceID == performanceID }
        )
        descriptor.fetchLimit = 1
        return try !modelContext.fetch(descriptor).isEmpty
    }

    private func resolveLatestWorkoutExerciseName(
        from recentCapacities: [ExerciseInputSuggestionBuilder.RecentCapacityInput],
        namesByID: [UUID: String]
    ) throws -> String? {
        if let newest = recentCapacities.max(by: { $0.date < $1.date }) {
            return namesByID[newest.exerciseID] ?? newest.recordDraft?.exerciseName
        }
        var descriptor = FetchDescriptor<WorkoutEntry>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 10
        return try modelContext.fetch(descriptor)
            .first { !$0.isDailyActivity }?
            .exercise
    }

    private static func workoutFact(
        _ workout: WorkoutEntry,
        exerciseID: UUID,
        exerciseName: String
    ) -> ExerciseSuggestionHistory.TrainingFact {
        ExerciseSuggestionHistory.TrainingFact(
            exerciseID: exerciseID,
            exerciseName: exerciseName,
            date: workout.date,
            evidence: workout.setEntries,
            fallbackRestSeconds: workout.restSeconds,
            durationMinutes: workout.durationMinutes,
            isMaterializedRecord: true
        )
    }
}
