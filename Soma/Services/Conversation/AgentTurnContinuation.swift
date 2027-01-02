import Foundation
import SwiftData

/// ADR 0175：澄清之后把原请求交给下一轮。随 `AgentJobContextSnapshot` 持久化。
struct AgentTurnContinuation: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case answer
        case composer
    }

    struct Exchange: Codable, Equatable, Sendable {
        var question: String
        var answer: String
        var fromComposer: Bool
        /// 这次问答是联网搜索授权时，按提交时的授权状态附给模型的说明。
        var webSearchNote: String? = nil
    }

    var followsWebSearchConsent: Bool {
        exchanges.last?.webSearchNote != nil
    }

    mutating func noteWebSearchConsent(_ consent: WebSearchConsent) {
        guard followsWebSearchConsent, let last = exchanges.indices.last else { return }
        exchanges[last].webSearchNote = WebSearchConsentPrompt.guidance(consent, fromComposer: exchanges[last].fromComposer)
    }

    var rootTurnID: UUID
    var turnIDs: [UUID]
    var originalText: String
    var exchanges: [Exchange]
    var attachments: [MediaAttachmentReference]
    var businessDate: Date
    var defaultOccurredAt: Date
    var toolNames: [String]
    var skillID: String?
    var shortcutID: String?
    var completedWrites: [String]
    var source: Source

    /// 链上出现过输入框消息时，是否仍在继续原请求由模型判断。
    var isExplicit: Bool {
        source == .answer && !exchanges.contains(where: \.fromComposer)
    }

    static let mediaTools: Set<AgentToolName> = [
        .createWorkout, .updateWorkout, .createMeal, .updateMeal, .createBodyEntry, .updateBody, .updateGym
    ]

    func media(for call: AgentToolCall, current: [MediaAttachmentReference]) -> [MediaAttachmentReference] {
        guard current.isEmpty, !attachments.isEmpty else { return current }
        let inherits = isExplicit
            ? Self.mediaTools.contains(call.name) || call.name == .proposeFoodProfile
            : Self.mediaTools.contains(call.name) && call.arguments.attachOriginalMedia == true
        guard inherits else { return current }
        return call.name == .updateGym ? attachments.filter { $0.kind == .image } : attachments
    }

    func sourceText(current: String) -> String {
        guard isExplicit, !ScheduleDraftAnswerText.requiresSelection(userText: current) else { return current }
        return ([originalText] + exchanges.filter { $0.webSearchNote == nil }.map(\.answer)).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func promptText(currentDefault: Date, timeZone: TimeZone, skill: String?) -> String {
        var lines = ["[澄清续接]"]
        if isExplicit {
            lines.append("本轮是用户对你上一个问题的回答。原始请求的授权在本轮继续有效，请把原始请求做完。")
        } else {
            lines.append("上一条回复里有待回答的问题，这条消息（或此前某一步）来自输入框。先判断用户是在回答还是换了话题：是回答就继续完成原始请求，原请求的授权继续有效；换了话题就忽略本段，只处理当前消息。")
        }
        lines.append("原始请求（turn_id=\(rootTurnID.uuidString.lowercased())）：\(originalText.isEmpty ? "（仅附件）" : originalText)")
        for exchange in exchanges {
            lines.append("问：\(exchange.question)\n\(exchange.fromComposer ? "用户随后在输入框发送" : "答")：\(exchange.answer)")
            if let note = exchange.webSearchNote, !note.isEmpty {
                lines.append(note)
            }
        }
        if !completedWrites.isEmpty {
            lines.append("此前已完成、不要重复的写入：\n" + completedWrites.map { "- " + $0 }.joined(separator: "\n"))
        }
        if !attachments.isEmpty {
            lines.append(isExplicit
                ? "原始请求带有 \(attachments.count) 个附件，本轮写入记录时会自动保存到该记录。"
                : "原始请求带有 \(attachments.count) 个附件。确认在继续原请求且附件属于这条记录时，在写入工具上传 attach_original_media=true；标品工具用上面的 turn_id 填 source_turn_id。")
        }
        if !isExplicit, abs(currentDefault.timeIntervalSince(defaultOccurredAt)) >= 60 {
            lines.append("原始请求的默认记录时间是 \(AgentTimestamp.string(defaultOccurredAt, in: timeZone))；继续原请求时用它填 occurred_at。")
        }
        if !isExplicit, let skill, !skill.isEmpty {
            lines.append("原始请求使用的 Skill（仅在继续原请求时参考）：\n\(skill)")
        }
        return lines.joined(separator: "\n")
    }
}

