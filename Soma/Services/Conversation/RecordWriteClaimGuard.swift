import Foundation

/// 本轮没有成功写入时，禁止把最终回复展示成已经记下。
enum RecordWriteClaimGuard {
    static let unsavedNotice = "这次还没有写入记录。没有成功保存前，不能当作已经记下。"

    static func presentedAnswer(
        answer: String,
        userText: String,
        observations: [AgentObservation]
    ) -> String {
        presentedAnswer(
            answer: answer,
            userText: userText,
            successfulWrite: observations.contains(where: isSuccessfulWrite)
        )
    }

    static func presentedAnswer(
        answer: String,
        userText: String,
        turnItems: [AgentTurnItem]
    ) -> String {
        presentedAnswer(
            answer: answer,
            userText: userText,
            successfulWrite: turnItems.contains(where: isSuccessfulWrite)
        )
    }

    static func presentedAnswer(
        answer: String,
        userText: String,
        successfulWrite: Bool
    ) -> String {
        guard !successfulWrite, claimsCurrentSave(answer), looksLikeCurrentLogRequest(userText) else {
            return answer
        }
        return unsavedNotice
    }

    private static func isSuccessfulWrite(_ observation: AgentObservation) -> Bool {
        observation.result.ok && isWriteTool(observation.action.name)
    }

    private static func isSuccessfulWrite(_ item: AgentTurnItem) -> Bool {
        guard item.kind == .tool, item.status == .succeeded else { return false }
        if let output = item.output,
           let result = try? JSONDecoder().decode(AgentToolResult.self, from: Data(output.utf8)),
           result.ok,
           result.recordType != nil || !(result.recordRefs ?? []).isEmpty
        {
            return true
        }
        return writeToolTitles.contains(item.title)
    }

    private static func isWriteTool(_ name: AgentToolName) -> Bool {
        switch name {
        case .createMeal, .updateMeal, .createWorkout, .updateWorkout, .createBodyEntry, .updateBody:
            true
        default:
            false
        }
    }

    private static let writeToolTitles: Set<String> = [
        AgentToolName.createMeal.displayTitle,
        AgentToolName.updateMeal.displayTitle,
        AgentToolName.createWorkout.displayTitle,
        AgentToolName.updateWorkout.displayTitle,
        AgentToolName.createBodyEntry.displayTitle,
        AgentToolName.updateBody.displayTitle
    ]

    private static func claimsCurrentSave(_ answer: String) -> Bool {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"(早餐|午餐|晚饭|晚餐|加餐|训练|这组|这一餐).{0,16}(已记下|已经记下|已记录|记好了)"#,
            #"^(已记下|已经记下|记好了|已记录)"#
        ]
        return patterns.contains { trimmed.range(of: $0, options: .regularExpression) != nil }
    }

    private static func looksLikeCurrentLogRequest(_ userText: String) -> Bool {
        let text = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if text.range(of: #"(上次|昨天|前天|查一下|多少|如何|怎么)"#, options: .regularExpression) != nil {
            return false
        }
        return text.range(
            of: #"(早餐|午餐|晚饭|晚餐|加餐|吃了|喝了|练了|记下|记录|组)"#,
            options: .regularExpression
        ) != nil
    }
}
