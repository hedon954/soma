@testable import Soma
import SwiftData
import XCTest

@MainActor
final class AgentTurnContinuationTests: XCTestCase {
    private let photo = MediaAttachmentReference(kind: .image, path: "fixture/missing.jpg")

    private func continuation(_ source: AgentTurnContinuation.Source) -> AgentTurnContinuation {
        AgentTurnContinuation(
            rootTurnID: UUID(), turnIDs: [], originalText: "原请求",
            exchanges: [.init(question: "问", answer: "答", fromComposer: source == .composer)],
            attachments: [photo], businessDate: .now, defaultOccurredAt: .now,
            toolNames: [], completedWrites: [], source: source
        )
    }

    func testAnswerInheritsOriginalMediaAndComposerMustOptIn() {
        var call = AgentToolCall(name: .createMeal, arguments: AgentToolArguments(title: "餐"))
        XCTAssertEqual(continuation(.answer).media(for: call, current: []), [photo])
        XCTAssertEqual(continuation(.composer).media(for: call, current: []), [])
        call.arguments.attachOriginalMedia = true
        XCTAssertEqual(continuation(.composer).media(for: call, current: []), [photo])
        let fresh = [MediaAttachmentReference(kind: .image, path: "fixture/new.jpg")]
        XCTAssertEqual(continuation(.answer).media(for: call, current: fresh), fresh)
        XCTAssertEqual(continuation(.answer).media(for: AgentToolCall(name: .submitFeedback, arguments: .init()), current: []), [])
    }

    func testChainedAnswersKeepRootScopeAndDate() async throws {
        let harness = try ConversationHarness([
            ConversationHarness.ask(), ConversationHarness.ask(),
            ConversationHarness.tool("create_body_entry", ["weight": 61]), .text(["好了"])
        ])
        AgentInputShortcutStore.save(AgentInputShortcut(id: "s", title: "体重", toolNames: ["create_body_entry"]), defaults: harness.processing.ai.defaults)
        let root = try await harness.send("记一下体重", shortcut: "s")
        let original = Date(timeIntervalSince1970: 1_780_000_000)
        root.effectiveBusinessDate = BusinessDateResolver.startOfDay(original, in: .current)
        root.defaultOccurredAt = original
        try harness.context.save()

        let second = try await harness.answer("a")
        let third = try await harness.answer("a")
        let chain = try XCTUnwrap(third.continuation)
        XCTAssertEqual(chain.rootTurnID, root.turnID)
        XCTAssertEqual(chain.exchanges.count, 2)
        XCTAssertEqual(chain.turnIDs, [root.turnID, second.turnID])
        XCTAssertEqual(third.effectiveBusinessDate, root.effectiveBusinessDate)
        XCTAssertEqual(third.contextSnapshot?.configuration?.tools.map(\.name), root.contextSnapshot?.configuration?.tools.map(\.name))
        let body = try XCTUnwrap(harness.store.all(BodyEntry.self).first)
        XCTAssertEqual(body.date, original)
        XCTAssertEqual(body.notes, "记一下体重\n选这个\n选这个")
    }

    func testComposerFollowUpCarriesContextWithoutInheritingScope() async throws {
        let harness = try ConversationHarness([ConversationHarness.ask(), .text(["好"]), .text(["好"])])
        AgentInputShortcutStore.save(AgentInputShortcut(id: "s", title: "体重", toolNames: ["create_body_entry"]), defaults: harness.processing.ai.defaults)
        let root = try await harness.send("记一下体重", shortcut: "s")
        let next = try await harness.send("换个话题")
        XCTAssertEqual(next.continuation?.source, .composer)
        XCTAssertEqual(next.continuation?.rootTurnID, root.turnID)
        XCTAssertTrue(next.contextSnapshot?.configuration?.tools.contains { $0.name == .createMeal } == true)
        let later = try await harness.send("再来一条")
        XCTAssertNil(later.continuation)
    }

    func testCreateExerciseCannotBeBound() {
        let question = AgentUserQuestion(id: "q", question: "哪个？", options: [
            .init(id: "a", text: "建", action: .init(toolName: .createExercise, argumentsJSON: "{}"))
        ], allowsCustomInput: false)
        XCTAssertFalse(AgentQuestionAction.allowedTools.contains(.createExercise))
        XCTAssertEqual(AgentUserQuestionsTool.result(questions: [question]).code, "invalid_tool_arguments")
    }
}
