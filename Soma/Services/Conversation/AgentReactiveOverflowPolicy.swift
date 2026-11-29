import Foundation
import SwiftData

enum AgentReactiveOverflowAction: Equatable, Sendable {
    case pruneMedia(turnIDs: [UUID])
    case compactTurns(turnIDs: [UUID])
}

/// 当供应商 API 明确返回「超过上下文 / token 限制」或「超过多媒体数量 / 请求体大小限制」时，
/// 决定将前一半历史附件或前一半历史轮次自动压缩并持久化水位，随后自动重试。
enum AgentReactiveOverflowPolicy {
    static let maximumRecoveryAttempts = 4

    static func plan(
        for error: Error,
        projection: ConversationContextProjection,
        history: [AgentConversationExchange]
    ) -> AgentReactiveOverflowAction? {
        let attachedMediaTurnIDs = history.compactMap { exchange -> UUID? in
            guard let id = exchange.turnID,
                  !exchange.images.isEmpty || !exchange.videos.isEmpty
            else {
                return nil
            }
            return id
        }
        guard let kind = ModelRequestLimitClassifier.kind(
            for: error,
            hasHistoricalMedia: !attachedMediaTurnIDs.isEmpty
        ) else {
            return nil
        }

        switch kind {
        case .mediaLimit:
            guard !attachedMediaTurnIDs.isEmpty else { return nil }
            let dropCount = max(1, (attachedMediaTurnIDs.count + 1) / 2)
            return .pruneMedia(turnIDs: Array(attachedMediaTurnIDs.prefix(dropCount)))
        case .contextLength:
            guard !projection.exchanges.isEmpty else { return nil }
            let evictCount = max(1, (projection.exchanges.count + 1) / 2)
            return .compactTurns(turnIDs: projection.exchanges.prefix(evictCount).map(\.turnID))
        }
    }
}

struct AgentOverflowRecoveryOutcome {
    var projection: ConversationContextProjection
    var history: [AgentConversationExchange]
    var historicalFrameCount: Int
    var unattachedSessionMediaSummary: String?
    var compaction: ConversationCompactionResult
    var resumeCheckpoint: AgentLoopCheckpoint?
}

struct AgentAttemptTraceRequest {
    var route: AIModelRoute
    var displayText: String
    var persistentContext: String
    var historyCount: Int
    var historicalFrameCount: Int
    var preparationMilliseconds: Int
    var media: PreparedConversationMedia
    var turnID: UUID
    var attemptNumber: Int
}

@MainActor
extension ConversationProcessingService {
    func buildUnattachedSessionMediaSummary(
        isPerformanceReview: Bool,
        projection: ConversationContextProjection,
        history: [AgentConversationExchange]
    ) -> String? {
        guard !isPerformanceReview else { return nil }
        let loadedCountsByTurnID = Dictionary(
            history.compactMap { exchange -> (UUID, Int)? in
                guard let id = exchange.turnID else { return nil }
                return (id, exchange.images.count)
            },
            uniquingKeysWith: max
        )
        return SessionMediaIndex.unattachedSummary(
            exchanges: projection.exchanges,
            evicted: projection.evictedExchanges,
            loadedCountsByTurnID: loadedCountsByTurnID
        )
    }

