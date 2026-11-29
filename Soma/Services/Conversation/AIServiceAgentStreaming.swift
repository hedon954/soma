import Foundation
import SwiftOpenAI

/// 一步 LLM 推理开始时需要落到 Trace 与诊断日志的上下文。PRD 033：工具清单是排查
/// "模型说自己没有某个工具" 的关键证据，必须与 Span 一起记录。
struct AgentModelStepStart {
    var spanID: UUID
    var operationStep: Int
    var modelStep: Int
    var startedAt: Date
    var traceInput: String
    var route: AIModelRoute
    var historyExchangeCount: Int
    var historicalImageCount: Int
    var directVideoCount: Int
    var mediaMode: AgentMediaMode
    var messageCount: Int
    var exposedToolNames: [String]
    var selectedSkillID: String?
    var selectedShortcutID: String?
    var thinkingEnabled: Bool?
}

struct AgentStreamStepRequest {
    var tools: [ChatCompletionParameters.Tool]
    var model: String
    var provider: AIProvider
    var images: [Data]
    var videos: [AgentVideoInput]
    var hasVideo: Bool
    var historicalImageCount: Int = 0
    var step: Int
    var route: AIModelRoute
    var apiKey: String
    var userPrompt: String
    var textItemID: UUID
    var extraConfigJSON: String?
    var reasoningItemID: UUID = .init()
    var assistantReasoningByMessageIndex: [Int: String] = [:]
    var enforceFirstStepDeadline: Bool = false
}

struct AgentModelStepExecutionRequest {
    var start: AgentModelStepStart
    var stream: AgentStreamStepRequest
    var history: [AgentConversationExchange]
    var checkpointWasProvided: Bool
    var clearedHistoryFrames: Bool
    var historicalImageCount: Int
    var hasVisualInput: Bool
    var multimodalSupport: MultimodalSupport
}

struct AgentModelStepExecutionResult {
    var visiblePassage: String
    var reasoning: String
    var toolCalls: [AgentStreamingToolCall]
}

extension AIService {
    func executeAgentModelStep(
        messages: inout [ChatCompletionParameters.Message],
        request: AgentModelStepExecutionRequest,
        trace: ((AgentTraceEvent) -> Void)?
    ) async throws -> AgentModelStepExecutionResult {
        announceModelStepStart(request.start, trace: trace)
        let streamed: AgentStreamOutcome
        do {
            streamed = try await consumeAgentStepWithRetry(
                messages: &messages,
                request: request.stream,
                maximumRetryCount: AgentStepRetryPolicy.maximumRetryCount,
                trace: trace
            )
        } catch let StreamingFailure.interrupted(error, passage, reasoning, _) {
            let endedAt = Date()
            let reason = agentErrorDescription(error)
            if !reasoning.isEmpty {
                trace?(.reasoningCompleted(
                    itemID: request.stream.reasoningItemID,
                    text: reasoning,
                    at: endedAt
                ))
            }
            trace?(.span(AgentTraceSpan(
                id: request.start.spanID,
                step: request.start.operationStep,
                kind: .model,
                title: "LLM 推理",
                status: error is CancellationError ? .cancelled : .failed,
                startedAt: request.start.startedAt,
                endedAt: endedAt,
                input: request.start.modelStep == 1
                    ? request.start.traceInput
                    : "继续处理上一轮工具结果。",
                output: passage.isEmpty ? nil : passage,
                errorMessage: reason
            )))
            if request.hasVisualInput,
               request.multimodalSupport == .unknown,
               error is APIError,
               ModelRequestLimitClassifier.kind(
                   for: error,
                   hasHistoricalMedia: request.historicalImageCount > 0
               ) == nil
            {
                throw AIServiceError.multimodalRequestFailed(
                    provider: request.start.route.provider.displayName,
                    model: request.start.route.model,
                    reason: reason
                )
            }
            throw error
        }

        let passage = streamed.passage
        let passageIsInternalDraft = streamed.contentWasProjectedAsReasoning
            || streamed.reasoning.isEmpty
            && AgentInternalDraftClassifier.isLikelyInternalDraft(passage)
        let visiblePassage = passageIsInternalDraft ? "" : passage
        let reasoning = [
            streamed.reasoning,
            passageIsInternalDraft ? passage : ""
        ]
        .filter { !$0.isEmpty }
        .joined(separator: "\n\n")
        let endedAt = Date()
        if passageIsInternalDraft {
            trace?(.assistantTextDiscarded(
                itemID: request.stream.textItemID,
                at: endedAt
            ))
        }
        if !reasoning.isEmpty {
            trace?(.reasoningCompleted(
                itemID: request.stream.reasoningItemID,
                text: reasoning,
                at: endedAt
            ))
        }
        if !visiblePassage.isEmpty {
            trace?(.assistantTextCompleted(
                itemID: request.stream.textItemID,
                at: endedAt
            ))
        }
        trace?(.span(AgentTraceSpan(
            id: request.start.spanID,
            step: request.start.operationStep,
            kind: .model,
            title: "LLM 推理",
            status: .succeeded,
            startedAt: request.start.startedAt,
            endedAt: endedAt,
            input: request.start.modelStep == 1
                ? request.start.traceInput
                : "继续处理上一轮工具结果。",
            output: (visiblePassage.isEmpty ? nil : visiblePassage) ?? (
                streamed.toolCalls.isEmpty
                    ? nil
                    : "生成 \(streamed.toolCalls.count) 个原生 tool_call。"
            ),
            metadata: modelSpanMetadata(
                history: request.history,
                historicalImageCount: request.checkpointWasProvided
                    || request.clearedHistoryFrames
                    ? 0
                    : request.historicalImageCount,
                directVideoCount: streamed.mediaMode == .directVideo ? request.stream.videos.count : 0,
                route: request.start.route,
                streamed: streamed,
                exposedToolNames: request.start.exposedToolNames,
                startedAt: request.start.startedAt,
                endedAt: endedAt
            )
        )))
        return AgentModelStepExecutionResult(
            visiblePassage: visiblePassage,
            reasoning: reasoning,
            toolCalls: streamed.toolCalls
        )
    }

