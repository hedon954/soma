import Foundation
import Observation
import SwiftData

/// 动作评估的纯确定性计划构造与工具边界（Quadrant 1）。
enum MovementAssessmentPlanner {
    /// ADR 0158：评估 Agent 严格只读主业务库，不曝光任何写训练/饮食/身体 Tool。
    static let allowedReadOnlyTools: [AgentToolName] = [
        .searchExercises,
        .listWorkouts,
        .getWorkout,
        .getTrainingSummary,
        .loadSkill
    ]

    static func initialPlanSteps(
        exerciseName: String,
        primaryMuscles: [String],
        coachingNotes: String,
        recentWorkoutSummaries: [String]
    ) -> [MovementAssessmentStep] {
        let muscleText = primaryMuscles.isEmpty
            ? "参考通用标准轨迹与核心稳定"
            : "主练：\(MuscleGroupMapping.displayNames(primaryMuscles).joined(separator: "、"))"
        let angleHint = filmingAngleHint(for: primaryMuscles)
        let cueDetail = coachingNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "\(muscleText)；建议机位：\(angleHint)"
            : "\(muscleText)；建议机位：\(angleHint)"
        let baselineDetail = recentWorkoutSummaries.isEmpty
            ? "暂无该动作近期训练记录，将直接基于本次视频建立技术基准"
            : "已读取最近 \(recentWorkoutSummaries.count) 次记录：\(recentWorkoutSummaries.prefix(2).joined(separator: "；"))"

        return [
            MovementAssessmentStep(
                id: "cues_and_angle",
                order: 1,
                title: "明确动作要点与拍摄机位",
                status: .completed,
                detail: cueDetail
            ),
            MovementAssessmentStep(
                id: "history_baseline",
                order: 2,
                title: "读取近期可比训练基准",
                status: .completed,
                detail: baselineDetail
            ),
            MovementAssessmentStep(
                id: "upload_video",
                order: 3,
                title: "上传本组训练视频",
                status: .running,
                detail: "请先在下方确认机位或直接发送一段完整训练视频（\(exerciseName)）"
            ),
            MovementAssessmentStep(
                id: "phase_analysis",
                order: 4,
                title: "分阶段拆解动作与时序证据",
                status: .pending,
                detail: "提交视频后将在后台独立轨道异步分析，不阻塞主聊天"
            ),
            MovementAssessmentStep(
                id: "actionable_summary",
                order: 5,
                title: "汇总核心纠正动作与下一次建议",
                status: .pending,
                detail: "完成后支持继续追问或补拍第二组视频直接对比"
            )
        ]
    }

    static func filmingAngleHint(for primaryMuscles: [String]) -> String {
        let resolved = MuscleGroupMapping.resolve(primaryMuscles)
        if !resolved.isDisjoint(with: [.quadriceps, .hamstring, .gluteal]) {
            return "侧前方 45° 全身入镜（看清髋/膝/踝轨迹与脊柱中立）"
        }
        if !resolved.isDisjoint(with: [.upperBack, .trapezius, .lowerBack]) {
            return "侧后方 45° 入镜（看清肩胛后缩、肘部走向与躯干稳定）"
        }
        if !resolved.isDisjoint(with: [.chest, .frontDeltoids, .triceps]) {
            return "侧面或斜前 45° 入镜（看清杠铃/哑铃落点、手腕与肘角）"
        }
        return "斜侧 45° 固定机位，完整拍到起始、最低/最高点与锁定阶段"
    }

