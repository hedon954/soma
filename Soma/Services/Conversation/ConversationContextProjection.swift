import Foundation

struct ConversationContextProjection {
    static let defaultMaximumExchangeCount = 100
    static let defaultMaximumEstimatedTokens = 200_000

    struct Exchange {
        var turnID: UUID
        var date: Date = .distantPast
        var trustedTime: TrustedTurnContext?
        var canonicalMessages: [AgentModelMessage]?
        var userText: String
        var assistantText: String?
        var mediaAttachments: [MediaAttachmentReference]

        var imageAttachmentCount: Int {
            mediaAttachments.count { $0.kind == .image }
        }

        var videoAttachmentCount: Int {
            mediaAttachments.count { $0.kind == .video }
        }
    }

    var exchanges: [Exchange]
    var evictedExchanges: [Exchange] = []
    var estimatedHistoryTokens: Int = 0
    var isOverBudget = false

    static func make(
        messages: [CoachMessage],
        sessionID: UUID,
        excludingTurnID: UUID?,
        turnContexts: [UUID: TrustedTurnContext] = [:],
        canonicalTurns: [UUID: AgentCanonicalTurn] = [:],
        forcedEvictedTurnIDs: Set<UUID> = [],
        maximumExchangeCount: Int = defaultMaximumExchangeCount,
        maximumEstimatedTokens: Int = defaultMaximumEstimatedTokens
    ) -> ConversationContextProjection {
        let sessionMessages = messages
            .filter { $0.sessionID == sessionID }
            .sorted { $0.date < $1.date }
        let currentDate = sessionMessages.first { !$0.isFromCoach && $0.turnID == excludingTurnID }?.date
        let candidates = sessionMessages
            .filter { message in
                !message.isFromCoach && message.turnID != excludingTurnID
                    && (currentDate == nil || message.date < currentDate!)
            }
        let assistantsByTurnID = sessionMessages.reduce(
            into: [UUID: CoachMessage]()
        ) { result, message in
            guard message.isFromCoach, let turnID = message.turnID else { return }
            guard let current = result[turnID] else {
                result[turnID] = message
                return
            }
            if message.attemptNumber > current.attemptNumber
                || (message.attemptNumber == current.attemptNumber
                    && message.date > current.date)
            {
                result[turnID] = message
            }
        }

        var manualReceipts: [UUID: [String]] = [:]
        var standaloneReceipts: [Exchange] = []
        var precedingUser: UUID?
        for message in sessionMessages {
            if let currentDate, message.date >= currentDate {
                break
            }
            if !message.isFromCoach {
                precedingUser = message.id
            } else if message.isManualCorrectionReceipt, let summary = message.manualCorrectionSummary {
                if let precedingUser {
                    manualReceipts[precedingUser, default: []].append(summary)
                } else {
                    standaloneReceipts.append(Exchange(
                        turnID: message.id, date: message.date, userText: "[来自设备上的手动记录编辑]",
                        assistantText: summary, mediaAttachments: []
                    ))
                }
            }
        }
        let exchanges = standaloneReceipts + candidates.map { userMessage -> Exchange in
            let assistantMessage = userMessage.turnID.flatMap {
                assistantsByTurnID[$0]
            }
            var summaries: [String] = []
            if let correction = assistantMessage?.manualCorrectionSummary {
                summaries.append(correction)
            }
            summaries.append(contentsOf: manualReceipts[userMessage.id] ?? [])
            let corrections = summaries.isEmpty ? nil : summaries.joined(separator: "\n")
            let assistantText = [
                assistantMessage?.text,
                corrections.map { "[用户在回复卡片中的最新修订]\n\($0)" }
            ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
            let saved = userMessage.turnID.flatMap { canonicalTurns[$0] }
            let revision = AgentCanonicalTurn.fingerprint(
                user: userMessage.text, assistant: assistantMessage?.text,
                correction: corrections
            )
            return Exchange(
                turnID: userMessage.turnID ?? userMessage.id,
                date: userMessage.date,
                trustedTime: userMessage.turnID.flatMap { turnContexts[$0] },
                canonicalMessages: saved?.sourceFingerprint == revision ? saved?.messages : nil,
                userText: userMessage.text,
                assistantText: assistantText.isEmpty ? nil : assistantText,
                mediaAttachments: userMessage.mediaAttachments
            )
        }
        let forcedPrefixCount: Int = if forcedEvictedTurnIDs.isEmpty {
            0
        } else if let lastForcedIndex = exchanges.lastIndex(where: { forcedEvictedTurnIDs.contains($0.turnID) }) {
            lastForcedIndex + 1
        } else {
            0
        }
        let forcedEvicted = Array(exchanges.prefix(forcedPrefixCount))
        let eligible = Array(exchanges.dropFirst(forcedPrefixCount))

        var selected: [Exchange] = []
        var tokenCount = 0
        for exchange in eligible.reversed() {
            guard selected.count < max(0, maximumExchangeCount) else { break }
            let actualText = exchange.canonicalMessages.map {
                $0.map { frame in
                    frame.text + (frame.toolCalls ?? []).map { $0.name + $0.arguments }.joined()
                }.joined(separator: "\n")
            } ?? (exchange.userText + "\n" + (exchange.assistantText ?? ""))
            let exchangeTokens = estimatedTokens(actualText)
            if !selected.isEmpty,
               tokenCount + exchangeTokens > maximumEstimatedTokens
            {
                break
            }
            selected.append(exchange)
            tokenCount += exchangeTokens
        }
        return ConversationContextProjection(
            exchanges: Array(selected.reversed()),
            evictedExchanges: forcedEvicted + Array(eligible.dropLast(selected.count)),
            estimatedHistoryTokens: tokenCount,
            isOverBudget: tokenCount > maximumEstimatedTokens
        )
    }

    static func estimatedTokens(_ text: String) -> Int {
        var tokens = 0
        var asciiRun = 0
        func flushASCII() {
            guard asciiRun > 0 else { return }
            tokens += Int(ceil(Double(asciiRun) / 4.0))
            asciiRun = 0
        }
        for scalar in text.unicodeScalars {
            if scalar.isASCII {
                asciiRun += 1
            } else {
                flushASCII()
                tokens += 1
            }
        }
        flushASCII()
        return max(tokens, 1)
    }
}

enum HistoricalMediaSelectionPolicy {
    /// 压缩窗口内的历史画面保持在原消息上，保证 Prefix Cache 前缀不抖动。
    /// 被压缩或裁减的图片由模型按需调用 read_session_media 读取。
    static func selectedTurnIDs(
        exchanges: [ConversationContextProjection.Exchange],
        prunedMediaTurnIDs: Set<UUID> = []
    ) -> [UUID] {
        exchanges.filter {
            !prunedMediaTurnIDs.contains($0.turnID)
                && $0.mediaAttachments.contains { $0.kind == .image || $0.kind == .video }
        }.map(\.turnID)
    }

    static func imagePositionIndex(count: Int) -> String? {
        guard count > 0 else { return nil }
        let labels = (1 ... count).map { "第 \($0) 张" }.joined(separator: "、")
        return "图片位置索引：\(labels)。"
    }
}
