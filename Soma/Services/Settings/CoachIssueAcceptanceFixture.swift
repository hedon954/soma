import Foundation
import SwiftData

/// UI 验收夹具：只在 XCTest 进程里注入虚构表格回复和常吃标品，不进入普通安装。
enum CoachIssueAcceptanceFixture {
    static let tableEnvironmentKey = "SOMA_UI_COACH_TABLE_FIXTURE"
    static let suggestionEnvironmentKey = "SOMA_UI_COACH_SUGGESTION_FIXTURE"

    static let tableMarkdown = """
    | 项目 | 计划 | 实际 | 变化 |
    |---|---|---|---|
    | 甲 | A | B | 更换 |
    | 乙 | C | C | 不变 |

    **汇总**

    | 类别 | 数量 |
    |---|---|
    | 示例 | 2 |
    """

    @MainActor
    static func seedIfRequested(in context: ModelContext) -> ConversationSession? {
        guard AppTestRuntime.isRunning else { return nil }
        let wantsTable = ProcessInfo.processInfo.environment[tableEnvironmentKey] == "1"
        let wantsSuggestion = ProcessInfo.processInfo.environment[suggestionEnvironmentKey] == "1"
        guard wantsTable || wantsSuggestion else { return nil }

        if wantsSuggestion {
            seedFoodProfileIfNeeded(in: context)
        }
        guard wantsTable else {
            try? context.save()
            return nil
        }
        return seedTableSession(in: context)
    }

    @MainActor
    private static func seedFoodProfileIfNeeded(in context: ModelContext) {
        let name = "示例燕麦片"
        var descriptor = FetchDescriptor<FoodProfile>(
            predicate: #Predicate { $0.canonicalName == name }
        )
        descriptor.fetchLimit = 1
        if (try? context.fetch(descriptor).first) != nil {
            return
        }
        let profile = FoodProfile(
            canonicalName: name,
            variantSpec: "袋装",
            referenceAmount: 100,
            referenceUnit: .gram,
            servingGrams: 40,
            caloriesPerReference: 380,
            proteinPerReference: 13,
            carbsPerReference: 68,
            fatPerReference: 7
        )
        context.insert(profile)
        try? BusinessIDAllocator.assign(profile, namespace: "food_profile", in: context)
    }

    @MainActor
    private static func seedTableSession(in context: ModelContext) -> ConversationSession {
        let title = "验收：虚构表格回复"
        var existing = FetchDescriptor<ConversationSession>(
            predicate: #Predicate { $0.title == title }
        )
        existing.fetchLimit = 1
        if let session = try? context.fetch(existing).first {
            return session
        }

        let startedAt = Date.now.addingTimeInterval(-120)
        let session = ConversationSession(
            startedAt: startedAt,
            updatedAt: .now,
            title: title,
            businessDate: .now
        )
        context.insert(session)
        context.insert(CoachMessage(
            date: startedAt,
            sessionID: session.id,
            isFromCoach: false,
            text: "给一个表格"
        ))
        context.insert(CoachMessage(
            date: startedAt.addingTimeInterval(2),
            sessionID: session.id,
            isFromCoach: true,
            text: tableMarkdown
        ))
        try? context.save()
        return session
    }
}
