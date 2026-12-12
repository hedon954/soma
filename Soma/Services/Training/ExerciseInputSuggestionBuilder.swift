import Foundation

struct ExerciseInputSuggestion: Identifiable, Equatable, Sendable {
    let id: UUID
    let exerciseName: String
    let recentSummary: String?
    let recentDate: Date?
    let recordDraft: ExerciseQuickRecordDraft?
    let matchedRange: Range<String.Index>?
    let matchQualityRank: Int

    init(
        id: UUID,
        exerciseName: String,
        recentSummary: String?,
        recentDate: Date?,
        recordDraft: ExerciseQuickRecordDraft?,
        matchedRange: Range<String.Index>? = nil,
        matchQualityRank: Int = 0
    ) {
        self.id = id
        self.exerciseName = exerciseName
        self.recentSummary = recentSummary
        self.recentDate = recentDate
        self.recordDraft = recordDraft
        self.matchedRange = matchedRange
        self.matchQualityRank = matchQualityRank
    }

    /// 点一次就写入输入框的完整草稿。没有历史时只给动作名，不补默认数值。
    var draftText: String {
        guard let recentSummary, !recentSummary.isEmpty else {
            return exerciseName
        }
        return "\(exerciseName)：\(recentSummary)"
    }

    func applying(to draft: String) -> String {
        guard let matchedRange,
              matchedRange.lowerBound >= draft.startIndex,
              matchedRange.upperBound <= draft.endIndex
        else {
            return draftText
        }
        var updated = draft
        updated.replaceSubrange(matchedRange, with: draftText)
        return updated
    }
}

struct ExerciseQuickRecordDraft: Codable, Equatable, Sendable {
    var exerciseID: UUID
    var exerciseName: String
    var setEntries: [WorkoutSetEvidence]
    var restSeconds: Int?
    var durationMinutes: Int?
}

/// ADR 0046 / ADR 0161：先对全量未归档动作库做多级模糊匹配，再通过动作上的
/// 双向索引 `workoutEntryIDs` 直接取该动作最近一条有效训练数据。
/// 合并规则完全本地确定，不引入 AI，也不为缺失历史编造数值。
enum ExerciseInputSuggestionBuilder {
    static let defaultLimit = 5

    struct ExerciseInput: Equatable, Sendable {
        let id: UUID
        let name: String
        let aliases: [String]
        let isArchived: Bool
        let normalizedNameKey: String
        let normalizedAliasKeys: [String]

        init(
            id: UUID,
            name: String,
            aliases: [String] = [],
            isArchived: Bool = false
        ) {
            self.id = id
            self.name = name
            self.aliases = aliases
            self.isArchived = isArchived
            normalizedNameKey = ExerciseInputSuggestionBuilder.searchKey(name)
            normalizedAliasKeys = aliases
                .map(ExerciseInputSuggestionBuilder.searchKey)
                .filter { !$0.isEmpty }
        }
    }

    struct RecentCapacityInput: Equatable, Sendable {
        let exerciseID: UUID
        let date: Date
        let text: String
        let recordDraft: ExerciseQuickRecordDraft?

        init(
            exerciseID: UUID,
            date: Date,
            text: String,
            recordDraft: ExerciseQuickRecordDraft? = nil
        ) {
            self.exerciseID = exerciseID
            self.date = date
            self.text = text
            self.recordDraft = recordDraft
        }
    }

    static func suggestions(
        query: String,
        matchedRange: Range<String.Index>? = nil,
        exercises: [ExerciseInput],
        recentCapacities: [RecentCapacityInput],
        precomputedCapacities: [UUID: RecentCapacityInput]? = nil,
        limit: Int? = defaultLimit
    ) -> [ExerciseInputSuggestion] {
        let queryKey = searchKey(query)
        if let limit, limit <= 0 {
            return []
        }
        guard !queryKey.isEmpty else { return [] }
        let queryTokens = tokenizedQuery(query)
        let allowsSubsequence = containsCJK(queryKey) && queryKey.count >= 2
        let latestByExercise = precomputedCapacities ?? latestCapacities(recentCapacities)

        struct Ranked {
            let suggestion: ExerciseInputSuggestion
            let tier: MatchTier
            let span: Int
        }

        let matches = exercises.compactMap { exercise -> Ranked? in
            guard !exercise.isArchived,
                  let match = evaluateMatch(
                      exercise: exercise,
                      queryKey: queryKey,
                      queryTokens: queryTokens,
                      allowsSubsequence: allowsSubsequence
                  )
            else {
                return nil
            }
            let latest = latestByExercise[exercise.id]
            return Ranked(
                suggestion: ExerciseInputSuggestion(
                    id: exercise.id,
                    exerciseName: exercise.name,
                    recentSummary: latest?.text,
                    recentDate: latest?.date,
                    recordDraft: latest?.recordDraft,
                    matchedRange: matchedRange,
                    matchQualityRank: match.tier.unifiedQualityRank
                ),
                tier: match.tier,
                span: match.span
            )
        }

        let sorted = matches
            .sorted { lhs, rhs in
                if lhs.tier != rhs.tier {
                    return lhs.tier.rawValue < rhs.tier.rawValue
                }
                if lhs.tier == .subsequence, lhs.span != rhs.span {
                    return lhs.span < rhs.span
                }
                switch (lhs.suggestion.recentDate, rhs.suggestion.recentDate) {
                case let (left?, right?) where left != right:
                    return left > right
                case (nil, .some):
                    return false
                case (.some, nil):
                    return true
                default:
                    break
                }
                return lhs.suggestion.exerciseName.localizedStandardCompare(
                    rhs.suggestion.exerciseName
                ) == .orderedAscending
            }
        if let limit {
            return sorted.prefix(limit).map(\.suggestion)
        }
        return sorted.map(\.suggestion)
    }

