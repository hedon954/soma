@testable import Soma
import XCTest

final class WorkoutReceiptFormatterTests: XCTestCase {
    private func sets(_ values: [(Double, Int, Int?)]) -> [WorkoutSetEvidence] {
        values.enumerated().map {
            WorkoutSetEvidence(logicalSetIndex: $0.offset + 1, side: WorkoutEffortSide.none, targetKind: .repetitions,
                               reps: $0.element.1, externalWeightKG: $0.element.0, restSeconds: $0.element.2)
        }
    }

    func testRunsSplitOnRestAndAbsorbTheFinalSet() {
        let entries = sets([(20, 10, 60), (40, 5, 120), (40, 5, 150), (40, 5, 150), (40, 5, nil)])
        let runs = WorkoutReceiptFormatter.runs(entries)
        XCTAssertEqual(runs.map(\.count), [1, 1, 3])
        XCTAssertEqual(runs.map(\.rest), [60, 120, 150])
        XCTAssertTrue(WorkoutReceiptFormatter.hasVariedRest(entries))
        XCTAssertFalse(WorkoutReceiptFormatter.hasVariedRest(sets([(20, 10, 90), (40, 5, 90), (40, 5, nil)])))
    }
}
