import Foundation
import SwiftOpenAI

struct AgentRunPreparationRequest {
    var text: String
    var images: [Data]
    var videos: [AgentVideoInput]
    var hasVideo: Bool
    var imageAttachmentCount: Int?
    var videoAttachmentCount: Int?
    var history: [AgentConversationExchange]
    var context: String
    var requestedRoute: AIModelRoute?
    var selectedSkillID: String?
    var selectedShortcutID: String?
    var checkpoint: AgentLoopCheckpoint?
    var configuration: AgentPromptConfiguration?
    var turnID: UUID?
    var historySummary: String?
    var unattachedSessionMediaSummary: String?
    var sessionMediaReloader: ((AgentCheckpointInjectedMedia) -> [Data])?
}

struct PreparedAgentRun {
    var extraConfigJSON: String
    var videos: [AgentVideoInput]
    var selectedRoute: AIModelRoute
    var apiKey: String
    var support: MultimodalSupport
    var historicalImageCount: Int
    var loadedLoopImageCount: Int = 0
    var hasVisualInput: Bool
    var userPrompt: String
    var traceInput: String
    var currentModelStep: Int
    var modelInput: AgentModelInputEnvelope
    var toolState: AgentToolLoopState
    var assistantPassages: [String]
    var checkpointBatches: [AgentCheckpointToolBatch]
    var completedOperationCount: Int
    var clearedHistoryFrames: Bool
    var maxSteps: Int
}

extension AIService {
    func prepareAgentRun(
        _ request: AgentRunPreparationRequest
    ) async throws -> PreparedAgentRun {
        let hasVideo = request.hasVideo || !request.videos.isEmpty || request.history.contains { !$0.videos.isEmpty }
        let routing = try resolvedRoute(
            requested: request.checkpoint?.route ?? request.requestedRoute,
            text: request.text,
            hasMedia: !request.images.isEmpty || request.history.contains { !$0.images.isEmpty || !$0.videos.isEmpty },
            hasVideo: hasVideo
        )
        let route = routing.route
        var assessment = modelMultimodalAssessment(
            provider: route.provider,
            baseURL: route.baseURL,
            model: route.model
        )
        let historicalImageCount = request.history.reduce(0) { $0 + $1.images.count }
        if let failure = request.history.lazy.compactMap(\.mediaPreparationFailure).first {
            throw failure
        }
        let historicalVideoCount = request.history.reduce(0) { $0 + $1.videos.count }
        if hasVideo {
            assessment = try await requireNativeVideoCapability(assessment, route: route, apiKey: routing.apiKey)
        }
        let support = assessment.support
        let hasVisualInput = historicalVideoCount > 0 || !request.images.isEmpty
            || !request.videos.isEmpty
            || historicalImageCount > 0
        if hasVisualInput, support == .unsupported {
            throw AIServiceError.multimodalUnsupported(
                provider: route.provider.displayName,
                model: route.model
            )
        }
        let restoredConfiguration = request.checkpoint?.initialInput.map {
            AgentPromptConfiguration(systemPrompt: $0.messages.first?.text ?? "", skills: $0.skills,
                                     tools: $0.tools, selectedSkillID: $0.selectedSkillID)
        }
        var configuration = try restoredConfiguration ?? request.configuration ?? AgentPromptConfiguration.capture(
            defaults: defaults, selectedSkillID: request.selectedSkillID,
            selectedShortcutID: request.selectedShortcutID
        )
        if request.checkpoint?.initialInput == nil, let checkpoint = request.checkpoint,
           !checkpoint.restoredToolNames.isEmpty
        {
            let names = Set(exposedTools(request))
            configuration.tools = configuration.tools.filter { names.contains($0.name) }
        }
        let systemPrompt = configuration.systemPrompt
        let selectedSkill = configuration.skills.first { $0.id == configuration.selectedSkillID }
        let userPrompt = request.checkpoint?.initialInput?.messages.last?.text ?? ReActAgentPrompt.user(
            text: request.text,
            context: request.context,
            imageCount: request.images.count,
            hasVideo: request.hasVideo,
            directVideoCount: request.videos.count,
            imageAttachmentCount: request.imageAttachmentCount,
            videoAttachmentCount: request.videoAttachmentCount,
            historicalImageCount: historicalImageCount,
            historicalVideoCount: historicalVideoCount,
            unattachedSessionMediaSummary: request.unattachedSessionMediaSummary,
            history: request.history,
            configuration: configuration
        )
        let historyForPrompt = request.history
        let exposedTools = configuration.tools.map(\.name)
        let maxSteps = request.checkpoint?.initialInput?.runtime.maxSteps
            ?? ReActAgentPreference.maxSteps(defaults: defaults)
        let deadlinePolicy = ReActAgentPreference.deadlinePolicy(
            streamDeadlinePolicy,
            defaults: defaults
        )
        var modelInput = try AgentModelInputBuilder.build(
            systemPrompt: systemPrompt,
            currentTurnID: request.turnID,
            historySummary: request.historySummary,
            history: historyForPrompt,
            userPrompt: userPrompt,
            currentImages: request.images,
            currentVideos: request.videos,
            skills: configuration.skills,
            tools: exposedTools,
            selectedSkillID: selectedSkill?.id,
            maxSteps: maxSteps,
            deadlinePolicy: deadlinePolicy
        )
        modelInput.envelope.tools = configuration.tools
        if let initial = request.checkpoint?.initialInput {
            modelInput.envelope = initial
        }
        var messages = chatMessages(from: modelInput)
        let isLegacyCheckpoint = request.checkpoint != nil
            && request.checkpoint?.toolBatches == nil
        if let checkpoint = request.checkpoint,
           isLegacyCheckpoint,
           !checkpoint.observations.isEmpty
        {
            messages.append(ChatCompletionParameters.Message(
                role: .user,
                content: .text(compactedCheckpointPrompt(checkpoint))
            ))
        }
        var toolState = try AgentToolLoopState(
            messages: messages,
            tools: configuration.nativeTools,
            exposedToolNames: exposedTools.map(\.rawValue),
            sourceText: request.text,
            skillSnapshots: configuration.skills
        )
        let batches = request.checkpoint?.toolBatches ?? []
        let restoredLoopImageCount = restoreCheckpointBatches(
            batches,
            state: &toolState,
            sessionMediaReloader: request.sessionMediaReloader
        )
        let videosByID = Dictionary(uniqueKeysWithValues: modelInput.media.compactMap { payload -> (String, AgentVideoInput)? in
            guard case let .video(id, input) = payload else { return nil }
            return (id, input)
        })
        let indexedVideos = modelInput.envelope.messages.enumerated().flatMap { index, message in
            message.mediaIDs.compactMap { id -> AgentVideoInput? in
                guard var video = videosByID[id] else { return nil }
                video.messageIndex = index
                return video
            }
        }
        return PreparedAgentRun(
            extraConfigJSON: request.checkpoint?.extraConfigJSON
                ?? effectiveExtraConfig(baseURL: route.baseURL, model: route.model),
            videos: indexedVideos,
            selectedRoute: route,
            apiKey: routing.apiKey,
            support: support,
            historicalImageCount: historicalImageCount,
            loadedLoopImageCount: restoredLoopImageCount,
            hasVisualInput: hasVisualInput || restoredLoopImageCount > 0,
            userPrompt: userPrompt,
            traceInput: AgentTraceText.modelInput(
                systemPrompt: systemPrompt,
                history: historyForPrompt,
                userPrompt: userPrompt
            ),
            currentModelStep: request.checkpoint?.nextModelStep
                ?? max(1, (request.checkpoint?.lastCompletedStep ?? 0) + 1),
            modelInput: modelInput.envelope,
            toolState: toolState,
            assistantPassages: request.checkpoint?.assistantPassages ?? [],
            checkpointBatches: batches,
            completedOperationCount: request.checkpoint?.lastCompletedStep ?? 0,
            clearedHistoryFrames: false,
            maxSteps: maxSteps
        )
    }

