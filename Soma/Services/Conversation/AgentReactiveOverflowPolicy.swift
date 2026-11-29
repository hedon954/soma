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
    var compaction: ConversationCompactionResult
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
        attemptNumber: Int,
        job: AgentJob,
        userMessage: CoachMessage,
        turnID: UUID,
        media: PreparedConversationMedia,
        responseMessage: CoachMessage,
        trace: AgentTrace,
        context: ConversationProcessingContext
    ) async throws -> AgentOverflowRecoveryOutcome {
        let recoveryAt = Date.now
        let recoveryTitle: String
        switch action {
        case let .pruneMedia(turnIDs):
            ConversationCompactionMiddleware.recordPrunedMedia(
                sessionID: job.sessionID,
                turnIDs: turnIDs,
                in: context.modelContext
            )
            recoveryTitle = "历史附件超出模型限制，已裁减前 \(turnIDs.count) 轮历史媒体并重试"
        case let .compactTurns(turnIDs):
            ConversationCompactionMiddleware.recordForcedEviction(
                sessionID: job.sessionID,
                turnIDs: turnIDs,
                in: context.modelContext
            )
            recoveryTitle = "上下文超出模型限制，已压缩前 \(turnIDs.count) 轮历史并重试"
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
        let compaction = await ConversationCompactionMiddleware.prepare(
            sessionID: job.sessionID,
            excludingTurnID: turnID,
            projection: projection,
            ai: context.ai,
            in: context.modelContext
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

        let recoverySpan = AgentTraceSpan(
            kind: .output,
            title: recoveryTitle,
            status: .succeeded,
            startedAt: recoveryAt,
            endedAt: Date.now,
            metadata: AgentTraceText.jsonObject([
                "overflow_recovery_attempt": attemptNumber,
                "remaining_history_exchanges": history.count,
                "remaining_historical_frames": historicalFrameCount
            ])
        )
        trace.apply(.span(recoverySpan))
        responseMessage.applyAgentEvent(.span(recoverySpan))
        ConversationCompactionProjection.apply(
            compaction,
            at: Date.now,
            trace: trace,
            responseMessage: responseMessage
        )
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
        ConversationCompactionProjection.apply(
            request.compaction,
            at: traceNow,
            trace: trace,
            responseMessage: responseMessage
        )
        responseMessage.applyAgentEvent(.span(contextSpan))
        try? context.modelContext.save()
        return trace
    }
}
