import Foundation
import SwiftData

struct TypedAgentToolSource {
    var text: String
    var date: Date
    var explicitOccurredAt: Date?
    var sessionID: UUID?
    var turnID: UUID?
    var mediaKind: MediaKind
    var mediaPath: String?
    var mediaAttachments: [MediaAttachmentReference]
}

@MainActor
extension ConversationRecorder {
    static func executeTypedAgentTool(
        _ call: AgentToolCall,
        source: TypedAgentToolSource,
        in context: ModelContext
    ) -> AgentToolResult {
        switch call.name {
        case .searchExercises, .createExercise, .updateExercise,
             .archiveExercise, .mergeExercises:
            executeExerciseTool(call, sourceText: source.text, in: context)
        case .listWorkouts, .getWorkout, .getTrainingSummary, .createWorkout,
             .updateWorkout, .deleteWorkout:
            executeWorkoutTool(
                call,
                source: source,
                in: context
            )
        case .listMeals, .getMeal, .createMeal, .updateMeal, .deleteMeal,
             .searchFoodProfiles, .proposeFoodProfile, .updateFoodProfile:
            executeMealTool(
                call,
                source: source,
                in: context
            )
        case .listBodyEntries, .getBodyEntry, .createBodyEntry,
             .updateBody, .deleteBodyEntry:
            executeBodyTool(
                call,
                source: source,
                in: context
            )
        case .listPrograms, .getProgram, .createProgram,
             .updateProgram, .archiveProgram, .deleteProgram,
             .startProgram:
            executeProgramTool(call, in: context)
        default: .failure("不是 v3 单一职责 Tool。", code: "internal_error")
        }
    }

    private static func executeExerciseTool(
        _ call: AgentToolCall,
        sourceText: String,
        in context: ModelContext
    ) -> AgentToolResult {
        switch call.name {
        case .searchExercises: searchExercises(call.arguments, in: context)
        case .createExercise: createExercise(call.arguments, in: context)
        case .updateExercise: updateExercise(call.arguments, sourceText: sourceText, in: context)
        case .archiveExercise: archiveExercise(call.arguments, in: context)
        case .mergeExercises: mergeExercises(call.arguments, in: context)
        default: .failure("动作 Tool 路由异常。", code: "internal_error")
        }
    }

    private static func executeWorkoutTool(
        _ call: AgentToolCall,
        source: TypedAgentToolSource,
        in context: ModelContext
    ) -> AgentToolResult {
        switch call.name {
        case .listWorkouts:
            typedList(scope: call.arguments.exerciseID == nil ? "workouts" : "exercise_history", arguments: call.arguments, in: context)
        case .getWorkout:
            typedGet(scope: "workouts", arguments: call.arguments, in: context)
        case .getTrainingSummary:
            AgentTrainingSummaryTool.execute(
                call.arguments,
                defaultEndDate: source.date,
                in: context
            )
        case .createWorkout:
            createTypedWorkout(
                call.arguments,
                sourceText: source.text,
                sourceDate: source.date,
                sourceSessionID: source.sessionID,
                sourceTurnID: source.turnID,
                mediaKind: source.mediaKind,
                mediaPath: source.mediaPath,
                mediaAttachments: source.mediaAttachments,
                in: context
            )
        case .updateWorkout:
            updateWorkout(
                call.arguments,
                sourceText: source.text,
                occurredAt: source.explicitOccurredAt,
                mediaKind: source.mediaKind,
                mediaPath: source.mediaPath,
                mediaAttachments: source.mediaAttachments,
                in: context
            )
        case .deleteWorkout:
            typedDelete(type: "workout", arguments: call.arguments, sourceText: source.text, in: context)
        default:
            .failure("训练 Tool 路由异常。", code: "internal_error")
        }
    }