    static func indexLatestCapacities(
        _ values: [RecentCapacityInput]
    ) -> [UUID: RecentCapacityInput] {
        latestCapacities(values)
    }

    static func searchKey(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined().lowercased()
    }

    static func containsCJK(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x4E00 ... 0x9FFF, 0x3400 ... 0x4DBF, 0xF900 ... 0xFAFF:
                true
            default:
                false
            }
        }
    }

    /// 查找 `query` 作为有序子序列在 `target` 中的最短跨度（字符数）；未命中返回 `nil`。
    static func subsequenceSpan(_ query: String, in target: String) -> Int? {
        let needle = Array(query)
        let haystack = Array(target)
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }

        var bestSpan: Int?
        for start in 0 ... (haystack.count - needle.count) where haystack[start] == needle[0] {
            var needleIndex = 1
            var cursor = start + 1
            while needleIndex < needle.count, cursor < haystack.count {
                if haystack[cursor] == needle[needleIndex] {
                    needleIndex += 1
                }
                cursor += 1
            }
            if needleIndex == needle.count {
                let span = cursor - start
                if bestSpan.map({ span < $0 }) ?? true {
                    bestSpan = span
                }
            }
        }
        return bestSpan
    }

    private enum MatchTier: Int {
        case exact = 0
        case prefix = 1
        case aliasExactOrPrefix = 2
        case contains = 3
        case allTokensOrAliasContains = 4
        case subsequence = 5

        var unifiedQualityRank: Int {
            switch self {
            case .exact, .prefix: 0
            case .aliasExactOrPrefix: 1
            case .contains: 2
            case .allTokensOrAliasContains: 3
            case .subsequence: 4
            }
        }
    }

    private static func evaluateMatch(
        exercise: ExerciseInput,
        queryKey: String,
        queryTokens: [String],
        allowsSubsequence: Bool
    ) -> (tier: MatchTier, span: Int)? {
        let nameKey = exercise.normalizedNameKey
        guard !nameKey.isEmpty else { return nil }

        if nameKey == queryKey {
            return (.exact, nameKey.count)
        }
        if nameKey.hasPrefix(queryKey) {
            return (.prefix, queryKey.count)
        }

        let aliasKeys = exercise.normalizedAliasKeys
        if aliasKeys.contains(where: { $0 == queryKey || $0.hasPrefix(queryKey) }) {
            return (.aliasExactOrPrefix, queryKey.count)
        }
        if nameKey.contains(queryKey) {
            return (.contains, queryKey.count)
        }
        if (queryTokens.count >= 2 && queryTokens.allSatisfy { nameKey.contains($0) })
            || aliasKeys.contains(where: { $0.contains(queryKey) })
        {
            return (.allTokensOrAliasContains, nameKey.count)
        }
        if allowsSubsequence {
            if let span = subsequenceSpan(queryKey, in: nameKey) {
                return (.subsequence, span)
            }
            if let aliasSpan = aliasKeys.compactMap({ subsequenceSpan(queryKey, in: $0) }).min() {
                return (.subsequence, aliasSpan)
            }
        }
        return nil
    }

    private static func tokenizedQuery(_ query: String) -> [String] {
        query
            .split(whereSeparator: \.isWhitespace)
            .map { $0.lowercased() }
            .filter { !$0.isEmpty }
    }

    private static func latestCapacities(
        _ values: [RecentCapacityInput]
    ) -> [UUID: RecentCapacityInput] {
        var latest: [UUID: RecentCapacityInput] = [:]
        for value in values where isUsableSummary(value.text) {
            guard let current = latest[value.exerciseID] else {
                latest[value.exerciseID] = value
                continue
            }
            if value.date > current.date {
                latest[value.exerciseID] = value
            }
        }
        return latest
    }

    private static func isUsableSummary(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != "尚无完成数据"
    }
}

/// 生成面向教练输入框的紧凑训练摘要，并筛选出该动作最近一条有实际数据的记录：
/// - 连续同值组不受真实计时抖动（如 58s/63s/61s）或未展示的 warmup/working 标记拆散；
/// - 仅在所有组共享完全一致的换侧/组间间歇时才附带间歇文字；
/// - 优先采用带重量/次数/时长或训练总时长的记录，不让空记录把历史有效容量覆盖成空草稿。
enum ExerciseSuggestionHistory {
    struct Summary: Equatable, Sendable {
        let text: String
        let hasConcreteValues: Bool
    }

