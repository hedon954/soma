@testable import Soma
import XCTest

@MainActor
final class AgentContextWindowTests: XCTestCase {
    func testTokenEvictionAndCompactionCoverageShareOneBoundary() throws {
        let session = UUID()
        let halfBudget = ConversationContextProjection.defaultMaximumEstimatedTokens / 2
        let turns = (0 ..< 3).map { index in
            CoachMessage(date: Date(timeIntervalSince1970: Double(index)), sessionID: session,
                         isFromCoach: false, text: String(repeating: "中", count: halfBudget), turnID: UUID())
        }
        let plan = ConversationContextProjection.make(messages: turns, sessionID: session, excludingTurnID: nil)
        XCTAssertEqual(plan.exchanges.map(\.turnID), try [XCTUnwrap(turns[2].turnID)])
        XCTAssertEqual(plan.evictedExchanges.map(\.turnID), turns.prefix(2).map { $0.turnID! })
    }

    func testExactBudgetKeepsWholeLatestTurnAndOversizeIsExplicit() {
        let session = UUID()
        let budget = ConversationContextProjection.defaultMaximumEstimatedTokens
        let turn = CoachMessage(sessionID: session, isFromCoach: false,
                                text: String(repeating: "中", count: budget - 1), turnID: UUID())
        let exact = ConversationContextProjection.make(messages: [turn], sessionID: session, excludingTurnID: nil)
        XCTAssertEqual(exact.estimatedHistoryTokens, budget)
        XCTAssertTrue(exact.evictedExchanges.isEmpty)
        XCTAssertFalse(exact.isOverBudget)
        turn.text += "中"
        let over = ConversationContextProjection.make(messages: [turn], sessionID: session, excludingTurnID: nil)
        XCTAssertEqual(over.exchanges.count, 1)
        XCTAssertTrue(over.isOverBudget)
    }

    func testQueuedFutureTurnsAreNotContextForCurrentTurn() throws {
        let session = UUID()
        let turns = (0 ..< 3).map { index in
            CoachMessage(date: Date(timeIntervalSince1970: Double(index)), sessionID: session,
                         isFromCoach: false, text: "消息 \(index)", turnID: UUID())
        }
        let plan = ConversationContextProjection.make(messages: turns, sessionID: session,
                                                      excludingTurnID: turns[1].turnID)
        XCTAssertEqual(plan.exchanges.map(\.turnID), try [XCTUnwrap(turns[0].turnID)])
    }

    func testPromptDeduplicationEliminatesRepeatedBoilerplateWhilePreservingPrefix() throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let configuration = try AgentPromptConfiguration.capture(
            defaults: defaults,
            selectedSkillID: nil,
            selectedShortcutID: nil
        )
        let turn1ID = UUID()
        let turn2ID = UUID()
        let snapshot1 = try XCTUnwrap(AgentPromptPrefixDeduplicator.formatBusinessSnapshot(
            observedAt: Date(timeIntervalSince1970: 1_800_000_000),
            body: "身体信息：身高 175cm；目标 减脂\nSession 业务日饮食：午餐 鸡胸肉（record_id: meal-1）"
        ))
        let turn1Context = "[TURN \(turn1ID.uuidString.lowercased())]\n发送时间：2026-11-29T12:00:00+08:00\n\(snapshot1)"
        let turn1Prompt = ReActAgentPrompt.user(
            text: "午餐吃得怎么样？",
            context: turn1Context,
            imageCount: 0,
            hasVideo: false,
            history: [],
            configuration: configuration
        )
        let turn1Input = try AgentModelInputBuilder.build(
            systemPrompt: configuration.systemPrompt,
            currentTurnID: turn1ID,
            history: [],
            userPrompt: turn1Prompt,
            currentImages: [],
            currentVideos: [],
            skills: configuration.skills,
            tools: configuration.tools.map(\.name),
            maxSteps: 6,
            deadlinePolicy: AgentStreamDeadlinePolicy()
        )
        let turn1Canonical = try [
            XCTUnwrap(turn1Input.envelope.messages.last),
            AgentModelMessage(role: .assistant, text: "蛋白质很充足。")
        ]
        let historyAfterTurn1 = [
            AgentConversationExchange(
                turnID: turn1ID,
                canonicalMessages: turn1Canonical,
                userText: "午餐吃得怎么样？",
                assistantText: "蛋白质很充足。",
                images: [],
                imageAttachmentCount: 0,
                videoAttachmentCount: 0
            )
        ]

