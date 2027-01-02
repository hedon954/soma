import Foundation
import SwiftData

enum CoachMemoryKind: String, Codable, Sendable {
    case correction
}

enum CoachMemoryRecordType: String, Codable, CaseIterable, Sendable {
    case workout, meal, body, exercise
}

struct CoachMemoryEvidence: Codable, Equatable, Sendable {
    var userQuote: String
    var previousUnderstanding: String
    var correctedResult: String
    var recordedAt: Date
    var sourceTurnID: UUID?
    var sourceSessionID: UUID?
    var recordType: CoachMemoryRecordType?
    var recordID: Int64?
}

/// ADR 0179：目录（topic、usage）、结论、依据三层。
@Model
final class CoachMemory: BusinessIdentifiedModel {
    var id: UUID
    var businessID: Int64?
    var kindRaw: String
    var topic: String
    var usage: String
    var conclusion: String
    var evidenceData: Data
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), topic: String, usage: String, conclusion: String, evidence: [CoachMemoryEvidence] = [], now: Date = .now) {
        self.id = id
        kindRaw = CoachMemoryKind.correction.rawValue
        self.topic = topic
        self.usage = usage
        self.conclusion = conclusion
        evidenceData = (try? JSONEncoder().encode(evidence)) ?? Data()
        createdAt = now
        updatedAt = now
    }

    var evidence: [CoachMemoryEvidence] {
        get { (try? JSONDecoder().decode([CoachMemoryEvidence].self, from: evidenceData)) ?? [] }
        set { evidenceData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }
}

enum CoachMemoryPolicy {
    static let topicLimit = 20
    static let usageLimit = 40
    static let conclusionLimit = 150
    static let evidenceTextLimit = 200
    static let evidenceLimit = 5
    static let directoryBudget = 1500

    enum Field: String, Sendable {
        case topic
        case usage = "when_to_use"
        case conclusion

        var limit: Int {
            switch self {
            case .topic: topicLimit
            case .usage: usageLimit
            case .conclusion: conclusionLimit
            }
        }

        var title: String {
            switch self {
            case .topic: "主题"
            case .usage: "使用时机"
            case .conclusion: "结论"
            }
        }
    }

    static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func topicKey(_ topic: String) -> String {
        topic.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
    }

    /// 同一 Turn 只保留一条依据，整体只保留最近几条。
    static func appending(_ item: CoachMemoryEvidence, to evidence: [CoachMemoryEvidence]) -> [CoachMemoryEvidence] {
        let kept = evidence.filter { item.sourceTurnID == nil || $0.sourceTurnID != item.sourceTurnID }
        return Array((kept + [item]).suffix(evidenceLimit))
    }

    static func directory(_ rows: [(id: Int64, topic: String, usage: String)], budget: Int = directoryBudget) -> String {
        guard !rows.isEmpty else { return "" }
        let fitted = AgentContextSelection.fit(rows.map { "#\($0.id) \($0.topic)｜\($0.usage)" }, budget: budget)
        var lines = ["教练记忆目录（#memory_id 主题｜何时使用）。相关时先用 get_memories 读取："] + fitted.kept
        if fitted.omitted > 0 {
            lines.append("另有 \(fitted.omitted) 条未列出，可用 get_memories 的 query 查找。")
        }
        return lines.joined(separator: "\n")
    }
}