    static func openingCoachMessage(
        exerciseName: String,
        primaryMuscles: [String],
        coachingNotes: String,
        recentWorkoutSummaries: [String]
    ) -> String {
        var lines: [String] = [
            "已为「\(exerciseName)」准备好独立动作评估空间。你可以先在这里问拍摄机位或热身准备，也可以直接点左下角 `+` 发送一段本组视频。",
            "",
            "## 拍摄与观察要点",
            "- 建议机位：\(filmingAngleHint(for: primaryMuscles))"
        ]
        if !primaryMuscles.isEmpty {
            lines.append("- 目标主练肌群：\(MuscleGroupMapping.displayNames(primaryMuscles).joined(separator: "、"))")
        }
        let notes = coachingNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty {
            lines.append("- 动作库要点：\(notes)")
        }
        if !recentWorkoutSummaries.isEmpty {
            lines.append("- 近期基准：\(recentWorkoutSummaries.prefix(3).joined(separator: "；"))")
        } else {
            lines.append("- 近期基准：暂无该动作历史记录，将直接按本次实拍建立技术基线")
        }
        lines.append("")
        lines.append("视频发出后我会转入后台异步分析，你可以随时切回主聊天继续记餐或聊天，主会话里的概览卡会自动原位刷新进度。")
        return lines.joined(separator: "\n")
    }
}

/// 动作评估异步工作流编排器（ADR 0158）：
/// 持有独立 `.workflow` 轨道任务，与主 `.chat` 轨道并发运行且互不阻塞。
@MainActor
@Observable
final class MovementAssessmentRunner {
    private(set) var activeAssessmentID: UUID?
    private(set) var isRunningWorkflow = false

    @ObservationIgnored
    private var workflowTask: Task<Void, Never>?

    @discardableResult
    func startAssessment(
        exercise: ExerciseDefinition?,
        exerciseName: String,
        dataSpace: DataSpace,
        originSession: ConversationSession?,
        in context: ModelContext,
        now: Date = .now
    ) throws -> MovementAssessment {
        let resolvedName = exercise?.canonicalName ?? exerciseName
        let recentSummaries = recentComparableWorkouts(
            exerciseID: exercise?.id,
            exerciseName: resolvedName,
            in: context
        )
        let primaryMuscles = exercise?.primaryMuscles ?? []
        let coachingNotes = exercise?.coachingNotes ?? ""

        let childSession = ConversationSession(
            startedAt: now,
            updatedAt: now,
            title: "动作评估 · \(resolvedName)",
            kind: .workflow
        )
        context.insert(childSession)

        let steps = MovementAssessmentPlanner.initialPlanSteps(
            exerciseName: resolvedName,
            primaryMuscles: primaryMuscles,
            coachingNotes: coachingNotes,
            recentWorkoutSummaries: recentSummaries
        )
        let assessment = MovementAssessment(
            dataSpace: dataSpace,
            exerciseID: exercise?.id,
            exerciseName: resolvedName,
            childSessionID: childSession.id,
            originSessionID: originSession?.id,
            status: .waitingForVideo,
            planSteps: steps,
            latestSummaryText: "动作要点与近期基准已就绪，等待上传本组视频",
            skillIDs: [AgentSkill.movementAnalysis.rawValue],
            createdAt: now,
            updatedAt: now
        )
        context.insert(assessment)

        // Initial stage-1 guidance message inside the dedicated sub-session.
        let openingText = MovementAssessmentPlanner.openingCoachMessage(
            exerciseName: resolvedName,
            primaryMuscles: primaryMuscles,
            coachingNotes: coachingNotes,
            recentWorkoutSummaries: recentSummaries
        )
        let openingMessage = CoachMessage(
            date: now,
            sessionID: childSession.id,
            isFromCoach: true,
            text: openingText,
            agentStatus: .succeeded
        )
        context.insert(openingMessage)

        // Anchor a single persistent overview card in the main .coach session.
        if let originSession {
            let overview = CoachMessage(
                date: now,
                sessionID: originSession.id,
                isFromCoach: true,
                text: ""
            )
            overview.systemEvent = .movementAssessmentOverview(
                MovementAssessmentOverviewRef(assessmentID: assessment.id)
            )
            context.insert(overview)
            assessment.originMessageID = overview.id
            originSession.updatedAt = max(originSession.updatedAt, now)
        }

        try context.save()
        return assessment
    }

    func sendSubSessionMessage(
        text: String,
        attachments: [MediaAttachmentReference],
        assessment: MovementAssessment,
        ai: AIService,
        in context: ModelContext
    ) {
        guard !isRunningWorkflow else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return }

