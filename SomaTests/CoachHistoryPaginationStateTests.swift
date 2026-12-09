import Foundation
@testable import Soma
import XCTest

final class CoachHistoryPaginationStateTests: XCTestCase {
    func testManualLoadBypassesInitialScrollAndInteractionGates() {
        var state = CoachHistoryPaginationState()
        let firstID = UUID()

        // Automatic load stays gated before initial scroll completes.
        XCTAssertNil(state.beginAutomaticLoad(
            didFinishInitialScroll: false,
            hasUserInteracted: false,
            hasEarlierMessages: true,
            firstMessageID: firstID,
            messageCount: 30
        ))
        XCTAssertEqual(state.phase, .idle)

        // Manual button tap starts loading immediately.
        let requestID = state.beginManualLoad(
            hasEarlierMessages: true,
            firstMessageID: firstID,
            messageCount: 30
        )
        XCTAssertNotNil(requestID)
        XCTAssertTrue(state.isLoading)
    }

    func testNoProgressResultSettlesToFailedOrExhaustedInsteadOfDeadlocking() throws {
        var state = CoachHistoryPaginationState()
        let anchorID = UUID()
        let requestID = try XCTUnwrap(state.beginManualLoad(
            hasEarlierMessages: true,
            firstMessageID: anchorID,
            messageCount: 30
        ))

        // No new messages arrived while hasEarlier is still true -> settles to failed (retryable).
        let stalled = state.resolve(
            requestID: requestID,
            firstMessageID: anchorID,
            messageCount: 30,
            hasEarlierMessages: true
        )
        XCTAssertEqual(stalled, .settled)
        XCTAssertFalse(state.isLoading)
        XCTAssertNotNil(state.failureMessage)

        // User can immediately retry after failure.
        let retryID = try XCTUnwrap(state.beginManualLoad(
            hasEarlierMessages: true,
            firstMessageID: anchorID,
            messageCount: 30
        ))
        let olderFirstID = UUID()
        let advanced = state.resolve(
            requestID: retryID,
            firstMessageID: olderFirstID,
            messageCount: 60,
            hasEarlierMessages: false
        )
        XCTAssertEqual(advanced, .restoreAnchor(anchorID))
        XCTAssertEqual(state.phase, .exhausted)
    }

    func testResetDiscardsStaleSessionRequests() throws {
        var state = CoachHistoryPaginationState()
        let anchorID = UUID()
        let staleRequestID = try XCTUnwrap(state.beginManualLoad(
            hasEarlierMessages: true,
            firstMessageID: anchorID,
            messageCount: 30
        ))

        state.reset()
        XCTAssertEqual(state.phase, .idle)

        let ignored = state.resolve(
            requestID: staleRequestID,
            firstMessageID: UUID(),
            messageCount: 60,
            hasEarlierMessages: true
        )
        XCTAssertEqual(ignored, .none)
        XCTAssertEqual(state.phase, .idle)
    }
}
