import Foundation
import SwiftData

struct ProgressHistoryFacts: Sendable {
    let records: [ProgressHistoryRecord]
    let profile: ProgressProfileFacts?
}

@ModelActor
actor ProgressHistoryLoader {
    static func snapshot(
        in container: ModelContainer, window: ProgressPeriodWindow, now: Date, calendar: Calendar
    ) async throws -> (snapshot: ProgressHistorySnapshot, targetDeficit: Double?) {
        let task = Task.detached(priority: .userInitiated) {
            let facts = try await ProgressHistoryLoader(modelContainer: container).load(window: window, calendar: calendar)
            try Task.checkCancellation()
            let snapshot = ProgressHistoryProjection.build(
                window: window, records: facts.records, profile: facts.profile, now: now, calendar: calendar
            )
            return (snapshot, facts.profile?.dailyTargetDeficitKilocalories)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    func load(window: ProgressPeriodWindow, calendar: Calendar = .current) async throws -> ProgressHistoryFacts {
        let plannedDays = try await EnergyPlanForecastLoader.load(in: modelContainer)
        let start = calendar.date(byAdding: .day, value: -56, to: window.start) ?? window.start
        let end = window.end
        let workoutRows = try read(FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.date >= start && $0.date < end }, sortBy: [SortDescriptor(\.date)]
        )) { $0 }
        var workouts: [ProgressHistoryRecord] = []
        workouts.reserveCapacity(workoutRows.count)
        for workout in workoutRows {
            try workouts.append(historyRecord(for: workout))
        }
        var definitions: [UUID: ExerciseContent] = [:]
        for id in Set(workouts.compactMap(\.exerciseID)) {
            try Task.checkCancellation()
            var descriptor = FetchDescriptor<ExerciseDefinition>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            if let exercise = try modelContext.fetch(descriptor).first {
                definitions[id] = .init(coachingNotes: "", primaryMuscles: exercise.primaryMuscles,
                                        secondaryMuscles: exercise.secondaryMuscles, movementPatterns: [])
            }
        }
        for index in workouts.indices {
            guard let id = workouts[index].exerciseID, let definition = definitions[id] else { continue }
            workouts[index].primaryMuscles = definition.primaryMuscles
            workouts[index].secondaryMuscles = definition.secondaryMuscles
        }
        let meals = try read(FetchDescriptor<MealEntry>(
            predicate: #Predicate { $0.date >= start && $0.date < end }, sortBy: [SortDescriptor(\.date)]
        )) { meal in
            let totals = meal.items.isEmpty ? nil : MealNutritionTotals.derive(from: meal.items)
            return ProgressHistoryRecord(
                activity: .init(id: meal.id, kind: .meal, date: meal.date, title: meal.title,
                                detail: MealType(rawValue: meal.mealTypeRaw)?.rawValue ?? "未分类", metric: nil),
                calories: (totals?.knownCalories ?? meal.calories).map(Double.init),
                protein: totals?.knownProtein ?? meal.protein, carbs: totals?.knownCarbs ?? meal.carbs, fat: totals?.knownFat ?? meal.fat,
                caloriesArePartial: totals.map { !$0.caloriesIsComplete } ?? (meal.calories == nil)
            )
        }
        let windowBodies = try read(FetchDescriptor<BodyEntry>(
            predicate: #Predicate { $0.date >= start && $0.date < end }, sortBy: [SortDescriptor(\.date)]
        ), transform: { $0 })
        var body = Self.bodyRecords(from: windowBodies)
        // At most one carry-in weight; it supplies the historical formula, not a fabricated chart point.
        let maximumWeight = Double.greatestFiniteMagnitude
        var earlierWeight = FetchDescriptor<BodyEntry>(
            predicate: #Predicate { $0.date < start && ($0.weight ?? 0) > 0 && ($0.weight ?? 0) < maximumWeight },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        earlierWeight.fetchLimit = 1
        body += try modelContext.fetch(earlierWeight).map { Self.bodyRecord(BodyHistoryMeasurement(entries: [$0])) }
        var profileQuery = FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        profileQuery.fetchLimit = 1
        let profile = try modelContext.fetch(profileQuery).first.map { profile in
            var facts = try energyFacts(from: start, to: end)
            facts.plannedDays = plannedDays
            return try ProgressProfileFacts(
                updatedAt: profile.updatedAt, birthDate: profile.birthDate, height: profile.height, biologicalSex: profile.biologicalSex,
                baselines: EnergyLifestyleStorage.decode(profile.energyBaselinesData),
                fitnessGoal: FitnessGoal(rawValue: profile.fitnessGoal), energyFacts: facts,
                dailyTargetDeficitKilocalories: profile.dailyTargetDeficitKilocalories
            )
        }
        return ProgressHistoryFacts(records: workouts + meals + body, profile: profile)
    }

    private func energyFacts(from start: Date, to end: Date) throws -> EnergyProjectionFacts {
        var contexts = try read(FetchDescriptor<EnergyContextEntry>(predicate: #Predicate { $0.date >= start && $0.date < end })) { $0 }
        for lifestyle in [true, false] {
            var previous = FetchDescriptor<EnergyContextEntry>(predicate: #Predicate {
                $0.date < start && (lifestyle ? $0.lifestyleData != nil : $0.learningPaused != nil)
            }, sortBy: [SortDescriptor(\.date, order: .reverse)])
            previous.fetchLimit = 1
            contexts += try modelContext.fetch(previous)
        }
        let unique = Dictionary(contexts.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last }).values
        let decoder = JSONDecoder()
        var facts: [EnergyContextFacts] = []
        facts.reserveCapacity(unique.count)
        for entry in unique {
            try facts.append(decodedContext(entry, decoder: decoder))
        }
        return try EnergyProjectionFacts(
            contexts: facts,
            activity: decodedEvidence(HealthActivityDayEvidence.self, kind: .healthActivity, from: start, to: end, decoder: decoder),
            references: decodedEvidence(EnergyReferenceDay.self, kind: .reference, from: start, to: end, carry: true, decoder: decoder),
            reviews: decodedEvidence(EnergyCalibrationReview.self, kind: .calibration, from: start, to: end, carry: true, decoder: decoder),
            associations: decodedEvidence(EnergyTrainingAssociations.self, kind: .association, from: start, to: end, decoder: decoder)
        )
    }

    private func decodedContext(_ entry: EnergyContextEntry, decoder: JSONDecoder) throws -> EnergyContextFacts {
        let lifestyle: EnergyLifestyleFacts? = if let data = entry.lifestyleData {
            try decoder.decode(EnergyLifestyleFacts.self, from: data)
        } else {
            nil
        }
        let confirmation: EnergyDayConfirmation? = if let data = entry.confirmationData {
            try decoder.decode(EnergyDayConfirmation.self, from: data)
        } else {
            nil
        }
        let skippedMeals: Set<MealType> = if let data = entry.skippedMealsData {
            try Set(decoder.decode([MealType].self, from: data))
        } else {
            []
        }
        return EnergyContextFacts(
            date: entry.date, timeZoneIdentifier: entry.timeZoneIdentifier, lifestyle: lifestyle,
            confirmation: confirmation, learningPaused: entry.learningPaused, skippedMeals: skippedMeals
        )
    }

    private func decodedEvidence<Value: Decodable>(
        _ type: Value.Type, kind: EnergyEvidenceKind, from start: Date, to end: Date,
        carry: Bool = false, decoder: JSONDecoder
    ) throws -> [Value] {
        let rows = try latestEvidence(kind, from: start, to: end, carry: carry)
        var values: [Value] = []
        values.reserveCapacity(rows.count)
        for row in rows {
            try values.append(decoder.decode(type, from: row.payload))
        }
        return values
    }

    private func latestEvidence(_ kind: EnergyEvidenceKind, from start: Date, to end: Date, carry: Bool = false) throws -> [EnergyEvidenceEntry] {
        let raw = kind.rawValue
        var rows = try read(FetchDescriptor<EnergyEvidenceEntry>(
            predicate: #Predicate { $0.kindRaw == raw && $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date), SortDescriptor(\.revision, order: .reverse)]
        )) { $0 }
        if carry {
            var prior = FetchDescriptor<EnergyEvidenceEntry>(predicate: #Predicate { $0.kindRaw == raw && $0.date < start },
                                                             sortBy: [SortDescriptor(\.date, order: .reverse), SortDescriptor(\.revision, order: .reverse)])
            prior.fetchLimit = 1
            rows = try modelContext.fetch(prior) + rows
        }
        var seen: Set<Date> = []
        return rows.filter { seen.insert($0.date).inserted }
    }

    private func trainingEvidence(_ workout: WorkoutEntry) throws -> EnergyTrainingEvent? {
        guard !workout.isDailyActivity else { return nil }
        var intervals: [EnergyTimeInterval] = []
        if let performanceID = workout.sourcePerformanceID {
            intervals = try read(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.performanceID == performanceID })) { set -> EnergyTimeInterval? in
                guard let start = set.startedAt, let end = set.completedAt, end > start else { return nil }
                return .init(start: start, end: end)
            }.compactMap { $0 }
        }
        if !intervals.isEmpty, let sessionID = workout.sourceWorkoutSessionID {
            var sessionQuery = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == sessionID })
            sessionQuery.fetchLimit = 1
            if let session = try modelContext.fetch(sessionQuery).first, let end = session.endedAt, end > session.startedAt {
                intervals = [.init(start: session.startedAt, end: end)]
            }
        }
        let kilocalories = workout.estimatedCalories.map(Double.init)
        let recordedMinutes = workout.durationMinutes.map(Double.init)
        let durationMinutes = workout.calorieDurationMinutes ?? recordedMinutes
        let durationHours = durationMinutes.map { minutes in minutes / 60 }
        let start = intervals.map(\.start).min()
        let end = intervals.map(\.end).max()
        let sessionIdentity = workout.sourceWorkoutSessionID.map { sessionID in
            "soma-session:" + sessionID.uuidString
        }
        return EnergyTrainingEvent(
            id: "soma:" + workout.id.uuidString, source: "Soma", activityType: workout.exercise,
            scope: workout.calorieScope, kilocalories: kilocalories, met: workout.calorieMET,
            durationHours: durationHours, start: start, end: end, sessionIdentity: sessionIdentity
        )
    }

    private func historyRecord(for workout: WorkoutEntry) throws -> ProgressHistoryRecord {
        let activeEnergy = workout.dailyActivity?[.activeEnergy].value
        let estimatedCalories = workout.estimatedCalories.map(Double.init)
        let recordedMinutes = workout.durationMinutes.map(Double.init)
        let durationMinutes = workout.calorieDurationMinutes ?? recordedMinutes
        return try ProgressHistoryRecord(
            activity: .workout(workout),
            calories: activeEnergy ?? estimatedCalories,
            calorieMET: workout.calorieMET,
            activeEnergyKilocalories: activeEnergy,
            isDailyActivity: workout.isDailyActivity,
            dailyActivity: workout.dailyActivity,
            dailyActivitySource: workout.isDailyActivity ? workout.dailyActivityWinningSource : nil,
            trainingEvidence: trainingEvidence(workout),
            volume: workout.estimatedVolume,
            logicalSets: Self.workingSetCount(workout),
            exerciseID: workout.exerciseID,
            durationSeconds: durationMinutes.map { minutes in minutes * 60 }
        )
    }

    private func read<Model: PersistentModel, Value>(
        _ query: FetchDescriptor<Model>, transform: (Model) throws -> Value
    ) throws -> [Value] {
        var descriptor = query
        descriptor.fetchLimit = 256
        var result: [Value] = []
        while true {
            try Task.checkCancellation()
            let batch = try modelContext.fetch(descriptor)
            result += try batch.map(transform)
            guard batch.count == 256 else { return result }
            descriptor.fetchOffset = (descriptor.fetchOffset ?? 0) + batch.count
        }
    }

    private static func workingSetCount(_ workout: WorkoutEntry) -> Int {
        let entries = workout.setEntries.filter { $0.kind != .warmup }
        guard !entries.isEmpty else { return workout.setEntries.isEmpty ? max(workout.sets ?? 0, 0) : 0 }
        let indexed = Set(entries.compactMap(\.logicalSetIndex))
        return indexed.count + entries.count(where: { $0.logicalSetIndex == nil })
    }

    private static func bodyRecords(from entries: [BodyEntry]) -> [ProgressHistoryRecord] {
        BodyMassMeasurementPairing.measurements(from: entries).map(bodyRecord)
    }

    private static func bodyRecord(_ measurement: BodyHistoryMeasurement) -> ProgressHistoryRecord {
        .init(
            activity: .init(
                id: measurement.id,
                kind: .body,
                date: measurement.date,
                title: "身体测量",
                detail: measurement.notes ?? "",
                metric: measurement.weight.map { "\($0.formatted()) kg" }
            ),
            weight: measurement.weight,
            bodyFat: measurement.bodyFat,
            waist: nil
        )
    }
}
