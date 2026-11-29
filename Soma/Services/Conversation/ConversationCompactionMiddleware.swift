import Foundation
import SwiftData

struct ConversationCompactionResult: Sendable {
    var summary: String?
    var didUpdate: Bool
    var strategy: ConversationCompactionStrategy?
}

@MainActor
enum ConversationCompactionMiddleware {
    static func watermarks(
        sessionID: UUID,
        in context: ModelContext
    ) -> ConversationCompactionWatermarks {
        guard let coverage = fetchSummary(sessionID: sessionID, in: context)?.coverage else {
            return ConversationCompactionWatermarks()
        }
        return ConversationCompactionWatermarks(
            prunedMediaTurnIDs: Set(coverage.prunedMediaTurnIDs ?? []),
            forcedEvictedTurnIDs: Set(coverage.forcedEvictedTurnIDs ?? [])
        )
    }

    static func recordPrunedMedia(
        sessionID: UUID,
        turnIDs: [UUID],
        in context: ModelContext
    ) {
        guard !turnIDs.isEmpty else { return }
        let existing = fetchSummary(sessionID: sessionID, in: context)
        var coverage = existing?.coverage ?? ConversationSummaryCoverage(turnIDs: [], fingerprints: [])
        var merged = coverage.prunedMediaTurnIDs ?? []
        for id in turnIDs where !merged.contains(id) {
            merged.append(id)
        }
        coverage.prunedMediaTurnIDs = merged
        upsertCoverage(coverage, existing: existing, sessionID: sessionID, in: context)
    }

    static func recordForcedEviction(
        sessionID: UUID,
        turnIDs: [UUID],
        in context: ModelContext
    ) {
        guard !turnIDs.isEmpty else { return }
        let existing = fetchSummary(sessionID: sessionID, in: context)
        var coverage = existing?.coverage ?? ConversationSummaryCoverage(turnIDs: [], fingerprints: [])
        var merged = coverage.forcedEvictedTurnIDs ?? []
        for id in turnIDs where !merged.contains(id) {
            merged.append(id)
        }
        coverage.forcedEvictedTurnIDs = merged
        upsertCoverage(coverage, existing: existing, sessionID: sessionID, in: context)
    }

    static func prepare(
        sessionID: UUID,
        excludingTurnID: UUID,
        projection: ConversationContextProjection? = nil,
        trigger: ConversationCompactionTrigger = .rollingWindow,
        ai: AIService,
        in context: ModelContext,
        onEvent: (@MainActor (AgentTraceEvent) -> Void)? = nil
    ) async -> ConversationCompactionResult {
        let stored = fetchSummary(sessionID: sessionID, in: context)
        let currentWatermarks = ConversationCompactionWatermarks(
            prunedMediaTurnIDs: Set(stored?.coverage?.prunedMediaTurnIDs ?? []),
            forcedEvictedTurnIDs: Set(stored?.coverage?.forcedEvictedTurnIDs ?? [])
        )
        let plan = projection ?? ConversationContextProjection.make(
            messages: ConversationContextHistory.messages(sessionID: sessionID, in: context),
            sessionID: sessionID,
            excludingTurnID: excludingTurnID,
            turnContexts: ConversationContextHistory.trustedTimes(sessionID: sessionID, in: context),
            canonicalTurns: ConversationContextHistory.canonicalTurns(sessionID: sessionID, in: context),
            forcedEvictedTurnIDs: currentWatermarks.forcedEvictedTurnIDs
        )
        let evicted = plan.evictedExchanges
        guard !evicted.isEmpty else {
            if let stored {
                if stored.coverage?.hasReactiveWatermarks == true {
                    let hadSummary = !stored.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if hadSummary {
                        stored.summary = ""
                        var updated = stored.coverage ?? ConversationSummaryCoverage(turnIDs: [], fingerprints: [])
                        updated.turnIDs = []
                        updated.fingerprints = []
                        stored.coverage = updated
                        stored.updatedAt = .now
                        try? context.save()
                    }
                    return ConversationCompactionResult(summary: nil, didUpdate: hadSummary, strategy: nil)
                }
                context.delete(stored); try? context.save()
            }
            return ConversationCompactionResult(summary: nil, didUpdate: stored != nil, strategy: nil)
        }
        var coverage = ConversationSummarySource.coverage(evicted)
        coverage.prunedMediaTurnIDs = stored?.coverage?.prunedMediaTurnIDs
        coverage.forcedEvictedTurnIDs = stored?.coverage?.forcedEvictedTurnIDs
        if coverage.matchesSummarySource(stored?.coverage),
           let existingSummary = stored?.summary,
           !existingSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return ConversationCompactionResult(summary: existingSummary, didUpdate: false, strategy: stored?.strategy)
        }
        // Only extend a summary whose source prefix is still identical. Legacy coverage,
        // edits, deletions and a larger raw window require rebuilding from original messages.
        let old = stored?.coverage
        let oldCount = old?.turnIDs.count ?? 0
        let existingSummaryText = stored?.summary.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let canExtend = old != nil && !existingSummaryText.isEmpty && oldCount <= evicted.count
            && old?.turnIDs == Array(coverage.turnIDs.prefix(oldCount))
            && old?.fingerprints == Array(coverage.fingerprints.prefix(oldCount))
        let sources = canExtend ? Array(evicted.dropFirst(oldCount)) : evicted
        let operationID = "compaction-\(UUID().uuidString.lowercased())"
        let startedAt = Date.now
        let coveredTurnCount = evicted.count
        let newlyCompactedCount = sources.count
        let remainingHistoryCount = plan.exchanges.count

