@testable import Soma
import SwiftData
import XCTest

final class BodyWeightChangeGuardTests: XCTestCase {
    func testLargeChangeUsesAbsoluteOrRelativeThreshold() {
        XCTAssertTrue(BodyWeightChangeGuard.isLargeChange(candidateKG: 147.2, baselineKG: 72.9))
        XCTAssertFalse(BodyWeightChangeGuard.isLargeChange(candidateKG: 70.5, baselineKG: 70.2))
        XCTAssertTrue(BodyWeightChangeGuard.isLargeChange(candidateKG: 82.0, baselineKG: 70.0))
    }

    func testConfirmationRequiresConfirmLanguage() {
        XCTAssertFalse(BodyWeightChangeGuard.userConfirmed(candidateKG: 147.2, sourceText: "kg"))
        XCTAssertFalse(BodyWeightChangeGuard.userConfirmed(candidateKG: 147.2, sourceText: "体重 147.2"))
        XCTAssertTrue(BodyWeightChangeGuard.userConfirmed(candidateKG: 147.2, sourceText: "确认"))
        XCTAssertTrue(BodyWeightChangeGuard.userConfirmed(candidateKG: 147.2, sourceText: "确认 147.2 kg"))
    }

    @MainActor
    func testUnconfirmedLargeUpdateLeavesTheOriginalWeight() throws {
        let container = try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        let context = container.mainContext
        let previous = BodyEntry(date: Date(timeIntervalSince1970: 1_700_000_000), weight: 72.9)
        let today = BodyEntry(date: Date(timeIntervalSince1970: 1_700_086_400), weight: 66.8)
        context.insert(previous)
        context.insert(today)
        try BusinessIDAllocator.assignMissingIDs(in: context)
        let recordID = try XCTUnwrap(today.businessID)

        let rejected = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .updateBody,
                arguments: AgentToolArguments(weight: 147.2, recordID: recordID)
            ),
            sourceText: "kg",
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
        XCTAssertFalse(rejected.ok)
        XCTAssertEqual(rejected.code, "needs_confirmation")
        XCTAssertEqual(today.weight, 66.8)

        let confirmed = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .updateBody,
                arguments: AgentToolArguments(weight: 147.2, recordID: recordID)
            ),
            sourceText: "确认 147.2 kg",
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
        XCTAssertTrue(confirmed.ok)
        XCTAssertEqual(today.weight, 147.2)
        XCTAssertEqual(try context.fetch(FetchDescriptor<BodyEntry>()).count, 2)
    }
}