    func recoverFromModelLimitOverflow(
        action: AgentReactiveOverflowAction,
        attemptNumber _: Int,
        job: AgentJob,
        userMessage: CoachMessage,
        turnID: UUID,
        media: PreparedConversationMedia,
        responseMessage: CoachMessage,
        trace: AgentTrace,
        context: ConversationProcessingContext
    ) async throws -> AgentOverflowRecoveryOutcome {
        let emitCompactionEvent: @MainActor (AgentTraceEvent) -> Void = { [weak self] event in
            PersistentAgentEventProjection.persistAndProject(
                event,
                job: job,
                responseMessage: responseMessage,
                trace: trace,
                in: context.modelContext
            )
            self?.applyLiveAgentEvent(event)
        }

        let startedAt = Date.now
        var mediaPruneOperationID: String?
        var prunedTurnCount = 0
        let compactionTrigger: ConversationCompactionTrigger

        switch action {
        case let .pruneMedia(turnIDs):
            let operationID = "compaction-media-\(UUID().uuidString.lowercased())"
            mediaPruneOperationID = operationID
            prunedTurnCount = turnIDs.count
            compactionTrigger = .mediaOverflow
            emitCompactionEvent(.span(AgentTraceSpan(
                kind: .compaction,
                title: "正在裁减历史媒体…",
                status: .running,
                operationID: operationID,
                phase: .running,
                startedAt: startedAt,
                endedAt: startedAt,
                metadata: AgentCompactionMetadata(
                    trigger: .mediaOverflow,
                    mode: .mediaPrune,
                    prunedMediaTurnCount: turnIDs.count
                ).jsonString
            )))
            ConversationCompactionMiddleware.recordPrunedMedia(
                sessionID: job.sessionID,
                turnIDs: turnIDs,
                in: context.modelContext
            )
        case let .compactTurns(turnIDs):
            compactionTrigger = .contextOverflow
            ConversationCompactionMiddleware.recordForcedEviction(
                sessionID: job.sessionID,
                turnIDs: turnIDs,
                in: context.modelContext
            )
        }

        let refreshed = await prepareHistory(
            excludingTurnID: turnID,
            currentFrameCount: media.frames.count,
            currentText: userMessage.text,
            hasCurrentMedia: !media.attachments.isEmpty,
            selectedHistoricalTurnIDs: nil,
            context: context,
            includeHistory: true,
            suppressPrunedMedia: true
        )
        if let failure = refreshed.mediaPreparationFailure {
            if let mediaPruneOperationID {
                let failedAt = Date.now
                emitCompactionEvent(.span(AgentTraceSpan(
                    kind: .compaction,
                    title: "历史媒体裁减未完成",
                    status: .failed,
                    operationID: mediaPruneOperationID,
                    phase: .failed,
                    startedAt: startedAt,
                    endedAt: failedAt,
                    metadata: AgentCompactionMetadata(
                        trigger: .mediaOverflow,
                        mode: .mediaPrune,
                        prunedMediaTurnCount: prunedTurnCount,
                        durationMilliseconds: Int((failedAt.timeIntervalSince(startedAt) * 1000).rounded())
                    ).jsonString,
                    errorMessage: failure.localizedDescription
                )))
            }
            throw failure
        }

        let projection = refreshed.projection
        let history = refreshed.history
        let historicalFrameCount = history.reduce(0) { $0 + $1.images.count }
        let unattachedSummary = buildUnattachedSessionMediaSummary(
            isPerformanceReview: false,
            projection: projection,
            history: history
        )
        if let mediaPruneOperationID {
            let endedAt = Date.now
            let note = """
            本次请求携带的历史图片或视频超出模型上限，已将前 \(prunedTurnCount) 轮历史媒体移出当前请求并自动重试（当前保留 \(historicalFrameCount) 张历史图片）。

            原始图片与视频仍完整保存在本机，后续如提及对应画面或需要核对细节，教练会自动按需调用工具重看。
            """
            emitCompactionEvent(.span(AgentTraceSpan(
                kind: .compaction,
                title: "已裁减更早历史媒体",
                status: .succeeded,
                operationID: mediaPruneOperationID,
                phase: .completed,
                startedAt: startedAt,
                endedAt: endedAt,
                output: note,
                metadata: AgentCompactionMetadata(
                    trigger: .mediaOverflow,
                    mode: .mediaPrune,
                    prunedMediaTurnCount: prunedTurnCount,
                    remainingHistoryCount: history.count,
                    remainingHistoricalFrames: historicalFrameCount,
                    durationMilliseconds: Int((endedAt.timeIntervalSince(startedAt) * 1000).rounded())
                ).jsonString
            )))
        }
        let compaction = await ConversationCompactionMiddleware.prepare(
            sessionID: job.sessionID,
            excludingTurnID: turnID,
            projection: projection,
            trigger: compactionTrigger,
            ai: context.ai,
            in: context.modelContext,
            onEvent: emitCompactionEvent
        )

        let resumeCheckpoint: AgentLoopCheckpoint?
        if var checkpoint = job.loopCheckpoint {
            checkpoint.initialInput = nil
            job.loopCheckpoint = checkpoint
            resumeCheckpoint = checkpoint
        } else {
            resumeCheckpoint = nil
        }
        if var snapshot = job.contextSnapshot, var envelope = snapshot.envelope {
            envelope.selectedHistoricalTurnIDs = history
                .filter { !$0.images.isEmpty || !$0.videos.isEmpty }
                .compactMap(\.turnID)
            snapshot.envelope = envelope
            job.contextSnapshot = snapshot
        }

        try? context.modelContext.save()

        return AgentOverflowRecoveryOutcome(
            projection: projection,
            history: history,
            historicalFrameCount: historicalFrameCount,
            unattachedSessionMediaSummary: unattachedSummary,
            compaction: compaction,
            resumeCheckpoint: resumeCheckpoint
        )
    }

