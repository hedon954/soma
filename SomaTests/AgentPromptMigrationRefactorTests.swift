@testable import Soma
import SwiftData
import XCTest

final class AgentPromptMigrationRefactorTests: XCTestCase {
    func testBundledUserPromptLeavesPlaceholderSyntaxInDynamicInputLiteral() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SomaTests.\(UUID())"))
        let configuration = try AgentPromptConfiguration.capture(defaults: defaults, selectedSkillID: nil, selectedShortcutID: nil)
        let userText = "保留 {{text}} 和 {{context}}"
        let prompt = ReActAgentPrompt.user(
            text: userText,
            context: "可信上下文 {{summary}}",
            imageCount: 2,
            hasVideo: true,
            configuration: configuration
        )

        XCTAssertTrue(prompt.contains("## 当前用户输入\n\n" + userText))
        XCTAssertTrue(prompt.contains("## 可信本机上下文\n\n可信上下文 {{summary}}"))
        XCTAssertTrue(prompt.contains("当前请求实际提供：2 张图片、0 个完整视频"))
    }

    func testTurnBusinessDateOverrideDoesNotMutateSessionDefault() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let turnSentAt = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2026-08-15T18:42:10+08:00")
        )
        let sessionDate = try XCTUnwrap(
            ISO8601DateFormatter().date(from: "2026-08-05T09:00:00+08:00")
        )

        XCTAssertEqual(
            day(BusinessDateResolver.turnBusinessDate(
                in: "记录今天的训练",
                sessionBusinessDate: sessionDate,
                turnSentAt: turnSentAt,
                timeZone: zone
            ), in: zone),
            "2026-08-15"
        )
        XCTAssertEqual(
            day(BusinessDateResolver.turnBusinessDate(
                in: "补记昨天的晚餐",
                sessionBusinessDate: sessionDate,
                turnSentAt: turnSentAt,
                timeZone: zone
            ), in: zone),
            "2026-08-14"
        )
        XCTAssertEqual(
            day(BusinessDateResolver.turnBusinessDate(
                in: "补记 8月8日 的体重",
                sessionBusinessDate: sessionDate,
                turnSentAt: turnSentAt,
                timeZone: zone
            ), in: zone),
            "2026-08-08"
        )
        XCTAssertEqual(
            day(BusinessDateResolver.turnBusinessDate(
                in: "记录训练",
                sessionBusinessDate: sessionDate,
                turnSentAt: turnSentAt,
                timeZone: zone
            ), in: zone),
            "2026-08-05"
        )
        XCTAssertEqual(day(sessionDate, in: zone), "2026-08-05")
    }

    @MainActor
    func testConversationProcessingContinuesWithoutCoachView() async throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let spaces = DataSpaceController(
            defaults: defaults,
            isStoredInMemoryOnly: true
        )
        let context = ModelContext(spaces.demoContainer)
        let service = ConversationProcessingService()
        let exercise = try ExerciseLibraryStore.resolveOrCreateExact(
            canonicalName: "深蹲",
            in: context
        )
        let exerciseID = try XCTUnwrap(exercise.businessID)
        let transport = MockAgentStreamTransport(responses: [
            .toolCall(
                name: "create_workout",
                argumentsFragments: [
                    #"{"workouts":[{"exercise_id":\#(exerciseID),"#,
                    #""target_kind":"repetitions","laterality":"none","#,
                    #""set_entries":["#,
                    #"{"logical_set_index":1,"side":"none","target_kind":"repetitions","#,
                    #""reps":8,"external_weight_kg":60},"#,
                    #"{"logical_set_index":2,"side":"none","target_kind":"repetitions","#,
                    #""reps":8,"external_weight_kg":60},"#,
                    #"{"logical_set_index":3,"side":"none","target_kind":"repetitions","#,
                    #""reps":8,"external_weight_kg":60},"#,
                    #"{"logical_set_index":4,"side":"none","target_kind":"repetitions","#,
                    #""reps":8,"external_weight_kg":60}]}]}"#
                ]
            ),
            .text(["已记录这次深蹲。"])
        ])
        let ai = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: transport.load
        )
        ai.configure(
            provider: .openAI,
            baseURL: "https://example.com/v1",
            model: "gpt-4.1-mini"
        )
        let session = ConversationSession()
        context.insert(session)

        XCTAssertTrue(service.submit(
            text: "刚做完深蹲 4组8次 60kg",
            attachments: [],
            context: ConversationProcessingContext(
                structuredContext: "测试上下文",
                session: session,
                dataSpace: .demo,
                gyms: [],
                equipment: [],
                ai: ai,
                modelContext: context
            ),
            includeLocation: false,
            locationService: LocationContextService()
        ))
        XCTAssertTrue(service.isProcessing)

        for _ in 0 ..< 100 where service.isProcessing {
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertFalse(service.isProcessing)
        XCTAssertEqual(
            try context.fetch(FetchDescriptor<WorkoutEntry>()).count,
            1
        )
        let jobs = try context.fetch(FetchDescriptor<AgentJob>())
        XCTAssertEqual(jobs.count, 1)
        XCTAssertEqual(jobs.first?.state, .succeeded)
        XCTAssertGreaterThan(jobs.first?.lastEventSequence ?? 0, 3)
        XCTAssertFalse(
            try context.fetch(FetchDescriptor<PersistentAgentEvent>()).isEmpty
        )
        let messages = try context.fetch(FetchDescriptor<CoachMessage>())
        XCTAssertEqual(messages.count, 2)
        XCTAssertTrue(messages.allSatisfy { $0.sessionID == session.id })
    }

    func testUnselectedShortcutRegistersAllCurrentProtocolTools() {
        let tools = AgentToolExposurePolicy.tools(selectedShortcut: nil)
        XCTAssertEqual(tools.count, AgentToolName.allCases.count)
        XCTAssertEqual(tools, AgentToolExposurePolicy.orderedTools)
        XCTAssertTrue(tools.contains(.loadSkill))
        XCTAssertTrue(tools.contains(.createWorkout))
        XCTAssertTrue(tools.contains(.submitFeedback))
    }

    func testSelectedShortcutUsesCheckedBusinessToolsAndQuestions() {
        let shortcut = AgentInputShortcut(
            title: "饮食分析",
            skillID: AgentSkill.nutritionAnalysis.rawValue,
            toolNames: AgentToolExposurePolicy.toolNames(for: [.meals])
        )
        let tools = AgentToolExposurePolicy.tools(selectedShortcut: shortcut)
        XCTAssertEqual(Set(tools), [
            .listMeals, .getMeal, .createMeal, .updateMeal, .deleteMeal, .getDailyEnergy,
            .searchFoodProfiles, .proposeFoodProfile, .updateFoodProfile, .readSessionMedia, .askUserQuestions
        ])
        XCTAssertFalse(tools.contains(.loadSkill))
    }

    func testToolEnvelopeUsesStrictClosedSchemaAndOnlyActiveDefinitions() throws {
        let input = try AgentModelInputBuilder.build(
            systemPrompt: "system",
            history: [],
            userPrompt: "user",
            currentImages: [],
            currentVideos: [],
            skills: [],
            tools: [.createWorkout],
            maxSteps: 3,
            deadlinePolicy: .init()
        )
        let data = try JSONEncoder().encode(input.envelope)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertEqual(input.envelope.activeTools, [.createWorkout])
        XCTAssertEqual(input.envelope.tools.map(\.name), [.createWorkout])
        XCTAssertTrue(json.contains(#""strict":true"#))
        XCTAssertTrue(json.contains(#""additionalProperties":false"#))
        XCTAssertTrue(json.contains(#""exercise_id""#))
        XCTAssertTrue(json.contains(#""required":["workouts"]"#))
        let parameters = try AgentToolSchemaValidator.parameterSchema(for: .createWorkout)
        XCTAssertEqual(parameters["required"] as? [String], ["workouts"])
        let properties = try XCTUnwrap(parameters["properties"] as? [String: Any])
        let workouts = try XCTUnwrap(properties["workouts"] as? [String: Any])
        let item = try XCTUnwrap(workouts["items"] as? [String: Any])
        let required = try XCTUnwrap(item["required"] as? [String])
        XCTAssertEqual(
            Set(required),
            ["exercise_id", "target_kind", "laterality", "set_entries"]
        )
        XCTAssertFalse(json.contains(#""record_id""#))
    }

    /// ADR 0082：自定义 Skill 只提供方法；删除后绑定它的快捷按钮必须自动解绑。
    func testCustomSkillCarriesNoToolPermissionAndUnbindsOnDelete() throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let custom = AgentCustomSkill(
            id: "my_workout",
            name: "我的训练",
            description: "快速记录训练",
            whenToUse: "用户选择快捷按钮时",
            content: "只记录用户明确给出的组次。"
        )
        AgentSkillRegistry.save(custom, defaults: defaults)
        let descriptor = try XCTUnwrap(
            AgentSkillRegistry.descriptor(id: custom.id, defaults: defaults)
        )
        XCTAssertTrue(descriptor.markdown.contains("when_to_use:"))

        AgentInputShortcutStore.replaceAll(
            [AgentInputShortcut(
                id: "shortcut_my_workout",
                title: "我的训练",
                skillID: custom.id
            )],
            defaults: defaults
        )
        AgentSkillRegistry.delete(id: custom.id, defaults: defaults)

        let shortcut = try XCTUnwrap(AgentInputShortcutStore.shortcut(
            id: "shortcut_my_workout",
            defaults: defaults
        ))
        XCTAssertNil(shortcut.skillID)
    }

    @MainActor
    func testOccurredAtUsesStableSourceDefaultAndAllowsExplicitOverride() throws {
        let (context, container, defaults, suiteName) = try makeContext()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defer { withExtendedLifetime(container) {} }
        let exercise = try ExerciseLibraryStore.resolveOrCreateExact(
            canonicalName: "杠铃深蹲",
            in: context
        )
        let exerciseID = try XCTUnwrap(exercise.businessID)
        let frozenDefault = Date(timeIntervalSince1970: 1_786_311_000)
        let explicitText = "2026-08-08T06:30:00+08:00"
        let explicitDate = try XCTUnwrap(ISO8601DateFormatter().date(from: explicitText))

        let defaultResult = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .createWorkout,
                arguments: .init(exerciseID: exerciseID, sets: 3, reps: 5)
            ),
            sourceText: "记录训练",
            sourceDate: frozenDefault,
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
        let explicitResult = ConversationRecorder.executeAgentTool(
            AgentToolCall(
                name: .createWorkout,
                arguments: .init(
                    occurredAt: explicitText,
                    exerciseID: exerciseID,
                    sets: 2,
                    reps: 8
                )
            ),
            sourceText: "补记之前的训练",
            sourceDate: Date(timeIntervalSince1970: 1_786_900_000),
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )
        let workouts = try context.fetch(FetchDescriptor<WorkoutEntry>())

        XCTAssertTrue(defaultResult.ok)
        XCTAssertTrue(explicitResult.ok)
        XCTAssertTrue(workouts.contains { $0.date == frozenDefault })
        XCTAssertTrue(workouts.contains { $0.date == explicitDate })
    }

    @MainActor
    func testLaunchMigrationBackfillsBothSpacesBeforeUse() throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let spaces = DataSpaceController(
            defaults: defaults,
            isStoredInMemoryOnly: true
        )
        let containers: [(DataSpace, ModelContainer)] = try [
            (.personal, XCTUnwrap(spaces.personalContainer)),
            (.demo, XCTUnwrap(spaces.demoContainer))
        ]
        for (space, container) in containers {
            let context = container.mainContext
            let session = ConversationSession(
                startedAt: Date(timeIntervalSince1970: 1_786_300_000),
                title: "旧模型生成标题"
            )
            session.businessDate = nil
            session.businessTimeZoneIdentifier = nil
            let job = AgentJob(
                turnID: UUID(),
                sessionID: session.id,
                userMessageID: UUID(),
                dataSpace: space,
                userText: "旧任务",
                mediaAttachments: [],
                contextSnapshot: .init(structuredContext: "", includeLocation: false),
                createdAt: Date(timeIntervalSince1970: 1_786_300_100)
            )
            job.turnSentAt = nil
            job.effectiveBusinessDate = nil
            job.defaultOccurredAt = nil
            let definition = ExerciseDefinition(canonicalName: "杠铃深蹲")
            definition.businessID = 50
            let pendingBody = BodyEntry(weight: 70)
            let existingBody = BodyEntry(weight: 71)
            existingBody.businessID = 50
            let workout = WorkoutEntry(exercise: "杠铃深蹲", sets: 3, reps: 5)
            context.insert(session)
            context.insert(job)
            context.insert(definition)
            context.insert(pendingBody)
            context.insert(existingBody)
            context.insert(workout)
            try context.save()

            try SomaDataMigration.migrateIfNeeded(
                container: container,
                dataSpace: space,
                now: Date(timeIntervalSince1970: 1_786_400_000),
                timeZone: XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
            )

            XCTAssertNotNil(session.businessDate)
            XCTAssertEqual(session.businessTimeZoneIdentifier, "Asia/Shanghai")
            let shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
            XCTAssertEqual(session.title, ConversationSession.dateTitle(
                for: session.startedAt,
                in: shanghai
            ))
            XCTAssertNotNil(job.turnSentAt)
            XCTAssertNotNil(job.effectiveBusinessDate)
            XCTAssertNotNil(job.defaultOccurredAt)
            XCTAssertEqual(workout.exerciseDefinition?.id, definition.id)
            XCTAssertEqual(workout.exerciseDefinition?.businessID, 50)
            XCTAssertEqual(pendingBody.businessID, 51)
            XCTAssertEqual(
                try context.fetch(FetchDescriptor<DataMigrationMarker>()).count,
                1
            )
        }
    }

    @MainActor
    func testRollingCompactionKeepsNewestOneHundredPairsAndReplacesOlderSummary() async throws {
        let (context, container, defaults, suiteName) = try makeContext()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defer { withExtendedLifetime(container) {} }
        let session = ConversationSession()
        context.insert(session)
        let firstBatchCount = ConversationContextProjection.defaultMaximumExchangeCount + 1
        var turnIDs: [UUID] = []
        for index in 1 ... firstBatchCount {
            let turnID = UUID()
            turnIDs.append(turnID)
            context.insert(CoachMessage(
                date: Date(timeIntervalSince1970: Double(index * 2)),
                sessionID: session.id,
                isFromCoach: false,
                text: "用户事实 \(index)",
                turnID: turnID
            ))
            context.insert(CoachMessage(
                date: Date(timeIntervalSince1970: Double(index * 2 + 1)),
                sessionID: session.id,
                isFromCoach: true,
                text: "教练回复 \(index)",
                agentStatus: .succeeded,
                turnID: turnID
            ))
        }
        try context.save()
        let ai = AIService(defaults: defaults, apiKeyOverride: "")
        let first = await ConversationCompactionMiddleware.prepare(
            sessionID: session.id,
            excludingTurnID: UUID(),
            ai: ai,
            in: context
        )

        XCTAssertTrue(first.didUpdate)
        XCTAssertEqual(first.strategy, .deterministic)
        XCTAssertTrue(first.summary?.contains(turnIDs[0].uuidString.lowercased()) == true)
        XCTAssertFalse(first.summary?.contains(turnIDs[1].uuidString.lowercased()) == true)

        let nextIndex = firstBatchCount + 1
        let nextTurnID = UUID()
        context.insert(CoachMessage(
            date: Date(timeIntervalSince1970: Double(nextIndex * 2)),
            sessionID: session.id,
            isFromCoach: false,
            text: "用户事实 \(nextIndex)",
            turnID: nextTurnID
        ))
        context.insert(CoachMessage(
            date: Date(timeIntervalSince1970: Double(nextIndex * 2 + 1)),
            sessionID: session.id,
            isFromCoach: true,
            text: "教练回复 \(nextIndex)",
            agentStatus: .succeeded,
            turnID: nextTurnID
        ))
        try context.save()
        let second = await ConversationCompactionMiddleware.prepare(
            sessionID: session.id,
            excludingTurnID: UUID(),
            ai: ai,
            in: context
        )
        let stored = try XCTUnwrap(
            try context.fetch(FetchDescriptor<ConversationCompactionSummary>()).first
        )

        XCTAssertTrue(second.didUpdate)
        XCTAssertTrue(second.summary?.contains(turnIDs[0].uuidString.lowercased()) == true)
        XCTAssertTrue(second.summary?.contains(turnIDs[1].uuidString.lowercased()) == true)
        XCTAssertEqual(stored.coveredTurnIDs, Array(turnIDs.prefix(2)))
    }

    @MainActor
    private func makeContext() throws -> (
        ModelContext,
        ModelContainer,
        UserDefaults,
        String
    ) {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let spaces = DataSpaceController(
            defaults: defaults,
            isStoredInMemoryOnly: true
        )
        return (
            ModelContext(spaces.personalContainer),
            spaces.personalContainer,
            defaults,
            suiteName
        )
    }

    private func day(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
