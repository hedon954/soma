@testable import Soma
import SwiftData
import XCTest

final class ExerciseReuseTests: XCTestCase {
    private var container: ModelContainer?

    @MainActor
    func testSearchFindsExistingInclineWalkForNearbyQueries() throws {
        let context = try makeContext()
        let walk = try makeDurationExercise(named: "爬坡走", in: context)

        for query in ["爬坡走", "爬坡走 20 分钟", "跑步机爬坡走", "跑步机爬坡走 20 分钟"] {
            let result = search(query, targetKind: .duration, in: context)
            XCTAssertTrue(result.ok, query)
            XCTAssertEqual(firstExerciseID(result), walk.businessID, query)
        }
    }

    @MainActor
    func testCreateExerciseReusesUniqueExistingInclineWalk() throws {
        let context = try makeContext()
        let walk = try makeDurationExercise(named: "爬坡走", in: context)

        let result = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .createExercise,
                arguments: AgentToolArguments(
                    targetKind: .duration,
                    laterality: ExerciseLaterality.none,
                    exercises: [
                        AgentExerciseCreateInput(
                            exerciseName: "跑步机爬坡走",
                            targetKind: .duration,
                            laterality: ExerciseLaterality.none,
                            primaryMuscleIDs: [.quadriceps],
                            secondaryMuscleIDs: [.gluteal]
                        )
                    ]
                )
            ),
            sourceText: "跑步机爬坡走 20 分钟",
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )

        XCTAssertTrue(result.ok)
        XCTAssertEqual(firstExerciseID(result), walk.businessID)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ExerciseDefinition>()).count, 1)
        XCTAssertEqual(walk.canonicalName, "爬坡走")
    }

    @MainActor
    func testCreateExerciseAsksWhenTwoInclineCandidatesExist() throws {
        let context = try makeContext()
        _ = try makeDurationExercise(named: "户外爬坡走", in: context)
        _ = try makeDurationExercise(named: "跑步机爬坡走", in: context)

        let result = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .createExercise,
                arguments: AgentToolArguments(
                    exercises: [
                        AgentExerciseCreateInput(
                            exerciseName: "爬坡走",
                            targetKind: .duration,
                            laterality: ExerciseLaterality.none,
                            primaryMuscleIDs: [.quadriceps],
                            secondaryMuscleIDs: []
                        )
                    ]
                )
            ),
            sourceText: "爬坡走 20 分钟",
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )

        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.code, "ambiguous_exercise")
        XCTAssertEqual(try context.fetch(FetchDescriptor<ExerciseDefinition>()).count, 2)
    }

    @MainActor
    func testCreateExerciseStillCreatesWhenLibraryHasNoMatch() throws {
        let context = try makeContext()
        let result = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .createExercise,
                arguments: AgentToolArguments(
                    exercises: [
                        AgentExerciseCreateInput(
                            exerciseName: "壶铃摇摆",
                            targetKind: .repetitions,
                            laterality: ExerciseLaterality.none,
                            primaryMuscleIDs: [.gluteal],
                            secondaryMuscleIDs: [.hamstring]
                        )
                    ]
                )
            ),
            sourceText: "壶铃摇摆 10 次",
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )

        XCTAssertTrue(result.ok)
        XCTAssertEqual(try context.fetch(FetchDescriptor<ExerciseDefinition>()).count, 1)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<ExerciseDefinition>()).first?.canonicalName,
            "壶铃摇摆"
        )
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

    @MainActor
    private func makeDurationExercise(named name: String, in context: ModelContext) throws -> ExerciseDefinition {
        let exercise = try ExerciseLibraryStore.resolveOrCreateExact(canonicalName: name, in: context)
        exercise.targetKind = .duration
        try context.save()
        return exercise
    }

    @MainActor
    private func search(
        _ query: String,
        targetKind: WorkoutTargetKind?,
        in context: ModelContext
    ) -> AgentToolResult {
        ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .searchExercises,
                arguments: AgentToolArguments(query: query, targetKind: targetKind)
            ),
            sourceText: query,
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
    }

    private func firstExerciseID(_ result: AgentToolResult) -> Int64? {
        guard case let .object(payload) = result.data,
              case let .array(items) = payload["items"],
              case let .object(first) = items.first,
              case let .number(value) = first["exercise_id"]
        else { return nil }
        return Int64(value)
    }
}