        // Turn 2: unchanged persona, skills, and snapshot body (different observed_at timestamp + label evidence).
        let snapshot2SameBody = try XCTUnwrap(AgentPromptPrefixDeduplicator.formatBusinessSnapshot(
            observedAt: Date(timeIntervalSince1970: 1_800_000_120),
            body: "身体信息：身高 175cm；目标 减脂\nSession 业务日饮食：午餐 鸡胸肉（record_id: meal-1）"
        ))
        let turn2Context = """
        [TURN \(turn2ID.uuidString.lowercased())]
        发送时间：2026-11-29T12:02:00+08:00
        \(snapshot2SameBody)
        营养成分表识别：热量 210 kcal
        """
        let turn2Prompt = ReActAgentPrompt.user(
            text: "那晚餐还能吃多少？",
            context: turn2Context,
            imageCount: 0,
            hasVideo: false,
            history: historyAfterTurn1,
            configuration: configuration
        )
        let turn2Input = try AgentModelInputBuilder.build(
            systemPrompt: configuration.systemPrompt,
            currentTurnID: turn2ID,
            history: historyAfterTurn1,
            userPrompt: turn2Prompt,
            currentImages: [],
            currentVideos: [],
            skills: configuration.skills,
            tools: configuration.tools.map(\.name),
            maxSteps: 6,
            deadlinePolicy: AgentStreamDeadlinePolicy()
        )

        // Prefix Cache invariant: Turn 1 messages must be byte-for-byte identical in Turn 2's prefix.
        XCTAssertEqual(Array(turn2Input.envelope.messages.prefix(2)), turn1Input.envelope.messages)
        XCTAssertEqual(turn2Input.envelope.messages[2], turn1Canonical[1])