        onEvent?(.span(AgentTraceSpan(
            kind: .compaction,
            title: "正在压缩更早对话…",
            status: .running,
            operationID: operationID,
            phase: .running,
            startedAt: startedAt,
            endedAt: startedAt,
            metadata: AgentCompactionMetadata(
                trigger: trigger,
                mode: .summary,
                coveredTurnCount: coveredTurnCount,
                newlyCompactedCount: newlyCompactedCount,
                remainingHistoryCount: remainingHistoryCount
            ).jsonString
        )))

        var summary = canExtend ? stored?.summary : nil
        var strategy = ConversationCompactionStrategy.deterministic
        for batch in ConversationSummarySource.batches(sources) {
            let input = ConversationSummarySource.input(existing: summary, exchanges: batch)
            if ai.isTierEnabled(.small),
               let rawSmall = try? await ai.compactConversation(input, tier: .small),
               let small = ConversationSummarySource.normalizedModelSummary(rawSmall)
            {
                summary = small
                strategy = .smallModel
            } else if let rawStandard = try? await ai.compactConversation(input, tier: .standard),
                      let standard = ConversationSummarySource.normalizedModelSummary(rawStandard)
            {
                summary = standard
                strategy = .standardModel
            } else {
                summary = ConversationSummarySource.deterministic(existing: summary, exchanges: batch)
                strategy = .deterministic
            }
            if Task.isCancelled {
                let cancelledAt = Date.now
                onEvent?(.span(AgentTraceSpan(
                    kind: .compaction,
                    title: "已取消上下文压缩",
                    status: .cancelled,
                    operationID: operationID,
                    phase: .cancelled,
                    startedAt: startedAt,
                    endedAt: cancelledAt,
                    metadata: AgentCompactionMetadata(
                        trigger: trigger,
                        mode: .summary,
                        coveredTurnCount: coveredTurnCount,
                        newlyCompactedCount: newlyCompactedCount,
                        remainingHistoryCount: remainingHistoryCount,
                        durationMilliseconds: Int((cancelledAt.timeIntervalSince(startedAt) * 1000).rounded())
                    ).jsonString
                )))
                return ConversationCompactionResult(summary: nil, didUpdate: false, strategy: nil)
            }
        }
        guard let summary else {
            let failedAt = Date.now
            onEvent?(.span(AgentTraceSpan(
                kind: .compaction,
                title: "上下文压缩未完成",
                status: .failed,
                operationID: operationID,
                phase: .failed,
                startedAt: startedAt,
                endedAt: failedAt,
                metadata: AgentCompactionMetadata(
                    trigger: trigger,
                    mode: .summary,
                    coveredTurnCount: coveredTurnCount,
                    newlyCompactedCount: newlyCompactedCount,
                    remainingHistoryCount: remainingHistoryCount,
                    durationMilliseconds: Int((failedAt.timeIntervalSince(startedAt) * 1000).rounded())
                ).jsonString,
                errorMessage: "未能生成有效的对话摘要。"
            )))
            return ConversationCompactionResult(summary: nil, didUpdate: false, strategy: nil)
        }
        let value = stored ?? ConversationCompactionSummary(
            sessionID: sessionID, summary: summary, coveredTurnIDs: [], strategy: strategy
        )
        value.summary = summary
        value.coverage = coverage
        value.strategy = strategy
        value.updatedAt = .now
        if stored == nil {
            context.insert(value)
        }
        try? context.save()
        let endedAt = Date.now
        onEvent?(.span(AgentTraceSpan(
            kind: .compaction,
            title: "已压缩更早对话",
            status: .succeeded,
            operationID: operationID,
            phase: .completed,
            startedAt: startedAt,
            endedAt: endedAt,
            output: summary,
            metadata: AgentCompactionMetadata(
                trigger: trigger,
                mode: .summary,
                strategy: strategy,
                coveredTurnCount: coveredTurnCount,
                newlyCompactedCount: newlyCompactedCount,
                remainingHistoryCount: remainingHistoryCount,
                summaryCharacters: summary.count,
                durationMilliseconds: Int((endedAt.timeIntervalSince(startedAt) * 1000).rounded())
            ).jsonString
        )))
        return ConversationCompactionResult(summary: summary, didUpdate: true, strategy: strategy)
    }

    private static func fetchSummary(
        sessionID: UUID,
        in context: ModelContext
    ) -> ConversationCompactionSummary? {
        var descriptor = FetchDescriptor<ConversationCompactionSummary>(
            predicate: #Predicate { $0.sessionID == sessionID }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private static func upsertCoverage(
        _ coverage: ConversationSummaryCoverage,
        existing: ConversationCompactionSummary?,
        sessionID: UUID,
        in context: ModelContext
    ) {
        let value = existing ?? ConversationCompactionSummary(
            sessionID: sessionID,
            summary: "",
            coveredTurnIDs: [],
            strategy: .deterministic
        )
        value.coverage = coverage
        value.updatedAt = .now
        if existing == nil {
            context.insert(value)
        }
        try? context.save()
    }
}

extension AIService {
    func compactConversation(_ input: String, tier: AIModelTier) async throws -> String {
        try await completeTextPrompt(
            system: SomaPrompt.text("conversation_summary_system_prompt"),
            user: input,
            reason: "Session 滚动压缩",
            tier: tier
        )
    }
}