extension AgentJob {
    var continuation: AgentTurnContinuation? {
        contextSnapshot?.continuation
    }

    func apply(_ continuation: AgentTurnContinuation?) {
        guard let continuation else { return }
        var snapshot = contextSnapshot
        snapshot?.continuation = continuation
        if continuation.isExplicit {
            defaultOccurredAt = continuation.defaultOccurredAt
            snapshot?.envelope?.trustedTime.defaultOccurredAt = continuation.defaultOccurredAt
        }
        contextSnapshot = snapshot
    }
}

@MainActor
enum AgentTurnContinuationBuilder {
    /// 紧邻的上一条用户消息对应的回复仍在等待回答时，返回该回复。
    static func pendingQuestion(sessionID: UUID, in context: ModelContext) -> (CoachMessage, AgentUserQuestionRequest)? {
        let target: UUID? = sessionID
        var users = FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.sessionID == target && !$0.isFromCoach },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        users.fetchLimit = 1
        guard let turnID = (try? context.fetch(users))?.first?.turnID else { return nil }
        let turn: UUID? = turnID
        var replies = FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.turnID == turn && $0.isFromCoach },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        replies.fetchLimit = 1
        guard let reply = (try? context.fetch(replies))?.first,
              let request = try? ConversationQuestionAnswers.activeRequest(from: reply, sessionID: sessionID, in: context)
        else { return nil }
        return (reply, request)
    }

    static func job(turnID: UUID, in context: ModelContext) -> AgentJob? {
        var descriptor = FetchDescriptor<AgentJob>(
            predicate: #Predicate { $0.turnID == turnID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    static func make(
        from reply: CoachMessage,
        request: AgentUserQuestionRequest,
        answer: String,
        source: AgentTurnContinuation.Source,
        in context: ModelContext
    ) -> AgentTurnContinuation? {
        guard let turnID = reply.turnID, let job = job(turnID: turnID, in: context) else { return nil }
        let exchange = AgentTurnContinuation.Exchange(
            question: request.questions.map(\.question).joined(separator: " / "),
            answer: answer,
            fromComposer: source == .composer,
            webSearchNote: request.isWebSearchConsent == true ? "" : nil
        )
        let writes = ((try? context.fetch(FetchDescriptor<AgentMutationReceipt>(
            predicate: #Predicate { $0.turnID == turnID },
            sortBy: [SortDescriptor(\.createdAt)]
        ))) ?? []).filter { $0.status == .committed }.compactMap { $0.result?.message }

        if var previous = job.continuation {
            previous.turnIDs.append(turnID)
            let wasExplicit = previous.isExplicit
            previous.exchanges = previous.exchanges.map {
                var item = $0
                item.webSearchNote = item.webSearchNote.map { _ in "" }
                return item
            }
            previous.exchanges = Array((previous.exchanges + [exchange]).suffix(6))
            if !wasExplicit, !previous.exchanges.contains(where: \.fromComposer) {
                previous.exchanges[0].fromComposer = true
            }
            previous.completedWrites += writes
            if !job.mediaAttachments.isEmpty {
                previous.attachments = job.mediaAttachments
            }
            previous.source = source
            return previous
        }
        return AgentTurnContinuation(
            rootTurnID: turnID,
            turnIDs: [turnID],
            originalText: job.userText,
            exchanges: [exchange],
            attachments: job.mediaAttachments,
            businessDate: job.effectiveBusinessDate ?? job.stableDefaultOccurredAt,
            defaultOccurredAt: job.stableDefaultOccurredAt,
            toolNames: job.contextSnapshot?.configuration?.tools.map(\.name.rawValue) ?? [],
            skillID: job.selectedSkillID,
            shortcutID: job.selectedShortcutID,
            completedWrites: writes,
            source: source
        )
    }
}
