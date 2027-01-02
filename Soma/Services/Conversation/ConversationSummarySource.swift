import CryptoKit
import Foundation

enum ConversationSummarySource {
    static let maximumSummaryCharacters = 6000
    static let maximumBatchTokens = 40000

    static func text(_ exchange: ConversationContextProjection.Exchange) -> String {
        """
        turn_id=\(exchange.turnID.uuidString.lowercased()) sent_at=\(AgentTimestamp.string(exchange.date))
        \(exchange.trustedTime?.promptText ?? "历史时区与业务日期未知；不得用本轮日期替代。")
        user: \(exchange.userText)
        assistant: \(exchange.assistantText ?? "（无完成回复，不代表没有已成功的写入）")
        \(mediaLine(exchange))
        原生执行资料：\(exchange.canonicalMessages.map { $0.map(\.text).joined(separator: "\n") } ?? "无")
        """
    }

    static func coverage(_ exchanges: [ConversationContextProjection.Exchange]) -> ConversationSummaryCoverage {
        ConversationSummaryCoverage(turnIDs: exchanges.map(\.turnID), fingerprints: exchanges.map {
            SHA256.hash(data: Data(text($0).utf8)).map { String(format: "%02x", $0) }.joined()
        })
    }

    static func batches(_ exchanges: [ConversationContextProjection.Exchange]) -> [[ConversationContextProjection.Exchange]] {
        var batches: [[ConversationContextProjection.Exchange]] = []
        var batch: [ConversationContextProjection.Exchange] = []
        var tokens = 0
        for exchange in exchanges {
            let cost = ConversationContextProjection.estimatedTokens(boundedText(exchange))
            if !batch.isEmpty, tokens + cost > maximumBatchTokens {
                batches.append(batch)
                batch = []
                tokens = 0
            }
            batch.append(exchange)
            tokens += cost
        }
        if !batch.isEmpty {
            batches.append(batch)
        }
        return batches
    }

    static func boundedText(_ exchange: ConversationContextProjection.Exchange) -> String {
        let value = text(exchange)
        guard value.count > 12000 else { return value }
        return String(value.prefix(8000)) + "\n[原文过长，仅保留首尾；精确信息须按来源回查]\n" + value.suffix(3600)
    }

    static func input(existing: String?, exchanges: [ConversationContextProjection.Exchange]) -> String {
        SomaPrompt.text("conversation_summary_user_prompt", [
            "existing": existing ?? "无已有摘要。",
            "exchanges": exchanges.map(boundedText).joined(separator: "\n\n")
        ])
    }

    static func deterministic(existing: String?, exchanges: [ConversationContextProjection.Exchange]) -> String {
        let additions = exchanges.map {
            let media = mediaLine($0)
            return "- [\($0.turnID.uuidString.lowercased()) \(AgentTimestamp.string($0.date))] 用户：\($0.userText.prefix(120))；"
                + "回复：\(($0.assistantText ?? "无完成回复").prefix(160)) \(media)"
        }
        var lines: [String] = []
        var size = 100
        for line in ((existing?.components(separatedBy: "\n") ?? []) + additions).reversed() {
            guard size + line.count + 1 <= maximumSummaryCharacters else { break }
            lines.append(line)
            size += line.count + 1
        }
        return "[有界历史摘录；内容可能省略，精确信息须回查来源；不作为当前状态或授权]\n" + lines.reversed().joined(separator: "\n")
    }

    static func normalizedModelSummary(_ raw: String) -> String? {
        let extracted = extractSummary(from: raw)
        guard !extracted.isEmpty, extracted.count <= maximumSummaryCharacters else {
            return nil
        }
        return extracted
    }

    /// 剥离 `<analysis>` 自检草稿并提取 `<summary>` 正文，确保落盘、下轮注入与
    /// 教练页展示的都是干净的结构化摘要；兼容未输出标签的小模型与截断响应。
    static func extractSummary(from raw: String) -> String {
        let normalizedLineEndings = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if let summary = lastTagContent(named: "summary", in: normalizedLineEndings) {
            return cleanExtractedSummary(summary)
        }

        let withoutAnalysis = stripTagBlocks(named: "analysis", in: normalizedLineEndings)
        if let openSummaryRange = lastOpeningTag(named: "summary", in: withoutAnalysis) {
            let tail = String(withoutAnalysis[openSummaryRange.upperBound...])
            return cleanExtractedSummary(tail)
        }

        // 若模型在 `<analysis>` 内被截断且尚未输出 `<summary>`，拒绝把内部草稿当正式摘要保存。
        if hasUnclosedOpeningTag(named: "analysis", in: withoutAnalysis) {
            return ""
        }

        return cleanExtractedSummary(withoutAnalysis)
    }

    private static func lastTagContent(named tag: String, in text: String) -> String? {
        let pattern = "(?is)<\(tag)\\b[^>]*>(.*?)</\(tag)\\s*>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        guard let match = regex.matches(in: text, range: range).last,
              match.numberOfRanges > 1,
              let innerRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }
        return String(text[innerRange])
    }

    private static func stripTagBlocks(named tag: String, in text: String) -> String {
        text.replacingOccurrences(
            of: "(?is)<\(tag)\\b[^>]*>.*?</\(tag)\\s*>",
            with: "",
            options: .regularExpression
        )
    }

    private static func lastOpeningTag(named tag: String, in text: String) -> Range<String.Index>? {
        let pattern = "(?is)<\(tag)\\b[^>]*>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        guard let match = regex.matches(in: text, range: range).last else { return nil }
        return Range(match.range, in: text)
    }

    private static func hasUnclosedOpeningTag(named tag: String, in text: String) -> Bool {
        text.range(of: "(?is)<\(tag)\\b[^>]*>", options: .regularExpression) != nil
    }

    private static func cleanExtractedSummary(_ text: String) -> String {
        var cleaned = stripTagBlocks(named: "analysis", in: text)
        cleaned = cleaned.replacingOccurrences(
            of: #"(?is)</?(?:summary|analysis)\s*>"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"\n{3,}"#,
            with: "\n\n",
            options: .regularExpression
        )
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func mediaLine(_ exchange: ConversationContextProjection.Exchange) -> String {
        let images = exchange.imageAttachmentCount
        let videos = exchange.videoAttachmentCount
        guard images > 0 || videos > 0 else { return "附件：无。" }
        let index = HistoricalMediaSelectionPolicy.imagePositionIndex(count: images).map { " \($0)" } ?? ""
        return "附件：\(images) 张图片、\(videos) 个视频。\(index)画面字节不进入摘要。"
    }
}
