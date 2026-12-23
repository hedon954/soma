import Foundation
import SwiftData

/// 体重相对最近记录大幅变化时，先确认再写入。
enum BodyWeightChangeGuard {
    static let absoluteThresholdKG = 10.0
    static let relativeThreshold = 0.15

    static func isLargeChange(candidateKG: Double, baselineKG: Double) -> Bool {
        let delta = abs(candidateKG - baselineKG)
        if delta >= absoluteThresholdKG {
            return true
        }
        guard baselineKG > 0 else { return false }
        return delta / baselineKG >= relativeThreshold
    }

    static func userConfirmed(candidateKG: Double, sourceText: String) -> Bool {
        let compact = sourceText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .lowercased()
        let shortConfirmations = ["确认", "没错", "是的", "对", "确定", "可以", "保存", "保存吧"]
        if shortConfirmations.contains(compact) {
            return true
        }
        let confirmTokens = ["确认", "没错", "是的", "对的", "就是", "确定"]
        guard confirmTokens.contains(where: { compact.contains($0) }) else {
            return false
        }
        return containsNumber(candidateKG, in: sourceText)
    }

    static func rejectionMessage(candidateKG: Double, baselineKG: Double) -> String {
        let candidate = String(format: "%.1f", candidateKG)
        let baseline = String(format: "%.1f", baselineKG)
        let delta = String(format: "%.1f", abs(candidateKG - baselineKG))
        return "这次体重 \(candidate) kg，与最近记录 \(baseline) kg 相差 \(delta) kg。"
            + "请先向用户确认数值和单位。用户确认前不要写入；确认后把确认原话作为当前消息再调用。"
    }

    @MainActor
    static func rejectionIfNeeded(
        candidateKG: Double?,
        excluding businessID: Int64?,
        sourceText: String,
        in context: ModelContext
    ) -> AgentToolResult? {
        guard let candidateKG,
              let baselineKG = baselineWeightKG(excluding: businessID, in: context),
              isLargeChange(candidateKG: candidateKG, baselineKG: baselineKG),
              !userConfirmed(candidateKG: candidateKG, sourceText: sourceText)
        else {
            return nil
        }
        return .failure(
            rejectionMessage(candidateKG: candidateKG, baselineKG: baselineKG),
            code: "needs_confirmation",
            field: "weight",
            expected: "user confirmation of the kilogram value"
        )
    }

    @MainActor
    static func baselineWeightKG(
        excluding businessID: Int64?,
        in context: ModelContext
    ) -> Double? {
        var descriptor = FetchDescriptor<BodyEntry>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 50
        let entries = (try? context.fetch(descriptor)) ?? []
        return entries.first { entry in
            if let businessID, entry.businessID == businessID {
                return false
            }
            return (entry.weight ?? 0) > 0
        }?.weight
    }

    private static func containsNumber(_ value: Double, in text: String) -> Bool {
        let candidates = [
            String(format: "%.1f", value),
            String(format: "%.0f", value),
            value.formatted(.number.precision(.fractionLength(0 ... 1)))
        ]
        return candidates.contains { text.contains($0) }
    }
}
