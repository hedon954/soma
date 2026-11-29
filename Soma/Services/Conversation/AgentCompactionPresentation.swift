import Foundation

enum ConversationCompactionTrigger: String, Codable, Equatable, Sendable {
    case rollingWindow = "rolling_window"
    case contextOverflow = "context_overflow"
    case mediaOverflow = "media_overflow"

    var displayLabel: String {
        switch self {
        case .rollingWindow:
            "超出历史窗口"
        case .contextOverflow:
            "超出模型上下文上限"
        case .mediaOverflow:
            "超出模型媒体上限"
        }
    }
}

enum ConversationCompactionMode: String, Codable, Equatable, Sendable {
    case summary
    case mediaPrune = "media_prune"
}

struct AgentCompactionMetadata: Codable, Equatable, Sendable {
    var trigger: ConversationCompactionTrigger?
    var mode: ConversationCompactionMode?
    var strategy: ConversationCompactionStrategy?
    var provider: String?
    var model: String?
    var promptTokens: Int?
    var completionTokens: Int?
    var totalTokens: Int?
    var coveredTurnCount: Int?
    var newlyCompactedCount: Int?
    var prunedMediaTurnCount: Int?
    var remainingHistoryCount: Int?
    var remainingHistoricalFrames: Int?
    var summaryCharacters: Int?
    var durationMilliseconds: Int?

    enum CodingKeys: String, CodingKey {
        case trigger
        case mode
        case strategy
        case provider
        case model
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
        case coveredTurnCount = "covered_turn_count"
        case newlyCompactedCount = "newly_compacted_count"
        case prunedMediaTurnCount = "pruned_media_turn_count"
        case remainingHistoryCount = "remaining_history_count"
        case remainingHistoricalFrames = "remaining_historical_frames"
        case summaryCharacters = "summary_characters"
        case durationMilliseconds = "duration_ms"
    }

    var jsonString: String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decode(from raw: String?) -> AgentCompactionMetadata? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(AgentCompactionMetadata.self, from: data)
    }
}

struct AgentCompactionBadge: Equatable, Identifiable, Sendable {
    let label: String
    let value: String

    var id: String {
        "\(label):\(value)"
    }
}

struct AgentCompactionPresentation: Equatable, Sendable {
    var mode: ConversationCompactionMode
    var status: AgentTraceStatus
    var title: String
    var subtitle: String
    var detailBadges: [AgentCompactionBadge]
    var summaryMarkdown: String?
    var footerNote: String

    var hasExpandableContent: Bool {
        summaryMarkdown != nil || (!detailBadges.isEmpty && status != .running)
    }

    var systemImage: String {
        switch status {
        case .failed, .cancelled:
            "exclamationmark.circle.fill"
        case .running, .succeeded:
            mode == .mediaPrune ? "photo.stack" : "rectangle.compress.vertical"
        }
    }

    var accessibilityLabel: String {
        subtitle.isEmpty ? title : "\(title)，\(subtitle)"
    }

    static func make(for item: AgentTurnItem) -> AgentCompactionPresentation {
        make(
            title: item.title,
            status: item.status,
            output: item.output,
            metadataRaw: item.metadata,
            errorMessage: item.errorMessage,
            durationMilliseconds: item.endedAt.map {
                max(0, Int(($0.timeIntervalSince(item.startedAt) * 1000).rounded()))
            }
        )
    }

    static func make(for span: AgentTraceSpan) -> AgentCompactionPresentation {
        make(
            title: span.title,
            status: span.status,
            output: span.output,
            metadataRaw: span.metadata,
            errorMessage: span.errorMessage,
            durationMilliseconds: span.status == .running
                ? nil
                : max(0, Int(span.durationMilliseconds.rounded()))
        )
    }

    static func make(
        title: String,
        status: AgentTraceStatus,
        output: String?,
        metadataRaw: String?,
        errorMessage: String?,
        durationMilliseconds: Int?
    ) -> AgentCompactionPresentation {
        let metadata = AgentCompactionMetadata.decode(from: metadataRaw)
        let mode = metadata?.mode ?? .summary
        let cleanedOutput = output?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let summaryMarkdown = (cleanedOutput?.isEmpty == false) ? cleanedOutput : nil
        let resolvedTitle = resolvedDisplayTitle(
            explicitTitle: title,
            mode: mode,
            status: status
        )
        let effectiveDurationMs = metadata?.durationMilliseconds ?? durationMilliseconds
        let effectiveChars = metadata?.summaryCharacters ?? summaryMarkdown?.count
        let subtitle = buildSubtitle(
            mode: mode,
            status: status,
            metadata: metadata,
            summaryCharacters: effectiveChars,
            errorMessage: errorMessage
        )
        let badges = buildBadges(
            mode: mode,
            status: status,
            metadata: metadata,
            summaryCharacters: effectiveChars,
            durationMilliseconds: effectiveDurationMs
        )
        let footerNote = mode == .mediaPrune
            ? "原图与视频仍完整保存在本机，后续提及或需要核对细节时教练会自动按需重看。"
            : "后续对话将依据上述摘要衔接更早内容，原始聊天与健康/训练记录仍保存在本机。"

        return AgentCompactionPresentation(
            mode: mode,
            status: status,
            title: resolvedTitle,
            subtitle: subtitle,
            detailBadges: badges,
            summaryMarkdown: summaryMarkdown,
            footerNote: footerNote
        )
    }

