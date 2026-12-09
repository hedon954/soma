import Foundation
import SwiftData

@MainActor
enum AgentTrainingSummaryTool {
    private struct MuscleCounts {
        var primary = 0
        var secondary = 0
    }

    private struct SessionGroupKey: Hashable {
        var dayStart: Date
        var sessionID: UUID?
    }

    static func execute(
        _ arguments: AgentToolArguments,
        defaultEndDate: Date,
        calendar: Calendar = .current,
        in context: ModelContext
    ) -> AgentToolResult {
        try? BusinessIDAllocator.assignMissingIDs(in: context)

        guard ConversationRecorder.validDateArgument(arguments.dateFrom),
              ConversationRecorder.validDateArgument(arguments.dateTo)
        else {
            return .failure(
                "date_from/date_to 必须是 ISO8601 或 yyyy-MM-dd。",
                code: "invalid_argument",
                field: "date_from",
                expected: "yyyy-MM-dd or ISO-8601"
            )
        }

        let endAnchor = ConversationRecorder.parsedQueryDate(arguments.dateTo) ?? defaultEndDate
        let endDayStart = calendar.startOfDay(for: endAnchor)
        let windowEndExclusive = calendar.date(byAdding: .day, value: 1, to: endDayStart) ?? endDayStart
        let startDayStart: Date = if let explicitStart = ConversationRecorder.parsedQueryDate(arguments.dateFrom) {
            calendar.startOfDay(for: explicitStart)
        } else {
            calendar.date(byAdding: .day, value: -27, to: endDayStart) ?? endDayStart
        }

        guard startDayStart <= endDayStart else {
            return .failure(
                "date_from 不能晚于 date_to。",
                code: "invalid_argument",
                field: "date_from",
                expected: "date_from <= date_to"
            )
        }

        let daySpan = (calendar.dateComponents([.day], from: startDayStart, to: endDayStart).day ?? 0) + 1
        let descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate {
                $0.dailyActivityData == nil
                    && $0.date >= startDayStart
                    && $0.date < windowEndExclusive
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        let workouts = ((try? context.fetch(descriptor)) ?? []).filter { !$0.isDailyActivity }

        var definitionCache: [UUID: ExerciseDefinition] = [:]
        var muscleBuckets: [MuscleGroup: MuscleCounts] = [:]
        var trainingDays = Set<Date>()
        var totalLogicalSets = 0
        var unlabeledSets = 0

        for workout in workouts {
            trainingDays.insert(calendar.startOfDay(for: workout.date))
            let sets = logicalSetCount(for: workout)
            totalLogicalSets += sets
            guard sets > 0 else { continue }

            let definition = resolveDefinition(for: workout, cache: &definitionCache, in: context)
            let primary = MuscleGroupMapping.resolve(definition?.primaryMuscles ?? [])
            let secondary = MuscleGroupMapping.resolve(definition?.secondaryMuscles ?? [])
                .subtracting(primary)

            if primary.isEmpty, secondary.isEmpty {
                unlabeledSets += sets
            } else {
                for muscle in primary {
                    muscleBuckets[muscle, default: MuscleCounts()].primary += sets
                }
                for muscle in secondary {
                    muscleBuckets[muscle, default: MuscleCounts()].secondary += sets
                }
            }
        }

        let muscleSetsJSON: [AgentJSONValue] = muscleBuckets
            .sorted { lhs, rhs in
                let lhsTotal = lhs.value.primary + lhs.value.secondary
                let rhsTotal = rhs.value.primary + rhs.value.secondary
                if lhsTotal != rhsTotal {
                    return lhsTotal > rhsTotal
                }
                if lhs.value.primary != rhs.value.primary {
                    return lhs.value.primary > rhs.value.primary
                }
                return lhs.key.rawValue < rhs.key.rawValue
            }
            .map { muscle, counts in
                .object([
                    "muscle_id": .string(muscle.rawValue),
                    "muscle_name": .string(muscle.displayName),
                    "primary_logical_sets": .number(Double(counts.primary)),
                    "secondary_logical_sets": .number(Double(counts.secondary))
                ])
            }

        let recentSessionsJSON = buildRecentSessions(
            workouts: workouts,
            calendar: calendar,
            in: context
        )
        let activeScheduleHint = buildActiveScheduleHint(
            asOf: endDayStart,
            calendar: calendar,
            in: context
        )

        let startDateText = dayString(startDayStart, calendar: calendar)
        let endDateText = dayString(endDayStart, calendar: calendar)
        let payload: [String: AgentJSONValue] = [
            "window": .object([
                "start_date": .string(startDateText),
                "end_date": .string(endDateText),
                "days": .number(Double(daySpan))
            ]),
            "training_days": .number(Double(trainingDays.count)),
            "total_logical_sets": .number(Double(totalLogicalSets)),
            "muscle_sets": .array(muscleSetsJSON),
            "unlabeled_sets": .number(Double(unlabeledSets)),
            "recent_sessions": .array(recentSessionsJSON),
            "active_schedule_hint": activeScheduleHint
        ]

        return .success(
            "\(startDateText) 至 \(endDateText)（共 \(daySpan) 天）：训练 \(trainingDays.count) 天，累计 \(totalLogicalSets) 个逻辑组。",
            data: .object(payload)
        )
    }

    static func logicalSetCount(for workout: WorkoutEntry) -> Int {
        let entries = workout.setEntries
        if !entries.isEmpty {
            return WorkoutRecordDraft(evidence: entries).groups.count
        }
        return max(workout.sets ?? 0, 0)
    }

    private static func resolveDefinition(
        for workout: WorkoutEntry,
        cache: inout [UUID: ExerciseDefinition],
        in context: ModelContext
    ) -> ExerciseDefinition? {
        if let linked = workout.exerciseDefinition {
            return linked
        }
        guard let exerciseID = workout.exerciseID else { return nil }
        if let cached = cache[exerciseID] {
            return cached
        }
        var descriptor = FetchDescriptor<ExerciseDefinition>(
            predicate: #Predicate { $0.id == exerciseID }
        )
        descriptor.fetchLimit = 1
        let fetched = try? context.fetch(descriptor).first
        if let fetched {
            cache[exerciseID] = fetched
        }
        return fetched
    }

    private static func buildRecentSessions(
        workouts: [WorkoutEntry],
        calendar: Calendar,
        in context: ModelContext
    ) -> [AgentJSONValue] {
        let neededSessionIDs = Set(workouts.compactMap(\.sourceWorkoutSessionID))
        var sessionByID: [UUID: WorkoutSession] = [:]
        if !neededSessionIDs.isEmpty {
            let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
            for session in sessions where neededSessionIDs.contains(session.id) {
                sessionByID[session.id] = session
            }
        }

        var grouped: [SessionGroupKey: [WorkoutEntry]] = [:]
        var orderedKeys: [SessionGroupKey] = []
        for workout in workouts {
            let key = SessionGroupKey(
                dayStart: calendar.startOfDay(for: workout.date),
                sessionID: workout.sourceWorkoutSessionID
            )
            if grouped[key] == nil {
                orderedKeys.append(key)
            }
            grouped[key, default: []].append(workout)
        }

        return orderedKeys.prefix(30).map { key in
            let rows = grouped[key] ?? []
            let session = key.sessionID.flatMap { sessionByID[$0] }
            let logicalSets = rows.reduce(0) { $0 + logicalSetCount(for: $1) }
            let exerciseNames = rows.map(\.exercise)
            var item: [String: AgentJSONValue] = [
                "date": .string(dayString(key.dayStart, calendar: calendar)),
                "exercise_count": .number(Double(rows.count)),
                "logical_sets": .number(Double(logicalSets)),
                "exercises": .array(exerciseNames.map(AgentJSONValue.string))
            ]
            if let session {
                if let businessID = session.businessID {
                    item["session_id"] = .number(Double(businessID))
                }
                if let programName = session.programNameSnapshot?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !programName.isEmpty
                {
                    item["program_name"] = .string(programName)
                }
            }
            return .object(item)
        }
    }

    private static func buildActiveScheduleHint(
        asOf dayStart: Date,
        calendar: Calendar,
        in context: ModelContext
    ) -> AgentJSONValue {
        let activeStatus = TrainingScheduleStatus.active.rawValue
        var descriptor = FetchDescriptor<TrainingSchedule>(
            predicate: #Predicate { $0.statusRaw == activeStatus },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let schedule = try? context.fetch(descriptor).first,
              let days = try? TrainingContentCompiler.days(
                  scheduleID: schedule.id,
                  slots: schedule.slots,
                  in: context,
                  validating: false
              ),
              !days.isEmpty
        else {
            return .null
        }
        let facts = (try? TrainingScheduleStore.facts(for: schedule, in: context, calendar: calendar))
            ?? (completions: [], lastTrainingDay: nil)
        let resolution = TrainingScheduleResolver.resolve(
            anchor: schedule.anchorDate,
            slots: days.map(\.slot),
            today: dayStart,
            closures: schedule.closures,
            completions: facts.completions,
            reanchorRequired: schedule.reanchorRequired,
            calendar: calendar
        )
        var hint: [String: AgentJSONValue] = [
            "schedule_name": .string(schedule.name),
            "cycle_days": .number(Double(days.count)),
            "reanchor_required": .bool(schedule.reanchorRequired)
        ]
        if let scheduleID = schedule.businessID {
            hint["schedule_id"] = .number(Double(scheduleID))
        }
        switch resolution.attention {
        case .paused:
            hint["status"] = .string("paused")
        case .restDay:
            hint["status"] = .string("rest_day")
        case .settled:
            hint["status"] = .string("settled")
        case let .due(programID, dueDay, makeup):
            hint["status"] = .string(makeup ? "makeup_due" : "due")
            hint["due_date"] = .string(dayString(dueDay, calendar: calendar))
            if let program = fetchProgram(id: programID, in: context) {
                if let businessID = program.businessID {
                    hint["due_program_id"] = .number(Double(businessID))
                }
                hint["due_program_name"] = .string(program.name)
            }
        }
        if let probeID = resolution.probeProgramID,
           let program = fetchProgram(id: probeID, in: context)
        {
            if let businessID = program.businessID {
                hint["suggested_probe_program_id"] = .number(Double(businessID))
            }
            hint["suggested_probe_program_name"] = .string(program.name)
        }
        return .object(hint)
    }

    private static func fetchProgram(
        id: UUID,
        in context: ModelContext
    ) -> TrainingProgram? {
        var descriptor = FetchDescriptor<TrainingProgram>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private static func dayString(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
