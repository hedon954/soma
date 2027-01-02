@testable import Soma
import SwiftData
import XCTest

@MainActor
final class ExerciseReuseTests: XCTestCase {
    private func create(_ name: String, in store: ToolHarness) throws -> AgentJSONValue {
        let result = try store.run(.createExercise, ["exercises": [[
            "exercise_name": name, "target_kind": "repetitions", "laterality": "none",
            "primary_muscle_ids": ["chest"], "secondary_muscle_ids": [String]()
        ]]])
        return try XCTUnwrap(result.data?["items"]?.arrayValue.first)
    }

    func testOnlyTheSameNameReusesAnExercise() throws {
        let store = try ToolHarness()
        let base = try store.exercise("俯卧撑")
        let variant = try create("哑铃钻石俯卧撑", in: store)
        XCTAssertEqual(variant["created"]?.boolValue, true)
        XCTAssertNotEqual(variant["exercise_id"]?.intValue, base.businessID)
        XCTAssertEqual(try create("上斜俯卧撑", in: store)["created"]?.boolValue, true)

        let same = try create(" 俯卧撑 ", in: store)
        XCTAssertEqual(same["created"]?.boolValue, false)
        XCTAssertEqual(same["exercise_id"]?.intValue, base.businessID)
        XCTAssertEqual(try store.all(ExerciseDefinition.self).count, 3)
    }

    func testSearchRecallsReorderedNamesAndPrefersTrainedOnes() throws {
        let store = try ToolHarness()
        let row = try store.exercise("俯身哑铃划船")
        try store.logWorkout(row)
        let found = try XCTUnwrap(store.run(.searchExercises, ["query": "哑铃俯身划船"]).data?["items"]?.arrayValue.first)
        XCTAssertEqual(found["exercise_id"]?.intValue, row.businessID)
        XCTAssertEqual(found["workout_count"]?.intValue, 1)
        XCTAssertNotNil(found["last_trained_on"]?.stringValue)

        _ = try store.exercise("A 虚构推举")
        let trained = try store.exercise("B 虚构推举")
        try store.logWorkout(trained)
        XCTAssertEqual(ExerciseNameMatcher.matches(query: "虚构推举", in: store.context).first?.exercise.id, trained.id)
    }

    func testRebindingKeepsSetsAndReportsSavedName() throws {
        let store = try ToolHarness()
        let workout = try store.logWorkout(store.exercise("虚构动作甲"))
        let target = try store.exercise("虚构动作乙")
        let before = workout.setEntries
        let result = try store.run(.updateWorkout, [
            "record_id": XCTUnwrap(workout.businessID), "exercise_id": XCTUnwrap(target.businessID),
            "target_kind": "repetitions", "laterality": "none"
        ])
        XCTAssertEqual(result.data?["exercise_name"]?.stringValue, "虚构动作乙")
        XCTAssertEqual(result.data?["exercise_id"]?.intValue, target.businessID)
        XCTAssertEqual(workout.setEntries, before)
    }
}
