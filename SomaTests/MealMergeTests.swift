import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class MealMergeTests: XCTestCase {
    private var store: ToolHarness!
    private let noon = Date(timeIntervalSince1970: 1_780_000_000)

    override func setUp() async throws {
        store = try ToolHarness()
        let photo = MediaAttachmentReference(kind: .image, path: "fixture/a.jpg")
        let target = MealEntry(date: noon, mealType: .lunch, title: "面", items: [MealItem(name: "面", calories: 400, protein: 12.3456)], mediaAttachments: [photo])
        target.replaceItemsAndDeriveTotals(target.items)
        let later = MealEntry(date: noon.addingTimeInterval(600), mealType: .snack, title: "蛋", calories: 80, mediaAttachments: [photo])
        let earlier = MealEntry(date: noon.addingTimeInterval(60), mealType: .lunch, title: "面", items: [MealItem(name: "面", calories: 200)])
        earlier.replaceItemsAndDeriveTotals(earlier.items)
        for (index, meal) in [target, later, earlier].enumerated() {
            meal.businessID = Int64(index + 1)
            store.context.insert(meal)
        }
        try store.context.save()
    }

    private func merge(_ sources: [Int], turnID: UUID = UUID()) throws -> AgentToolResult {
        let call = try store.call(.mergeMeals, ["target_record_id": 1, "source_record_ids": sources])
        return AgentMutationStore.execute(call, turnID: turnID, in: store.context) {
            ConversationRecorder.executeAgentTool(call, sourceText: "", sourceTurnID: turnID, mediaKind: .none, mediaPath: nil, in: store.context)
        }
    }

    func testMergeKeepsItemsTotalsAndReplayIsIdempotent() throws {
        let turn = UUID()
        let result = try merge([2, 3], turnID: turn)
        XCTAssertTrue(result.ok)
        let merged = try XCTUnwrap(store.all(MealEntry.self).first)
        XCTAssertEqual(try store.all(MealEntry.self).count, 1)
        XCTAssertEqual(merged.calories, 680)
        XCTAssertEqual(merged.items.map(\.calories), [400, 200, 80])
        XCTAssertEqual(merged.items.first?.protein, 12.3456)
        XCTAssertNil(merged.protein)
        XCTAssertEqual(merged.mealType, .lunch)
        XCTAssertEqual(merged.mediaAttachments.count, 1)

        XCTAssertEqual(try merge([3, 2], turnID: turn), result)
        XCTAssertEqual(try merge([2, 3]).code, "not_found")
        XCTAssertEqual(merged.items.count, 3)
    }

    func testInvalidSelectionChangesNothing() throws {
        XCTAssertEqual(try merge([1]).code, "invalid_argument")
        XCTAssertEqual(try merge([2, 99]).code, "not_found")
        XCTAssertEqual(try store.all(MealEntry.self).count, 3)
    }

    func testSaveFailureRollsBackEverything() throws {
        let call = try store.call(.mergeMeals, ["target_record_id": 1, "source_record_ids": [2]])
        let source = TypedAgentToolSource(text: "", date: noon, turnID: UUID(), mediaKind: .none, mediaAttachments: [])
        let result = ConversationRecorder.mergeMeals(call, source: source, in: store.context) { _ in throw CocoaError(.fileWriteUnknown) }
        XCTAssertEqual(result.code, "save_failed")
        let fresh = ModelContext(store.container)
        XCTAssertEqual(try fresh.fetchCount(FetchDescriptor<MealEntry>()), 3)
        XCTAssertEqual(try store.all(MealEntry.self).count, 3)
        XCTAssertEqual(ConversationRecorder.meal(businessID: 1, in: store.context)?.items.count, 1)
        XCTAssertTrue(try store.all(AgentMutationReceipt.self).isEmpty)
    }

    func testSavedShortcutDerivesMergeOnlyWithBothPermissions() {
        func exposes(_ names: [String]) -> Bool {
            AgentToolExposurePolicy.tools(selectedShortcut: AgentInputShortcut(title: "t", toolNames: names)).contains(.mergeMeals)
        }
        XCTAssertTrue(exposes(["update_meal", "delete_meal"]))
        XCTAssertFalse(exposes(["update_meal"]))
    }
}
