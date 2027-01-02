@testable import Soma
import SwiftData
import SwiftOpenAI
import XCTest

final class AgentReActLoopTests: XCTestCase {
    @MainActor
    func testModelReadsLiveDayLedgerAgainAfterABusinessWriteWithoutPersistingValues() async throws {
        let container = try ModelContainer(for: Schema(SomaDataSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let clock = Date.now
        let fixtureTitle = "虚构日账核对餐"
        let item = MealEntry(date: clock, mealType: .breakfast, title: fixtureTitle, calories: 210)
        context.insert(item)
        try context.save()
        let transport = MockAgentStreamTransport(responses: [
            .toolCall(name: "get_daily_energy", argumentsFragments: ["{}"]),
            .toolCall(name: "create_meal", argumentsFragments: [#"{"meal_type":"午餐","title":"虚构新增午餐"}"#]),
            .toolCall(name: "get_daily_energy", argumentsFragments: ["{}"]),
            .text(["日账已读取。"])
        ])
        let service = AIService(apiKeyOverride: "test-key", agentStreamLoader: transport.load)
        service.configure(provider: .openAI, baseURL: "https://example.com/v1", model: "gpt-4.1-mini")
        var amounts: [AgentJSONValue] = []
        var checkpoint: AgentLoopCheckpoint?
        var trace: [AgentTraceEvent] = []
        _ = try await service.runAgent(text: "先查今天日账、记录这餐，再查一次", images: [], hasVideo: false, context: "测试上下文",
                                       onCheckpoint: { checkpoint = $0 }, trace: { trace.append($0) })
        { call in
            if call.name == .createMeal {
                context.insert(MealEntry(date: clock, mealType: .lunch, title: "虚构新增午餐", calories: 370))
                try context.save()
                return .success("已记录")
            }
            XCTAssertEqual(call.name, .getDailyEnergy)
            let result = try await AgentDailyEnergyRead.load(in: container, now: clock)
            if case let .object(data)? = result.data, let intake = data["recorded_intake_kcal"] {
                amounts.append(intake)
                XCTAssertEqual(data["estimated_total_expenditure_kcal"], .null)
                XCTAssertEqual(data["remaining_intake_kcal"], .null)
            }
            return result
        }
        XCTAssertEqual(amounts, [.number(210), .number(580)])
        let providerRequest = try JSONEncoder().encode(XCTUnwrap(transport.requests.last))
        XCTAssertTrue(try XCTUnwrap(String(bytes: providerRequest, encoding: .utf8)).contains(fixtureTitle))
        let checkpointJSON = try JSONEncoder().encode(XCTUnwrap(checkpoint))
        XCTAssertFalse(try XCTUnwrap(String(bytes: checkpointJSON, encoding: .utf8)).contains(fixtureTitle))
        let ledgerSpans = trace.compactMap { event -> AgentTraceSpan? in
            guard case let .span(span) = event, span.title == AgentToolName.getDailyEnergy.displayTitle,
                  span.status == .succeeded else { return nil }
            return span
        }
        XCTAssertEqual(ledgerSpans.count, 2)
        XCTAssertTrue(ledgerSpans.allSatisfy { $0.output?.contains(fixtureTitle) == false })
    }

    func testDirectDailyEnergySchemaIsEmptyAndExcludedFromRemoteConfiguration() throws {
        let tool = AgentToolName.getDailyEnergy
        try AgentToolSchemaValidator.validateTopLevelKeys(Data("{}".utf8), for: tool)
        XCTAssertThrowsError(try AgentToolSchemaValidator.validateTopLevelKeys(Data(#"{"date_from":"2026-11-18"}"#.utf8), for: tool))
        let config = try AgentPromptConfiguration.capture(defaults: .standard, selectedSkillID: nil, selectedShortcutID: nil)
        XCTAssertTrue(config.tools.contains(where: { $0.name == tool }))
        XCTAssertFalse(config.forRemoteExecution.tools.contains(where: { $0.name == tool }))
        XCTAssertFalse(tool.isMutation)
    }

    @MainActor
    func testOnlySuccessfulMutationsDeduplicateBeforeAndAfterRestoringCheckpoint() async throws {
        let service = AIService(apiKeyOverride: "test-key")
        let action = AgentToolCall(name: .createMeal, arguments: .init())
        let first = AgentCheckpointToolCall(id: "first", argumentsJSON: "{}", action: action)
        let failure = AgentToolResult.failure("饮食记录未保存，请重试。", code: "save_failed")
        let batch = AgentCheckpointToolBatch(modelStep: 1, modelOperationStep: 1, passage: "", calls: [first], completedResults: [
            .init(step: 2, call: first, result: failure)
        ])
        for restoresCheckpoint in [false, true] {
            var state = AgentToolLoopState(messages: [], tools: [])
            var executions = 0
            if restoresCheckpoint {
                service.restoreCheckpointBatches([batch], state: &state)
            } else {
                let failed = try await service.applyResolvedToolCall(native: first.native, call: action, step: 2, state: &state, execute: { _ in
                    executions += 1
                    return failure
                }, trace: nil)
                XCTAssertFalse(failed.ok)
            }
            let retry = AgentCheckpointToolCall(id: "retry", argumentsJSON: "{}", action: action)
            let saved = try await service.applyResolvedToolCall(native: retry.native, call: action, step: 3, state: &state, execute: { _ in
                executions += 1
                return .success("已保存", recordType: .meal)
            }, trace: nil)
            XCTAssertEqual(saved.recordType, .meal)
            let duplicate = AgentCheckpointToolCall(id: "duplicate", argumentsJSON: "{}", action: action)
            _ = try await service.applyResolvedToolCall(native: duplicate.native, call: action, step: 4, state: &state, execute: { _ in
                XCTFail("成功写入只执行一次")
                return .failure("重复执行")
            }, trace: nil)
            XCTAssertEqual(executions, restoresCheckpoint ? 1 : 2)
        }
    }

    @MainActor
    func testPartialRecordSaveRetriesOnlyTheFailedCreation() async throws {
        let initialTransport = MockAgentStreamTransport(responses: [
            .toolCalls([
                ("create_meal", #"{"meal_type":"午餐","title":"虚构早餐"}"#),
                ("create_meal", #"{"meal_type":"午餐","title":"虚构午餐"}"#)
            ])
        ])
        let firstService = AIService(apiKeyOverride: "test-key", agentStreamLoader: initialTransport.load)
        firstService.configure(provider: .openAI, baseURL: "https://example.com/v1", model: "gpt-4.1-mini")
        let record = AgentRecordReference(recordType: "meal", recordID: 42, title: "虚构午餐")
        var checkpoint: AgentLoopCheckpoint?
        var attempted: [String] = []
        do {
            _ = try await firstService.runAgent(text: "帮我记两餐虚构饮食", images: [], hasVideo: false, context: "测试上下文",
                                                onCheckpoint: { checkpoint = $0 })
            { call in
                attempted.append(call.arguments.title ?? "")
                if call.arguments.title == "虚构早餐" {
                    return .failure("饮食记录未保存，请重试。", code: "save_failed")
                }
                return .success("午餐已保存", recordRefs: [record], recordType: .meal)
            }
            XCTFail("部分保存应等待用户主动重试")
        } catch let failure as AgentPartialRecordSave {
            XCTAssertEqual(failure, .init(savedCount: 1, failedOperationCount: 1))
            XCTAssertEqual(LLMOutageClassifier.disposition(for: failure), try .waitForUser(message: XCTUnwrap(failure.errorDescription)))
        }
        XCTAssertEqual(attempted, ["虚构早餐", "虚构午餐"])
        let persisted = try JSONDecoder().decode(AgentLoopCheckpoint.self, from: JSONEncoder().encode(XCTUnwrap(checkpoint)))
        XCTAssertEqual(persisted.toolBatches?.last?.completedResults.first?.result.recordRefs, [record])
        XCTAssertEqual(persisted.toolBatches?.last?.calls.last?.action.arguments.title, "虚构早餐")

        let retryTransport = MockAgentStreamTransport(responses: [.text(["早餐和午餐都已保存。"])])
        let retryService = AIService(apiKeyOverride: "test-key", agentStreamLoader: retryTransport.load)
        retryService.configure(provider: .openAI, baseURL: "https://example.com/v1", model: "gpt-4.1-mini")
        attempted = []
        let outcome = try await retryService.runAgent(text: "帮我记两餐虚构饮食", images: [], hasVideo: false, context: "测试上下文",
                                                      checkpoint: persisted)
        { call in
            attempted.append(call.arguments.title ?? "")
            return .success("早餐已保存", recordRefs: [.init(recordType: "meal", recordID: 43, title: "虚构早餐")], recordType: .meal)
        }
        XCTAssertEqual(attempted, ["虚构早餐"])
        XCTAssertEqual(outcome.observations.compactMap { $0.result.recordRefs?.first?.recordID }, [42, 43])
        XCTAssertEqual(retryTransport.requests.count, 1)
    }

    @MainActor
    func testInternalDraftIsMovedToReasoningBeforeFinalAnswerRetry() async throws {
        let suiteName = "SomaTests.internal-draft.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let draft = """
        8 月 28 日的训练记录还不完整，让我核实一下工具返回。其实我不应过度纠结，
        让我退一步整理这些数字，正确的做法是最后再组织一个清晰回复。
        """
        let transport = MockAgentStreamTransport(responses: [
            .text([draft]),
            .text(["本周已记录的摄入与消耗证据不足，暂时无法可靠计算热量缺口。"])
        ])
        let service = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: transport.load
        )
        service.configure(
            provider: .openAI,
            baseURL: "https://example.com/v1",
            model: "gpt-4.1-mini"
        )
        var events: [AgentTraceEvent] = []
        var checkpoint: AgentLoopCheckpoint?

        let outcome = try await service.runAgent(
            text: "我这星期热量缺口有多少",
            images: [],
            hasVideo: false,
            context: "测试上下文",
            onCheckpoint: { checkpoint = $0 },
            trace: { events.append($0) }
        ) { _ in
            .failure("不应调用工具")
        }

        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(
            outcome.finalAnswer,
            "本周已记录的摄入与消耗证据不足，暂时无法可靠计算热量缺口。"
        )
        XCTAssertNotNil(events.first { event in
            guard case .assistantTextDiscarded = event else { return false }
            return true
        })
        XCTAssertNotNil(events.first { event in
            guard case let .reasoningCompleted(_, text, _) = event else { return false }
            return text.contains("让我退一步")
        })
        XCTAssertFalse(events.contains { event in
            guard case let .assistantTextDelta(_, delta) = event else { return false }
            return delta.contains("让我核实") || delta.contains("让我退一步")
        })

        let secondData = try JSONEncoder().encode(transport.requests[1])
        let secondJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: secondData) as? [String: Any]
        )
        let secondMessages = try XCTUnwrap(
            secondJSON["messages"] as? [[String: Any]]
        )
        XCTAssertEqual(
            secondMessages.suffix(2).map { $0["role"] as? String },
            ["assistant", "user"]
        )
        XCTAssertEqual(try XCTUnwrap(checkpoint).toolBatches?.last?.reasoning, draft)
        XCTAssertEqual(
            secondMessages.last?["content"] as? String,
            AgentFinalAnswerRecoveryPrompt.text
        )
    }

    func testProvisionalContentGateRoutesStrongScratchpadPrefixToReasoning() {
        var gate = AgentProvisionalContentGate()
        let first = gate.append(
            "用户问了热量估算问题，需要先分析用户的计算，再组织最终答复。",
            hasProtocolReasoning: false
        )

        XCTAssertTrue(first.visible.isEmpty)
        XCTAssertFalse(first.reasoning.isEmpty)
        XCTAssertEqual(gate.destination, .reasoning)

        let second = gate.append("接下来核对公式。", hasProtocolReasoning: false)
        XCTAssertEqual(second.reasoning, "接下来核对公式。")
        XCTAssertTrue(second.visible.isEmpty)
    }

    func testProvisionalContentGateKeepsNormalUserFacingAnswerVisible() {
        var gate = AgentProvisionalContentGate()
        let answer = "我需要先确认你的训练发生时间，再解释为什么昨天的数据不能计入今天。让我整理成两个用户可执行的步骤。"

        let pending = gate.append(answer, hasProtocolReasoning: false)
        XCTAssertTrue(pending.visible.isEmpty)
        XCTAssertTrue(pending.reasoning.isEmpty)

        let completed = gate.finish()
        XCTAssertEqual(completed.visible, answer)
        XCTAssertTrue(completed.reasoning.isEmpty)
        XCTAssertEqual(gate.destination, .visible)
    }

    func testProvisionalContentGateTrustsProtocolReasoningBoundary() {
        var gate = AgentProvisionalContentGate()
        let projection = gate.append(
            "这是给用户看的最终结论。",
            hasProtocolReasoning: true
        )

        XCTAssertEqual(projection.visible, "这是给用户看的最终结论。")
        XCTAssertTrue(projection.reasoning.isEmpty)
        XCTAssertEqual(gate.destination, .visible)
    }

    @MainActor
    func testInvalidToolArgumentsReturnRoleToolFeedbackAndModelCanRetry() async throws {
        let suiteName = "SomaTests.invalid-tool-arguments.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let transport = MockAgentStreamTransport(responses: [
            .toolCall(
                name: "update_meal",
                argumentsFragments: [#"{"record_id":"不是数字","protein":"1/3"}"#]
            ),
            .toolCall(
                name: "update_meal",
                argumentsFragments: [#"{"record_id":42,"protein":12.5}"#]
            ),
            .text(["已按修正后的参数更新。"])
        ])
        let service = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: transport.load
        )
        service.configure(
            provider: .openAI,
            baseURL: "https://example.com/v1",
            model: "gpt-4.1-mini"
        )
        var executedCalls: [AgentToolCall] = []

        let outcome = try await service.runAgent(
            text: "把这份虚构餐食改成三分之一份",
            images: [],
            hasVideo: false,
            context: "测试上下文"
        ) { call in
            executedCalls.append(call)
            return .success("饮食记录已更新。")
        }

        XCTAssertEqual(executedCalls.count, 1)
        XCTAssertEqual(executedCalls.first?.arguments.recordID, 42)
        XCTAssertEqual(outcome.finalAnswer, "已按修正后的参数更新。")
        XCTAssertEqual(outcome.observations.count, 2)
        XCTAssertFalse(outcome.observations[0].result.ok)
        XCTAssertEqual(outcome.observations[0].result.code, "invalid_tool_arguments")
        XCTAssertEqual(outcome.observations[0].result.retryable, true)

        let secondData = try JSONEncoder().encode(transport.requests[1])
        let secondJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: secondData) as? [String: Any]
        )
        let messages = try XCTUnwrap(secondJSON["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.suffix(2).first?["role"] as? String, "assistant")
        XCTAssertEqual(messages.last?["role"] as? String, "tool")
        XCTAssertEqual(messages.last?["tool_call_id"] as? String, "call_1")
        let content = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertTrue(content.contains("invalid_tool_arguments"))
        XCTAssertTrue(content.contains("retryable"))
    }

    @MainActor
    func testAIServiceRunsMultipleRemoteReActTurns() async throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let transport = MockAgentStreamTransport(responses: [
            .toolCall(
                name: "list_workouts",
                argumentsFragments: [#"{"limit":3}"#]
            ),
            .text(["你最近完成了深蹲，", "今天建议轻量恢复。"])
        ])
        let service = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: transport.load
        )
        service.configure(
            provider: .openAI,
            baseURL: "https://example.com/v1",
            model: "gpt-4.1-mini"
        )
        var toolExecutions = 0

        let outcome = try await service.runAgent(
            text: "我今天该怎么练？",
            images: [],
            hasVideo: false,
            context: "当前健身房：我的健身房"
        ) { call in
            toolExecutions += 1
            XCTAssertEqual(call.name, .listWorkouts)
            return .success("最近训练：昨天杠铃深蹲 4×8。")
        }

        XCTAssertEqual(transport.requests.count, 2)
        XCTAssertEqual(toolExecutions, 1)
        XCTAssertEqual(outcome.finalAnswer, "你最近完成了深蹲，今天建议轻量恢复。")
        let firstBody = try JSONEncoder().encode(XCTUnwrap(transport.requests.first))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: firstBody) as? [String: Any])
        XCTAssertEqual(json["store"] as? Bool, false)
        XCTAssertNotNil(json["tools"] as? [[String: Any]])
        XCTAssertNil(json["response_format"])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["role"] as? String, "system")

        let secondBody = try JSONEncoder().encode(XCTUnwrap(transport.requests.last))
        let secondJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: secondBody) as? [String: Any])
        let secondMessages = try XCTUnwrap(secondJSON["messages"] as? [[String: Any]])
        XCTAssertEqual(secondMessages.suffix(2).first?["role"] as? String, "assistant")
        XCTAssertEqual(secondMessages.last?["role"] as? String, "tool")
        XCTAssertEqual(secondMessages.last?["tool_call_id"] as? String, "call_1")
    }

    @MainActor
    func testAgentRetryContinuesAtFailedToolWithoutRepeatingCompletedSteps() async throws {
        let suiteName = "SomaTests.checkpoint.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let firstTransport = MockAgentStreamTransport(responses: [
            .toolCalls([
                ("list_workouts", #"{"limit":1}"#),
                ("list_meals", #"{"limit":1}"#)
            ])
        ])
        let firstService = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: firstTransport.load
        )
        firstService.configure(
            provider: .openAI,
            baseURL: "https://example.com/v1",
            model: "gpt-4.1-mini"
        )
        var checkpoint: AgentLoopCheckpoint?
        var firstAttemptNames: [AgentToolName] = []

        do {
            _ = try await firstService.runAgent(
                text: "总结最近记录",
                images: [],
                hasVideo: false,
                context: "测试上下文",
                onCheckpoint: { checkpoint = $0 }
            ) { call in
                firstAttemptNames.append(call.name)
                if call.name == .listMeals {
                    throw URLError(.networkConnectionLost)
                }
                return .success("训练查询成功")
            }
            XCTFail("第二个工具应中断第一次 Attempt")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .networkConnectionLost)
        }

        let saved = try XCTUnwrap(checkpoint)
        XCTAssertEqual(firstAttemptNames, [.listWorkouts, .listMeals])
        XCTAssertEqual(saved.lastCompletedStep, 2, "模型 invoke 与第一个工具各完成一步")
        XCTAssertEqual(saved.nextModelStep, 1)
        XCTAssertEqual(saved.toolBatches?.last?.completedResults.count, 1)

        let retryTransport = MockAgentStreamTransport(responses: [
            .text(["已根据两项查询完成总结。"])
        ])
        let retryService = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: retryTransport.load
        )
        retryService.configure(
            provider: .openAI,
            baseURL: "https://example.com/v1",
            model: "gpt-4.1-mini"
        )
        var retryNames: [AgentToolName] = []
        let outcome = try await retryService.runAgent(
            text: "总结最近记录",
            images: [],
            hasVideo: false,
            context: "测试上下文",
            checkpoint: saved,
            firstStepDeadlineEnabled: false
        ) { call in
            retryNames.append(call.name)
            return .success("饮食查询成功")
        }

        XCTAssertEqual(retryNames, [.listMeals])
        XCTAssertEqual(outcome.observations.count, 2)
        XCTAssertEqual(outcome.finalAnswer, "已根据两项查询完成总结。")
        XCTAssertEqual(firstTransport.requests.count, 1)
        XCTAssertEqual(retryTransport.requests.count, 1)

        let firstData = try JSONEncoder().encode(XCTUnwrap(firstTransport.requests.first))
        let retryData = try JSONEncoder().encode(XCTUnwrap(retryTransport.requests.first))
        let firstJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: firstData) as? [String: Any]
        )
        let retryJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: retryData) as? [String: Any]
        )
        let firstMessages = try XCTUnwrap(firstJSON["messages"] as? [[String: Any]])
        let retryMessages = try XCTUnwrap(retryJSON["messages"] as? [[String: Any]])
        XCTAssertEqual(firstMessages[0]["content"] as? String, retryMessages[0]["content"] as? String)
        XCTAssertEqual(firstMessages[1]["content"] as? String, retryMessages[1]["content"] as? String)
        XCTAssertEqual(retryMessages.suffix(3).map { $0["role"] as? String }, [
            "assistant", "tool", "tool"
        ])
    }

    @MainActor
    func testAIServiceLoadsSkillWithoutCallingExternalDataToolAndTracesSkillSpan() async throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let customizedSkill = "自定义健身计划 Skill：先查训练和当前健身房，再输出两天训练安排。"
        AgentSkill.trainingPlan.save(customizedSkill, in: defaults)
        let transport = MockAgentStreamTransport(responses: [
            .toolCall(
                name: "load_skill",
                argumentsFragments: [#"{"skill_id":"training_plan"}"#]
            ),
            .text(["我会先核对你的目标", "和可训练时间。"])
        ])
        let service = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: transport.load
        )
        service.configure(
            provider: .openAI,
            baseURL: "https://example.com/v1",
            model: "gpt-4.1-mini"
        )
        var externalToolExecutions = 0
        var events: [AgentTraceEvent] = []

        let outcome = try await service.runAgent(
            text: "帮我制定训练课程",
            images: [],
            hasVideo: false,
            context: "当前健身房：我的健身房",
            trace: { events.append($0) }
        ) { _ in
            externalToolExecutions += 1
            return .failure("不应调用外部数据工具")
        }

        let spans = events.compactMap { event -> AgentTraceSpan? in
            guard case let .span(span) = event else { return nil }
            return span
        }
        let skillSpan = try XCTUnwrap(
            spans.last(where: { $0.kind == .skill && $0.status == .succeeded })
        )

        XCTAssertEqual(outcome.finalAnswer, "我会先核对你的目标和可训练时间。")
        XCTAssertEqual(externalToolExecutions, 0)
        XCTAssertEqual(skillSpan.title, AgentSkill.trainingPlan.title)
        XCTAssertTrue(skillSpan.output?.contains(customizedSkill) == true)
        XCTAssertTrue(skillSpan.metadata?.contains(#""skill_id" : "training_plan""#) == true)
        XCTAssertEqual(transport.requests.count, 2)
        let textEvents = events.compactMap { event -> (UUID, String)? in
            guard case let .assistantTextDelta(itemID, delta) = event else { return nil }
            return (itemID, delta)
        }
        XCTAssertEqual(Set(textEvents.map(\.0)).count, 1)
        XCTAssertEqual(textEvents.map(\.1).joined(), outcome.finalAnswer)
        let skillFinishedIndex = try XCTUnwrap(events.lastIndex(where: { event in
            guard case let .span(span) = event else { return false }
            return span.kind == .skill && span.status == .succeeded
        }))
        let firstTextIndex = try XCTUnwrap(events.firstIndex(where: { event in
            if case .assistantTextDelta = event {
                return true
            }
            return false
        }))
        XCTAssertLessThan(skillFinishedIndex, firstTextIndex)

        let firstBody = try JSONEncoder().encode(XCTUnwrap(transport.requests.first))
        let firstJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: firstBody) as? [String: Any])
        let firstMessages = try XCTUnwrap(firstJSON["messages"] as? [[String: Any]])
        let firstSystem = try XCTUnwrap(firstMessages.first?["content"] as? String)
        XCTAssertFalse(firstSystem.contains(customizedSkill))
        XCTAssertFalse(firstSystem.contains("决策 JSON"))

        let secondBody = try JSONEncoder().encode(XCTUnwrap(transport.requests.last))
        let secondJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: secondBody) as? [String: Any])
        let secondMessages = try XCTUnwrap(secondJSON["messages"] as? [[String: Any]])
        let secondTool = try XCTUnwrap(secondMessages.last)
        XCTAssertEqual(secondTool["role"] as? String, "tool")
        XCTAssertTrue((secondTool["content"] as? String)?.contains(customizedSkill) == true)
    }

    @MainActor
    func testAgentTracePersistsSuccessAndFailureSpanState() {
        let startedAt = Date()
        let trace = AgentTrace(
            startedAt: startedAt,
            provider: "OpenAI",
            model: "test-model",
            endpoint: "https://example.com/v1/chat/completions",
            dataSpaceRaw: DataSpace.personal.rawValue,
            userInput: "帮我分析动作",
            contextSnapshot: "",
            mediaKind: .video,
            imageCount: 4
        )
        trace.apply(.span(AgentTraceSpan(
            step: 1,
            kind: .skill,
            title: AgentSkill.movementAnalysis.title,
            status: .succeeded,
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(0.01),
            input: #"{"skill_id":"movement_analysis"}"#,
            output: AgentSkill.movementAnalysis.defaultText
        )))
        trace.apply(.span(AgentTraceSpan(
            step: 2,
            kind: .model,
            title: "LLM 决策",
            status: .failed,
            startedAt: startedAt.addingTimeInterval(0.02),
            endedAt: startedAt.addingTimeInterval(0.03),
            errorMessage: "模型不支持视频关键帧"
        )))
        trace.apply(.failed(
            message: "模型不支持视频关键帧",
            cancelled: false,
            at: startedAt.addingTimeInterval(0.03)
        ))

        XCTAssertEqual(trace.status, .failed)
        XCTAssertEqual(trace.spans.map(\.sequence), [1, 2])
        XCTAssertEqual(trace.spans.first?.kind, .skill)
        XCTAssertEqual(trace.spans.last?.status, .failed)
        XCTAssertEqual(trace.errorMessage, "模型不支持视频关键帧")
    }
}
