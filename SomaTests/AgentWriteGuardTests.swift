import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class AgentWriteGuardTests: XCTestCase {
    func testExplicitMergeAuthorizesDeletingMergedRecords() {
        XCTAssertTrue(RecordDeletionPolicy.hasExplicitIntent("合并成一条数据"))
        XCTAssertTrue(RecordDeletionPolicy.hasExplicitIntent("把这两条并成一条"))
        XCTAssertTrue(RecordDeletionPolicy.hasExplicitIntent("删掉早上那条"))
        XCTAssertFalse(RecordDeletionPolicy.hasExplicitIntent("这是一顿。你应该直接用标品里面的数据"))
    }

    func testRenameNeedsLibraryIntentOnlyWhenExerciseHasHistory() {
        XCTAssertTrue(ExerciseRenamePolicy.allowsRename(sourceText: "不是这个 是坐姿绳索二头弯举", linkedWorkoutCount: 0))
        XCTAssertFalse(ExerciseRenamePolicy.allowsRename(sourceText: "不是这个 是坐姿绳索二头弯举", linkedWorkoutCount: 3))
        XCTAssertTrue(ExerciseRenamePolicy.allowsRename(sourceText: "把动作库里的绳索弯举改名为绳索二头弯举", linkedWorkoutCount: 3))
        XCTAssertTrue(ExerciseRenamePolicy.allowsRename(sourceText: "这个动作重命名一下", linkedWorkoutCount: 3))
    }

    func testUpdateExerciseRejectsRenamingHistoryWithoutLibraryIntent() throws {
        let container = try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = ModelContext(container)
        let exercise = ExerciseDefinition(canonicalName: "绳索弯举")
        exercise.workoutEntryIDs = [UUID()]
        context.insert(exercise)
        try BusinessIDAllocator.assign(exercise, namespace: "exercise", in: context)
        try context.save()
        let exerciseID = try XCTUnwrap(exercise.businessID)

        let rejected = ConversationRecorder.updateExercise(
            AgentToolArguments(exerciseID: exerciseID, exerciseName: "坐姿绳索弯举"),
            sourceText: "不是这个 是坐姿绳索二头弯举",
            in: context
        )
        XCTAssertFalse(rejected.ok)
        XCTAssertEqual(rejected.code, "rename_requires_library_intent")
        XCTAssertEqual(exercise.canonicalName, "绳索弯举")

        let renamed = ConversationRecorder.updateExercise(
            AgentToolArguments(exerciseID: exerciseID, exerciseName: "绳索二头弯举"),
            sourceText: "把动作库里这个动作改名为绳索二头弯举",
            in: context
        )
        XCTAssertTrue(renamed.ok)
        XCTAssertEqual(exercise.canonicalName, "绳索二头弯举")
    }
}