    private static func executeMealTool(
        _ call: AgentToolCall,
        source: TypedAgentToolSource,
        in context: ModelContext
    ) -> AgentToolResult {
        switch call.name {
        case .listMeals:
            typedList(scope: "meals", arguments: call.arguments, in: context)
        case .getMeal:
            typedGet(scope: "meals", arguments: call.arguments, in: context)
        case .createMeal:
            recordMeal(
                call.arguments,
                sourceText: source.text,
                sourceDate: source.date,
                sourceSessionID: source.sessionID,
                sourceTurnID: source.turnID,
                mediaKind: source.mediaKind,
                mediaPath: source.mediaPath,
                mediaAttachments: source.mediaAttachments,
                in: context
            )
        case .updateMeal:
            updateMeal(
                call.arguments,
                sourceText: source.text,
                occurredAt: source.explicitOccurredAt,
                sourceTurnID: source.turnID,
                mediaKind: source.mediaKind,
                mediaPath: source.mediaPath,
                mediaAttachments: source.mediaAttachments,
                in: context
            )
        case .deleteMeal:
            typedDelete(type: "meal", arguments: call.arguments, sourceText: source.text, in: context)
        case .searchFoodProfiles:
            searchFoodProfiles(call.arguments, in: context)
        case .proposeFoodProfile:
            FoodProfileDraftTool.propose(call.arguments, source: source, in: context)
        case .updateFoodProfile:
            updateFoodProfile(
                call.arguments,
                source: source,
                in: context
            )
        default:
            .failure("饮食 Tool 路由异常。", code: "internal_error")
        }
    }

    private static func executeBodyTool(
        _ call: AgentToolCall,
        source: TypedAgentToolSource,
        in context: ModelContext
    ) -> AgentToolResult {
        switch call.name {
        case .listBodyEntries:
            typedList(scope: "body", arguments: call.arguments, in: context)
        case .getBodyEntry:
            typedGet(scope: "body", arguments: call.arguments, in: context)
        case .createBodyEntry:
            recordBody(
                call.arguments,
                sourceText: source.text,
                sourceDate: source.date,
                sourceSessionID: source.sessionID,
                sourceTurnID: source.turnID,
                mediaKind: source.mediaKind,
                mediaPath: source.mediaPath,
                mediaAttachments: source.mediaAttachments,
                in: context
            )
        case .updateBody:
            updateBody(
                call.arguments,
                sourceText: source.text,
                occurredAt: source.explicitOccurredAt,
                mediaKind: source.mediaKind,
                mediaPath: source.mediaPath,
                mediaAttachments: source.mediaAttachments,
                in: context
            )
        case .deleteBodyEntry:
            typedDelete(type: "body", arguments: call.arguments, sourceText: source.text, in: context)
        default:
            .failure("身体 Tool 路由异常。", code: "internal_error")
        }
    }

    private static func executeProgramTool(
        _ call: AgentToolCall,
        in context: ModelContext
    ) -> AgentToolResult {
        switch call.name {
        case .listPrograms: listTrainingPrograms(in: context)
        case .getProgram: getTrainingProgram(call.arguments, in: context)
        case .createProgram: createTrainingProgram(call.arguments, in: context)
        case .updateProgram: updateTrainingProgram(call.arguments, in: context)
        case .archiveProgram: archiveTrainingProgram(call.arguments, in: context)
        case .deleteProgram: deleteTrainingProgram(call.arguments, in: context)
        case .startProgram: startGuidedWorkout(call.arguments, in: context)
        default: .failure("计划 Tool 路由异常。", code: "internal_error")
        }
    }