    struct TrainingFact: Equatable, Sendable {
        var exerciseID: UUID
        var exerciseName: String
        var date: Date
        var evidence: [WorkoutSetEvidence]
        var fallbackRestSeconds: Int?
        var durationMinutes: Int?
        var isMaterializedRecord: Bool
    }

    static func latestCapacities(
        activeExerciseIDs: Set<UUID>,
        facts: [TrainingFact]
    ) -> [ExerciseInputSuggestionBuilder.RecentCapacityInput] {
        let ordered = facts.sorted { lhs, rhs in
            if lhs.date != rhs.date {
                return lhs.date > rhs.date
            }
            if lhs.isMaterializedRecord != rhs.isMaterializedRecord {
                return lhs.isMaterializedRecord
            }
            return false
        }

        var concreteByExercise: [UUID: ExerciseInputSuggestionBuilder.RecentCapacityInput] = [:]
        var fallbackByExercise: [UUID: ExerciseInputSuggestionBuilder.RecentCapacityInput] = [:]

        for fact in ordered where activeExerciseIDs.contains(fact.exerciseID) {
            if concreteByExercise[fact.exerciseID] != nil {
                continue
            }
            guard let summary = composerSummary(
                evidence: fact.evidence,
                fallbackRestSeconds: fact.fallbackRestSeconds,
                durationMinutes: fact.durationMinutes
            ) else {
                continue
            }
            let capacity = ExerciseInputSuggestionBuilder.RecentCapacityInput(
                exerciseID: fact.exerciseID,
                date: fact.date,
                text: summary.text,
                recordDraft: ExerciseQuickRecordDraft(
                    exerciseID: fact.exerciseID,
                    exerciseName: fact.exerciseName,
                    setEntries: fact.evidence,
                    restSeconds: fact.fallbackRestSeconds,
                    durationMinutes: fact.durationMinutes
                )
            )
            if summary.hasConcreteValues {
                concreteByExercise[fact.exerciseID] = capacity
            } else if fallbackByExercise[fact.exerciseID] == nil {
                fallbackByExercise[fact.exerciseID] = capacity
            }
        }

        var merged = fallbackByExercise
        for (id, value) in concreteByExercise {
            merged[id] = value
        }
        return Array(merged.values)
    }

    static func composerSummary(
        evidence: [WorkoutSetEvidence],
        fallbackRestSeconds: Int?,
        durationMinutes: Int? = nil
    ) -> Summary? {
        if !evidence.isEmpty {
            let hasConcrete = evidence.contains {
                $0.reps != nil || $0.durationSeconds != nil || $0.externalWeightKG != nil
            }
            let normalized = evidence.map { item in
                var copy = item
                copy.restSeconds = nil
                copy.kind = nil
                return copy
            }
            var text = WorkoutHistoryFormatter.text(
                for: normalized,
                fallbackRestSeconds: nil
            )
            guard text != "尚无完成数据" else { return nil }

            let originalDraft = WorkoutRecordDraft(evidence: evidence)
            if let between = uniformBetweenSidesRest(in: originalDraft),
               !text.contains("换侧")
            {
                text += " 换侧\(between)s"
            }
            if let after = uniformAfterGroupRest(
                in: originalDraft,
                fallbackRestSeconds: fallbackRestSeconds
            ), !text.contains("间歇") {
                text += " 间歇\(after)s"
            }
            return Summary(text: text, hasConcreteValues: hasConcrete)
        }

        if let durationMinutes, durationMinutes > 0 {
            return Summary(text: "\(durationMinutes)分钟", hasConcreteValues: true)
        }
        return nil
    }

    private static func uniformBetweenSidesRest(in draft: WorkoutRecordDraft) -> Int? {
        let twoSided = draft.groups.filter(\.sideMode.supportsBetweenSidesRest)
        guard !twoSided.isEmpty else { return nil }
        let values = twoSided.compactMap {
            WorkoutRestPropagation.recorded($0.restPresentation.betweenSidesSeconds)
        }
        guard let first = values.first,
              values.count == twoSided.count,
              values.allSatisfy({ $0 == first })
        else {
            return nil
        }
        return first
    }

    private static func uniformAfterGroupRest(
        in draft: WorkoutRecordDraft,
        fallbackRestSeconds: Int?
    ) -> Int? {
        let ordered = draft.groups.sorted { $0.sourceOrder < $1.sourceOrder }
        let nonFinal = ordered.count > 1 ? Array(ordered.dropLast()) : ordered
        let values = nonFinal.compactMap {
            WorkoutRestPropagation.recorded($0.restPresentation.afterGroupSeconds)
        }
        if let first = values.first {
            return values.allSatisfy { $0 == first } ? first : nil
        }
        return WorkoutRestPropagation.recorded(fallbackRestSeconds)
    }
}