        let now = Date()
        let turnID = UUID()
        let hasVideo = attachments.contains { $0.kind == .video }
        let userText = trimmed.isEmpty ? (hasVideo ? "请评估这段训练动作视频。" : "请看这张照片。") : trimmed

        let userMessage = CoachMessage(
            date: now,
            sessionID: assessment.childSessionID,
            isFromCoach: false,
            text: userText,
            mediaKind: attachments.first?.kind ?? .none,
            mediaPath: attachments.first?.path,
            mediaAttachments: attachments,
            turnID: turnID
        )
        let job = AgentJob(
            turnID: turnID,
            sessionID: assessment.childSessionID,
            userMessageID: userMessage.id,
            dataSpace: assessment.dataSpace,
            backend: .local,
            lane: .workflow,
            state: .queued,
            userText: userText,
            mediaAttachments: attachments,
            contextSnapshot: AgentJobContextSnapshot(
                structuredContext: assessmentContextText(for: assessment, in: context),
                includeLocation: false
            ),
            selectedSkillID: AgentSkill.movementAnalysis.rawValue,
            createdAt: now
        )
        do {
            try AgentJobStore.enqueue(job, userMessage: userMessage, in: context, at: now)
        } catch {
            return
        }

        if hasVideo {
            markAnalyzing(assessment, now: now)
            try? context.save()
        }

        let assessmentID = assessment.id
        let jobID = job.id
        let container = context.container
        activeAssessmentID = assessmentID
        isRunningWorkflow = true

