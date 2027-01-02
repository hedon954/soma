@testable import Soma
import SwiftData
import XCTest

@MainActor
final class ExerciseContentDraftTests: XCTestCase {
    private struct SaveFailure: Error {}

    func testFailedSaveRollsBackRenameAndContent() throws {
        let store = try ToolHarness()
        let exercise = try store.exercise("虚构动作甲")
        try store.logWorkout(exercise)
        let original = ExerciseContentDraft(exercise)
        var draft = original
        draft.name = " 虚构动作甲 "
        XCTAssertFalse(draft.differs(from: original))
        draft.name = "虚构动作乙"
        draft.coachingNotes = "虚构说明"
        XCTAssertTrue(draft.differs(from: original))

        XCTAssertThrowsError(try draft.save(to: exercise, in: store.context) { _ in throw SaveFailure() }) {
            XCTAssertTrue($0 is SaveFailure)
        }
        XCTAssertEqual(ExerciseContentDraft(exercise), original)
        XCTAssertEqual(try store.all(WorkoutEntry.self).first?.exercise, "虚构动作甲")

        try draft.save(to: exercise, in: store.context)
        XCTAssertFalse(draft.differs(from: ExerciseContentDraft(exercise)))
        XCTAssertEqual(try store.all(WorkoutEntry.self).first?.exercise, "虚构动作乙")
    }

    func testDuplicateNameLeavesOtherFieldsUnchanged() throws {
        let store = try ToolHarness()
        let exercise = try store.exercise("虚构动作甲")
        _ = try store.exercise("虚构动作乙")
        let original = ExerciseContentDraft(exercise)
        var draft = original
        draft.name = "虚构动作乙"
        draft.coachingNotes = "虚构说明"
        XCTAssertThrowsError(try draft.save(to: exercise, in: store.context)) {
            XCTAssertEqual($0 as? ExerciseLibraryError, .duplicateName("虚构动作乙"))
        }
        XCTAssertEqual(ExerciseContentDraft(exercise), original)
    }
}
