import Foundation
import SwiftData

@MainActor
extension ConversationRecorder {
    static func queryUserData(
        _ arguments: AgentToolArguments,
        preferredGymID: UUID?,
        in context: ModelContext
    ) -> AgentToolResult {
        try? BusinessIDAllocator.assignMissingIDs(in: context)
        let scope = arguments.scope?.lowercased() ?? "overview"
        let limit = min(max(arguments.limit ?? 10, 1), 30)
        if let failure = queryValidationFailure(scope: scope, arguments: arguments) {
            return failure
        }

        switch scope {
        case "aggregate":
            return AgentUserDataAggregator.aggregate(
                arguments: arguments,
                in: context
            )

        case "overview":
            let workouts = fetchWorkouts(in: context, limit: 1)
            let meals = fetchMeals(in: context, limit: 1)
            let body = fetchBodyEntries(in: context, limit: 1)
            let selectedGym = preferredGymID
                .flatMap { fetchGym(id: $0, in: context) }
                ?? currentGym(in: context)
            let equipmentNames = selectedGym.map { gym in
                fetchEquipment(gymID: gym.id, limit: 100, in: context)
                    .map(\.name)
                    .joined(separator: "、")
            }.flatMap(\.nilIfEmpty) ?? "无"
            let workout = workouts.first.map {
                AgentFacingRecordID.labeled($0.businessID, summary: workoutSummary($0))
            } ?? "暂无"
            let todayStart = Calendar.current.startOfDay(for: .now)
            let tomorrow = Calendar.current.date(
                byAdding: .day,
                value: 1,
                to: todayStart
            ) ?? .distantFuture
            let todayMeals = (try? context.fetch(FetchDescriptor<MealEntry>(
                predicate: #Predicate {
                    $0.date >= todayStart && $0.date < tomorrow
                }
            ))) ?? []
            let knownTodayCalories = todayMeals.compactMap(\.calories)
            let todayCalories = knownTodayCalories.count == todayMeals.count
                ? "\(knownTodayCalories.reduce(0, +))kcal"
                : "存在未估算记录"
            let weight = body.first.map {
                let value = $0.weight.map { String(format: "%.1fkg", $0) } ?? "仅体态资料"
                return AgentFacingRecordID.labeled($0.businessID, summary: value)
            } ?? "暂无"
            let profile = fetchProfiles(in: context).first.map(profileSummary) ?? "暂无"
            let latestMeal = meals.first.map {
                AgentFacingRecordID.labeled(
                    $0.businessID,
                    summary: "\($0.mealType.rawValue) \($0.title)"
                )
            } ?? "暂无"
            return .success(
                "个人信息：\(profile)；当前健身房：\(selectedGym?.name ?? "无")；可用器械：\(equipmentNames)；最近训练：\(workout)；最近饮食：\(latestMeal)；今日摄入：\(todayCalories)；最近体重：\(weight)。"
            )

        case "workouts":
            return queryWorkoutUserData(
                arguments,
                limit: limit,
                in: context
            )

        case "meals":
            let values = filteredByDate(
                queryMeals(arguments, limit: limit, in: context),
                arguments: arguments,
                date: \.date
            )
            .filter { arguments.recordID == nil || $0.businessID == arguments.recordID }
            .map { entry in
                var value = [
                    "record_id": businessIDValue(entry.businessID),
                    "date": .string(entry.date.ISO8601Format()),
                    "meal_type": .string(entry.mealType.rawValue),
                    "title": .string(entry.title),
                    "calories": entry.calories.map { .number(Double($0)) } ?? .null
                ] as [String: AgentJSONValue]
                let includeDetail = arguments.projection == "detail"
                let includeItems = includeDetail || arguments.includeItems == true
                if includeItems {
                    value["protein"] = entry.protein.map(AgentJSONValue.number) ?? .null
                    value["carbs"] = entry.carbs.map(AgentJSONValue.number) ?? .null
                    value["fat"] = entry.fat.map(AgentJSONValue.number) ?? .null
                    value["note"] = entry.notes.nilIfEmpty
                        .map(AgentJSONValue.string) ?? .null
                    let encodedItems: [AgentJSONValue] = entry.items.map {
                        mealItemJSON($0, includeNutrition: true)
                    }
                    value["items"] = .array(encodedItems)
                }
                if includeDetail {
                    value["glycemic_speed"] = entry.glycemicSpeedRaw
                        .map(AgentJSONValue.string) ?? .null
                    value["glycemic_assessment"] = entry.glycemicAssessment.nilIfEmpty
                        .map(AgentJSONValue.string) ?? .null
                    value["recommended_eating_order"] = entry.recommendedEatingOrder.nilIfEmpty
                        .map(AgentJSONValue.string) ?? .null
                }
                return value
            }
            return pagedResult(values, noun: "饮食记录", arguments: arguments, limit: limit)

        case "body":
            let values = filteredByDate(
                queryBodyEntries(arguments, limit: limit, in: context),
                arguments: arguments,
                date: \.date
            )
            .filter { arguments.recordID == nil || $0.businessID == arguments.recordID }
            .map { entry in
                var value = [
                    "record_id": businessIDValue(entry.businessID),
                    "date": .string(entry.date.ISO8601Format()),
                    "weight": entry.weight.map(AgentJSONValue.number) ?? .null,
                    "body_fat": entry.bodyFat.map(AgentJSONValue.number) ?? .null,
                    "waist": entry.waist.map(AgentJSONValue.number) ?? .null
                ] as [String: AgentJSONValue]
                if arguments.projection == "detail" {
                    value["analysis"] = entry.analysis.nilIfEmpty
                        .map(AgentJSONValue.string) ?? .null
                }
                return value
            }
            return pagedResult(values, noun: "身体记录", arguments: arguments, limit: limit)

        case "profile":
            let values = fetchProfiles(in: context).map {
                [
                    "record_id": businessIDValue($0.businessID),
                    "summary": .string(profileSummary($0))
                ] as [String: AgentJSONValue]
            }
            return pagedResult(values, noun: "个人资料", arguments: arguments, limit: limit)

        case "gyms":
            let gyms = fetchGyms(in: context)
            let equipment = fetchEquipment(in: context)
            let values = gyms.map { gym in
                let names = equipment.filter { $0.gymID == gym.id }.map(\.name).joined(separator: "、")
                return [
                    "record_id": businessIDValue(gym.businessID),
                    "name": .string(gym.name),
                    "is_current": .bool(gym.isCurrent),
                    "equipment": .string(names.nilIfEmpty ?? "暂无")
                ] as [String: AgentJSONValue]
            }
            return pagedResult(values, noun: "健身房", arguments: arguments, limit: limit)

        case "exercises":
            let exactExerciseID = arguments.exerciseID
            let query = arguments.query?.trimmed.nilIfEmpty
            guard exactExerciseID != nil || query != nil else {
                return .failure("动作库查询必须提供 query 或精确 exercise_id，不再返回全库。")
            }
            let values = ExerciseLibraryStore.nameReferences(in: context)
                .filter { reference in
                    exactExerciseID.map { reference.id == $0 }
                        ?? reference.name.localizedCaseInsensitiveContains(query ?? "")
                }
                .map {
                    [
                        "exercise_id": .number(Double($0.id)),
                        "name": .string($0.name)
                    ] as [String: AgentJSONValue]
                }
            return pagedResult(values, noun: "动作", arguments: arguments, limit: limit)

        case "exercise_history":
            guard let businessID = arguments.exerciseID,
                  let exercise = try? ExerciseLibraryStore.definition(
                      businessID: businessID,
                      in: context
                  )
            else {
                return .failure("exercise_history 需要有效的 exercise_id。")
            }
            let values = filteredByDate(
                queryWorkouts(
                    arguments,
                    limit: limit,
                    exerciseID: exercise.id,
                    in: context
                ),
                arguments: arguments,
                date: \.date
            )
            .map {
                [
                    "record_id": businessIDValue($0.businessID),
                    "date": .string($0.date.ISO8601Format()),
                    "exercise_id": .number(Double(businessID)),
                    "summary": .string(WorkoutHistoryFormatter.text(for: $0)),
                    "volume_kg": $0.estimatedVolume.map(AgentJSONValue.number) ?? .null
                ] as [String: AgentJSONValue]
            }
            return pagedResult(values, noun: "动作训练历史", arguments: arguments, limit: limit)

        case "programs":
            return queryPrograms(arguments, limit: limit, in: context)

        case "sessions":
            return querySessions(arguments, limit: limit, in: context)

        default:
            return .failure(
                "scope 不支持。可选值：overview、profile、workouts、meals、body、gyms、exercises、exercise_history、programs、sessions。"
            )
        }
    }

    private static func queryWorkoutUserData(
        _ arguments: AgentToolArguments,
        limit: Int,
        in context: ModelContext
    ) -> AgentToolResult {
        let entries = filteredByDate(
            queryWorkouts(arguments, limit: limit, in: context),
            arguments: arguments,
            date: \.date
        )
        .filter { arguments.recordID == nil || $0.businessID == arguments.recordID }

        var definitionCache: [UUID: ExerciseDefinition] = [:]
        var sessionCache: [UUID: WorkoutSession] = [:]
        let neededSessionIDs = Set(entries.compactMap(\.sourceWorkoutSessionID))
        if !neededSessionIDs.isEmpty {
            let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
            for session in sessions where neededSessionIDs.contains(session.id) {
                sessionCache[session.id] = session
            }
        }

        let values = entries.map { entry -> [String: AgentJSONValue] in
            let definition = cachedExerciseDefinition(
                for: entry,
                cache: &definitionCache,
                in: context
            )
            let session = entry.sourceWorkoutSessionID.flatMap { sessionCache[$0] }

            var value = [
                "record_id": businessIDValue(entry.businessID),
                "date": .string(entry.date.ISO8601Format()),
                "title": .string(entry.exercise),
                "summary": .string(workoutSummary(entry)),
                "exercise_id": businessIDValue(definition?.businessID)
            ] as [String: AgentJSONValue]
            if let definition {
                if !definition.primaryMuscles.isEmpty {
                    value["primary_muscles"] = .array(
                        MuscleGroupMapping.displayNames(definition.primaryMuscles).map(AgentJSONValue.string)
                    )
                }
                if !definition.secondaryMuscles.isEmpty {
                    value["secondary_muscles"] = .array(
                        MuscleGroupMapping.displayNames(definition.secondaryMuscles).map(AgentJSONValue.string)
                    )
                }
            }
            if let session {
                value["session_id"] = businessIDValue(session.businessID)
                if let programName = session.programNameSnapshot?.trimmed.nilIfEmpty {
                    value["program_name"] = .string(programName)
                }
            }
            guard arguments.projection == "detail" else {
                return value
            }

            let evidenceSides = Set(entry.setEntries.compactMap(\.side))
            let hasBothSides = evidenceSides.contains(.left) && evidenceSides.contains(.right)
            let isAlternating = hasBothSides && entry.setEntries.contains { $0.alternating == true }
            let evidenceLaterality: ExerciseLaterality? = if isAlternating {
                .alternating
            } else if hasBothSides {
                .both
            } else if evidenceSides == [.left] {
                .left
            } else if evidenceSides == [.right] {
                .right
            } else if evidenceSides == [.none] {
                ExerciseLaterality.none
            } else {
                nil
            }
            value["target_kind"] = .string(
                definition?.targetKind.rawValue
                    ?? entry.setEntries.compactMap(\.targetKind).first?.rawValue
                    ?? WorkoutTargetKind.repetitions.rawValue
            )
            value["laterality"] = .string(
                evidenceLaterality?.rawValue
                    ?? definition?.laterality.rawValue
                    ?? ExerciseLaterality.none.rawValue
            )
            value["set_entries"] = .array(entry.setEntries.map { set in
                .object([
                    "logical_set_index": set.logicalSetIndex
                        .map { .number(Double($0)) } ?? .null,
                    "side": .string((set.side ?? .none).rawValue),
                    "target_kind": .string(
                        (set.targetKind
                            ?? (set.durationSeconds == nil
                                ? .repetitions
                                : .duration)).rawValue
                    ),
                    "reps": set.reps.map { .number(Double($0)) } ?? .null,
                    "duration_seconds": set.durationSeconds
                        .map { .number(Double($0)) } ?? .null,
                    "external_weight_kg": set.externalWeightKG
                        .map(AgentJSONValue.number) ?? .null,
                    "rest_seconds": set.restSeconds
                        .map { .number(Double($0)) } ?? .null
                ])
            })
            value["rest_seconds"] = entry.restSeconds
                .map { .number(Double($0)) } ?? .null
            value["duration_minutes"] = entry.durationMinutes
                .map { .number(Double($0)) } ?? .null
            value["feedback"] = entry.feedback?.nilIfEmpty
                .map(AgentJSONValue.string) ?? .null
            return value
        }
        return pagedResult(values, noun: "训练记录", arguments: arguments, limit: limit)
    }

    static func fetchGyms(in context: ModelContext) -> [GymProfile] {
        // 仅供 Tool 列表序列化；身份匹配和写入必须使用 mutation 查询。
        var descriptor = FetchDescriptor<GymProfile>(
            sortBy: [SortDescriptor(\.createdAt)]
        )
        descriptor.fetchLimit = 100
        return (try? context.fetch(descriptor)) ?? []
    }

    static func fetchEquipment(in context: ModelContext) -> [GymEquipment] {
        // 仅供有界 Tool 列表序列化。
        var descriptor = FetchDescriptor<GymEquipment>(
            sortBy: [SortDescriptor(\.createdAt)]
        )
        descriptor.fetchLimit = 1000
        return (try? context.fetch(descriptor)) ?? []
    }

    static func fetchGymsForMutation(in context: ModelContext) -> [GymProfile] {
        let descriptor = FetchDescriptor<GymProfile>(
            sortBy: [SortDescriptor(\.createdAt)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    static func fetchEquipment(
        gymID: UUID,
        limit: Int? = nil,
        in context: ModelContext
    ) -> [GymEquipment] {
        var descriptor = FetchDescriptor<GymEquipment>(
            predicate: #Predicate { $0.gymID == gymID },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    static func fetchGym(id: UUID, in context: ModelContext) -> GymProfile? {
        var descriptor = FetchDescriptor<GymProfile>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    static func currentGym(in context: ModelContext) -> GymProfile? {
        var currentDescriptor = FetchDescriptor<GymProfile>(
            predicate: #Predicate { $0.isCurrent },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        currentDescriptor.fetchLimit = 1
        if let current = try? context.fetch(currentDescriptor).first {
            return current
        }

        var fallbackDescriptor = FetchDescriptor<GymProfile>(
            sortBy: [SortDescriptor(\.createdAt)]
        )
        fallbackDescriptor.fetchLimit = 1
        return try? context.fetch(fallbackDescriptor).first
    }

    static func fetchWorkouts(
        in context: ModelContext,
        limit: Int? = nil
    ) -> [WorkoutEntry] {
        var descriptor = FetchDescriptor<WorkoutEntry>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        // Over-fetch then drop daily-activity rows so COROS-sourced dailies are excluded too.
        descriptor.fetchLimit = limit.map { $0 + 40 } ?? 240
        let rows = ((try? context.fetch(descriptor)) ?? []).filter { !$0.isDailyActivity }
        if let limit {
            return Array(rows.prefix(limit))
        }
        return rows
    }

    static func fetchMeals(
        in context: ModelContext,
        limit: Int? = nil
    ) -> [MealEntry] {
        var descriptor = FetchDescriptor<MealEntry>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    static func fetchBodyEntries(
        in context: ModelContext,
        limit: Int? = nil
    ) -> [BodyEntry] {
        var descriptor = FetchDescriptor<BodyEntry>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    static func fetchProfiles(in context: ModelContext) -> [UserProfile] {
        var descriptor = FetchDescriptor<UserProfile>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor)) ?? []
    }

    static func queryWorkouts(
        _ arguments: AgentToolArguments,
        limit: Int,
        exerciseID: UUID? = nil,
        in context: ModelContext
    ) -> [WorkoutEntry] {
        if let recordID = arguments.recordID {
            return workout(businessID: recordID, in: context).map { [$0] } ?? []
        }
        let range = queryDateRange(arguments)
        let muscleFilter = resolvedMuscleFilter(arguments.muscleGroup)
        var definitionCache: [UUID: ExerciseDefinition] = [:]
        let sort = [SortDescriptor(
            \WorkoutEntry.date,
            order: arguments.sort == "oldest" ? .forward : .reverse
        )]
        let descriptor: FetchDescriptor<WorkoutEntry> = switch (exerciseID, range.lower, range.upper) {
        case let (exerciseID?, lower?, upper?):
            FetchDescriptor(
                predicate: #Predicate {
                    $0.exerciseID == exerciseID
                        && $0.date >= lower && $0.date < upper
                },
                sortBy: sort
            )
        case let (exerciseID?, lower?, nil):
            FetchDescriptor(
                predicate: #Predicate {
                    $0.exerciseID == exerciseID && $0.date >= lower
                },
                sortBy: sort
            )
        case let (exerciseID?, nil, upper?):
            FetchDescriptor(
                predicate: #Predicate {
                    $0.exerciseID == exerciseID && $0.date < upper
                },
                sortBy: sort
            )
        case let (exerciseID?, nil, nil):
            FetchDescriptor(
                predicate: #Predicate { $0.exerciseID == exerciseID },
                sortBy: sort
            )
        case let (nil, lower?, upper?):
            FetchDescriptor(
                predicate: #Predicate { $0.date >= lower && $0.date < upper },
                sortBy: sort
            )
        case let (nil, lower?, nil):
            FetchDescriptor(
                predicate: #Predicate { $0.date >= lower },
                sortBy: sort
            )
        case let (nil, nil, upper?):
            FetchDescriptor(
                predicate: #Predicate { $0.date < upper },
                sortBy: sort
            )
        case (nil, nil, nil):
            FetchDescriptor(sortBy: sort)
        }
        if arguments.sort == "name" {
            return ((try? context.fetch(descriptor)) ?? []).filter {
                matchesWorkoutFilters($0, muscleFilter: muscleFilter, definitionCache: &definitionCache, in: context)
            }
        }
        let needed = queryFetchLimit(arguments, pageSize: limit)
        var currentLimit = max(needed * 2, 64)
        while true {
            var batchDescriptor = descriptor
            batchDescriptor.fetchLimit = currentLimit
            let batch = (try? context.fetch(batchDescriptor)) ?? []
            let matched = batch.filter {
                matchesWorkoutFilters(
                    $0,
                    muscleFilter: muscleFilter,
                    definitionCache: &definitionCache,
                    in: context
                )
            }
            if matched.count >= needed || batch.count < currentLimit {
                return Array(matched.prefix(needed))
            }
            currentLimit *= 2
        }
    }

    private static func cachedExerciseDefinition(
        for entry: WorkoutEntry,
        cache: inout [UUID: ExerciseDefinition],
        in context: ModelContext
    ) -> ExerciseDefinition? {
        if let linked = entry.exerciseDefinition {
            return linked
        }
        guard let internalID = entry.exerciseID else { return nil }
        if let cached = cache[internalID] {
            return cached
        }
        let fetched = exerciseDefinition(internalID: internalID, in: context)
        if let fetched {
            cache[internalID] = fetched
        }
        return fetched
    }

    private static func matchesWorkoutFilters(
        _ entry: WorkoutEntry,
        muscleFilter: (raw: String, resolved: Set<MuscleGroup>)?,
        definitionCache: inout [UUID: ExerciseDefinition],
        in context: ModelContext
    ) -> Bool {
        guard !entry.isDailyActivity else { return false }
        guard let muscleFilter else { return true }
        guard let definition = cachedExerciseDefinition(
            for: entry,
            cache: &definitionCache,
            in: context
        ) else { return false }
        let allMuscles = definition.primaryMuscles + definition.secondaryMuscles
        if !muscleFilter.resolved.isEmpty {
            let entryMuscles = MuscleGroupMapping.resolve(allMuscles)
            if !entryMuscles.isDisjoint(with: muscleFilter.resolved) {
                return true
            }
        }
        let displayNames = MuscleGroupMapping.displayNames(allMuscles)
        return allMuscles.contains { $0.localizedCaseInsensitiveContains(muscleFilter.raw) }
            || displayNames.contains { $0.localizedCaseInsensitiveContains(muscleFilter.raw) }
    }

    private static func resolvedMuscleFilter(
        _ raw: String?
    ) -> (raw: String, resolved: Set<MuscleGroup>)? {
        guard let trimmed = raw?.trimmed.nilIfEmpty else { return nil }
        var resolved = MuscleGroupMapping.resolve([trimmed])
        if let direct = MuscleGroup(rawValue: trimmed.lowercased()) {
            resolved.insert(direct)
        }
        for group in MuscleGroup.allCases where group.displayName.localizedCaseInsensitiveContains(trimmed) {
            resolved.insert(group)
        }
        return (trimmed, resolved)
    }

    static func queryMeals(
        _ arguments: AgentToolArguments,
        limit: Int,
        in context: ModelContext
    ) -> [MealEntry] {
        if let recordID = arguments.recordID {
            return meal(businessID: recordID, in: context).map { [$0] } ?? []
        }
        let range = queryDateRange(arguments)
        let sort = [SortDescriptor(
            \MealEntry.date,
            order: arguments.sort == "oldest" ? .forward : .reverse
        )]
        var descriptor: FetchDescriptor<MealEntry> = switch (range.lower, range.upper) {
        case let (lower?, upper?):
            FetchDescriptor(
                predicate: #Predicate { $0.date >= lower && $0.date < upper },
                sortBy: sort
            )
        case let (lower?, nil):
            FetchDescriptor(
                predicate: #Predicate { $0.date >= lower },
                sortBy: sort
            )
        case let (nil, upper?):
            FetchDescriptor(
                predicate: #Predicate { $0.date < upper },
                sortBy: sort
            )
        case (nil, nil):
            FetchDescriptor(sortBy: sort)
        }
        let mealTypeFilter = arguments.mealType?.trimmed.nilIfEmpty.flatMap { raw in
            MealType(rawValue: raw) ?? explicitMealType(in: raw)
        }
        let queryFilter = arguments.query?.trimmed.nilIfEmpty
        if arguments.sort == "name" {
            return ((try? context.fetch(descriptor)) ?? []).filter {
                matchesMealFilters($0, mealType: mealTypeFilter, query: queryFilter)
            }
        }
        if mealTypeFilter == nil, queryFilter == nil {
            descriptor.fetchLimit = queryFetchLimit(arguments, pageSize: limit)
            return (try? context.fetch(descriptor)) ?? []
        }
        let needed = queryFetchLimit(arguments, pageSize: limit)
        var currentLimit = max(needed * 2, 64)
        while true {
            var batchDescriptor = descriptor
            batchDescriptor.fetchLimit = currentLimit
            let batch = (try? context.fetch(batchDescriptor)) ?? []
            let matched = batch.filter {
                matchesMealFilters($0, mealType: mealTypeFilter, query: queryFilter)
            }
            if matched.count >= needed || batch.count < currentLimit {
                return Array(matched.prefix(needed))
            }
            currentLimit *= 2
        }
    }

    private static func matchesMealFilters(
        _ entry: MealEntry,
        mealType: MealType?,
        query: String?
    ) -> Bool {
        if let mealType, entry.mealType != mealType {
            return false
        }
        guard let query else { return true }
        if entry.title.localizedCaseInsensitiveContains(query)
            || entry.notes.localizedCaseInsensitiveContains(query)
        {
            return true
        }
        return entry.items.contains {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.portionDescription?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    static func queryBodyEntries(
        _ arguments: AgentToolArguments,
        limit: Int,
        in context: ModelContext
    ) -> [BodyEntry] {
        if let recordID = arguments.recordID {
            return bodyEntry(businessID: recordID, in: context).map { [$0] } ?? []
        }
        let range = queryDateRange(arguments)
        let sort = [SortDescriptor(
            \BodyEntry.date,
            order: arguments.sort == "oldest" ? .forward : .reverse
        )]
        var descriptor: FetchDescriptor<BodyEntry> = switch (range.lower, range.upper) {
        case let (lower?, upper?):
            FetchDescriptor(
                predicate: #Predicate { $0.date >= lower && $0.date < upper },
                sortBy: sort
            )
        case let (lower?, nil):
            FetchDescriptor(
                predicate: #Predicate { $0.date >= lower },
                sortBy: sort
            )
        case let (nil, upper?):
            FetchDescriptor(
                predicate: #Predicate { $0.date < upper },
                sortBy: sort
            )
        case (nil, nil):
            FetchDescriptor(sortBy: sort)
        }
        descriptor.fetchLimit = queryFetchLimit(arguments, pageSize: limit)
        return (try? context.fetch(descriptor)) ?? []
    }

    static func queryDateRange(
        _ arguments: AgentToolArguments
    ) -> (lower: Date?, upper: Date?) {
        let lower = parsedQueryDate(arguments.dateFrom)
        let rawUpper = parsedQueryDate(arguments.dateTo)
        let upper = rawUpper.flatMap { value in
            guard arguments.dateTo?.count == 10 else { return value }
            return Calendar.current.date(byAdding: .day, value: 1, to: value)
        }
        return (lower, upper)
    }

    static func queryFetchLimit(
        _ arguments: AgentToolArguments,
        pageSize: Int
    ) -> Int {
        let offset = cursorOffset(arguments.cursor)
        guard offset != .max else { return pageSize + 1 }
        return offset + pageSize + 1
    }

    static func workout(
        businessID: Int64,
        in context: ModelContext
    ) -> WorkoutEntry? {
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.businessID == businessID }
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first).flatMap { $0.isDailyActivity ? nil : $0 }
    }

    static func meal(
        businessID: Int64,
        in context: ModelContext
    ) -> MealEntry? {
        var descriptor = FetchDescriptor<MealEntry>(
            predicate: #Predicate { $0.businessID == businessID }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    static func bodyEntry(
        businessID: Int64,
        in context: ModelContext
    ) -> BodyEntry? {
        var descriptor = FetchDescriptor<BodyEntry>(
            predicate: #Predicate { $0.businessID == businessID }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

private extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
