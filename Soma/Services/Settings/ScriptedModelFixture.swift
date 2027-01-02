import Foundation
import SwiftData
import SwiftOpenAI

/// UI 验收夹具：在 XCTest 进程里用脚本化响应驱动真实 ReAct 链路，不连接任何模型。
/// 脚本是 JSON 数组，每项为 `{"text": "..."}` 或 `{"tool": "...", "arguments": {...}}`，可带 `delay` 秒。
@MainActor
enum ScriptedModelFixture {
    static let environmentKey = "SOMA_UI_SCRIPTED_MODEL"
    static let historyKey = "SOMA_UI_SCRIPTED_HISTORY"

    private static var script: [[String: Any]]?
    private static var callIndex = 0

    static var isRequested: Bool {
        AppTestRuntime.isRunning && ProcessInfo.processInfo.environment[environmentKey] != nil
    }

    static func makeService() -> AIService {
        let defaults = UserDefaults(suiteName: "soma.scripted-model") ?? .standard
        defaults.removePersistentDomain(forName: "soma.scripted-model")
        let service = AIService(defaults: defaults, apiKeyOverride: "fixture", agentStreamLoader: { parameters, _, _, _ in
            try await respond(to: parameters)
        })
        service.configure(provider: .openAI, baseURL: "https://example.invalid/v1", model: "fixture-model")
        service.webSearch = WebSearchService(defaults: defaults, keys: .memory()) { request in
            let body = #"{"results":[{"title":"虚构器械的使用方法与常见错误","url":"https://example.com/guide","summary":"虚构摘要","site_name":"示例健身站"},{"title":"虚构器械练哪些部位","url":"https://example.org/muscles","summary":"虚构摘要","site_name":"示例百科"}]}"#
            let response = HTTPURLResponse(url: request.url ?? URL(fileURLWithPath: "/"), statusCode: 200, httpVersion: nil, headerFields: nil)
            return (Data(body.utf8), response ?? URLResponse())
        }
        if ProcessInfo.processInfo.environment["SOMA_UI_SEARCH_KEY"] == "1" {
            service.webSearch.modelKey = { "fixture" }
        }
        return service
    }

    static var generatesTrainingDays: Bool {
        isRequested && ProcessInfo.processInfo.environment["SOMA_UI_TRAINING_BACKFILL"] == "1"
    }

    static func makeTrainingDayScheduler() -> TrainingDayIndexScheduler {
        guard isRequested, let defaults = UserDefaults(suiteName: "soma.scripted-index") else { return TrainingDayIndexScheduler() }
        defaults.removePersistentDomain(forName: "soma.scripted-index")
        return TrainingDayIndexScheduler(defaults: defaults, quietPeriod: 1, retryDelay: 0.1)
    }

    static func seedIfRequested(in context: ModelContext) -> ConversationSession? {
        guard isRequested else { return nil }
        let count = Int(ProcessInfo.processInfo.environment[historyKey] ?? "") ?? 0
        let session = ConversationSession(startedAt: .now, updatedAt: .now, businessDate: .now)
        context.insert(session)
        let start = Date.now.addingTimeInterval(-Double(count * 20 + 60))
        for index in 0 ..< count {
            let turn = UUID()
            let date = start.addingTimeInterval(Double(index * 20))
            context.insert(CoachMessage(date: date, sessionID: session.id, isFromCoach: false, text: "虚构提问 \(index + 1)", turnID: turn))
            context.insert(CoachMessage(
                date: date.addingTimeInterval(5), sessionID: session.id, isFromCoach: true,
                text: "这是第 \(index + 1) 条虚构回复，用来把会话撑到一屏以上，观察发送后的滚动位置。",
                agentStatus: .succeeded, turnID: turn
            ))
        }
        for name in ["杠铃深蹲", "高位下拉"] {
            _ = try? ExerciseLibraryStore.resolveOrCreateExact(canonicalName: name, in: context)
        }
        if let mode = ProcessInfo.processInfo.environment["SOMA_UI_DRAWER"] {
            for index in 1 ... 16 {
                let date = Date.now.addingTimeInterval(Double(-index) * 86400)
                let title = mode == "grow" && index > 14 ? "这是一个用来检查抽屉变宽的虚构长标题" : nil
                context.insert(ConversationSession(startedAt: date, updatedAt: date, title: title, businessDate: date))
            }
        }
        try? context.save()
        return session
    }

    private static func respond(to parameters: ChatCompletionParameters) async throws -> AsyncThrowingStream<ChatCompletionChunkObject, Error> {
        if script == nil {
            let raw = ProcessInfo.processInfo.environment[environmentKey] ?? "[]"
            script = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [[String: Any]] ?? []
        }
        let body = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(parameters))) as? [String: Any]
        let step: [String: Any] = if body?["tools"] != nil, script?.isEmpty == false {
            script?.removeFirst() ?? [:]
        } else if generatesTrainingDays, body?["tools"] == nil {
            ["text": #"{"summary":"虚构整理结果","nature":"regular","tags":[{"key":"部位","value":"全身"}],"primary_tag":"全身","next_candidates":["全身"]}"#, "delay": 0.2]
        } else {
            ["text": "收到。"]
        }
        callIndex += 1
        let chunks = try chunks(for: step)
        let delay = step["delay"] as? Double ?? 0.3
        return AsyncThrowingStream { continuation in
            let task = Task {
                try? await Task.sleep(for: .seconds(delay))
                for chunk in chunks {
                    continuation.yield(chunk)
                    try? await Task.sleep(for: .milliseconds(80))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func chunks(for step: [String: Any]) throws -> [ChatCompletionChunkObject] {
        if let tool = step["tool"] as? String {
            let data = try JSONSerialization.data(withJSONObject: step["arguments"] ?? [:])
            let call: [String: Any] = [
                "index": 0, "id": "call_\(callIndex)", "type": "function",
                "function": ["name": tool, "arguments": String(bytes: data, encoding: .utf8) ?? "{}"]
            ]
            return try [chunk(delta: ["tool_calls": [call]], finish: "tool_calls")]
        }
        let text = Array(step["text"] as? String ?? "")
        let size = max(1, text.count / 12)
        let pieces = stride(from: 0, to: max(text.count, 1), by: size).map { String(text[$0 ..< min($0 + size, text.count)]) }
        return try pieces.enumerated().map { index, piece in
            try chunk(delta: ["content": piece], finish: index == pieces.count - 1 ? "stop" : nil)
        }
    }

    private static func chunk(delta: [String: Any], finish: String?) throws -> ChatCompletionChunkObject {
        let choice: [String: Any] = ["index": 0, "delta": delta, "finish_reason": finish ?? NSNull()]
        let object: [String: Any] = ["id": "fixture", "object": "chat.completion.chunk", "choices": [choice]]
        return try JSONDecoder().decode(ChatCompletionChunkObject.self, from: JSONSerialization.data(withJSONObject: object))
    }
}
