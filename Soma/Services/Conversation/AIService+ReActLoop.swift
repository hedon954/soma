import Foundation
import SwiftOpenAI

extension AIService {
    func runAgent(
        text: String,
        images: [Data],
        videos: [AgentVideoInput] = [],
        hasVideo: Bool,
        imageAttachmentCount: Int? = nil,
        videoAttachmentCount: Int? = nil,
        history: [AgentConversationExchange] = [],
        context: String,
        route requestedRoute: AIModelRoute? = nil,
        selectedSkillID: String? = nil,
        selectedShortcutID: String? = nil,
        checkpoint: AgentLoopCheckpoint? = nil,
        configuration: AgentPromptConfiguration? = nil,
        turnID: UUID? = nil,
        historySummary: String? = nil,
        unattachedSessionMediaSummary: String? = nil,
        firstStepDeadlineEnabled: Bool = true,
        sessionMediaLoader: ((AgentToolCall) async throws -> AgentSessionMediaLoadOutcome)? = nil,
        sessionMediaReloader: ((AgentCheckpointInjectedMedia) -> [Data])? = nil,
        onCheckpoint: ((AgentLoopCheckpoint) -> Void)? = nil,
        trace: ((AgentTraceEvent) -> Void)? = nil,
        execute: (AgentToolCall) async throws -> AgentToolResult
    ) async throws -> AgentOutcome {
        let prepared = try await prepareAgentRun(AgentRunPreparationRequest(
            text: text,
            images: images,
            videos: videos,
            hasVideo: hasVideo,
            imageAttachmentCount: imageAttachmentCount,
            videoAttachmentCount: videoAttachmentCount,
            history: history,
            context: context,
            requestedRoute: requestedRoute,
            selectedSkillID: selectedSkillID,
            selectedShortcutID: selectedShortcutID,
            checkpoint: checkpoint,
            configuration: configuration,
            turnID: turnID,
            historySummary: historySummary,
            unattachedSessionMediaSummary: unattachedSessionMediaSummary,
            sessionMediaReloader: sessionMediaReloader
        ))
        let videos = prepared.videos
        let selectedRoute = prepared.selectedRoute
        let provider = selectedRoute.provider
        let model = selectedRoute.model
        let key = prepared.apiKey
        let support = prepared.support
        let historicalImageCount = prepared.historicalImageCount
        var loadedLoopImageCount = prepared.loadedLoopImageCount
        var hasVisualInput = prepared.hasVisualInput
        let userPrompt = prepared.userPrompt
        let traceInput = prepared.traceInput
        var currentModelStep = prepared.currentModelStep
        var toolState = prepared.toolState
        var assistantPassages = prepared.assistantPassages
        var checkpointBatches = prepared.checkpointBatches
        var completedOperationCount = prepared.completedOperationCount
        let clearedHistoryFrames = false
        var requestedFinalAnswerAfterReasoning = false
        let maxSteps = prepared.maxSteps

        func persistCheckpoint(nextModelStep: Int) {
            var checkpoint = makeAgentCheckpoint(
                completedOperationCount: completedOperationCount,
                assistantPassages: assistantPassages,
                state: toolState,
                nextModelStep: nextModelStep,
                batches: checkpointBatches
            )
            checkpoint.extraConfigJSON = prepared.extraConfigJSON
            checkpoint.initialInput = prepared.modelInput
            checkpoint.route = selectedRoute
            onCheckpoint?(checkpoint)
        }

        func pauseForRecordSaveRetry(batchIndex: Int) throws {
            guard let (pending, error) = checkpointBatches[batchIndex].reopeningRecordSaveFailures(observations: toolState.observations) else { return }
            checkpointBatches[batchIndex] = pending
            persistCheckpoint(nextModelStep: pending.modelStep)
            throw error
        }

        func executeToolBatch(at batchIndex: Int, modelStep: Int) async throws {
            let startIndex = checkpointBatches[batchIndex].completedResults.count
            for callIndex in startIndex ..< checkpointBatches[batchIndex].calls.count {
                try Task.checkCancellation()
                guard completedOperationCount < maxSteps else {
                    throw ReActAgentError.stepLimit(maxSteps: maxSteps)
                }
                let operationStep = completedOperationCount + 1
                let checkpointCall = checkpointBatches[batchIndex].calls[callIndex]
                let result = try await applyResolvedToolCall(
                    native: checkpointCall.native,
                    call: checkpointCall.action,
                    preflightResult: checkpointCall.preflightResult,
                    step: operationStep,
                    state: &toolState,
                    sessionMediaLoader: sessionMediaLoader,
                    execute: execute,
                    trace: trace
                )
                checkpointBatches[batchIndex].completedResults.append(
                    AgentCheckpointToolResult(step: operationStep, call: checkpointCall, result: result)
                )
                completedOperationCount = operationStep
                if checkpointBatches[batchIndex].isComplete {
                    let injectedCount = flushInjectedBatchMedia(into: &toolState, batch: &checkpointBatches[batchIndex])
                    if injectedCount > 0 {
                        loadedLoopImageCount += injectedCount
                        hasVisualInput = true
                    }
                }
                let nextStep = checkpointBatches[batchIndex].isComplete ? modelStep + 1 : modelStep
                persistCheckpoint(nextModelStep: nextStep)
            }
            try pauseForRecordSaveRetry(batchIndex: batchIndex)
        }

        persistCheckpoint(nextModelStep: currentModelStep)
        do {
            if let pendingBatchIndex = checkpointBatches.indices.last,
               !checkpointBatches[pendingBatchIndex].isComplete
            {
                let pendingModelStep = checkpointBatches[pendingBatchIndex].modelStep
                try await executeToolBatch(at: pendingBatchIndex, modelStep: pendingModelStep)
                currentModelStep = pendingModelStep + 1
            }

            if let outcome = try completeQuestionIfNeeded(observations: toolState.observations, trace: trace) {
                return outcome
            }
            guard currentModelStep <= maxSteps,
                  completedOperationCount < maxSteps
            else {
                throw ReActAgentError.stepLimit(maxSteps: maxSteps)
            }
            while currentModelStep <= maxSteps, completedOperationCount < maxSteps {
                try Task.checkCancellation()
                let operationStep = completedOperationCount + 1
                let modelSpanID = UUID()
                let textItemID = UUID()
                let reasoningItemID = UUID()
                let modelStartedAt = Date()
                let effectiveHistoricalImageCount = historicalImageCount + loadedLoopImageCount
                let stepStart = AgentModelStepStart(
                    spanID: modelSpanID,
                    operationStep: operationStep,
                    modelStep: currentModelStep,
                    startedAt: modelStartedAt,
                    traceInput: traceInput,
                    route: selectedRoute,
                    historyExchangeCount: history.count,
                    historicalImageCount: effectiveHistoricalImageCount,
                    directVideoCount: videos.count,
                    mediaMode: initialMediaMode(
                        images: images,
                        videos: videos,
                        hasVideo: hasVideo,
                        historicalImageCount: effectiveHistoricalImageCount
                    ),
                    messageCount: toolState.messages.count,
                    exposedToolNames: toolState.exposedToolNames,
                    selectedSkillID: selectedSkillID,
                    selectedShortcutID: selectedShortcutID,
                    thinkingEnabled: AIThinkingExtraConfig.isEnabled(
                        effectiveExtraConfig(
                            baseURL: selectedRoute.baseURL,
                            model: selectedRoute.model
                        )
                    )
                )

                let streamedStep = try await executeAgentModelStep(
                    messages: &toolState.messages,
                    request: AgentModelStepExecutionRequest(
                        start: stepStart,
                        stream: AgentStreamStepRequest(
                            tools: toolState.tools,
                            model: model,
                            provider: provider,
                            images: images,
                            videos: videos,
                            hasVideo: hasVideo,
                            historicalImageCount: effectiveHistoricalImageCount,
                            step: currentModelStep,
                            route: selectedRoute,
                            apiKey: key,
                            userPrompt: userPrompt,
                            textItemID: textItemID,
                            extraConfigJSON: prepared.extraConfigJSON,
                            reasoningItemID: reasoningItemID,
                            assistantReasoningByMessageIndex: toolState
                                .assistantReasoningByMessageIndex,
                            enforceFirstStepDeadline: firstStepDeadlineEnabled
                                && currentModelStep == 1
                        ),
                        history: history,
                        checkpointWasProvided: checkpoint != nil,
                        clearedHistoryFrames: clearedHistoryFrames,
                        historicalImageCount: effectiveHistoricalImageCount,
                        hasVisualInput: hasVisualInput,
                        multimodalSupport: support
                    ),
                    trace: trace
                )
                let visiblePassage = streamedStep.visiblePassage
                let reasoning = streamedStep.reasoning
                let orderedDeltas = streamedStep.toolCalls

                if !visiblePassage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    assistantPassages.append(visiblePassage)
                }

                guard !orderedDeltas.isEmpty else {
                    if visiblePassage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       !reasoning.isEmpty
                    {
                        guard !requestedFinalAnswerAfterReasoning,
                              currentModelStep < maxSteps
                        else {
                            throw ReActAgentError.emptyResponse
                        }
                        requestedFinalAnswerAfterReasoning = true
                        let assistantMessageIndex = toolState.messages.count
                        toolState.messages.append(ChatCompletionParameters.Message(
                            role: .assistant,
                            content: .text("")
                        ))
                        toolState.assistantReasoningByMessageIndex[
                            assistantMessageIndex
                        ] = reasoning
                        checkpointBatches.append(AgentCheckpointToolBatch(
                            modelStep: currentModelStep,
                            modelOperationStep: operationStep,
                            passage: "",
                            reasoning: reasoning,
                            calls: [],
                            completedResults: []
                        ))
                        completedOperationCount = operationStep
                        toolState.messages.append(ChatCompletionParameters.Message(
                            role: .user,
                            content: .text(AgentFinalAnswerRecoveryPrompt.text)
                        ))
                        currentModelStep += 1
                        persistCheckpoint(nextModelStep: currentModelStep)
                        continue
                    }
                    return try completeAgentRun(
                        passage: visiblePassage,
                        assistantPassages: assistantPassages,
                        observations: toolState.observations,
                        trace: trace
                    )
                }

                let resolvedCalls = try orderedDeltas.enumerated().map { position, accumulator in
                    try accumulator.prepared(
                        fallbackID: "soma_call_\(currentModelStep)_\(position)"
                    )
                }
                let assistantMessageIndex = toolState.messages.count
                toolState.messages.append(ChatCompletionParameters.Message(
                    role: .assistant,
                    content: .text(visiblePassage),
                    toolCalls: resolvedCalls.map(\.native)
                ))
                if !reasoning.isEmpty {
                    toolState.assistantReasoningByMessageIndex[assistantMessageIndex] = reasoning
                }

                let checkpointCalls = resolvedCalls.map { resolved in
                    AgentCheckpointToolCall(
                        id: resolved.native.id ?? UUID().uuidString,
                        argumentsJSON: resolved.native.function.arguments,
                        action: resolved.local,
                        preflightResult: resolved.preflightResult
                    )
                }
                checkpointBatches.append(AgentCheckpointToolBatch(
                    modelStep: currentModelStep,
                    modelOperationStep: operationStep,
                    passage: visiblePassage,
                    reasoning: reasoning.nilIfEmpty,
                    calls: checkpointCalls,
                    completedResults: []
                ))
                completedOperationCount = operationStep
                persistCheckpoint(nextModelStep: currentModelStep)

                let batchIndex = checkpointBatches.count - 1
                try await executeToolBatch(at: batchIndex, modelStep: currentModelStep)
                if let outcome = try completeQuestionIfNeeded(observations: toolState.observations, trace: trace) {
                    return outcome
                }
                currentModelStep += 1
            }
            throw ReActAgentError.stepLimit(maxSteps: maxSteps)
        } catch {
            projectAgentRunFailure(error, trace: trace)
            throw error
        }
    }

    private func projectAgentRunFailure(
        _ error: Error,
        trace: ((AgentTraceEvent) -> Void)?
    ) {
        let failedAt = Date()
        let cancelled = error is CancellationError
        let reason = agentErrorDescription(error)
        trace?(.span(AgentTraceSpan(
            kind: .output,
            title: cancelled ? "执行取消" : "执行失败",
            status: cancelled ? .cancelled : .failed,
            startedAt: failedAt,
            endedAt: failedAt,
            errorMessage: reason
        )))
        trace?(.failed(
            message: reason,
            cancelled: cancelled,
            at: failedAt
        ))
    }

    func applyResolvedToolCall(
        native: ToolCall,
        call: AgentToolCall,
        preflightResult: AgentToolResult? = nil,
        step: Int,
        state: inout AgentToolLoopState,
        sessionMediaLoader: ((AgentToolCall) async throws -> AgentSessionMediaLoadOutcome)? = nil,
        execute: (AgentToolCall) async throws -> AgentToolResult,
        trace: ((AgentTraceEvent) -> Void)?
    ) async throws -> AgentToolResult {
        try Task.checkCancellation()
        let spanID = UUID()
        let operationID = native.id ?? spanID.uuidString.lowercased()
        let startedAt = Date()
        let skill = call.arguments.skillID.flatMap {
            AgentSkillRegistry.descriptor(id: $0, defaults: defaults)
        }
        let traceInput = preflightResult == nil
            ? AgentTraceText.json(call)
            : native.function.arguments
        trace?(.span(AgentTraceSpan(
            id: spanID,
            step: step,
            kind: call.name == .loadSkill ? .skill : .tool,
            title: skill?.title ?? call.name.displayTitle,
            status: .running,
            operationID: operationID,
            phase: .preparing,
            startedAt: startedAt,
            endedAt: startedAt,
            input: traceInput
        )))

        let runningAt = Date()
        trace?(.span(AgentTraceSpan(
            id: spanID,
            step: step,
            kind: call.name == .loadSkill ? .skill : .tool,
            title: skill?.title ?? call.name.displayTitle,
            status: .running,
            operationID: operationID,
            phase: .running,
            startedAt: startedAt,
            endedAt: runningAt,
            input: traceInput
        )))

        let result: AgentToolResult
        let wasDeduplicated: Bool
        let mutationSignature = call.name.isMutation ? call.signature : nil
        do {
            if let preflightResult {
                result = preflightResult
                wasDeduplicated = false
            } else if call.name == .askUserQuestions {
                result = AgentUserQuestionsTool.result(
                    questions: call.arguments.questions,
                    allowedNames: Set(state.exposedToolNames),
                    requiresSelection: ScheduleDraftAnswerText.requiresSelection(
                        userText: state.sourceText
                    )
                )
                wasDeduplicated = false
            } else if call.name == .proposeTrainingSchedule {
                result = try await execute(call)
                wasDeduplicated = false
            } else if call.name == .getDailyEnergy || call.name == .webSearch {
                if state.exposedToolNames.contains(call.name.rawValue) {
                    result = try await execute(call)
                } else {
                    result = .failure(call.name == .webSearch ? "本轮未开放联网搜索，请用已有知识继续。" : "本轮未开放日账读取。", code: "tool_unavailable", retryable: false)
                }
                wasDeduplicated = false
            } else if call.name == .readSessionMedia {
                if state.exposedToolNames.contains(call.name.rawValue), let sessionMediaLoader {
                    let loaded = try await sessionMediaLoader(call)
                    result = loaded.result
                    if loaded.result.ok, !loaded.images.isEmpty {
                        state.pendingBatchMedia.append(loaded)
                    }
                } else {
                    result = .failure("本轮未开放历史图片读取。", code: "tool_unavailable", retryable: false)
                }
                wasDeduplicated = false
            } else if let mutationSignature,
                      state.executedMutations.contains(mutationSignature)
            {
                result = .success("相同写入操作已经执行，本次重复调用已忽略。")
                wasDeduplicated = true
            } else if !call.name.isMutation,
                      call.name != .loadSkill,
                      let prior = state.executedReads[call.signature]
            {
                result = .success("已查过相同只读调用，复用结果：\n\(prior.observation)")
                wasDeduplicated = true
            } else if call.name == .loadSkill {
                result = loadSkill(call, snapshots: state.skillSnapshots)
                wasDeduplicated = false
            } else {
                result = try await execute(call)
                wasDeduplicated = false
                if let mutationSignature {
                    if result.ok {
                        state.executedMutations.insert(mutationSignature)
                    }
                } else {
                    state.executedReads[call.signature] = result
                }
            }
        } catch {
            let endedAt = Date()
            AgentDiagnostics.toolFinished(
                name: call.name.rawValue,
                step: step,
                status: error is CancellationError ? "cancelled" : "failed",
                startedAt: startedAt,
                endedAt: endedAt,
                deduplicated: false,
                detail: agentErrorDescription(error)
            )
            trace?(.span(AgentTraceSpan(
                id: spanID,
                step: step,
                kind: call.name == .loadSkill ? .skill : .tool,
                title: skill?.title ?? call.name.displayTitle,
                status: error is CancellationError ? .cancelled : .failed,
                operationID: operationID,
                phase: error is CancellationError ? .cancelled : .failed,
                startedAt: startedAt,
                endedAt: endedAt,
                input: traceInput,
                metadata: AgentTraceText.jsonObject([
                    "tool_call_id": native.id ?? ""
                ]),
                errorMessage: agentErrorDescription(error)
            )))
            throw error
        }

        let endedAt = Date()
        AgentDiagnostics.toolFinished(
            name: call.name.rawValue,
            step: step,
            status: result.ok ? "succeeded" : "failed",
            startedAt: startedAt,
            endedAt: endedAt,
            deduplicated: wasDeduplicated,
            detail: result.ok ? nil : result.observation
        )
        let spanKind: AgentTraceSpanKind = call.name == .loadSkill
            ? .skill
            : .tool
        let traceMetadata = AgentTraceText.jsonObject([
            "tool_call_id": native.id ?? "",
            "deduplicated": wasDeduplicated,
            "skill_id": call.arguments.skillID.map { $0 as Any } ?? NSNull(),
            "skill_customized": skill.map { !$0.isBuiltIn as Any } ?? NSNull(),
            "record_type": result.recordType
                .map { $0.rawValue as Any } ?? NSNull()
        ])
        let persistedResult = result.forPersistence(of: call.name)
        let completedSpan = AgentTraceSpan(
            id: spanID,
            step: step,
            kind: spanKind,
            title: skill?.title ?? call.name.displayTitle,
            status: result.ok ? .succeeded : .failed,
            operationID: operationID,
            phase: result.ok ? .completed : .failed,
            startedAt: startedAt,
            endedAt: endedAt,
            input: traceInput,
            output: AgentTraceText.json(persistedResult),
            metadata: traceMetadata,
            errorMessage: result.ok ? nil : result.observation
        )
        trace?(.span(completedSpan))
        state.observations.append(AgentObservation(step: step, action: call, result: persistedResult))
        state.messages.append(ChatCompletionParameters.Message(
            role: .tool,
            content: .text(AgentTraceText.json(result)),
            toolCallID: native.id
        ))
        return result
    }

    @discardableResult
    func restoreCheckpointBatches(
        _ batches: [AgentCheckpointToolBatch],
        state: inout AgentToolLoopState,
        sessionMediaReloader: ((AgentCheckpointInjectedMedia) -> [Data])? = nil
    ) -> Int {
        var restoredImages = 0
        for batch in batches {
            let assistantMessageIndex = state.messages.count
            state.messages.append(ChatCompletionParameters.Message(
                role: .assistant,
                content: .text(batch.passage),
                toolCalls: batch.calls.map(\.native)
            ))
            if let reasoning = batch.reasoning, !reasoning.isEmpty {
                state.assistantReasoningByMessageIndex[assistantMessageIndex] = reasoning
            }
            if batch.calls.isEmpty, batch.reasoning?.isEmpty == false {
                state.messages.append(ChatCompletionParameters.Message(
                    role: .user,
                    content: .text(AgentFinalAnswerRecoveryPrompt.text)
                ))
            }
            for completed in batch.completedResults {
                let call = completed.call.action
                let result = completed.result
                state.observations.append(AgentObservation(
                    step: completed.step,
                    action: call,
                    result: result
                ))
                if call.name.isMutation {
                    if result.ok {
                        state.executedMutations.insert(call.signature)
                    }
                } else if ![.loadSkill, .readSessionMedia, .webSearch].contains(call.name) {
                    state.executedReads[call.signature] = result
                }
                state.messages.append(ChatCompletionParameters.Message(
                    role: .tool,
                    content: .text(AgentTraceText.json(result)),
                    toolCallID: completed.call.id
                ))
            }
            if let injected = batch.injectedMedia, !injected.isEmpty, let sessionMediaReloader {
                let images = injected.flatMap { sessionMediaReloader($0) }
                if !images.isEmpty {
                    let caption = injected.map(\.caption).joined(separator: "\n")
                    state.messages.append(ChatCompletionParameters.Message(
                        role: .user,
                        content: agentUserContent(
                            prompt: caption,
                            images: images,
                            maximumImageCount: images.count
                        )
                    ))
                    restoredImages += images.count
                }
            }
        }
        return restoredImages
    }

    private func flushInjectedBatchMedia(
        into state: inout AgentToolLoopState,
        batch: inout AgentCheckpointToolBatch
    ) -> Int {
        let pending = state.pendingBatchMedia
        guard !pending.isEmpty else { return 0 }
        state.pendingBatchMedia = []
        let images = pending.flatMap(\.images)
        guard !images.isEmpty else { return 0 }
        let caption = pending.map(\.caption).joined(separator: "\n")
        state.messages.append(ChatCompletionParameters.Message(
            role: .user,
            content: agentUserContent(
                prompt: caption,
                images: images,
                maximumImageCount: images.count
            )
        ))
        let metadata = pending.compactMap { item -> AgentCheckpointInjectedMedia? in
            guard let turnID = item.turnID, !item.imageIndices.isEmpty else { return nil }
            return AgentCheckpointInjectedMedia(
                turnID: turnID,
                imageIndices: item.imageIndices,
                caption: item.caption
            )
        }
        if !metadata.isEmpty {
            batch.injectedMedia = (batch.injectedMedia ?? []) + metadata
        }
        return images.count
    }

    func agentUserContent(
        prompt: String,
        images: [Data],
        maximumImageCount: Int
    ) -> ChatCompletionParameters.Message.ContentType {
        guard !images.isEmpty else {
            return .text(prompt)
        }
        var parts: [ChatCompletionParameters.Message.ContentType.MessageContent] = [.text(prompt)]
        for image in images.prefix(maximumImageCount) {
            guard let url = URL(string: "data:image/jpeg;base64,\(image.base64EncodedString())") else {
                continue
            }
            parts.append(.imageUrl(.init(url: url, detail: "auto")))
        }
        return .contentArray(parts)
    }

    func compactedCheckpointPrompt(_ checkpoint: AgentLoopCheckpoint) -> String {
        let lines = checkpoint.observations.map { item in
            let status = item.ok ? "成功" : "失败"
            return "- step \(item.step) \(item.toolName)（\(status)）：\(item.observation)"
        }
        return """
        系统续跑摘要（已完成步骤，请勿重复成功写入）：
        \(lines.joined(separator: "\n"))
        """
    }

    func loadSkill(_ call: AgentToolCall, snapshots: [AgentModelSkillSnapshot]? = nil) -> AgentToolResult {
        guard let skillID = call.arguments.skillID?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !skillID.isEmpty
        else {
            return .failure("load_skill 缺少 skill_id。")
        }
        if let snapshots {
            guard let skill = snapshots.first(where: { $0.id == skillID }) else {
                return .failure("本轮配置未提供 Skill：\(skillID)。")
            }
            return .success(skill.content)
        }
        guard let skill = AgentSkillRegistry.descriptor(
            id: skillID,
            defaults: defaults
        ) else {
            let available = AgentSkillRegistry.allDescriptors(defaults: defaults)
                .map(\.id).joined(separator: "、")
            return .failure("未知 Skill：\(skillID)。可用 ID：\(available)。")
        }
        return .success(skill.markdown)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
