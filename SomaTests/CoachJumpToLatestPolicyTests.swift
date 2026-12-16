@testable import Soma
import XCTest

final class CoachJumpToLatestPolicyTests: XCTestCase {
    private func position(nearBottom: Bool, fits: Bool?) -> CoachMessageScrollPosition {
        CoachMessageScrollPosition(isAtTop: false, isNearBottom: nearBottom, contentFitsViewport: fits)
    }

    func testVisibleOnlyAfterLeavingBottomOfLongSession() {
        XCTAssertTrue(CoachJumpToLatestPolicy.isVisible(
            position: position(nearBottom: false, fits: false),
            canObservePosition: true,
            didFinishInitialScroll: true
        ))
        XCTAssertFalse(CoachJumpToLatestPolicy.isVisible(
            position: position(nearBottom: true, fits: false),
            canObservePosition: true,
            didFinishInitialScroll: true
        ))
    }

    func testHiddenWhenContentFitsOrPositionIsUnknown() {
        for fits in [true, nil] as [Bool?] {
            XCTAssertFalse(CoachJumpToLatestPolicy.isVisible(
                position: position(nearBottom: false, fits: fits),
                canObservePosition: true,
                didFinishInitialScroll: true
            ))
        }
        XCTAssertFalse(CoachJumpToLatestPolicy.isVisible(
            position: position(nearBottom: false, fits: false),
            canObservePosition: false,
            didFinishInitialScroll: true
        ))
        XCTAssertFalse(CoachJumpToLatestPolicy.isVisible(
            position: position(nearBottom: false, fits: false),
            canObservePosition: true,
            didFinishInitialScroll: false
        ))
    }
}
