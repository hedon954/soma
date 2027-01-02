import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class CoachMemoryTests: XCTestCase {
    private func payload(_ extra: [String: Any] = [:]) -> [String: Any] {
        ["topic": "拉船", "when_to_use": "用户说拉船时", "conclusion": "指单臂哑铃划船", "user_quote": "原话", "corrected_result": "结果"]
            .merging(extra) { $1 }
    }

    func testDuplicateTopicConflictsAndUpdateAppendsEvidence() throws {
        let store = try ToolHarness()
        let id = try XCTUnwrap(store.run(.saveMemory, payload()).data?["memory_id"]?.intValue)
        let clash = try store.run(.saveMemory, payload(["topic": " 拉船。"]))
        XCTAssertEqual(clash.code, "memory_exists")
        XCTAssertEqual(clash.data?["memory_id"]?.intValue, id)

        let turn = UUID()
        for _ in 0 ..< 2 {
            XCTAssertTrue(try store.run(.saveMemory, payload(["memory_id": id, "conclusion": "指坐姿划船"]), turnID: turn).ok)
        }
        let memory = try XCTUnwrap(store.all(CoachMemory.self).first)
        XCTAssertEqual(memory.conclusion, "指坐姿划船")
        XCTAssertEqual(memory.evidence.count, 2)
        for _ in 0 ..< 6 {
            try store.run(.saveMemory, payload(["memory_id": id]))
        }
        XCTAssertEqual(memory.evidence.count, CoachMemoryPolicy.evidenceLimit)
    }

    func testRejectsOversizedFieldsAndMissingReferences() throws {
        let store = try ToolHarness()
        XCTAssertEqual(try store.run(.saveMemory, payload(["topic": String(repeating: "长", count: 21)])).field, "topic")
        XCTAssertEqual(try store.run(.saveMemory, payload(["record_type": "meal", "record_id": 99])).code, "not_found")
        XCTAssertTrue(try store.all(CoachMemory.self).isEmpty)
    }

    func testEvidenceOnlyOnRequestAndDeleteRemovesIt() throws {
        let store = try ToolHarness()
        let id = try XCTUnwrap(store.run(.saveMemory, payload()).data?["memory_id"]?.intValue)
        XCTAssertNil(try store.run(.getMemories, ["memory_ids": [id]]).data?["items"]?.arrayValue.first?["evidence"])
        let full = try store.run(.getMemories, ["query": "哑铃", "include_evidence": true])
        XCTAssertEqual(full.data?["items"]?.arrayValue.first?["evidence"]?.arrayValue.count, 1)
        XCTAssertTrue(try store.run(.deleteMemory, ["memory_id": id]).ok)
        XCTAssertEqual(CoachMemoryStore.directory(in: store.context), "")
    }

    func testDirectoryKeepsNewestRowsWithinBudget() {
        let rows = (1 ... 50).map { (id: Int64($0), topic: "主题\($0)", usage: String(repeating: "用", count: 30)) }
        let listed = CoachMemoryPolicy.directory(rows).split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertTrue((20 ..< 50).contains(listed.count))
        XCTAssertTrue(listed[0].hasPrefix("#1 "))
    }

    func testReplayIsIdempotentAndContinuationUsesRootTurn() async throws {
        let harness = try ConversationHarness([
            ConversationHarness.ask(), ConversationHarness.tool("save_memory", payload()),
            ConversationHarness.tool("save_memory", payload()), .text(["好"])
        ])
        AgentInputShortcutStore.save(AgentInputShortcut(id: "s", title: "体重", toolNames: ["create_body_entry"]), defaults: harness.processing.ai.defaults)
        let root = try await harness.send("不对", shortcut: "s")
        try await harness.answer("a")
        let memories = try harness.store.all(CoachMemory.self)
        XCTAssertEqual(memories.count, 1)
        XCTAssertEqual(memories.first?.evidence.map(\.sourceTurnID), [root.turnID])
    }

    func testBackupRoundTripAndClear() throws {
        let store = try ToolHarness()
        try store.run(.saveMemory, payload())
        let data = try JSONEncoder().encode(PersonalDataSnapshot.capture(from: store.context))
        try PersonalDataStore.deleteAllModels(in: store.context)
        try store.context.save()
        XCTAssertTrue(try store.all(CoachMemory.self).isEmpty)

        let target = try ToolHarness()
        try JSONDecoder().decode(PersonalDataSnapshot.self, from: data).replace(in: target.context, mediaPathMapping: [:])
        let restored = try XCTUnwrap(target.all(CoachMemory.self).first)
        XCTAssertEqual(restored.evidence.count, 1)
        let next = try target.run(.saveMemory, payload(["topic": "另一条"])).data?["memory_id"]?.intValue
        XCTAssertNotEqual(next, restored.businessID)
    }
}
