@testable import Soma
import SwiftData
import XCTest

final class ExerciseLibraryDeletionTests: XCTestCase {
    private var container: ModelContainer?

    @MainActor
    func testDeleteUnusedExerciseRemovesDefinition() throws {
        let context = try makeContext()
        let exercise = try ExerciseLibraryStore.resolveOrCreateExact(
            canonicalName: "多余动作",
            in: context
        )
        let id = exercise.id

        try ExerciseLibraryStore.deleteIfUnreferenced(exercise, in: context)

        XCTAssertTrue(
            try context.fetch(FetchDescriptor<ExerciseDefinition>()).filter { $0.id == id }.isEmpty
        )
    }

    @MainActor
    func testDeleteExerciseBlockedWhenWorkoutOrProgramReferencesExist() throws {
        let context = try makeContext()
        let exercise = try ExerciseLibraryStore.resolveOrCreateExact(
            canonicalName: "杠铃深蹲",
            in: context
        )
        let workout = WorkoutEntry(
            exercise: exercise.canonicalName,
            exerciseID: exercise.id,
            sets: 3,
            reps: 5,
            weight: 60
        )
        context.insert(workout)
        try context.save()

        XCTAssertThrowsError(try ExerciseLibraryStore.deleteIfUnreferenced(exercise, in: context))
        XCTAssertEqual(try context.fetch(FetchDescriptor<ExerciseDefinition>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutEntry>()).count, 1)

        context.delete(workout)
        let template = TemplateExercise(
            prescriptionGroupID: UUID(),
            exerciseID: exercise.id,
            order: 0
        )
        context.insert(template)
        try context.save()

        XCTAssertThrowsError(try ExerciseLibraryStore.deleteIfUnreferenced(exercise, in: context))
        XCTAssertEqual(try context.fetch(FetchDescriptor<ExerciseDefinition>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TemplateExercise>()).count, 1)
    }

    @MainActor
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        self.container = container
        return container.mainContext
    }
}