    func consumeAgentStepWithRetry(
        messages: inout [ChatCompletionParameters.Message],
        request: AgentStreamStepRequest,
        maximumRetryCount: Int = 0,
        trace: ((AgentTraceEvent) -> Void)?
    ) async throws -> AgentStreamOutcome {
        var requestAttempt = 0
        var transientRetryCount = 0
        let mediaMode = initialMediaMode(
            images: request.images,
            videos: request.videos,
            hasVideo: request.hasVideo,
            historicalImageCount: request.historicalImageCount
        )
        while true {
            requestAttempt += 1
            do {
                var streamed = try await consumeAgentStream(
                    parameters: ChatCompletionParameters(
                        messages: messages,
                        model: .custom(request.model),
                        store: request.provider == .openAI ? false : nil,
                        toolChoice: request.tools.isEmpty ? nil : .auto,
                        tools: request.tools.isEmpty ? nil : request.tools,
                        parallelToolCalls: request.tools.isEmpty ? nil : true,
                        streamOptions: .init(includeUsage: true)
                    ),
                    videos: request.videos,
                    mediaMode: mediaMode,
                    route: request.route,
                    apiKey: request.apiKey,
                    textItemID: request.textItemID,
                    reasoningItemID: request.reasoningItemID,
                    assistantReasoningByMessageIndex: request.assistantReasoningByMessageIndex,
                    extraConfigJSON: request.extraConfigJSON,
                    enforceFirstDelta: request.enforceFirstStepDeadline,
                    trace: trace
                )
                streamed.requestAttempt = requestAttempt
                streamed.mediaMode = mediaMode
                return streamed
            } catch let StreamingFailure.interrupted(
                error,
                passage,
                reasoning,
                receivedMeaningfulDelta
            ) {
                if !request.videos.isEmpty, VideoInputRejection.isExplicit(error) {
                    throw StreamingFailure.interrupted(
                        ConversationMediaPreparationError.nativeVideoUnsupported,
                        passage: passage, reasoning: reasoning, receivedMeaningfulDelta: receivedMeaningfulDelta
                    )
                }
                guard !receivedMeaningfulDelta,
                      transientRetryCount < maximumRetryCount,
                      shouldRetryStream(error)
                else {
                    throw StreamingFailure.interrupted(
                        error,
                        passage: passage,
                        reasoning: reasoning,
                        receivedMeaningfulDelta: receivedMeaningfulDelta
                    )
                }
                transientRetryCount += 1
                let retryNumber = transientRetryCount
                let retryAt = Date()
                trace?(.span(AgentTraceSpan(
                    step: request.step,
                    kind: .model,
                    title: "模型步骤暂时失败，正在重试 \(retryNumber)/\(maximumRetryCount)",
                    status: .succeeded,
                    startedAt: retryAt,
                    endedAt: retryAt,
                    metadata: AgentTraceText.jsonObject([
                        "request_attempt": requestAttempt,
                        "next_request_attempt": requestAttempt + 1,
                        "media_mode": mediaMode.rawValue,
                        "fallback_reason": NSNull()
                    ])
                )))
                try await agentRetrySleeper(
                    AgentStepRetryPolicy.delay(forRetry: retryNumber)
                )
            }
        }
    }

