import Foundation
import SwiftData

@MainActor
extension ConversationRecorder {
    static func searchExercises(
        _ arguments: AgentToolArguments,
        in context: ModelContext
    ) -> AgentToolResult {
        guard let query = arguments.query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            return .failure("query 不能为空。", code: "invalid_argument", field: "query", expected: "non-empty exercise name")
        }
        let limit = min(max(arguments.limit ?? 10, 1), 20)
        let matches = ExerciseNameMatcher.matches(query: query, in: context)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let items: [AgentJSONValue] = matches.prefix(limit).map { match in
            let exercise = match.exercise
            let history = exercise.workoutEntryIDs
            var item: [String: AgentJSONValue] = [
                "exercise_id": businessIDValue(exercise.businessID),
                "name": .string(exercise.canonicalName),
                "target_kind": .string(exercise.targetKind.rawValue),
                "laterality": .string(exercise.laterality.rawValue),
                "match_kind": .string(String(describing: match.kind)),
                "workout_count": .number(Double(history.count))
            ]
            let muscles = exercise.primaryMuscles
            if !muscles.isEmpty {
                item["primary_muscles"] = .array(muscles.map(AgentJSONValue.string))
            }
            let aliases = BundledExerciseCatalog.aliases(forName: exercise.canonicalName)
            if !aliases.isEmpty {
                item["aliases"] = .array(aliases.prefix(6).map(AgentJSONValue.string))
            }
            if let note = exercise.coachingNotes.split(whereSeparator: { "。；\n".contains($0) }).first {
                item["coaching_notes"] = .string(String(note.prefix(60)))
            }
            if let latest = history.last {
                var descriptor = FetchDescriptor<WorkoutEntry>(predicate: #Predicate { $0.id == latest })
                descriptor.fetchLimit = 1
                if let date = (try? context.fetch(descriptor))?.first?.date {
                    item["last_trained_on"] = .string(formatter.string(from: date))
                }
            }
            return .object(item)
        }
        let activeKeys = Set(ExerciseLibraryStore.activeDefinitions(in: context).map(\.canonicalNameKey))
        let catalog = ExerciseNameMatcher.catalogSuggestions(query: query, excluding: activeKeys)
        return .success(
            items.isEmpty ? "没有匹配动作。" : "找到 \(items.count) 个动作。",
            data: .object([
                "items": .array(items),
                "has_more": .bool(matches.count > limit),
                "catalog_names": .array(catalog.map(AgentJSONValue.string))
            ])
        )
    }

    static func workoutResultData(_ entry: WorkoutEntry) -> AgentJSONValue {
        .object([
            "record_id": businessIDValue(entry.businessID),
            "exercise_id": businessIDValue(entry.exerciseDefinition?.businessID),
            "exercise_name": .string(entry.exercise)
        ])
    }
}
