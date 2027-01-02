import Foundation
@testable import Soma
import SwiftData
import XCTest

/// ADR 0176：意图由模型判断，本机只守住执行、只读边界和幂等。
@MainActor
final class AgentWriteGuardTests: XCTestCase {
    func testDeletionDependsOnExistenceOnly() throws {
        let store = try ToolHarness()
        let created = try store.run(.createBodyEntry, ["weight": 60])
        let id = try XCTUnwrap(created.recordRefs?.first?.recordID)
        XCTAssertTrue(try store.run(.deleteBodyEntry, ["record_id": id], text: "刚才那条去掉").ok)
        XCTAssertTrue(try store.all(BodyEntry.self).isEmpty)
        XCTAssertFalse(try store.run(.deleteBodyEntry, ["record_id": id]).ok)
    }

    func testHealthImportedBodyStaysReadOnly() throws {
        let store = try ToolHarness()
        let entry = BodyEntry(weight: 60, externalSource: BodyMassImportIdentity.externalSource)
        entry.businessID = 7
        store.context.insert(entry)
        try store.context.save()
        XCTAssertEqual(try store.run(.updateBody, ["record_id": 7, "weight": 61]).code, "read_only_record")
        XCTAssertEqual(try store.run(.deleteBodyEntry, ["record_id": 7]).code, "read_only_record")
        XCTAssertEqual(try store.all(BodyEntry.self).map(\.weight), [60])
    }

    func testIdenticalWritesAcrossTurnsAreIndependentButReplayIsIdempotent() async throws {
        let harness = try ConversationHarness([
            ConversationHarness.tool("create_body_entry", ["weight": 60]),
            ConversationHarness.tool("create_body_entry", ["weight": 60]), .text(["好"]),
            ConversationHarness.tool("create_body_entry", ["weight": 60]), .text(["好"]),
            ConversationHarness.tool("create_body_entry", ["weight": 95]), .text(["好"])
        ])
        try await harness.send("跟昨天一样，体重 60")
        XCTAssertEqual(try harness.store.all(BodyEntry.self).count, 1)
        try await harness.send("又量了一次")
        try await harness.send("体重 95")
        let entries = try harness.store.all(BodyEntry.self)
        XCTAssertEqual(entries.compactMap(\.weight).sorted(), [60, 60, 95])
        XCTAssertTrue(entries.allSatisfy { Calendar.current.isDateInToday($0.date) })
    }

    func testGymMatchesOnlyTheSameNormalizedName() throws {
        let store = try ToolHarness()
        try store.run(.updateGym, ["gym_name": "Iron Club"])
        try store.run(.updateGym, ["gym_name": " iron  club "])
        XCTAssertEqual(try store.all(GymProfile.self).count, 1)
        XCTAssertFalse(try store.run(.switchGym, ["gym_name": "Iron"]).ok)
        try store.run(.updateGym, ["gym_name": "Iron Club East"])
        XCTAssertEqual(try store.all(GymProfile.self).count, 2)
    }
}