    private static func createTypedWorkout(
        _ arguments: AgentToolArguments,
        sourceText: String,
        sourceDate: Date,
        sourceSessionID: UUID?,
        sourceTurnID: UUID?,
        mediaKind: MediaKind,
        mediaPath: String?,
        mediaAttachments: [MediaAttachmentReference],
        in context: ModelContext
    ) -> AgentToolResult {
        let items: [AgentWorkoutCreateInput]
        if let batch = arguments.workouts, !batch.isEmpty {
            items = batch
        } else if let legacy = AgentWorkoutCreateInput.fromLegacyCreate(arguments) {
            items = [legacy]
        } else {
            return .failure(
                "create_workout 必须提供 workouts；每条绑定有效的 exercise_id。动作不存在时先调用 create_exercise。",
                code: "invalid_argument",
                field: "workouts",
                expected: "1 to \(AgentBatchWriteLimit.maxItems) workout objects with existing exercise_id"
            )
        }
        guard (1 ... AgentBatchWriteLimit.maxItems).contains(items.count) else {
            return .failure(
                "workouts 必须包含 1 到 \(AgentBatchWriteLimit.maxItems) 条训练记录。",
                code: "invalid_argument",
                field: "workouts",
                expected: "1 to \(AgentBatchWriteLimit.maxItems) items"
            )
        }

        var resolvedDates: [Date] = []
        resolvedDates.reserveCapacity(items.count)
        for (index, item) in items.enumerated() {
            guard item.exerciseID > 0 else {
                return .failure(
                    "create_workout 每条记录必须绑定有效的 exercise_id。",
                    code: "missing_foreign_key",
                    field: "workouts[\(index)].exercise_id",
                    expected: "existing positive Int64 exercise_id"
                )
            }
            do {
                _ = try ExerciseLibraryStore.definition(
                    businessID: item.exerciseID,
                    in: context
                )
            } catch {
                return .failure(
                    error.localizedDescription,
                    code: "missing_foreign_key",
                    field: "workouts[\(index)].exercise_id",
                    expected: "existing positive Int64 exercise_id"
                )
            }
            if let raw = item.occurredAt {
                guard let parsed = parsedOccurredAt(raw) else {
                    return .failure(
                        "occurred_at 必须是带时区的 ISO-8601 时间。",
                        code: "invalid_argument",
                        field: "workouts[\(index)].occurred_at",
                        expected: "ISO-8601 timestamp with timezone"
                    )
                }
                resolvedDates.append(parsed)
            } else {
                resolvedDates.append(sourceDate)
            }
        }

        // Persist any earlier independent tool effects before opening the batch.
        do {
            if context.hasChanges {
                try context.save()
            }
        } catch {
            return .failure("前一项修改尚未保存，请重试。", code: "save_failed")
        }
        var messages: [String] = []
        var refs: [AgentRecordReference] = []
        for (index, item) in items.enumerated() {
            let result = recordWorkout(
                item.toolArguments(),
                sourceText: sourceText,
                sourceDate: resolvedDates[index],
                sourceSessionID: sourceSessionID,
                sourceTurnID: sourceTurnID,
                mediaKind: mediaKind,
                mediaPath: mediaPath,
                mediaAttachments: mediaAttachments,
                savesImmediately: false,
                in: context
            )
            guard result.ok else {
                context.rollback()
                return result
            }
            messages.append(result.message)
            refs.append(contentsOf: result.recordRefs ?? [])
        }
        do {
            if context.hasChanges {
                try context.save()
            }
        } catch {
            context.rollback()
            return .failure("本批训练未保存，请重试。", code: "save_failed")
        }
        let message = messages.count == 1
            ? messages[0]
            : "已记录 \(messages.count) 条训练。\n" + messages.joined(separator: "\n")
        return .success(
            message,
            recordRefs: refs.isEmpty ? nil : refs,
            recordType: .workout
        )
    }

    static func typedList(
        scope: String,
        arguments: AgentToolArguments,
        in context: ModelContext
    ) -> AgentToolResult {
        var routed = arguments
        routed.scope = scope
        routed.projection = "summary"
        return queryUserData(routed, preferredGymID: nil, in: context)
    }

    static func typedGet(
        scope: String,
        arguments: AgentToolArguments,
        in context: ModelContext
    ) -> AgentToolResult {
        guard (arguments.recordID ?? 0) > 0 else {
            return .failure(
                "record_id 必须是正整数。",
                code: "invalid_argument",
                field: "record_id",
                expected: "positive Int64"
            )
        }
        var routed = arguments
        routed.scope = scope
        routed.projection = "detail"
        return queryUserData(routed, preferredGymID: nil, in: context)
    }

    static func typedDelete(
        type: String,
        arguments: AgentToolArguments,
        sourceText: String,
        in context: ModelContext
    ) -> AgentToolResult {
        var routed = arguments
        routed.recordType = type
        return deleteRecord(routed, sourceText: sourceText, in: context)
    }

