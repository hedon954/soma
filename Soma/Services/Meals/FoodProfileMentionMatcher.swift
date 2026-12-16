import Foundation
import SwiftData

/// 用户原文里完整出现的常吃标品（ADR 0162）。只认完整规范名或别名，不做模糊猜测，
/// 这样输入框联想点选的标品一定命中，口语简称交给 `search_food_profiles`。
enum FoodProfileMentionMatcher {
    static let defaultLimit = 5

    static func mentionedIndices(
        in text: String,
        candidates: [FoodProfileSearchFields],
        limit: Int = defaultLimit
    ) -> [Int] {
        let haystack = key(text)
        guard !haystack.isEmpty, limit > 0 else { return [] }
        let hits = candidates.enumerated().compactMap { index, candidate -> (index: Int, position: Int, updatedAt: Date)? in
            let positions = ([candidate.canonicalName] + candidate.aliases)
                .map(key)
                .filter { $0.count >= 2 }
                .compactMap { name in
                    haystack.range(of: name).map { haystack.distance(from: haystack.startIndex, to: $0.lowerBound) }
                }
            return positions.min().map { (index, $0, candidate.updatedAt) }
        }
        return hits.sorted { lhs, rhs in
            if lhs.position != rhs.position {
                return lhs.position < rhs.position
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.index < rhs.index
        }
        .prefix(limit)
        .map(\.index)
    }

    private static func key(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined().lowercased()
    }
}

@MainActor
enum FoodProfileMentionContext {
    /// 追加到本轮冻结业务快照的一行；没有提及时返回 `nil`。
    static func line(for userText: String, in context: ModelContext) -> String? {
        let profiles = (try? context.fetch(FetchDescriptor<FoodProfile>())) ?? []
        guard !profiles.isEmpty else { return nil }
        let fields = profiles.map { profile in
            FoodProfileSearchFields(
                canonicalName: profile.canonicalName,
                variantSpec: profile.variantSpec,
                aliases: profile.aliases,
                barcode: profile.barcode,
                updatedAt: profile.updatedAt
            )
        }
        let mentioned = FoodProfileMentionMatcher.mentionedIndices(in: userText, candidates: fields)
            .map { profiles[$0] }
            .filter { $0.businessID != nil }
        guard !mentioned.isEmpty else { return nil }
        let entries = mentioned.map { profile in
            var detail = profile.referenceSummary
            if let servingGrams = profile.servingGrams {
                let unit = profile.referenceUnit == .milliliter ? "mL" : "g"
                detail += "；单份 \(servingGrams.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unit)"
            }
            return "#\(profile.businessID ?? 0) \(profile.displayTitle)（\(detail)）"
        }
        return "本轮提及的常吃标品（菜品直接传 food_profile_id，没说用量按 1 份）："
            + entries.joined(separator: "；")
    }
}