    private func requireNativeVideoCapability(
        _ cached: MultimodalCapabilityAssessment,
        route: AIModelRoute,
        apiKey: String
    ) async throws -> MultimodalCapabilityAssessment {
        var assessment = cached
        if assessment.support != .unsupported, assessment.directVideoSupport == nil {
            do {
                let models = try await fetchAvailableModels(provider: route.provider, baseURL: route.baseURL, apiKey: apiKey)
                assessment = models.first(where: { $0.id == route.model })?.multimodalAssessment ?? .unknown
            } catch AIServiceError.invalidResponse {
                throw ConversationMediaPreparationError.nativeVideoCapabilityUnverified
            } catch let error as ModelRequestFailure where [404, 405, 501].contains(error.statusCode) {
                throw ConversationMediaPreparationError.nativeVideoCapabilityUnverified
            }
        }
        if assessment.support == .unsupported || assessment.directVideoSupport == false {
            throw ConversationMediaPreparationError.nativeVideoUnsupported
        }
        guard ModelCapability.directVideoCapability(assessment: assessment) != nil else {
            throw ConversationMediaPreparationError.nativeVideoCapabilityUnverified
        }
        return assessment
    }

    func makeAgentCheckpoint(
        completedOperationCount: Int,
        assistantPassages: [String],
        state: AgentToolLoopState,
        nextModelStep: Int,
        batches: [AgentCheckpointToolBatch]
    ) -> AgentLoopCheckpoint {
        AgentLoopCheckpoint(
            lastCompletedStep: completedOperationCount,
            assistantPassages: assistantPassages,
            observations: state.observations.map {
                AgentCheckpointObservation(
                    step: $0.step,
                    action: $0.action,
                    result: $0.result
                )
            },
            exposedToolNames: state.exposedToolNames,
            nextModelStep: nextModelStep,
            toolBatches: batches
        )
    }

    func completeAgentRun(
        passage: String,
        assistantPassages: [String],
        observations: [AgentObservation],
        trace: ((AgentTraceEvent) -> Void)?
    ) throws -> AgentOutcome {
        let trimmedPassage = passage.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = trimmedPassage.isEmpty
            ? assistantPassages.last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            : trimmedPassage
        guard !answer.isEmpty else { throw ReActAgentError.emptyResponse }
        let completedAt = Date()
        trace?(.span(AgentTraceSpan(
            kind: .output,
            title: "最终回复",
            status: .succeeded,
            startedAt: completedAt,
            endedAt: completedAt,
            output: answer
        )))
        trace?(.completed(answer: answer, at: completedAt))
        return AgentOutcome(finalAnswer: answer, observations: observations)
    }

    /// ADR 0082：恢复优先沿用 checkpoint 的曝光集合；首轮按选中的快捷按钮收窄，
    /// 未选快捷按钮时全量曝光。
    private func exposedTools(
        _ request: AgentRunPreparationRequest
    ) -> [AgentToolName] {
        let restored = request.checkpoint?.restoredToolNames ?? []
        if !restored.isEmpty {
            return AgentToolExposurePolicy.tools(
                names: restored + [AgentToolName.askUserQuestions.rawValue, AgentToolName.readSessionMedia.rawValue]
            )
        }
        let shortcut = request.selectedShortcutID.flatMap {
            AgentInputShortcutStore.shortcut(id: $0, defaults: defaults)
        }
        return AgentToolExposurePolicy.tools(selectedShortcut: shortcut)
    }
}