    func beginAttemptTrace(
        _ request: AgentAttemptTraceRequest,
        responseMessage: CoachMessage,
        context: ConversationProcessingContext
    ) -> AgentTrace {
        let route = request.route
        let media = request.media
        let provider = route.provider
        let trace = AgentTrace(
            provider: provider.displayName,
            model: route.model,
            endpoint: provider.endpoint(
                baseURL: route.baseURL,
                path: "chat/completions"
            )?.absoluteString ?? route.baseURL,
            dataSpaceRaw: context.dataSpace.rawValue,
            userInput: request.displayText,
            contextSnapshot: """
            \(request.persistentContext)
            Session 上下文投影：最近 \(request.historyCount) 个来回；重新提供历史视觉帧 \(request.historicalFrameCount) 张。
            媒体模式：\(media.mode.rawValue)；视频字节 \(media.videos.reduce(0) { $0 + $1.data.count })；图片 \(media.frames.count)。
            本地准备耗时 \(request.preparationMilliseconds) ms（含被明确引用的历史媒体准备）。
            """,
            mediaKind: media.primaryKind,
            imageCount: media.frames.count + request.historicalFrameCount,
            imageAttachmentCount: media.imageCount,
            videoAttachmentCount: media.videoCount,
            turnID: request.turnID,
            attemptNumber: request.attemptNumber
        )
        responseMessage.agentTraceID = trace.id
        context.modelContext.insert(trace)
        let traceNow = Date.now
        let mediaSpan = AgentTraceSpan(
            kind: .output,
            title: "媒体准备",
            status: .succeeded,
            startedAt: traceNow.addingTimeInterval(
                -Double(media.preparationMilliseconds) / 1000
            ),
            endedAt: traceNow,
            metadata: AgentTraceText.jsonObject([
                "media_mode": media.mode.rawValue,
                "video_bytes": ConversationMediaMetrics.videoBytes(media.attachments),
                "image_count": media.frames.count,
                "duration_ms": media.preparationMilliseconds
            ])
        )
        let contextSpan = AgentTraceSpan(
            kind: .output,
            title: "上下文投影",
            status: .succeeded,
            startedAt: traceNow.addingTimeInterval(
                -Double(request.preparationMilliseconds) / 1000
            ),
            endedAt: traceNow,
            metadata: AgentTraceText.jsonObject([
                "history_exchange_count": request.historyCount,
                "historical_frame_count": request.historicalFrameCount,
                "duration_ms": request.preparationMilliseconds
            ])
        )
        trace.apply(.span(mediaSpan))
        trace.apply(.span(contextSpan))
        responseMessage.applyAgentEvent(.span(mediaSpan))
        responseMessage.applyAgentEvent(.span(contextSpan))
        try? context.modelContext.save()
        return trace
    }
}
