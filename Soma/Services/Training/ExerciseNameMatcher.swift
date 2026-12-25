import Foundation
import SwiftData

/// 动作搜索与创建共用的名称匹配。完整规范名被查询包含，或规范名包含查询时，记为 related。
enum ExerciseNameMatcher {
    enum Kind: Int {
        case canonical
        case alias
        case related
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
        let catalogNames = BundledExerciseCatalog.entries.filter { entry in
            ExerciseLibraryStore.canonicalNameKey(entry.canonicalName) == queryKey
                || entry.aliases.contains { ExerciseLibraryStore.canonicalNameKey($0) == queryKey }
        }.map(\.canonicalName)
        let catalogKeys = Set(catalogNames.map(ExerciseLibraryStore.canonicalNameKey))
        let suggestionInputs = ExerciseLibraryStore.activeDefinitions(in: context).map {
            ExerciseInputSuggestionBuilder.ExerciseInput(
                id: $0.id,
                name: $0.canonicalName,
                aliases: BundledExerciseCatalog.aliases(forName: $0.canonicalName)
            )
        }
        let suggestionIDs = Set(
            ExerciseInputSuggestionBuilder.suggestions(
                query: trimmed,
                exercises: suggestionInputs,
                recentCapacities: [],
                limit: nil
            ).map(\.id)
        )

        return ExerciseLibraryStore.activeDefinitions(in: context).compactMap { exercise in
            if exercise.canonicalNameKey == queryKey {
                return Match(exercise: exercise, kind: .canonical)
            }
            if catalogKeys.contains(exercise.canonicalNameKey) {
                return Match(exercise: exercise, kind: .alias)
            }
            if isRelated(
                query: compactQuery,
                name: compact(exercise.canonicalName),
                minimumQueryLength: 1
            ) || suggestionIDs.contains(exercise.id) {
                return Match(exercise: exercise, kind: .related)
            }
            return nil
        }
        .sorted { lhs, rhs in
            if lhs.kind != rhs.kind {
                return lhs.kind.rawValue < rhs.kind.rawValue
            }
            return lhs.exercise.canonicalName.localizedStandardCompare(rhs.exercise.canonicalName)
                == .orderedAscending
        }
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
