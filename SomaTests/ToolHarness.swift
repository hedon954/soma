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

    var intValue: Int64? {
        if case let .number(value) = self {
            return Int64(value)
        }
        return nil
    }
}
