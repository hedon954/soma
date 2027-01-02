import Foundation
@testable import Soma
import SwiftData
import XCTest

/// 内存库上的工具调用夹具，参数按模型实际发送的 JSON 解码。
@MainActor
final class ToolHarness {
    let container: ModelContainer
    let context: ModelContext

    init() throws {
        container = try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        context = ModelContext(container)
    }

    func call(_ name: AgentToolName, _ arguments: [String: Any] = [:]) throws -> AgentToolCall {
        let data = try JSONSerialization.data(withJSONObject: arguments)
        try AgentToolSchemaValidator.validate(data, for: name, schemaVersion: name.schemaVersion)
        return try AgentToolCall(name: name, arguments: JSONDecoder().decode(AgentToolArguments.self, from: data))
    }

    @discardableResult
    func run(
        _ name: AgentToolName, _ arguments: [String: Any] = [:],
        text: String = "虚构输入", date: Date = .now, turnID: UUID = UUID(), sessionID: UUID? = nil
    ) throws -> AgentToolResult {
        try ConversationRecorder.executeAgentTool(
            call(name, arguments), sourceText: text, sourceDate: date,
            sourceSessionID: sessionID, sourceTurnID: turnID,
            mediaKind: .none, mediaPath: nil, in: context
        )
    }

    func exercise(_ name: String) throws -> ExerciseDefinition {
        try ExerciseLibraryStore.resolveOrCreateExact(canonicalName: name, in: context)
    }

    nonisolated static func sets(_ count: Int = 3, reps: Int = 8, weight: Double = 40, rest: Int = 60) -> [[String: Any]] {
        (1 ... count).map {
            ["logical_set_index": $0, "side": "none", "target_kind": "repetitions", "reps": reps, "external_weight_kg": weight, "rest_seconds": rest]
        }
    }

    @discardableResult
    func logWorkout(_ exercise: ExerciseDefinition, date: Date = .now, sets: [[String: Any]] = ToolHarness.sets()) throws -> WorkoutEntry {
        let id = try XCTUnwrap(exercise.businessID)
        let result = try run(.createWorkout, ["workouts": [["exercise_id": id, "target_kind": "repetitions", "laterality": "none", "set_entries": sets]]], date: date)
        let recordID = try XCTUnwrap(result.recordRefs?.first?.recordID)
        return try XCTUnwrap(ConversationRecorder.workout(businessID: recordID, in: context))
    }

    func all<T: PersistentModel>(_ type: T.Type) throws -> [T] {
        try context.fetch(FetchDescriptor<T>())
    }
}

extension AgentJSONValue {
    subscript(_ key: String) -> AgentJSONValue? {
        if case let .object(object) = self {
            return object[key]
        }
        return nil
    }

    var arrayValue: [AgentJSONValue] {
        if case let .array(values) = self {
            return values
        }
        return []
    }

    var stringValue: String? {
        if case let .string(value) = self {
            return value
        }
        return nil
    }

    var boolValue: Bool? {
        if case let .bool(value) = self {
            return value
        }
        return nil
    }

    var intValue: Int64? {
        if case let .number(value) = self {
            return Int64(value)
        }
        return nil
    }
}

/// 用脚本化模型驱动完整的会话处理链路。
@MainActor
final class ConversationHarness {
    let store: ToolHarness
    let session: ConversationSession
    let transport: MockAgentStreamTransport
    let processor = ConversationProcessingService()
    let processing: ConversationProcessingContext
    private let suite = "ConversationHarness.\(UUID())"

    var context: ModelContext {
        store.context
    }

    init(_ responses: [MockAgentStreamTransport.Response], key: String = "fixture-key") throws {
        store = try ToolHarness()
        session = ConversationSession()
        store.context.insert(session)
        try store.context.save()
        transport = MockAgentStreamTransport(responses: responses)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let ai = AIService(defaults: defaults, apiKeyOverride: key, agentStreamLoader: transport.load)
        ai.configure(provider: .openAI, baseURL: "https://example.invalid/v1", model: "fixture")
        processing = ConversationProcessingContext(
            structuredContext: "", session: session, dataSpace: .personal,
            gyms: [], equipment: [], ai: ai, modelContext: store.context
        )
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    @discardableResult
    func send(_ text: String, shortcut: String? = nil, media: [MediaAttachmentReference] = []) async throws -> AgentJob {
        let continuation = AgentTurnContinuationBuilder.pendingQuestion(sessionID: session.id, in: context).flatMap {
            AgentTurnContinuationBuilder.make(from: $0.0, request: $0.1, answer: text, source: .composer, in: context)
        }
        XCTAssertTrue(processor.submitPersisted(
            text: text, attachments: media, context: processing, includeLocation: false,
            locationService: LocationContextService(), selectedShortcutID: shortcut, forceLocal: true,
            continuation: continuation
        ))
        return try await settle()
    }

    @discardableResult
    func answer(_ optionID: String, question: String = "q") async throws -> AgentJob {
        let reply = try XCTUnwrap(AgentTurnContinuationBuilder.pendingQuestion(sessionID: session.id, in: context)?.0)
        XCTAssertTrue(try processor.submitQuestionAnswer(
            from: reply, questionID: question, optionID: optionID, context: processing, locationService: LocationContextService()
        ))
        return try await settle()
    }

    func settle() async throws -> AgentJob {
        for _ in 0 ..< 500 where processor.isProcessing {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(processor.isProcessing)
        return try XCTUnwrap(store.all(AgentJob.self).max { $0.createdAt < $1.createdAt })
    }

    static func ask(_ option: String = "选这个") -> MockAgentStreamTransport.Response {
        tool("ask_user_questions", ["questions": [[
            "id": "q", "question": "哪一个？", "allows_custom_input": true,
            "options": [["id": "a", "text": option]]
        ]]])
    }

    static func tool(_ name: String, _ arguments: [String: Any]) -> MockAgentStreamTransport.Response {
        let data = (try? JSONSerialization.data(withJSONObject: arguments)) ?? Data()
        return .toolCall(name: name, argumentsFragments: [String(bytes: data, encoding: .utf8) ?? "{}"])
    }
}
