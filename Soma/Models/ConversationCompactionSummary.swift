import Foundation
import SwiftData

@Model
final class ConversationCompactionSummary {
    @Attribute(.unique) var sessionKey: String
    var id: UUID
    var sessionID: UUID
    var summary: String
    var coveredTurnIDsData: Data
    var strategyRaw: String
    var updatedAt: Date

    init(
        sessionID: UUID,
        summary: String,
        coveredTurnIDs: [UUID],
        strategy: ConversationCompactionStrategy,
        updatedAt: Date = .now
    ) {
        id = UUID()
        self.sessionID = sessionID
        sessionKey = sessionID.uuidString.lowercased()
        self.summary = summary
        coveredTurnIDsData = (try? JSONEncoder().encode(coveredTurnIDs)) ?? Data()
        strategyRaw = strategy.rawValue
        self.updatedAt = updatedAt
    }

    var coveredTurnIDs: [UUID] {
        get {
            coverage?.turnIDs
                ?? (try? JSONDecoder().decode([UUID].self, from: coveredTurnIDsData)) ?? []
        }
        set {
            coveredTurnIDsData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    var coverage: ConversationSummaryCoverage? {
        get { try? JSONDecoder().decode(ConversationSummaryCoverage.self, from: coveredTurnIDsData) }
        set { coveredTurnIDsData = (try? JSONEncoder().encode(newValue)) ?? Data() }
    }

    var strategy: ConversationCompactionStrategy {
        get { ConversationCompactionStrategy(rawValue: strategyRaw) ?? .deterministic }
        set { strategyRaw = newValue.rawValue }
    }
}

enum ConversationCompactionStrategy: String, Codable, Sendable {
    case smallModel = "small_model"
    case standardModel = "standard_model"
    case deterministic
}

/// Versioned contents of the existing Data column; legacy UUID arrays remain readable.
struct ConversationSummaryCoverage: Codable, Equatable {
    var version = 1
    var turnIDs: [UUID]
    var fingerprints: [String]
    /// 超过供应商多媒体限制时，已按最老一半自动裁掉像素的历史 Turn ID。
    var prunedMediaTurnIDs: [UUID]?
    /// 超过供应商上下文 token 限制时，已强制移入摘要边界的历史 Turn ID。
    var forcedEvictedTurnIDs: [UUID]?

    var hasReactiveWatermarks: Bool {
        !(prunedMediaTurnIDs ?? []).isEmpty || !(forcedEvictedTurnIDs ?? []).isEmpty
    }

    func matchesSummarySource(_ other: Self?) -> Bool {
        guard let other else { return false }
        return turnIDs == other.turnIDs && fingerprints == other.fingerprints
    }
}

struct ConversationCompactionWatermarks: Equatable, Sendable {
    var prunedMediaTurnIDs: Set<UUID> = []
    var forcedEvictedTurnIDs: Set<UUID> = []
}
