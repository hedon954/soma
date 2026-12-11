import Foundation

struct FoodProfileSuggestionInput: Equatable, Sendable {
    let id: UUID
    let canonicalName: String
    let variantSpec: String?
    let aliases: [String]
    let updatedAt: Date

    init(
        id: UUID,
        canonicalName: String,
        variantSpec: String? = nil,
        aliases: [String] = [],
        updatedAt: Date = .distantPast
    ) {
        self.id = id
        self.canonicalName = canonicalName
        self.variantSpec = variantSpec
        self.aliases = aliases
        self.updatedAt = updatedAt
    }
}

struct FoodProfileInputSuggestion: Identifiable, Equatable, Sendable {
    let id: UUID
    let canonicalName: String
    let variantSpec: String?
    /// 轻量辅助区分信息（仅规格或命中别名，绝不拼入热量或宏量数值）。
    let detailLabel: String?
    /// 点击后写入输入框的文本（单规格填规范名，同名多规格附规格消歧，不含营养数字）。
    let insertionText: String
    let updatedAt: Date
    let matchedRange: Range<String.Index>

    func applying(to draft: String) -> String {
        guard matchedRange.lowerBound >= draft.startIndex,
              matchedRange.upperBound <= draft.endIndex
        else {
            return insertionText
        }
        var updated = draft
        updated.replaceSubrange(matchedRange, with: insertionText)
        return updated
    }
}

enum CoachInputSuggestionKind: Equatable, Sendable {
    case exercise
    case foodProfile
}

enum CoachInputSuggestion: Identifiable, Equatable, Sendable {
    case exercise(ExerciseInputSuggestion)
    case foodProfile(FoodProfileInputSuggestion)

    var id: String {
        switch self {
        case let .exercise(item):
            "exercise:\(item.id.uuidString)"
        case let .foodProfile(item):
            "food:\(item.id.uuidString)"
        }
    }

    var kind: CoachInputSuggestionKind {
        switch self {
        case .exercise: .exercise
        case .foodProfile: .foodProfile
        }
    }
}

/// 教练输入框统一候选构建器：同时支持训练动作与常吃标品的前后 LIKE 模糊联想。
/// - 训练动作保持全草稿匹配与「动作名：最近一次训练数据」直填；
/// - 常吃标品支持多食物句尾片段提取与局部替换，点选后仅填标品名（不带营养数值），
///   由饮食分析 Skill 在发送后优先检索标品档案并按实际用量缩放。
enum CoachInputSuggestionBuilder {
    static let defaultLimit = 5

    private static let tokenSeparators = CharacterSet(charactersIn: "，,、；; \n\t：:+＋")

    private static let leadingContextPrefixes: [String] = [
        "早饭吃了", "早饭喝了", "早餐吃了", "早餐喝了",
        "午饭吃了", "午饭喝了", "午餐吃了", "午餐喝了",
        "晚饭吃了", "晚饭喝了", "晚餐吃了", "晚餐喝了",
        "加餐吃了", "加餐喝了", "夜宵吃了", "夜宵喝了",
        "又吃了", "又喝了", "还吃了", "还喝了",
        "吃了", "喝了", "加了", "配了", "还有", "以及", "加上",
        "早饭", "早餐", "午饭", "午餐", "晚饭", "晚餐", "加餐", "夜宵", "点心",
        "和", "跟", "与", "配"
    ]

    static func extractTrailingFoodToken(
        in draft: String
    ) -> (query: String, range: Range<String.Index>)? {
        guard !draft.isEmpty else { return nil }
        // 末尾已是空白时表示刚结束上一个词，不再继续弹出联想。
        if let last = draft.unicodeScalars.last, CharacterSet.whitespacesAndNewlines.contains(last) {
            return nil
        }

        var start = draft.startIndex
        if let separatorRange = draft.rangeOfCharacter(from: tokenSeparators, options: .backwards) {
            start = separatorRange.upperBound
        }
        guard start < draft.endIndex else { return nil }

        // 剥离句首常见餐次/动词前缀，仅在剥离后仍有非空关键词时生效。
        var tokenStart = start
        var didStrip = true
        while didStrip {
            didStrip = false
            let current = draft[tokenStart ..< draft.endIndex]
            for prefix in leadingContextPrefixes where current.hasPrefix(prefix) {
                let candidateStart = draft.index(tokenStart, offsetBy: prefix.count)
                if candidateStart < draft.endIndex {
                    tokenStart = candidateStart
                    didStrip = true
                    break
                }
            }
        }

        let query = String(draft[tokenStart ..< draft.endIndex])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !isPureQuantityToken(query) else { return nil }
        return (query, tokenStart ..< draft.endIndex)
    }

