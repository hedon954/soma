import Foundation
import SwiftData

@MainActor
enum ConversationRecorder {
    static func executeAgentTool(
        _ call: AgentToolCall,
        sourceText: String,
        sourceDate: Date = .now,
        sourceSessionID: UUID? = nil,
        sourceTurnID: UUID? = nil,
        mediaKind: MediaKind,
        mediaPath: String?,
        mediaAttachments: [MediaAttachmentReference] = [],
        preferredGymID _: UUID? = nil,
        in context: ModelContext
    ) -> AgentToolResult {
        // Startup migration repairs historical IDs. These two create tools allocate
        // only their new rows and already require stable referenced exercise IDs.
        if call.name != .createMeal, call.name != .createWorkout, call.name != .getDailyEnergy, call.name != .readSessionMedia {
            try? BusinessIDAllocator.assignMissingIDs(in: context)
        }
        let occurredAt: Date?
        if let raw = call.arguments.occurredAt {
            guard let parsed = parsedOccurredAt(raw) else {
                return .failure(
                    "occurred_at 必须是带时区的 ISO-8601 时间。",
                    code: "invalid_argument",
                    field: "occurred_at",
                    expected: "ISO-8601 timestamp with timezone"
                )
            }
            occurredAt = parsed
        } else {
            occurredAt = nil
        }
        let resolvedSourceDate = occurredAt ?? sourceDate
        if call.name.isTypedTool {
            return executeTypedAgentTool(
                call,
                source: TypedAgentToolSource(
                    text: sourceText,
                    date: resolvedSourceDate,
                    explicitOccurredAt: occurredAt,
                    sessionID: sourceSessionID,
                    turnID: sourceTurnID,
                    mediaKind: mediaKind,
                    mediaPath: mediaPath,
                    mediaAttachments: mediaAttachments
                ),
                in: context
            )
        }
        return switch call.name {
        case .webSearch: .failure("联网搜索由 App 直连的 Agent 执行。", code: "tool_unavailable", retryable: false)
        case .getDailyEnergy: .failure("日账读取由 App 直连的 Agent 执行。", code: "tool_unavailable", retryable: false)
        case .recordEnergyContext:
            AgentEnergyContextTool.execute(call.arguments, sourceDate: resolvedSourceDate, sourceTurnID: sourceTurnID, in: context)
        case .searchExercises, .createExercise, .updateExercise,
             .archiveExercise, .mergeExercises, .listWorkouts,
             .getWorkout, .getTrainingSummary, .createWorkout, .updateWorkout, .deleteWorkout, .listMeals,
             .getMeal, .createMeal, .updateMeal, .deleteMeal,
             .searchFoodProfiles, .proposeFoodProfile, .updateFoodProfile, .listBodyEntries,
             .getBodyEntry, .createBodyEntry, .deleteBodyEntry,
             .updateBody,
             .listPrograms, .getProgram, .createProgram,
             .updateProgram, .archiveProgram, .deleteProgram,
             .mergeMeals,
             .startProgram,
             .getMemories,
             .saveMemory,
             .deleteMemory,
             .showDailyMeals,
             .listTrainingDays,
             .showTrainingDay,
             .saveTrainingArrangement:
            .failure("v3 Tool 路由异常。", code: "internal_error")
        case .askUserQuestions:
            AgentUserQuestionsTool.result(
                questions: call.arguments.questions,
                requiresSelection: ScheduleDraftAnswerText.requiresSelection(userText: sourceText)
            )
        case .proposeTrainingSchedule:
            TrainingScheduleDraftTool.propose(
                name: call.arguments.scheduleName,
                anchorDate: call.arguments.scheduleAnchorDate,
                slots: call.arguments.scheduleSlots,
                in: context
            )
        case .loadSkill:
            .failure("load_skill 应由 Agent 运行时处理。")
        case .readSessionMedia:
            .failure("历史图片读取由 App 直连的 Agent 运行时执行。", code: "tool_unavailable", retryable: false)
        case .submitFeedback:
            .failure("submit_feedback 应由 Agent 运行时异步处理。")
        case .updateGym:
            updateGym(
                call.arguments,
                mediaKind: mediaKind,
                mediaPath: mediaPath,
                mediaAttachments: mediaAttachments,
                in: context
            )
        case .switchGym:
            switchGym(call.arguments, in: context)
        case .recordPerformanceAnalysis:
            recordPerformanceAnalysis(
                call.arguments,
                sourceTurnID: sourceTurnID,
                in: context
            )
        }
    }

    static func parsedOccurredAt(_ value: String) -> Date? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty,
              normalized.contains("T"),
              normalized.hasSuffix("Z")
              || normalized.dropFirst(10).contains("+")
              || normalized.dropFirst(10).contains("-")
        else {
            return nil
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: normalized)
            ?? ISO8601DateFormatter().date(from: normalized)
    }
}
