import Foundation

struct FoodProfileSearchFields: Equatable, Sendable {
    var canonicalName: String
    var variantSpec: String?
    var aliases: [String]
    var barcode: String?
    var updatedAt: Date
}

/// `search_food_profiles` 的检索排序（ADR 0162）：整串命中优先；否则按词匹配，
/// 用量词只用于偏好同规格，其余每个词都须在名称、规格、别名或条码里包含或按中文有序子序列命中。
enum FoodProfileSearchMatcher {
    private static let separators = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "，,、；;：:+＋/／（）()·"))

    private static let quantityPattern = #"^(?:约|大约)?(?:\d+(?:\.\d+)?|[半一二两三四五六七八九十]+)"#
        + #"(?:ml|毫升|l|升|g|克|kg|千克|盒|杯|瓶|袋|包|个|份|支|罐|片|根|块|勺|碗)?$"#

    private struct Ranked {
        let index: Int
        let tier: Int
        let quantityHits: Int
        let span: Int
        let updatedAt: Date
    }

    static func rankedIndices(query: String, candidates: [FoodProfileSearchFields]) -> [Int] {
        let wholeKey = key(query)
        guard !wholeKey.isEmpty else { return [] }
        let tokens = query.components(separatedBy: separators).map(key).filter { !$0.isEmpty }
        let quantityTokens = tokens.filter(isQuantityToken)
        let requiredTokens = tokens.filter { !isQuantityToken($0) }

        let ranked = candidates.enumerated().compactMap { index, candidate -> Ranked? in
            let nameKeys = [key(candidate.canonicalName)] + candidate.aliases.map(key)
            let specKey = key(candidate.variantSpec ?? "")
            let haystacks = nameKeys + [specKey, key(candidate.barcode ?? "")]
            let quantityHits = quantityTokens.filter { !specKey.isEmpty && specKey.contains($0) }.count

            if haystacks.contains(where: { $0.contains(wholeKey) }) {
                return Ranked(index: index, tier: 0, quantityHits: quantityHits, span: 0, updatedAt: candidate.updatedAt)
            }
            guard !requiredTokens.isEmpty else { return nil }

            var tier = 1
            var span = 0
            for token in requiredTokens {
                if haystacks.contains(where: { $0.contains(token) }) {
                    continue
                }
                guard ExerciseInputSuggestionBuilder.containsCJK(token), token.count >= 2,
                      let best = nameKeys.compactMap({ ExerciseInputSuggestionBuilder.subsequenceSpan(token, in: $0) }).min()
                else {
                    return nil
                }
                tier = 2
                span += best
            }
            return Ranked(index: index, tier: tier, quantityHits: quantityHits, span: span, updatedAt: candidate.updatedAt)
        }

        return ranked.sorted { lhs, rhs in
            if lhs.tier != rhs.tier {
                return lhs.tier < rhs.tier
            }
            if lhs.quantityHits != rhs.quantityHits {
                return lhs.quantityHits > rhs.quantityHits
            }
            if lhs.span != rhs.span {
                return lhs.span < rhs.span
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.index < rhs.index
        }.map(\.index)
    }

    private static func key(_ text: String) -> String {
        text.components(separatedBy: separators).joined().lowercased()
    }

    private static func isQuantityToken(_ token: String) -> Bool {
        token.range(of: quantityPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
