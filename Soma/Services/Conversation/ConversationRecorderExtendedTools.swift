import Foundation
import SwiftData

@MainActor
extension ConversationRecorder {
    static func executeExtendedTool(_ call: AgentToolCall, source: TypedAgentToolSource, in context: ModelContext) -> AgentToolResult {
        switch call.name {
        case .mergeMeals: mergeMeals(call, source: source, in: context)
        case .getMemories: getMemories(call.arguments, in: context)
        case .saveMemory: saveMemory(call.arguments, source: source, in: context)
        case .deleteMemory: deleteMemory(call.arguments, in: context)
        case .showDailyMeals: showDailyMeals(call.arguments, source: source, in: context)
        case .listTrainingDays: listTrainingDays(call.arguments, in: context)
        case .showTrainingDay: showTrainingDay(call.arguments, source: source, in: context)
        case .saveTrainingArrangement: saveTrainingArrangement(call.arguments, source: source, in: context)
        default: .failure("Tool 路由异常。", code: "internal_error")
        }
    }
}