    static func searchExercises(
        _ arguments: AgentToolArguments,
        in context: ModelContext
    ) -> AgentToolResult {
        guard let query = arguments.query?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ), !query.isEmpty else {
            return .failure(
                "query 不能为空。",
                code: "invalid_argument",
                field: "query",
                expected: "non-empty exercise name"
            )
        }
        let limit = min(max(arguments.limit ?? 10, 1), 20)
        let queryKey = ExerciseLibraryStore.canonicalNameKey(query)
        let catalogNames = BundledExerciseCatalog.entries.filter { entry in
            ExerciseLibraryStore.canonicalNameKey(entry.canonicalName) == queryKey
                || entry.aliases.contains { ExerciseLibraryStore.canonicalNameKey($0) == queryKey }
        }.map(\.canonicalName)
        let matches = ExerciseNameMatcher.matches(query: query, in: context)
        let items: [AgentJSONValue] = matches.prefix(limit).map { match in
            .object([
                "exercise_id": match.exercise.businessID.map {
                    .number(Double($0))
                } ?? .null,
                "name": .string(match.exercise.canonicalName),
                "target_kind": .string(match.exercise.targetKind.rawValue),
                "laterality": .string(match.exercise.laterality.rawValue),
                "match_kind": .string(String(describing: match.kind))
            ])
        }
        let definitions = ExerciseLibraryStore.activeDefinitions(in: context)
        let activeKeys = Set(definitions.map(\.canonicalNameKey))
        let catalogCandidates = catalogNames.filter { !activeKeys.contains(ExerciseLibraryStore.canonicalNameKey($0)) }
        return .success(
            items.isEmpty ? "没有匹配动作。" : "找到 \(items.count) 个动作。",
            data: .object([
                "items": .array(items),
                "has_more": .bool(matches.count > limit),
                "catalog_names": .array(catalogCandidates.map(AgentJSONValue.string))
            ])
        )
    }

    static func createExercise(
        _ arguments: AgentToolArguments,
        in context: ModelContext
    ) -> AgentToolResult {
        typealias ExerciseDraft = (name: String, targetKind: WorkoutTargetKind?, laterality: ExerciseLaterality?,
                                   muscles: (primary: [MuscleGroup], secondary: [MuscleGroup])?)
        let requested: [ExerciseDraft]
        if let batch = arguments.exercises {
            requested = batch.map { row in
                let muscles = row.primaryMuscleIDs.map { (primary: $0, secondary: row.secondaryMuscleIDs ?? []) }
                return (row.exerciseName, row.targetKind, row.laterality, muscles)
            }
        } else if let batch = arguments.exerciseNames {
            requested = batch.map { ($0, nil, nil, nil) }
        } else if let single = arguments.exerciseName {
            requested = [(single, arguments.targetKind, arguments.laterality, nil)]
        } else {
            return .failure(
                "exercises 不能为空。",
                code: "invalid_argument",
                field: "exercises",
                expected: "1 to \(AgentBatchWriteLimit.maxItems) exercise objects"
            )
        }
        guard (1 ... AgentBatchWriteLimit.maxItems).contains(requested.count) else {
            return .failure(
                "exercises 必须包含 1 到 \(AgentBatchWriteLimit.maxItems) 个动作。",
                code: "invalid_argument",
                field: "exercises",
                expected: "1 to \(AgentBatchWriteLimit.maxItems) exercise objects"
            )
        }
        var seen = Set<String>()
        var unique: [ExerciseDraft] = []
        for item in requested {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = ExerciseLibraryStore.canonicalNameKey(trimmed)
            guard seen.insert(key).inserted else { continue }
            unique.append((trimmed, item.targetKind, item.laterality, item.muscles))
        }
        guard !unique.isEmpty else {
            return .failure(
                "exercises 中的名称不能全为空。",
                code: "invalid_argument",
                field: "exercises",
                expected: "non-empty canonical exercise names"
            )
        }
        do {
            var items: [AgentJSONValue] = []
            var summaries: [String] = []
            for item in unique {
                let exercise: ExerciseDefinition
                switch try resolveExerciseForCreate(named: item.name, in: context) {
                case let .existing(existing):
                    exercise = existing
                    if let muscles = item.muscles {
                        existing.fillMissingMuscleMap(
                            primary: muscles.primary,
                            secondary: muscles.secondary
                        )
                    }
                case .create:
                    exercise = try ExerciseLibraryStore.resolveOrCreateExact(
                        canonicalName: item.name,
                        saveChanges: false,
                        muscleIDs: item.muscles,
                        in: context
                    )
                    if let targetKind = item.targetKind {
                        exercise.targetKind = targetKind
                    }
                    if let laterality = item.laterality {
                        exercise.laterality = laterality
                    }
                case let .ambiguous(candidates):
                    context.rollback()
                    let names = candidates.map(\.canonicalName).joined(separator: "、")
                    return .failure(
                        "「\(item.name)」对应多个已有动作：\(names)。请先确认要复用哪一个，不要新建。",
                        code: "ambiguous_exercise",
                        field: "exercise_name",
                        expected: "existing exercise_id or a distinct new name"
                    )
                }
                let id = exercise.businessID ?? 0
                items.append(.object([
                    "exercise_id": .number(Double(id)),
                    "name": .string(exercise.canonicalName),
                    "target_kind": .string(exercise.targetKind.rawValue),
                    "laterality": .string(exercise.laterality.rawValue)
                ]))
                summaries.append("[exercise_id:\(id)]：\(exercise.canonicalName)")
            }
            try context.save()
            let message = unique.count == 1
                ? "动作已就绪 \(summaries[0])。"
                : "已就绪 \(unique.count) 个动作：\(summaries.joined(separator: "；"))。"
            return .success(
                message,
                data: .object(["items": .array(items)])
            )
        } catch {
            context.rollback()
            return .failure(error.localizedDescription)
        }
    }

    private enum CreateExerciseResolution {
        case existing(ExerciseDefinition)
        case create
        case ambiguous([ExerciseDefinition])
    }

    private static func resolveExerciseForCreate(
        named name: String,
        in context: ModelContext
    ) throws -> CreateExerciseResolution {
        let key = ExerciseLibraryStore.canonicalNameKey(name)
        if let exact = ExerciseLibraryStore.activeDefinitions(in: context).first(where: { $0.canonicalNameKey == key }) {
            return .existing(exact)
        }
        let matches = ExerciseNameMatcher.matches(query: name, in: context)
            .filter { match in
                match.kind != .related
                    || ExerciseNameMatcher.compact(name).count >= 2
            }
        if matches.count == 1 {
            return .existing(matches[0].exercise)
        }
        if matches.count > 1 {
            return .ambiguous(matches.map(\.exercise))
        }
        return .create
    }

    static func updateExercise(
        _ arguments: AgentToolArguments,
        sourceText: String,
        in context: ModelContext
    ) -> AgentToolResult {
        guard let id = arguments.exerciseID else {
            return .failure("update_exercise 需要 exercise_id。")
        }
        let name = arguments.exerciseName?.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard name?.isEmpty != true,
              name != nil || arguments.targetKind != nil || arguments.laterality != nil
        else {
            return .failure(
                "update_exercise 至少需要 exercise_name、target_kind 或 laterality 之一。",
                code: "invalid_argument",
                field: "exercise_name",
                expected: "at least one mutable field"
            )
        }
        do {
            let exercise = try ExerciseLibraryStore.definition(
                businessID: id,
                in: context
            )
            if let name {
                guard name == exercise.canonicalName || ExerciseRenamePolicy.allowsRename(
                    sourceText: sourceText,
                    linkedWorkoutCount: exercise.workoutEntryIDs.count
                ) else {
                    return .failure(
                        "「\(exercise.canonicalName)」已有 \(exercise.workoutEntryIDs.count) 条训练记录，改名会改变所有历史记录。"
                            + "如果用户在纠正某条训练做的是另一个动作，请用 update_workout 改 exercise_id（库里没有就先 create_exercise），不要改动作库名称。",
                        code: "rename_requires_library_intent",
                        field: "exercise_name"
                    )
                }
                try ExerciseLibraryStore.rename(exercise, to: name, in: context)
            }
            if let targetKind = arguments.targetKind {
                exercise.targetKind = targetKind
            }
            if let laterality = arguments.laterality {
                exercise.laterality = laterality
            }
            try context.save()
            return .success(
                "已更新动作 [exercise_id:\(id)]：\(exercise.canonicalName)，\(exercise.targetKind.displayName)，\(exercise.laterality.displayName)。",
                data: .object([
                    "exercise_id": .number(Double(id)),
                    "name": .string(exercise.canonicalName),
                    "target_kind": .string(exercise.targetKind.rawValue),
                    "laterality": .string(exercise.laterality.rawValue)
                ])
            )
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    static func archiveExercise(
        _ arguments: AgentToolArguments,
        in context: ModelContext
    ) -> AgentToolResult {
        guard let id = arguments.exerciseID else {
            return .failure("archive_exercise 需要 exercise_id。")
        }
        do {
            let exercise = try ExerciseLibraryStore.definition(
                businessID: id,
                in: context
            )
            try ExerciseLibraryStore.archive(exercise, in: context)
            return .success("已归档动作 [exercise_id:\(id)]：\(exercise.canonicalName)。")
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    static func mergeExercises(
        _ arguments: AgentToolArguments,
        in context: ModelContext
    ) -> AgentToolResult {
        guard let sourceID = arguments.exerciseID,
              let targetID = arguments.targetExerciseID
        else {
            return .failure("merge_exercises 需要来源和目标 exercise_id。")
        }
        do {
            let source = try ExerciseLibraryStore.definition(
                businessID: sourceID,
                in: context
            )
            let target = try ExerciseLibraryStore.definition(
                businessID: targetID,
                in: context
            )
            let merge = try ExerciseLibraryStore.merge(
                source: source,
                into: target,
                in: context
            )
            try BusinessIDAllocator.assign(
                merge,
                namespace: "exercise_merge",
                in: context
            )
            try context.save()
            return .success("已将动作 \(sourceID) 合并到 \(targetID)。")
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}
