import Foundation
import SwiftData

/// ADR 0177：只为搜索召回候选，是否同一动作由模型判断。
enum ExerciseNameMatcher {
    enum Kind: Int {
        case canonical
        case alias
        case related
        case similar
    }

    struct Match {
        var exercise: ExerciseDefinition
        var kind: Kind
    }

    @MainActor
    static func matches(
        query: String,
        in context: ModelContext
    ) -> [Match] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let queryKey = ExerciseLibraryStore.canonicalNameKey(trimmed)
        let compactQuery = compact(trimmed)
        let definitions = ExerciseLibraryStore.activeDefinitions(in: context)
        let inputs = definitions.map {
            ExerciseInputSuggestionBuilder.ExerciseInput(
                id: $0.id,
                name: $0.canonicalName,
                aliases: BundledExerciseCatalog.aliases(forName: $0.canonicalName)
            )
        }
        let suggestionIDs = Set(
            ExerciseInputSuggestionBuilder.suggestions(query: trimmed, exercises: inputs, recentCapacities: [], limit: nil).map(\.id)
        )

        let ranked = zip(definitions, inputs).compactMap { exercise, input -> (match: Match, trained: Int, score: Double)? in
            let score = similarity(compactQuery, names: [input.name] + input.aliases)
            let kind: Kind
            if exercise.canonicalNameKey == queryKey {
                kind = .canonical
            } else if input.aliases.contains(where: { ExerciseLibraryStore.canonicalNameKey($0) == queryKey }) {
                kind = .alias
            } else if suggestionIDs.contains(exercise.id)
                || ([input.name] + input.aliases).contains(where: { isRelated(query: compactQuery, name: compact($0), minimumQueryLength: 1) })
            {
                kind = .related
            } else if score >= minimumSimilarity {
                kind = .similar
            } else {
                return nil
            }
            return (Match(exercise: exercise, kind: kind), exercise.workoutEntryIDs.count, score)
        }
        return ranked.sorted { lhs, rhs in
            if lhs.match.kind != rhs.match.kind {
                return lhs.match.kind.rawValue < rhs.match.kind.rawValue
            }
            if (lhs.trained > 0) != (rhs.trained > 0) {
                return lhs.trained > 0
            }
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.trained != rhs.trained {
                return lhs.trained > rhs.trained
            }
            return lhs.match.exercise.canonicalName.localizedStandardCompare(rhs.match.exercise.canonicalName) == .orderedAscending
        }.map(\.match)
    }

    /// 目录里相近、且用户库中还没有同组名称的规范名。
    static func catalogSuggestions(query: String, excluding activeKeys: Set<String>, limit: Int = 5) -> [String] {
        let compactQuery = compact(query)
        return BundledExerciseCatalog.entries.compactMap { entry -> (String, Double)? in
            let names = [entry.canonicalName] + entry.aliases
            guard !names.contains(where: { activeKeys.contains(ExerciseLibraryStore.canonicalNameKey($0)) }) else { return nil }
            let score: Double = if names.contains(where: { compact($0) == compactQuery }) {
                3
            } else if names.contains(where: { isRelated(query: compactQuery, name: compact($0)) }) {
                1 + similarity(compactQuery, names: names)
            } else {
                similarity(compactQuery, names: names)
            }
            return score >= minimumSimilarity ? (entry.canonicalName, score) : nil
        }
        .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        .prefix(limit).map(\.0)
    }

    private static let minimumSimilarity = 0.4

    static func similarity(_ compactQuery: String, names: [String]) -> Double {
        names.map { overlap(compactQuery, compact($0)) }.max() ?? 0
    }

    /// 字符二元组的 Dice 系数；中文词序调换时再参考单字重合。
    static func overlap(_ lhs: String, _ rhs: String) -> Double {
        let left = bigrams(lhs)
        let right = bigrams(rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0 }
        let dice = 2 * Double(left.intersection(right).count) / Double(left.count + right.count)
        let leftChars = Set(lhs)
        let rightChars = Set(rhs)
        let shared = leftChars.intersection(rightChars).count
        guard shared >= 3, !lhs.allSatisfy(\.isASCII) else { return dice }
        let charDice = 2 * Double(shared) / Double(leftChars.count + rightChars.count)
        return max(dice, charDice * 0.7)
    }

    private static func bigrams(_ value: String) -> Set<String> {
        let characters = Array(value)
        guard characters.count >= 2 else { return [] }
        return Set((0 ..< characters.count - 1).map { String(characters[$0 ... $0 + 1]) })
    }

    static func compact(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined().lowercased()
    }

    static func isRelated(
        query: String,
        name: String,
        minimumQueryLength: Int = 2
    ) -> Bool {
        guard query.count >= minimumQueryLength, name.count >= 2 else { return false }
        return query.contains(name) || name.contains(query)
    }
}