        // Repeated boilerplate is omitted on Turn 2 while turn identity and label evidence remain.
        XCTAssertTrue(turn2Prompt.contains(AgentPromptPrefixDeduplicator.personaPlaceholder))
        XCTAssertTrue(turn2Prompt.contains(AgentPromptPrefixDeduplicator.skillsPlaceholder))
        XCTAssertTrue(turn2Prompt.contains(AgentPromptPrefixDeduplicator.snapshotPlaceholder))
        XCTAssertTrue(turn2Prompt.contains("[TURN \(turn2ID.uuidString.lowercased())]"))
        XCTAssertTrue(turn2Prompt.contains("营养成分表识别：热量 210 kcal"))
        XCTAssertFalse(turn2Prompt.contains("Session 业务日饮食：午餐 鸡胸肉"))
        XCTAssertLessThan(turn2Prompt.count, turn1Prompt.count / 2)
    }

    func testPromptDeduplicationReemitsChangedSectionsAndHealsWhenCanonicalTurnFallsBack() throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let configuration = try AgentPromptConfiguration.capture(
            defaults: defaults,
            selectedSkillID: nil,
            selectedShortcutID: nil
        )
        let turn1ID = UUID()
        let legacyContext = """
        [TURN \(turn1ID.uuidString.lowercased())]
        发送时间：2026-11-29T12:00:00+08:00
        [执行前本机业务快照 observed_at=2026-11-29T04:00:00Z]
        身体信息：身高 175cm
        本次上下文：
        本次有效场馆：铁馆。
        """
        let turn1Prompt = ReActAgentPrompt.user(
            text: "记录早餐",
            context: legacyContext,
            imageCount: 1,
            hasVideo: false,
            configuration: configuration
        )

        // Case 1: Legacy snapshot matches current body -> deduplicates; updated snapshot body -> re-emits.
        let canonicalWithoutMedia = [
            AgentModelMessage(role: .user, text: turn1Prompt),
            AgentModelMessage(role: .assistant, text: "已记录。")
        ]
        let updatedSnapshot = try XCTUnwrap(AgentPromptPrefixDeduplicator.formatBusinessSnapshot(
            observedAt: Date(timeIntervalSince1970: 1_800_000_300),
            body: "身体信息：身高 175cm\nSession 业务日饮食：早餐 燕麦（record_id: meal-2）"
        ))
        let changedResult = try AgentPromptPrefixDeduplicator.deduplicate(
            persona: XCTUnwrap(configuration.coachPersona),
            context: "[TURN 2]\n\(updatedSnapshot)",
            skills: "selected-skill-override",
            against: [
                AgentConversationExchange(
                    turnID: turn1ID,
                    canonicalMessages: canonicalWithoutMedia,
                    userText: "记录早餐",
                    assistantText: "已记录。",
                    images: [],
                    imageAttachmentCount: 0,
                    videoAttachmentCount: 0
                )
            ]
        )
        XCTAssertEqual(changedResult.persona, AgentPromptPrefixDeduplicator.personaPlaceholder)
        XCTAssertTrue(changedResult.context.contains("早餐 燕麦"))
        XCTAssertEqual(changedResult.skills, "selected-skill-override")

        // Case 2: Turn 1 had canonical mediaIDs that are no longer attached -> self-heals by re-emitting full sections.
        let droppedMediaCanonical = [
            AgentModelMessage(
                role: .user,
                text: turn1Prompt,
                mediaIDs: ["turn-\(turn1ID.uuidString.lowercased())-image-0"]
            ),
            AgentModelMessage(role: .assistant, text: "已记录。")
        ]
        let sameSnapshot = try XCTUnwrap(AgentPromptPrefixDeduplicator.formatBusinessSnapshot(
            observedAt: Date(timeIntervalSince1970: 1_800_000_400),
            body: "身体信息：身高 175cm"
        ))
        let healed = try AgentPromptPrefixDeduplicator.deduplicate(
            persona: XCTUnwrap(configuration.coachPersona),
            context: "[TURN 5]\n\(sameSnapshot)",
            skills: "catalog-body",
            against: [
                AgentConversationExchange(
                    turnID: turn1ID,
                    canonicalMessages: droppedMediaCanonical,
                    userText: "记录早餐",
                    assistantText: "已记录。",
                    images: [],
                    imageAttachmentCount: 1,
                    videoAttachmentCount: 0
                )
            ]
        )
        XCTAssertEqual(healed.persona, configuration.coachPersona)
        XCTAssertTrue(healed.context.contains("身体信息：身高 175cm"))
        XCTAssertEqual(healed.skills, "catalog-body")
    }

    func testModelRequestLimitClassifierDistinguishesMediaAndContextLimits() {
        let tooManyImages = ModelRequestFailure(
            statusCode: 400,
            data: Data(#"{"error":{"code":"invalid_request_error","message":"Too many images: maximum 10 images allowed per request"}}"#.utf8)
        )
        XCTAssertEqual(
            ModelRequestLimitClassifier.kind(for: tooManyImages, hasHistoricalMedia: true),
            .mediaLimit
        )

        let chineseImageLimit = ModelRequestFailure(
            statusCode: 400,
            data: Data(#"{"error":{"message":"图片数量超过上限，最多支持 8 张图片"}}"#.utf8)
        )
        XCTAssertEqual(
            ModelRequestLimitClassifier.kind(for: chineseImageLimit, hasHistoricalMedia: true),
            .mediaLimit
        )

        let contextExceeded = ModelRequestFailure(
            statusCode: 400,
            data: Data(#"{"error":{"code":"context_length_exceeded","message":"This model's maximum context length is 128000 tokens"}}"#.utf8)
        )
        XCTAssertEqual(
            ModelRequestLimitClassifier.kind(for: contextExceeded, hasHistoricalMedia: true),
            .contextLength
        )

        let payloadTooLarge = ModelRequestFailure(
            statusCode: 413,
            data: Data(#"{"error":{"message":"Request Entity Too Large"}}"#.utf8)
        )
        XCTAssertEqual(
            ModelRequestLimitClassifier.kind(for: payloadTooLarge, hasHistoricalMedia: true),
            .mediaLimit
        )
        XCTAssertEqual(
            ModelRequestLimitClassifier.kind(for: payloadTooLarge, hasHistoricalMedia: false),
            .contextLength
        )

        let unrelated400 = ModelRequestFailure(
            statusCode: 400,
            data: Data(#"{"error":{"message":"Invalid JSON schema"}}"#.utf8)
        )
        XCTAssertNil(ModelRequestLimitClassifier.kind(for: unrelated400, hasHistoricalMedia: true))

        let rateLimit429 = ModelRequestFailure(
            statusCode: 429,
            data: Data(#"{"error":{"message":"Rate limit exceeded"}}"#.utf8)
        )
        XCTAssertNil(ModelRequestLimitClassifier.kind(for: rateLimit429, hasHistoricalMedia: true))
    }

    func testReactiveOverflowPolicyHalvesOldestMediaOrTurns() {
        let turnIDs = (0 ..< 4).map { _ in UUID() }
        let exchanges = turnIDs.enumerated().map { index, id in
            ConversationContextProjection.Exchange(
                turnID: id,
                userText: "轮次 \(index)",
                mediaAttachments: [.init(kind: .image, path: "img-\(index).jpg")]
            )
        }
        let projection = ConversationContextProjection(exchanges: exchanges)
        let historyWithMedia = turnIDs.enumerated().map { index, id in
            AgentConversationExchange(
                turnID: id,
                userText: "轮次 \(index)",
                assistantText: "回复 \(index)",
                images: [Data([UInt8(index)])],
                imageAttachmentCount: 1,
                videoAttachmentCount: 0
            )
        }

        let mediaError = ModelRequestFailure(
            statusCode: 400,
            data: Data(#"{"error":{"message":"too many images in request"}}"#.utf8)
        )
        XCTAssertEqual(
            AgentReactiveOverflowPolicy.plan(
                for: mediaError,
                projection: projection,
                history: historyWithMedia
            ),
            .pruneMedia(turnIDs: [turnIDs[0], turnIDs[1]])
        )

        let historyWithoutMedia = turnIDs.enumerated().map { index, id in
            AgentConversationExchange(
                turnID: id,
                userText: "轮次 \(index)",
                assistantText: "回复 \(index)",
                images: [],
                imageAttachmentCount: 0,
                videoAttachmentCount: 0
            )
        }
        XCTAssertNil(
            AgentReactiveOverflowPolicy.plan(
                for: mediaError,
                projection: projection,
                history: historyWithoutMedia
            )
        )

        let tokenError = ModelRequestFailure(
            statusCode: 400,
            data: Data(#"{"error":{"code":"context_length_exceeded","message":"prompt is too long"}}"#.utf8)
        )
        XCTAssertEqual(
            AgentReactiveOverflowPolicy.plan(
                for: tokenError,
                projection: projection,
                history: historyWithoutMedia
            ),
            .compactTurns(turnIDs: [turnIDs[0], turnIDs[1]])
        )
    }

    func testForcedEvictionPrefixEvictsThroughLatestForcedTurnIncludingSingleRemainingTurn() throws {
        let session = UUID()
        let turns = (0 ..< 4).map { index in
            CoachMessage(
                date: Date(timeIntervalSince1970: Double(index * 10)),
                sessionID: session,
                isFromCoach: false,
                text: "消息 \(index)",
                turnID: UUID()
            )
        }
        let turnIDs = try turns.map { try XCTUnwrap($0.turnID) }

        let halfEvicted = ConversationContextProjection.make(
            messages: turns,
            sessionID: session,
            excludingTurnID: nil,
            forcedEvictedTurnIDs: [turnIDs[1]]
        )
        XCTAssertEqual(halfEvicted.evictedExchanges.map(\.turnID), [turnIDs[0], turnIDs[1]])
        XCTAssertEqual(halfEvicted.exchanges.map(\.turnID), [turnIDs[2], turnIDs[3]])

        let allEvicted = ConversationContextProjection.make(
            messages: turns,
            sessionID: session,
            excludingTurnID: nil,
            forcedEvictedTurnIDs: [turnIDs[3]]
        )
        XCTAssertEqual(allEvicted.evictedExchanges.map(\.turnID), turnIDs)
        XCTAssertTrue(allEvicted.exchanges.isEmpty)
    }
}