        workflowTask = Task { @MainActor in
            await executeWorkflowJob(
                jobID: jobID,
                assessmentID: assessmentID,
                hasVideo: hasVideo,
                ai: ai,
                container: container
            )
            self.isRunningWorkflow = false
            self.activeAssessmentID = nil
        }
    }

    func retryFailedAssessment(
        _ assessment: MovementAssessment,
        ai: AIService,
        in context: ModelContext
    ) {
        guard !isRunningWorkflow else { return }
        let childID = assessment.childSessionID
        var descriptor = FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.sessionID == childID && !$0.isFromCoach },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let lastUser = try? context.fetch(descriptor).first else { return }
        sendSubSessionMessage(
            text: lastUser.text,
            attachments: lastUser.mediaAttachments,
            assessment: assessment,
            ai: ai,
            in: context
        )
    }

    func deleteAssessment(
        _ assessment: MovementAssessment,
        in context: ModelContext
    ) throws {
        if activeAssessmentID == assessment.id {
            workflowTask?.cancel()
            isRunningWorkflow = false
            activeAssessmentID = nil
        }
        let childSessionID = assessment.childSessionID
        let childMessages = (try? context.fetch(FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.sessionID == childSessionID }
        ))) ?? []
        for message in childMessages {
            context.delete(message)
        }
        let childJobs = (try? context.fetch(FetchDescriptor<AgentJob>(
            predicate: #Predicate { $0.sessionID == childSessionID }
        ))) ?? []
        for job in childJobs {
            let jobID = job.id
            let events = (try? context.fetch(FetchDescriptor<PersistentAgentEvent>(
                predicate: #Predicate { $0.jobID == jobID }
            ))) ?? []
            for event in events {
                context.delete(event)
            }
            context.delete(job)
        }
        let sessions = (try? context.fetch(FetchDescriptor<ConversationSession>(
            predicate: #Predicate { $0.id == childSessionID }
        ))) ?? []
        for session in sessions {
            context.delete(session)
        }
        context.delete(assessment)
        try context.save()
    }

    private func executeWorkflowJob(
        jobID: UUID,
        assessmentID: UUID,
        hasVideo: Bool,
        ai: AIService,
        container: ModelContainer
    ) async {
        let context = container.mainContext
        guard let job = fetchJob(id: jobID, in: context),
              let assessment = fetchAssessment(id: assessmentID, in: context)
        else { return }

        do {
            try AgentJobStore.claim(job, owner: "workflow-runner", in: context)
        } catch {
            return
        }

        let responseMessage = job.responseMessageID.flatMap { fetchMessage(id: $0, in: context) }
        let history = subSessionHistory(
            sessionID: assessment.childSessionID,
            excludingTurnID: job.turnID,
            in: context
        )
        let media = loadMediaInputs(from: job.mediaAttachments)
        let configuration = try? AgentPromptConfiguration.capture(
            defaults: .standard,
            selectedSkillID: AgentSkill.movementAnalysis.rawValue,
            selectedShortcutID: nil,
            scene: .coach,
            overrideTools: MovementAssessmentPlanner.allowedReadOnlyTools
        )

        do {
            let outcome = try await ai.runAgent(
                text: job.userText,
                images: media.images,
                videos: media.videos,
                hasVideo: !media.videos.isEmpty,
                history: history,
                context: job.contextSnapshot?.structuredContext ?? "",
                selectedSkillID: AgentSkill.movementAnalysis.rawValue,
                configuration: configuration,
                turnID: job.turnID,
                trace: { event in
                    responseMessage?.applyAgentEvent(event)
                },
                execute: { call in
                    guard MovementAssessmentPlanner.allowedReadOnlyTools.contains(call.name) else {
                        return .failure("动作评估工作流仅允许只读查询，不能修改主业务记录。", code: "tool_forbidden")
                    }
                    return ConversationRecorder.executeAgentTool(
                        call,
                        sourceText: job.userText,
                        sourceDate: job.defaultOccurredAt ?? .now,
                        sourceSessionID: assessment.childSessionID,
                        sourceTurnID: job.turnID,
                        mediaKind: .none,
                        mediaPath: nil,
                        in: context
                    )
                }
            )
            let answer = outcome.finalAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
            responseMessage?.text = answer
            responseMessage?.agentStatus = .succeeded
            responseMessage?.applyAgentEvent(AgentTraceEvent.completed(answer: answer, at: .now))

            try? job.transition(to: .succeeded, at: .now)
            job.completedAt = .now
            job.responseTextSnapshot = answer
            _ = try? AgentJobStore.append(
                kind: .completed,
                payload: .init(text: answer),
                to: job,
                in: context
            )

            if hasVideo || assessment.status == .analyzing || assessment.status == .completed {
                markCompleted(assessment, answer: answer, now: .now)
            } else {
                assessment.updatedAt = .now
            }
            try? context.save()
        } catch {
            let message = AppErrorMessage.message(for: error, operation: .model)
            responseMessage?.agentStatus = .failed
            responseMessage?.applyAgentEvent(AgentTraceEvent.failed(message: message, cancelled: false, at: .now))
            try? job.transition(to: .failed, at: .now)
            job.lastError = message
            _ = try? AgentJobStore.append(
                kind: .failed,
                payload: .init(message: message),
                to: job,
                in: context
            )
            if hasVideo || assessment.status == .analyzing {
                markFailed(assessment, message: message, now: .now)
            } else {
                assessment.updatedAt = .now
            }
            try? context.save()
        }
    }

    private func markAnalyzing(_ assessment: MovementAssessment, now: Date) {
        var steps = assessment.planSteps
        for idx in steps.indices {
            if steps[idx].id == "upload_video" {
                steps[idx].status = .completed
                steps[idx].detail = "已收到训练视频"
            } else if steps[idx].id == "phase_analysis" {
                steps[idx].status = .running
                steps[idx].detail = "正在后台异步拆解动作阶段与力线…"
            } else if steps[idx].id == "actionable_summary" {
                steps[idx].status = .pending
            }
        }
        assessment.planSteps = steps
        assessment.status = .analyzing
        assessment.latestSummaryText = "视频已提交，后台正在分阶段拆解动作…"
        assessment.updatedAt = now
    }

    private func markCompleted(_ assessment: MovementAssessment, answer: String, now: Date) {
        var steps = assessment.planSteps
        for idx in steps.indices {
            if steps[idx].id == "upload_video" {
                steps[idx].status = .completed
            } else if steps[idx].id == "phase_analysis" {
                steps[idx].status = .completed
                steps[idx].detail = "已完成视频时序与动作轨迹拆解"
            } else if steps[idx].id == "actionable_summary" {
                steps[idx].status = .completed
                steps[idx].detail = "已输出纠正动作与下一次建议（可继续追问或补拍对比）"
            }
        }
        assessment.planSteps = steps
        assessment.status = .completed
        let compact = answer
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        assessment.latestSummaryText = compact.isEmpty ? "动作评估已完成，点此查看完整报告" : String(compact.prefix(96))
        assessment.updatedAt = now
    }

    private func markFailed(_ assessment: MovementAssessment, message: String, now: Date) {
        var steps = assessment.planSteps
        for idx in steps.indices where steps[idx].id == "phase_analysis" {
            steps[idx].status = .failed
            steps[idx].detail = message
        }
        assessment.planSteps = steps
        assessment.status = .failed
        assessment.latestSummaryText = "分析中断：\(message)（已保留视频与已完成步骤，点此重试）"
        assessment.updatedAt = now
    }

    private func recentComparableWorkouts(
        exerciseID: UUID?,
        exerciseName: String,
        in context: ModelContext
    ) -> [String] {
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.dailyActivityData == nil },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 80
        let rows = ((try? context.fetch(descriptor)) ?? []).filter { workout in
            guard !workout.isDailyActivity else { return false }
            if let exerciseID, workout.exerciseID == exerciseID {
                return true
            }
            return workout.exercise == exerciseName
        }
        return rows.prefix(6).map { ConversationRecorder.workoutSummary($0) }
    }

    private func assessmentContextText(
        for assessment: MovementAssessment,
        in context: ModelContext
    ) -> String {
        let recent = recentComparableWorkouts(
            exerciseID: assessment.exerciseID,
            exerciseName: assessment.exerciseName,
            in: context
        )
        var lines = [
            "当前处于独立动作评估子会话（只读主业务库，不写入训练/饮食记录）。",
            "目标动作：\(assessment.exerciseName)",
            "当前评估阶段：\(assessment.status.displayLabel)"
        ]
        if !recent.isEmpty {
            lines.append("近期可比训练记录：\(recent.joined(separator: "；"))")
        }
        return lines.joined(separator: "\n")
    }

    private func subSessionHistory(
        sessionID: UUID,
        excludingTurnID: UUID,
        in context: ModelContext
    ) -> [AgentConversationExchange] {
        let messages = (try? context.fetch(FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.sessionID == sessionID },
            sortBy: [SortDescriptor(\.date)]
        ))) ?? []
        var exchanges: [AgentConversationExchange] = []
        var pendingUser: CoachMessage?
        for message in messages {
            if message.turnID == excludingTurnID {
                continue
            }
            if !message.isFromCoach {
                pendingUser = message
            } else if let user = pendingUser {
                exchanges.append(AgentConversationExchange(
                    turnID: user.turnID ?? user.id,
                    sentAt: user.date,
                    userText: user.text,
                    assistantText: message.text,
                    images: [],
                    imageAttachmentCount: 0,
                    videoAttachmentCount: 0
                ))
                pendingUser = nil
            }
        }
        return Array(exchanges.suffix(12))
    }

    private func loadMediaInputs(
        from attachments: [MediaAttachmentReference]
    ) -> (images: [Data], videos: [AgentVideoInput]) {
        var images: [Data] = []
        var videos: [AgentVideoInput] = []
        for attachment in attachments {
            guard let url = MediaStore.url(at: attachment.path),
                  let data = try? Data(contentsOf: url)
            else { continue }
            if attachment.kind == .image {
                images.append(data)
            } else if attachment.kind == .video {
                videos.append(AgentVideoInput(data: data, mimeType: "video/mp4"))
            }
        }
        return (images, videos)
    }

    private func fetchJob(id: UUID, in context: ModelContext) -> AgentJob? {
        var descriptor = FetchDescriptor<AgentJob>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func fetchAssessment(id: UUID, in context: ModelContext) -> MovementAssessment? {
        var descriptor = FetchDescriptor<MovementAssessment>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func fetchMessage(id: UUID, in context: ModelContext) -> CoachMessage? {
        var descriptor = FetchDescriptor<CoachMessage>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}
