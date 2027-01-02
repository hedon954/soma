import Foundation
import SwiftData

@MainActor
extension ConversationRecorder {
    static func executeExtendedTool(_ call: AgentToolCall, source: TypedAgentToolSource, in context: ModelContext) -> AgentToolResult {
        switch call.name {
        case .mergeMeals: mergeMeals(call, source: source, in: context)
        default: .failure("Tool 路由异常。", code: "internal_error")
        }
    }
}