    /// 建立流以后立即交给非 MainActor worker；主 actor 只接收已经合批的可见事件。
    func consumeAgentStream(
        parameters: ChatCompletionParameters,
        videos: [AgentVideoInput],
        mediaMode: AgentMediaMode,
        route: AIModelRoute,
        apiKey: String,
        textItemID: UUID,
        reasoningItemID: UUID,
        assistantReasoningByMessageIndex: [Int: String] = [:],
        extraConfigJSON: String? = nil,
        enforceFirstDelta: Bool,
        trace: ((AgentTraceEvent) -> Void)?
    ) async throws -> AgentStreamOutcome {
        let stream: AsyncThrowingStream<ChatCompletionChunkObject, Error>
        do {
            stream = try await agentStream(
                parameters: parameters,
                videos: videos,
                provider: route.provider,
                baseURL: route.baseURL,
                apiKey: apiKey,
                assistantReasoningByMessageIndex: assistantReasoningByMessageIndex,
                extraConfigJSON: extraConfigJSON
            )
        } catch {
            throw StreamingFailure.interrupted(error, passage: "", reasoning: "", receivedMeaningfulDelta: false)
        }
        return try await AgentStreamWorker.consume(
            stream: stream,
            mediaMode: mediaMode,
            policy: ReActAgentPreference.deadlinePolicy(
                streamDeadlinePolicy,
                defaults: defaults
            ),
            enforceFirstDelta: enforceFirstDelta,
            textItemID: textItemID,
            reasoningItemID: reasoningItemID,
            project: { event in trace?(event) }
        )
    }

    /// 开始一步推理：写 running Span，并把绑定工具列表写进诊断日志。
    func announceModelStepStart(
        _ start: AgentModelStepStart,
        trace: ((AgentTraceEvent) -> Void)?
    ) {
        trace?(.span(AgentTraceSpan(
            id: start.spanID,
            step: start.operationStep,
            kind: .model,
            title: "LLM 推理",
            status: .running,
            phase: .modelRunning,
            startedAt: start.startedAt,
            endedAt: start.startedAt,
            input: start.modelStep == 1
                ? start.traceInput
                : "继续处理上一轮 assistant.tool_calls 与 role=tool 结果。",
            metadata: AgentTraceText.jsonObject([
                "history_exchange_count": start.historyExchangeCount,
                "history_image_count": start.historicalImageCount,
                "direct_video_count": start.directVideoCount,
                "media_mode": start.mediaMode.rawValue,
                "provider": start.route.provider.displayName,
                "model": start.route.model,
                "model_tier": start.route.tier.title,
                "routing_reason": start.route.reason,
                "message_count": start.messageCount,
                "exposed_tool_count": start.exposedToolNames.count,
                "exposed_tool_names": start.exposedToolNames,
                "selected_skill_id": start.selectedSkillID
                    .map { $0 as Any } ?? NSNull(),
                "selected_shortcut_id": start.selectedShortcutID
                    .map { $0 as Any } ?? NSNull(),
                "stream": true,
                "thinking": start.thinkingEnabled.map { $0 as Any } ?? NSNull()
            ])
        )))
        AgentDiagnostics.modelRequest(
            step: start.operationStep,
            provider: start.route.provider.displayName,
            model: start.route.model,
            tier: start.route.tier.title,
            skillID: start.selectedSkillID,
            toolNames: start.exposedToolNames,
            messageCount: start.messageCount
        )
    }

