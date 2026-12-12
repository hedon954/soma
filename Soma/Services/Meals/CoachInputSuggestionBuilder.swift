import Foundation

struct FoodProfileSuggestionInput: Equatable, Sendable {
    let id: UUID
    let canonicalName: String
    let variantSpec: String?
    let aliases: [String]
    let updatedAt: Date
    let trimmedName: String
    let cleanSpec: String?
    let normalizedExactKey: String
    let normalizedNameKey: String
    let normalizedAliasEntries: [(raw: String, key: String)]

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
        let trimmed = canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
        trimmedName = trimmed
        let trimmedSpec = variantSpec?.trimmingCharacters(in: .whitespacesAndNewlines)
        cleanSpec = (trimmedSpec?.isEmpty == false) ? trimmedSpec : nil
        normalizedExactKey = trimmed.lowercased()
        normalizedNameKey = ExerciseInputSuggestionBuilder.searchKey(trimmed)
        normalizedAliasEntries = aliases.compactMap { alias in
            let key = ExerciseInputSuggestionBuilder.searchKey(alias)
            guard !key.isEmpty else { return nil }
            return (alias, key)
        }
    }

    static func == (lhs: FoodProfileSuggestionInput, rhs: FoodProfileSuggestionInput) -> Bool {
        lhs.id == rhs.id
            && lhs.canonicalName == rhs.canonicalName
            && lhs.variantSpec == rhs.variantSpec
            && lhs.aliases == rhs.aliases
            && lhs.updatedAt == rhs.updatedAt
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
    let matchQualityRank: Int

    init(
        id: UUID,
        canonicalName: String,
        variantSpec: String?,
        detailLabel: String?,
        insertionText: String,
        updatedAt: Date,
        matchedRange: Range<String.Index>,
        matchQualityRank: Int = 0
    ) {
        self.id = id
        self.canonicalName = canonicalName
        self.variantSpec = variantSpec
        self.detailLabel = detailLabel
        self.insertionText = insertionText
        self.updatedAt = updatedAt
        self.matchedRange = matchedRange
        self.matchQualityRank = matchQualityRank
    }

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

/// 教练输入框统一候选构建器：训练动作与常吃标品同一次按键一起匹配，各自只看句尾活跃片段。
/// - 训练动作先对全量未归档动作库做精确 / 前缀 / 别名 / 包含 / 多词 / 中文有序子序列匹配，
///   再从动作双向索引直接带出最近一条有效训练数据；
/// - 常吃标品支持多食物句尾片段提取与局部替换，点选后仅填标品名（不带营养数值），
///   由饮食分析 Skill 在发送后优先检索标品档案并按实际用量缩放。
enum CoachInputSuggestionBuilder {
    static let defaultLimit = 5

    private static let foodTokenSeparators = CharacterSet(
        charactersIn: "，,、；; \n\t：:+＋"
    )
    private static let exerciseClauseSeparators = CharacterSet(
        charactersIn: "，,、；;\n\t：:+＋。！？!?"
    )

    private static let leadingFoodContextPrefixes: [String] = [
        "早饭吃了", "早饭喝了", "早餐吃了", "早餐喝了",
        "午饭吃了", "午饭喝了", "午餐吃了", "午餐喝了",
        "晚饭吃了", "晚饭喝了", "晚餐吃了", "晚餐喝了",
        "加餐吃了", "加餐喝了", "夜宵吃了", "夜宵喝了",
        "又吃了", "又喝了", "还吃了", "还喝了",
        "吃了", "喝了", "加了", "配了", "还有", "以及", "加上",
        "早饭", "早餐", "午饭", "午餐", "晚饭", "晚餐", "加餐", "夜宵", "点心",
        "和", "跟", "与", "配"
    ]

    private static let leadingExerciseContextPrefixes: [String] = [
        "今天练了", "今天做了", "刚刚练了", "刚刚做了", "刚才练了", "刚才做了",
        "昨天练了", "昨天做了", "刚练了", "刚做了", "又练了", "又做了",
        "还练了", "还做了", "继续记录", "继续练", "继续做", "准备练", "准备做", "想练",
        "练了", "做了", "练完", "做完", "记录", "补记",
        "今天", "昨天", "刚刚", "刚才", "还有", "以及", "加上"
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
        if let separatorRange = draft.rangeOfCharacter(from: foodTokenSeparators, options: .backwards) {
            start = separatorRange.upperBound
        }
        guard start < draft.endIndex else { return nil }

        let tokenStart = stripLeadingPrefixes(
            in: draft,
            from: start,
            prefixes: leadingFoodContextPrefixes
        )
        let query = String(draft[tokenStart ..< draft.endIndex])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !isPureQuantityOrWorkoutParameterToken(query) else { return nil }
        return (query, tokenStart ..< draft.endIndex)
    }

    /// 提取当前正在输入的训练动作片段：
    /// - 保留空格分隔的多词动作（如「上斜 哑铃」「Barbell Bench」）；
    /// - 遇到标点 / 冒号（如点击建议后的「卧推：65kg 8×4组」）或末尾数字参数（如「卧推 60kg」）自动收起。
    static func extractTrailingExerciseToken(
        in draft: String
    ) -> (query: String, range: Range<String.Index>)? {
        guard !draft.isEmpty else { return nil }
        if let last = draft.unicodeScalars.last, CharacterSet.whitespacesAndNewlines.contains(last) {
            return nil
        }

        var start = draft.startIndex
        if let separatorRange = draft.rangeOfCharacter(from: exerciseClauseSeparators, options: .backwards) {
            start = separatorRange.upperBound
        }
        while start < draft.endIndex, draft[start].isWhitespace {
            start = draft.index(after: start)
        }
        guard start < draft.endIndex else { return nil }

        let tokenStart = stripLeadingPrefixes(
            in: draft,
            from: start,
            prefixes: leadingExerciseContextPrefixes
        )
        let query = String(draft[tokenStart ..< draft.endIndex])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }

        if isPureQuantityOrWorkoutParameterToken(query) {
            return nil
        }
        if let lastWord = query.split(whereSeparator: \.isWhitespace).last,
           isPureQuantityOrWorkoutParameterToken(String(lastWord))
        {
            return nil
        }
        return (query, tokenStart ..< draft.endIndex)
    }

    static func canonicalNameCounts(
        for foodProfiles: [FoodProfileSuggestionInput]
    ) -> [String: Int] {
        foodProfiles.reduce(into: [String: Int]()) { counts, profile in
            counts[profile.normalizedExactKey, default: 0] += 1
        }
    }

    static func foodProfileSuggestions(
        draft: String,
        foodProfiles: [FoodProfileSuggestionInput],
        precomputedNameCounts: [String: Int]? = nil,
        limit: Int? = defaultLimit
    ) -> [FoodProfileInputSuggestion] {
        if let limit, limit <= 0 {
            return []
        }
        guard let token = extractTrailingFoodToken(in: draft) else { return [] }

        let query = token.query
        let queryKey = ExerciseInputSuggestionBuilder.searchKey(query)
        let allowsSubsequence = ExerciseInputSuggestionBuilder.containsCJK(queryKey)
            && queryKey.count >= 2

        let canonicalCounts = precomputedNameCounts ?? canonicalNameCounts(for: foodProfiles)

        struct RankedFood {
            let suggestion: FoodProfileInputSuggestion
            let matchRank: Int
            let span: Int
        }

        let ranked = foodProfiles.compactMap { profile -> RankedFood? in
            let name = profile.trimmedName
            guard !name.isEmpty else { return nil }
            let cleanSpec = profile.cleanSpec
            let nameKey = profile.normalizedNameKey

            let namePrefix = hasPrefix(name, query)
            let nameContains = name.localizedCaseInsensitiveContains(query)
            let specContains = cleanSpec?.localizedCaseInsensitiveContains(query) == true
            let matchedAlias = profile.aliases.first { $0.localizedCaseInsensitiveContains(query) }
            let aliasPrefix = matchedAlias.map { hasPrefix($0, query) } ?? false

            let nameSubsequenceSpan: Int? = if !nameContains, allowsSubsequence {
                ExerciseInputSuggestionBuilder.subsequenceSpan(queryKey, in: nameKey)
            } else {
                nil
            }
            let aliasSubsequenceMatch: (alias: String, span: Int)? = if matchedAlias == nil,
                                                                        nameSubsequenceSpan == nil,
                                                                        allowsSubsequence
            {
                profile.normalizedAliasEntries.compactMap { entry -> (String, Int)? in
                    guard let span = ExerciseInputSuggestionBuilder.subsequenceSpan(queryKey, in: entry.key) else {
                        return nil
                    }
                    return (entry.raw, span)
                }.min { $0.1 < $1.1 }
            } else {
                nil
            }

            guard nameContains
                || specContains
                || matchedAlias != nil
                || nameSubsequenceSpan != nil
                || aliasSubsequenceMatch != nil
            else {
                return nil
            }

            let hasDuplicateName = (canonicalCounts[profile.normalizedExactKey] ?? 0) > 1
            let insertionText: String = if hasDuplicateName, let cleanSpec {
                "\(name)（\(cleanSpec)）"
            } else {
                name
            }

            // 已经完整填入该标品名称时收起，方便用户继续输入用量。
            if query.compare(insertionText, options: [.caseInsensitive]) == .orderedSame {
                return nil
            }

            let effectiveAlias = matchedAlias ?? aliasSubsequenceMatch?.alias
            let detailLabel: String? = if let cleanSpec {
                cleanSpec
            } else if let effectiveAlias, !nameContains, nameSubsequenceSpan == nil {
                "别名：\(effectiveAlias)"
            } else {
                nil
            }

            let (matchRank, span): (Int, Int) = if namePrefix {
                (0, queryKey.count)
            } else if aliasPrefix {
                (1, queryKey.count)
            } else if nameContains {
                (2, queryKey.count)
            } else if specContains || matchedAlias != nil {
                (3, nameKey.count)
            } else {
                (4, nameSubsequenceSpan ?? aliasSubsequenceMatch?.span ?? nameKey.count)
            }

            return RankedFood(
                suggestion: FoodProfileInputSuggestion(
                    id: profile.id,
                    canonicalName: name,
                    variantSpec: cleanSpec,
                    detailLabel: detailLabel,
                    insertionText: insertionText,
                    updatedAt: profile.updatedAt,
                    matchedRange: token.range,
                    matchQualityRank: matchRank
                ),
                matchRank: matchRank,
                span: span
            )
        }

        let sorted = ranked
            .sorted { lhs, rhs in
                if lhs.matchRank != rhs.matchRank {
                    return lhs.matchRank < rhs.matchRank
                }
                if lhs.matchRank == 4, lhs.span != rhs.span {
                    return lhs.span < rhs.span
                }
                if lhs.suggestion.updatedAt != rhs.suggestion.updatedAt {
                    return lhs.suggestion.updatedAt > rhs.suggestion.updatedAt
                }
                return lhs.suggestion.insertionText
                    .localizedStandardCompare(rhs.suggestion.insertionText) == .orderedAscending
            }
        if let limit {
            return sorted.prefix(limit).map(\.suggestion)
        }
        return sorted.map(\.suggestion)
    }

    static func suggestions(
        draft: String,
        exercises: [ExerciseInputSuggestionBuilder.ExerciseInput],
        recentCapacities: [ExerciseInputSuggestionBuilder.RecentCapacityInput],
        foodProfiles: [FoodProfileSuggestionInput],
        preferredKind: CoachInputSuggestionKind? = nil,
        limit: Int? = defaultLimit,
        precomputedCapacities: [UUID: ExerciseInputSuggestionBuilder.RecentCapacityInput]? = nil,
        precomputedFoodNameCounts: [String: Int]? = nil
    ) -> [CoachInputSuggestion] {
        if let limit, limit <= 0 {
            return []
        }
        let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDraft.isEmpty else { return [] }

        var exerciseMatches: [ExerciseInputSuggestion] = []
        if let exerciseToken = extractTrailingExerciseToken(in: draft) {
            exerciseMatches = ExerciseInputSuggestionBuilder.suggestions(
                query: exerciseToken.query,
                matchedRange: exerciseToken.range,
                exercises: exercises,
                recentCapacities: recentCapacities,
                precomputedCapacities: precomputedCapacities,
                limit: limit
            ).filter { item in
                // 点选无任何改变（无历史记录且已输入完整动作名）时不再重复展示该条。
                item.draftText.compare(exerciseToken.query, options: [.caseInsensitive]) != .orderedSame
            }
        }

        let foodMatches = foodProfileSuggestions(
            draft: draft,
            foodProfiles: foodProfiles,
            precomputedNameCounts: precomputedFoodNameCounts,
            limit: limit
        )

        struct RankedEntry {
            let item: CoachInputSuggestion
            let preferredRank: Int
            let qualityRank: Int
            let recency: Date?
            let title: String
        }

        var combined: [RankedEntry] = []
        combined.reserveCapacity(exerciseMatches.count + foodMatches.count)

        for item in exerciseMatches {
            combined.append(RankedEntry(
                item: .exercise(item),
                preferredRank: preferredKind == .exercise ? 0 : 1,
                qualityRank: item.matchQualityRank,
                recency: item.recentDate,
                title: item.exerciseName
            ))
        }
        for item in foodMatches {
            combined.append(RankedEntry(
                item: .foodProfile(item),
                preferredRank: preferredKind == .foodProfile ? 0 : 1,
                qualityRank: item.matchQualityRank,
                recency: item.updatedAt == .distantPast ? nil : item.updatedAt,
                title: item.insertionText
            ))
        }

        let sorted = combined
            .sorted { lhs, rhs in
                if lhs.preferredRank != rhs.preferredRank {
                    return lhs.preferredRank < rhs.preferredRank
                }
                if lhs.qualityRank != rhs.qualityRank {
                    return lhs.qualityRank < rhs.qualityRank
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
        if let limit {
            return sorted.prefix(limit).map(\.item)
        }
        return sorted.map(\.item)
    }

    private static func stripLeadingPrefixes(
        in draft: String,
        from start: String.Index,
        prefixes: [String]
    ) -> String.Index {
        var tokenStart = start
        var didStrip = true
        while didStrip {
            didStrip = false
            let current = draft[tokenStart ..< draft.endIndex]
            for prefix in prefixes where current.hasPrefix(prefix) {
                var candidateStart = draft.index(tokenStart, offsetBy: prefix.count)
                while candidateStart < draft.endIndex, draft[candidateStart].isWhitespace {
                    candidateStart = draft.index(after: candidateStart)
                }
                if candidateStart < draft.endIndex {
                    tokenStart = candidateStart
                    didStrip = true
                    break
                }
            }
        }
        return tokenStart
    }

    private static func isPureQuantityOrWorkoutParameterToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let pattern = #"^(?:间歇|换侧|每侧)?\d+(?:\.\d+)?(?:秒|分|分钟|s|次|kg)?(?:[×xX*]\d+(?:\.\d+)?)*(?:ml|g|kg|lb|lbs|kcal|s|sec|min|m|km|大卡|千卡|盒|杯|瓶|袋|包|个|份|支|克|毫升|次|组|秒|分|分钟|米|公里)?$"#
        return trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func hasPrefix(_ text: String, _ query: String) -> Bool {
        text.range(of: query, options: [.caseInsensitive, .anchored]) != nil
    }

    private static func normalizedKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