    static func foodProfileSuggestions(
        draft: String,
        foodProfiles: [FoodProfileSuggestionInput],
        limit: Int = defaultLimit
    ) -> [FoodProfileInputSuggestion] {
        guard limit > 0,
              let token = extractTrailingFoodToken(in: draft)
        else { return [] }

        let query = token.query
        let canonicalCounts = foodProfiles.reduce(into: [String: Int]()) { counts, profile in
            counts[normalizedKey(profile.canonicalName), default: 0] += 1
        }

        struct RankedFood {
            let suggestion: FoodProfileInputSuggestion
            let matchRank: Int
        }

        let ranked = foodProfiles.compactMap { profile -> RankedFood? in
            let name = profile.canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let spec = profile.variantSpec?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanSpec = (spec?.isEmpty == false) ? spec : nil

            let namePrefix = hasPrefix(name, query)
            let nameContains = name.localizedCaseInsensitiveContains(query)
            let specContains = cleanSpec?.localizedCaseInsensitiveContains(query) == true
            let matchedAlias = profile.aliases.first { $0.localizedCaseInsensitiveContains(query) }
            let aliasPrefix = matchedAlias.map { hasPrefix($0, query) } ?? false

            guard nameContains || specContains || matchedAlias != nil else { return nil }

            let hasDuplicateName = (canonicalCounts[normalizedKey(name)] ?? 0) > 1
            let insertionText: String = if hasDuplicateName, let cleanSpec {
                "\(name)（\(cleanSpec)）"
            } else {
                name
            }

            // 已经完整填入该标品名称时收起，方便用户继续输入用量。
            if query.compare(insertionText, options: [.caseInsensitive]) == .orderedSame {
                return nil
            }

            let detailLabel: String? = if let cleanSpec {
                cleanSpec
            } else if let matchedAlias, !nameContains {
                "别名：\(matchedAlias)"
            } else {
                nil
            }

            let matchRank = if namePrefix {
                0
            } else if aliasPrefix {
                1
            } else if nameContains {
                2
            } else {
                3
            }

            return RankedFood(
                suggestion: FoodProfileInputSuggestion(
                    id: profile.id,
                    canonicalName: name,
                    variantSpec: cleanSpec,
                    detailLabel: detailLabel,
                    insertionText: insertionText,
                    updatedAt: profile.updatedAt,
                    matchedRange: token.range
                ),
                matchRank: matchRank
            )
        }

        return ranked
            .sorted { lhs, rhs in
                if lhs.matchRank != rhs.matchRank {
                    return lhs.matchRank < rhs.matchRank
                }
                if lhs.suggestion.updatedAt != rhs.suggestion.updatedAt {
                    return lhs.suggestion.updatedAt > rhs.suggestion.updatedAt
                }
                return lhs.suggestion.insertionText
                    .localizedStandardCompare(rhs.suggestion.insertionText) == .orderedAscending
            }
            .prefix(limit)
            .map(\.suggestion)
    }

    static func suggestions(
        draft: String,
        exercises: [ExerciseInputSuggestionBuilder.ExerciseInput],
        recentCapacities: [ExerciseInputSuggestionBuilder.RecentCapacityInput],
        foodProfiles: [FoodProfileSuggestionInput],
        preferredKind: CoachInputSuggestionKind? = nil,
        limit: Int = defaultLimit
    ) -> [CoachInputSuggestion] {
        guard limit > 0 else { return [] }
        let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDraft.isEmpty else { return [] }

        var exerciseMatches = ExerciseInputSuggestionBuilder.suggestions(
            query: trimmedDraft,
            exercises: exercises,
            recentCapacities: recentCapacities,
            limit: limit
        )
        if exerciseMatches.count == 1, exerciseMatches[0].draftText == trimmedDraft {
            exerciseMatches = []
        }

        let foodMatches = foodProfileSuggestions(
            draft: draft,
            foodProfiles: foodProfiles,
            limit: limit
        )

        struct RankedEntry {
            let item: CoachInputSuggestion
            let preferredRank: Int
            let prefixRank: Int
            let recency: Date?
            let title: String
        }

        let foodQuery = extractTrailingFoodToken(in: draft)?.query ?? trimmedDraft
        var combined: [RankedEntry] = []
        combined.reserveCapacity(exerciseMatches.count + foodMatches.count)

        for item in exerciseMatches {
            combined.append(RankedEntry(
                item: .exercise(item),
                preferredRank: preferredKind == .exercise ? 0 : 1,
                prefixRank: hasPrefix(item.exerciseName, trimmedDraft) ? 0 : 1,
                recency: item.recentDate,
                title: item.exerciseName
            ))
        }
        for item in foodMatches {
            combined.append(RankedEntry(
                item: .foodProfile(item),
                preferredRank: preferredKind == .foodProfile ? 0 : 1,
                prefixRank: hasPrefix(item.canonicalName, foodQuery) ? 0 : 1,
                recency: item.updatedAt == .distantPast ? nil : item.updatedAt,
                title: item.insertionText
            ))
        }

        return combined
            .sorted { lhs, rhs in
                if lhs.preferredRank != rhs.preferredRank {
                    return lhs.preferredRank < rhs.preferredRank
                }
                if lhs.prefixRank != rhs.prefixRank {
                    return lhs.prefixRank < rhs.prefixRank
                }
                switch (lhs.recency, rhs.recency) {
                case let (left?, right?) where left != right:
                    return left > right
                case (nil, .some):
                    return false
                case (.some, nil):
                    return true
                default:
                    break
                }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
            .prefix(limit)
            .map(\.item)
    }

    private static func isPureQuantityToken(_ token: String) -> Bool {
        token.range(
            of: #"^\d+(?:\.\d+)?(?:ml|g|kg|kcal|大卡|千卡|盒|杯|瓶|袋|包|个|份|支|克|毫升|次|组)?$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    private static func hasPrefix(_ text: String, _ query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .anchored]) != nil
    }

    private static func normalizedKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