    func modelSpanMetadata(
        history: [AgentConversationExchange],
        historicalImageCount: Int,
        directVideoCount: Int,
        route: AIModelRoute,
        streamed: AgentStreamOutcome,
        exposedToolNames: [String],
        startedAt: Date,
        endedAt: Date
    ) -> String {
        let usage = streamed.usage
        return AgentTraceText.jsonObject([
            "history_exchange_count": history.count,
            "history_image_count": historicalImageCount,
            // PRD 033：完成态 Span 也带上工具清单，回看历史 Trace 时不必再猜。
            "exposed_tool_names": exposedToolNames,
            "exposed_tool_count": exposedToolNames.count,
            "direct_video_count": directVideoCount,
            "media_mode": streamed.mediaMode.rawValue,
            "request_attempt": streamed.requestAttempt,
            "ttft_budget_ms": streamed.ttftBudgetMilliseconds,
            "fallback_reason": streamed.fallbackReason.map { $0 as Any } ?? NSNull(),
            "provider": route.provider.displayName,
            "model": route.model,
            "model_tier": route.tier.title,
            "stream": true,
            "reasoning_visible": !streamed.reasoning.isEmpty,
            "prompt_tokens": usage?.promptTokens.map { $0 as Any } ?? NSNull(),
            "completion_tokens": usage?.completionTokens.map { $0 as Any } ?? NSNull(),
            "total_tokens": usage?.totalTokens.map { $0 as Any } ?? NSNull(),
            "cached_prompt_tokens": usage?.promptTokensDetails?
                .cachedTokens
                .map { $0 as Any } ?? NSNull(),
            "time_to_first_delta_ms": streamed.firstDeltaAt.map {
                milliseconds(from: startedAt, to: $0) as Any
            } ?? NSNull(),
            "stream_ms": milliseconds(from: startedAt, to: endedAt),
            "projection_ms": milliseconds(streamed.projectionSeconds),
            "tool_call_count": streamed.toolCalls.count
        ])
    }

    func agentStream(
        parameters: ChatCompletionParameters,
        videos: [AgentVideoInput],
        provider: AIProvider,
        baseURL: String,
        apiKey: String,
        assistantReasoningByMessageIndex: [Int: String] = [:],
        extraConfigJSON: String? = nil
    ) async throws -> AsyncThrowingStream<ChatCompletionChunkObject, Error> {
        if let agentStreamLoader {
            return try await agentStreamLoader(parameters, provider, baseURL, apiKey)
        }
        // SwiftOpenAI 的固定 Codable 请求无法携带厂商扩展字段。所有生产 Agent
        // 请求统一经过这条原始 JSON 通道，确保设置页 Extra Config 真正进入请求体。
        return try await directVideoStream(
            parameters: parameters,
            videos: videos,
            provider: provider,
            baseURL: baseURL,
            apiKey: apiKey,
            assistantReasoningByMessageIndex: assistantReasoningByMessageIndex,
            extraConfigJSON: extraConfigJSON
        )
    }

    func initialMediaMode(
        images: [Data],
        videos: [AgentVideoInput],
        hasVideo: Bool,
        historicalImageCount: Int = 0
    ) -> AgentMediaMode {
        if !videos.isEmpty {
            return .directVideo
        }
        if hasVideo {
            return .directVideo
        }
        return images.isEmpty && historicalImageCount == 0 ? .text : .images
    }

    func shouldRetryStream(_ error: Error) -> Bool {
        LLMOutageClassifier.isLoopRetryable(error)
    }

    func replaceCurrentUserImages(
        in messages: inout [ChatCompletionParameters.Message],
        prompt: String,
        images: [Data]
    ) {
        guard let index = messages.lastIndex(where: {
            $0.role == ChatCompletionParameters.Message.Role.user.rawValue
        }) else {
            return
        }
        messages[index] = ChatCompletionParameters.Message(
            role: .user,
            content: agentUserContent(
                prompt: prompt,
                images: images,
                maximumImageCount: 12
            )
        )
    }

    private func openAICompatibleConfiguration(
        baseURL: String
    ) -> (origin: String, proxyPath: String?, version: String) {
        var normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        for suffix in ["/chat/completions", "/responses", "/models"]
            where normalized.hasSuffix(suffix)
        {
            normalized.removeLast(suffix.count)
            break
        }
        guard var components = URLComponents(string: normalized),
              components.scheme != nil,
              components.host != nil
        else {
            return (normalized, nil, "")
        }
        let pathComponents = components.path.split(separator: "/").map(String.init)
        let last = pathComponents.last ?? ""
        let version: String
        let proxyComponents: ArraySlice<String>
        if last.range(of: #"^v\d+(?:beta\d*)?$"#, options: .regularExpression) != nil {
            version = last
            proxyComponents = pathComponents.dropLast()
        } else {
            version = ""
            proxyComponents = pathComponents[...]
        }
        components.path = ""
        components.query = nil
        components.fragment = nil
        let origin = components.url?.absoluteString.trimmingCharacters(
            in: CharacterSet(charactersIn: "/")
        ) ?? normalized
        let proxyPath = proxyComponents.isEmpty
            ? nil
            : proxyComponents.joined(separator: "/")
        return (origin, proxyPath, version)
    }

    private func milliseconds(from start: Date, to end: Date) -> Int {
        milliseconds(end.timeIntervalSince(start))
    }

    private func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((max(0, seconds) * 1000).rounded())
    }
}
