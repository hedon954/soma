import Foundation
import SwiftData

/// 「编辑动作」页的草稿，名称与其他字段一次提交。
struct ExerciseContentDraft: Equatable {
    var name: String
    var coachingNotes: String
    var primaryMuscles: String
    var secondaryMuscles: String
    var movementPatterns: String
    var laterality: ExerciseLaterality
    var targetKind: WorkoutTargetKind

    init(_ exercise: ExerciseDefinition) {
        name = exercise.canonicalName
        coachingNotes = exercise.coachingNotes
        primaryMuscles = exercise.primaryMuscles.joined(separator: "、")
        secondaryMuscles = exercise.secondaryMuscles.joined(separator: "、")
        movementPatterns = exercise.movementPatterns.joined(separator: "、")
        laterality = exercise.laterality
        targetKind = exercise.targetKind
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var content: ExerciseContent {
        ExerciseContent(
            coachingNotes: coachingNotes.trimmingCharacters(in: .whitespacesAndNewlines),
            primaryMuscles: Self.split(primaryMuscles),
            secondaryMuscles: Self.split(secondaryMuscles),
            movementPatterns: Self.split(movementPatterns)
        )
    }

    mutating func fill(_ content: ExerciseContent) {
        coachingNotes = content.coachingNotes
        primaryMuscles = content.primaryMuscles.joined(separator: "、")
        secondaryMuscles = content.secondaryMuscles.joined(separator: "、")
        movementPatterns = content.movementPatterns.joined(separator: "、")
    }

    func differs(from other: ExerciseContentDraft) -> Bool {
        trimmedName != other.trimmedName || content != other.content || laterality != other.laterality || targetKind != other.targetKind
    }

    @MainActor
    func save(to exercise: ExerciseDefinition, in context: ModelContext, persist: (ModelContext) throws -> Void = { try $0.save() }) throws {
        do {
            if trimmedName != exercise.canonicalName {
                try ExerciseLibraryStore.rename(exercise, to: trimmedName, in: context, saveChanges: false)
            }
            exercise.apply(content)
            exercise.laterality = laterality
            exercise.targetKind = targetKind
            try persist(context)
        } catch {
            context.rollback(refreshing: exercise)
            throw error
        }
    }

    private static func split(_ value: String) -> [String] {
        value.components(separatedBy: CharacterSet(charactersIn: "、,，\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
