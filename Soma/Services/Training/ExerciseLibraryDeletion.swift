import Foundation
import SwiftData

struct ExerciseReferenceCounts: Equatable {
    var workoutCount: Int
    var programCount: Int
    var performanceCount: Int

    var hasReferences: Bool {
        workoutCount > 0 || programCount > 0 || performanceCount > 0
    }

    var blockingMessage: String {
        var parts: [String] = []
        if workoutCount > 0 {
            parts.append("\(workoutCount) 条训练记录")
        }
        if programCount > 0 {
            parts.append("\(programCount) 条课程动作")
        }
        if performanceCount > 0 {
            parts.append("\(performanceCount) 条带练记录")
        }
        return "该动作仍被\(parts.joined(separator: "、"))引用，不能删除。可以改为归档。"
    }
}

enum ExerciseLibraryDeletionError: LocalizedError, Equatable {
    case stillReferenced(ExerciseReferenceCounts)

    var errorDescription: String? {
        switch self {
        case let .stillReferenced(counts):
            counts.blockingMessage
        }
    }
}

@MainActor
extension ExerciseLibraryStore {
    static func referenceCounts(
        for exercise: ExerciseDefinition,
        in context: ModelContext
    ) throws -> ExerciseReferenceCounts {
        let exerciseID = exercise.id
        let name = exercise.canonicalName
        let workouts = try context.fetch(FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate {
                $0.exerciseID == exerciseID || ($0.exerciseID == nil && $0.exercise == name)
            }
        )).filter { !$0.isDailyActivity }
        let templates = try context.fetch(FetchDescriptor<TemplateExercise>(
            predicate: #Predicate { $0.exerciseID == exerciseID }
        ))
        let performances = try context.fetch(FetchDescriptor<ExercisePerformance>(
            predicate: #Predicate { $0.exerciseID == exerciseID }
        ))
        return ExerciseReferenceCounts(
            workoutCount: workouts.count,
            programCount: templates.count,
            performanceCount: performances.count
        )
    }

    static func deleteIfUnreferenced(
        _ exercise: ExerciseDefinition,
        in context: ModelContext
    ) throws {
        let counts = try referenceCounts(for: exercise, in: context)
        guard !counts.hasReferences else {
            throw ExerciseLibraryDeletionError.stillReferenced(counts)
        }
        let exerciseID = exercise.id
        let recommendations = try context.fetch(FetchDescriptor<RecommendationSnapshot>(
            predicate: #Predicate { $0.targetKind == "exercise" && $0.targetID == exerciseID }
        ))
        for recommendation in recommendations {
            context.delete(recommendation)
        }
        context.delete(exercise)
        try context.save()
    }
}