    static func strategyLabel(_ strategy: ConversationCompactionStrategy) -> String {
        switch strategy {
        case .smallModel:
            "小模型"
        case .standardModel:
            "标准模型"
        case .deterministic:
            "本地摘录"
        }
    }

    private static func resolvedDisplayTitle(
        explicitTitle: String,
        mode: ConversationCompactionMode,
        status: AgentTraceStatus
    ) -> String {
        let trimmed = explicitTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        switch (mode, status) {
        case (.summary, .running):
            return "正在压缩更早对话…"
        case (.summary, .succeeded):
            return "已压缩更早对话"
        case (.summary, .cancelled):
            return "已取消上下文压缩"
        case (.summary, .failed):
            return "上下文压缩未完成"
        case (.mediaPrune, .running):
            return "正在裁减历史媒体…"
        case (.mediaPrune, .succeeded):
            return "已裁减更早历史媒体"
        case (.mediaPrune, .cancelled):
            return "已取消历史媒体裁减"
        case (.mediaPrune, .failed):
            return "历史媒体裁减未完成"
        }
    }

    private static func buildSubtitle(
        mode: ConversationCompactionMode,
        status: AgentTraceStatus,
        metadata: AgentCompactionMetadata?,
        summaryCharacters: Int?,
        errorMessage: String?
    ) -> String {
        if let error = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !error.isEmpty,
           status == .failed
        {
            return error
        }

        var parts: [String] = []
        if let trigger = metadata?.trigger {
            parts.append(trigger.displayLabel)
        }
        switch mode {
        case .summary:
            if let newly = metadata?.newlyCompactedCount, newly > 0,
               let covered = metadata?.coveredTurnCount, covered > newly
            {
                parts.append(status == .running
                    ? "正在整合新增 \(newly) 轮（共 \(covered) 轮）"
                    : "新增 \(newly) 轮 · 共覆盖 \(covered) 轮")
            } else if let covered = metadata?.coveredTurnCount, covered > 0 {
                parts.append(status == .running
                    ? "正在整理前 \(covered) 轮对话"
                    : "已整合前 \(covered) 轮")
            }
            if status == .succeeded {
                if let strategy = metadata?.strategy {
                    parts.append(strategyLabel(strategy))
                }
                if let chars = summaryCharacters, chars > 0 {
                    parts.append("\(chars.formatted()) 字")
                }
            }
        case .mediaPrune:
            if let pruned = metadata?.prunedMediaTurnCount, pruned > 0 {
                parts.append(status == .running
                    ? "正在移出前 \(pruned) 轮历史媒体"
                    : "移出前 \(pruned) 轮历史媒体")
            }
            if status == .succeeded, let remaining = metadata?.remainingHistoricalFrames {
                parts.append("保留 \(remaining) 张历史图")
            }
        }
        return parts.joined(separator: " · ")
    }

    private static func buildBadges(
        mode: ConversationCompactionMode,
        status: AgentTraceStatus,
        metadata: AgentCompactionMetadata?,
        summaryCharacters: Int?,
        durationMilliseconds: Int?
    ) -> [AgentCompactionBadge] {
        var badges: [AgentCompactionBadge] = []
        if let trigger = metadata?.trigger {
            badges.append(.init(label: "触发", value: trigger.displayLabel))
        }
        switch mode {
        case .summary:
            if let covered = metadata?.coveredTurnCount, covered > 0 {
                let value = if let newly = metadata?.newlyCompactedCount,
                               newly > 0, newly < covered
                {
                    "新增 \(newly) 轮 / 共 \(covered) 轮"
                } else {
                    "前 \(covered) 轮"
                }
                badges.append(.init(label: "范围", value: value))
            }
            if let remaining = metadata?.remainingHistoryCount {
                badges.append(.init(label: "保留原文", value: "最近 \(remaining) 轮"))
            }
            if status == .succeeded, let strategy = metadata?.strategy {
                badges.append(.init(label: "方式", value: strategyLabel(strategy)))
            }
            if status == .succeeded, let chars = summaryCharacters, chars > 0 {
                badges.append(.init(label: "摘要", value: "\(chars.formatted()) 字"))
            }
        case .mediaPrune:
            if let pruned = metadata?.prunedMediaTurnCount, pruned > 0 {
                badges.append(.init(label: "裁减", value: "前 \(pruned) 轮媒体"))
            }
            if let remaining = metadata?.remainingHistoricalFrames {
                badges.append(.init(label: "剩余", value: "\(remaining) 张历史图片"))
            }
        }
        if status != .running, let ms = durationMilliseconds, ms > 0 {
            badges.append(.init(label: "耗时", value: formattedDuration(ms)))
        }
        return badges
    }

    private static func formattedDuration(_ milliseconds: Int) -> String {
        if milliseconds < 1000 {
            return "\(milliseconds)ms"
        }
        let seconds = Double(milliseconds) / 1000
        return "\(seconds.formatted(.number.precision(.fractionLength(1))))s"
    }
}
