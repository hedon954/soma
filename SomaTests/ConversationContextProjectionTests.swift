@testable import Soma
import SwiftData
import SwiftOpenAI
import UIKit
import XCTest

final class ConversationContextProjectionTests: XCTestCase {
    @MainActor
    func testAgentContextIncludesProfileAndLatestRecordedWeight() throws {
        let suiteName = "ConversationContextProjectionTests.profile.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let spaces = DataSpaceController(defaults: defaults, isStoredInMemoryOnly: true)
        let context = spaces.personalContainer.mainContext
        context.insert(UserProfile(
            displayName: "虚构用户",
            biologicalSex: .female,
            birthDate: Calendar.current.date(byAdding: .year, value: -30, to: .now),
            height: 168,
            fitnessGoal: FitnessGoal.muscleGain.rawValue,
            healthNotes: "虚构限制：避免跳跃"
        ))
        context.insert(BodyEntry(
            date: Date(timeIntervalSince1970: 1_787_200_000),
            weight: 62.4
        ))

        let contextText = AgentContextPackBuilder.build(
            gyms: [],
            equipment: [],
            in: context,
            businessDate: Date(timeIntervalSince1970: 1_787_200_000)
        )

        XCTAssertTrue(contextText.contains("虚构用户"))
        XCTAssertTrue(contextText.contains("生理性别 女性"))
        XCTAssertTrue(contextText.contains("身高 168cm"))
        XCTAssertTrue(contextText.contains("最新体重 62.4kg"))
        XCTAssertTrue(contextText.contains("目标 增肌"))
        XCTAssertTrue(contextText.contains("限制 虚构限制：避免跳跃"))
    }

    @MainActor
    func testAgentContextUsesDeficitForBothFatLossGoalsOnly() throws {
        let suiteName = "ConversationContextProjectionTests.deficit.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let spaces = DataSpaceController(defaults: defaults, isStoredInMemoryOnly: true)
        let context = spaces.personalContainer.mainContext
        let profile = UserProfile()
        context.insert(profile)
        for goal in [FitnessGoal.fatLoss, .recomposition] {
            profile.fitnessGoal = goal.rawValue
            for (stored, expected) in [(nil, "400"), (0.0, "0"), (600.0, "600")] as [(Double?, String)] {
                profile.dailyTargetDeficitKilocalories = stored
                let custom = AgentContextPackBuilder.build(gyms: [], equipment: [], in: context)
                XCTAssertTrue(custom.contains("每日目标热量缺口 \(expected) 千卡"), goal.rawValue)
            }
        }
        for rawGoal in [FitnessGoal.muscleGain.rawValue, ""] {
            profile.fitnessGoal = rawGoal
            let unchanged = AgentContextPackBuilder.build(gyms: [], equipment: [], in: context)
            XCTAssertFalse(unchanged.contains("每日目标热量缺口"))
        }
    }

    func testHistoricalMediaRequiresExplicitReferenceAndCapsComparisonAtTwo() {
        let exchanges = (0 ..< 3).map { index in
            ConversationContextProjection.Exchange(
                turnID: UUID(),
                date: Date(timeIntervalSince1970: Double(index)),
                userText: "媒体 \(index)",
                mediaAttachments: [
                    .init(kind: .image, path: "image-\(index).jpg")
                ]
            )
        }

        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "继续聊饮食",
            hasCurrentMedia: false,
            exchanges: exchanges
        ), exchanges.map(\.turnID))
        XCTAssertTrue(HistoricalMediaSelectionPolicy.explicitTurnIDs(
            currentText: "继续聊饮食",
            hasCurrentMedia: false,
            exchanges: exchanges
        ).isEmpty)
        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "看看上一张",
            hasCurrentMedia: false,
            exchanges: exchanges
        ), exchanges.map(\.turnID))
        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "比较这几张",
            hasCurrentMedia: false,
            exchanges: exchanges
        ), exchanges.map(\.turnID))
        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "比较上一张",
            hasCurrentMedia: true,
            exchanges: exchanges
        ), exchanges.map(\.turnID))
        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "比较这两张新照片",
            hasCurrentMedia: true,
            exchanges: exchanges
        ), exchanges.map(\.turnID))
        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "比较这两张新照片",
            hasCurrentMedia: true,
            exchanges: exchanges,
            prunedMediaTurnIDs: [exchanges[0].turnID, exchanges[1].turnID]
        ), [exchanges[2].turnID])
    }

    func testAdjacentImageTurnStaysReadableUntilTheConversationMovesOn() {
        let photo = ConversationContextProjection.Exchange(
            turnID: UUID(),
            userText: "帮我记录早餐：牛奶 185ml",
            mediaAttachments: [
                .init(kind: .image, path: "milk.jpg"),
                .init(kind: .image, path: "bread.jpg")
            ]
        )
        let later = ConversationContextProjection.Exchange(
            turnID: UUID(),
            userText: "先记下牛奶",
            mediaAttachments: []
        )

        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "那两个面包也是",
            hasCurrentMedia: false,
            exchanges: [photo]
        ), [photo.turnID])
        XCTAssertEqual(
            HistoricalMediaSelectionPolicy.imagePositionIndex(count: photo.imageAttachmentCount),
            "图片位置索引：第 1 张、第 2 张。"
        )
        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "那两个面包也是",
            hasCurrentMedia: true,
            exchanges: [photo]
        ), [photo.turnID])
        XCTAssertEqual(HistoricalMediaSelectionPolicy.selectedTurnIDs(
            currentText: "那两个面包也是",
            hasCurrentMedia: false,
            exchanges: [photo, later]
        ), [photo.turnID])
        XCTAssertTrue(HistoricalMediaSelectionPolicy.explicitTurnIDs(
            currentText: "那两个面包也是",
            hasCurrentMedia: false,
            exchanges: [photo]
        ).isEmpty)
    }

    @MainActor
    func testAutomaticRereadDropsMissingMediaWithoutFailingTheTurn() async {
        let missing = ConversationContextProjection.Exchange(
            turnID: UUID(),
            userText: "早餐照片",
            mediaAttachments: [.init(kind: .image, path: "missing-fixture.jpg")]
        )
        let service = ConversationProcessingService()
        let relaxed = await service.prepareAgentHistory(
            [missing],
            selectedTurnIDs: [missing.turnID],
            frameLimit: 4,
            currentText: "那两个面包也是",
            requiredTurnIDs: []
        )
        XCTAssertNil(relaxed.first?.mediaPreparationFailure)
        XCTAssertEqual(relaxed.first?.images.count, 0)
        XCTAssertEqual(relaxed.first?.imageAttachmentCount, 1)

        let required = await service.prepareAgentHistory(
            [missing],
            selectedTurnIDs: [missing.turnID],
            frameLimit: 4,
            currentText: "上一张",
            requiredTurnIDs: [missing.turnID]
        )
        XCTAssertEqual(required.first?.mediaPreparationFailure, .historicalAttachmentUnavailable)
    }

    @MainActor
    func testHistoryBudgetKeepsNewestCompleteExchangeWithoutHalfTurn() {
        let sessionID = UUID()
        let olderTurn = UUID()
        let newestTurn = UUID()
        let messages = [
            CoachMessage(
                date: Date(timeIntervalSince1970: 1),
                sessionID: sessionID,
                isFromCoach: false,
                text: String(repeating: "older ", count: 80),
                turnID: olderTurn
            ),
            CoachMessage(
                date: Date(timeIntervalSince1970: 2),
                sessionID: sessionID,
                isFromCoach: true,
                text: String(repeating: "reply ", count: 80),
                turnID: olderTurn
            ),
            CoachMessage(
                date: Date(timeIntervalSince1970: 3),
                sessionID: sessionID,
                isFromCoach: false,
                text: String(repeating: "newest ", count: 80),
                turnID: newestTurn
            ),
            CoachMessage(
                date: Date(timeIntervalSince1970: 4),
                sessionID: sessionID,
                isFromCoach: true,
                text: String(repeating: "answer ", count: 80),
                turnID: newestTurn
            )
        ]

        let projection = ConversationContextProjection.make(
            messages: messages,
            sessionID: sessionID,
            excludingTurnID: nil,
            maximumEstimatedTokens: 20
        )

        XCTAssertEqual(projection.exchanges.map(\.turnID), [newestTurn])
        XCTAssertNotNil(projection.exchanges.first?.assistantText)
    }

    @MainActor
    func testProjectionKeepsOneHundredLatestExchangesAndLatestAssistantAttempt() {
        let sessionID = UUID()
        let otherSessionID = UUID()
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        var messages: [CoachMessage] = []
        let totalExchanges = ConversationContextProjection.defaultMaximumExchangeCount + 2

        for index in 1 ... totalExchanges {
            let turnID = UUID()
            let attachments: [MediaAttachmentReference] = switch index {
            case 2:
                [.init(kind: .image, path: "outside-window.jpg")]
            case totalExchanges - 1:
                [.init(kind: .image, path: "recent.jpg")]
            case totalExchanges:
                [.init(kind: .video, path: "recent.mov")]
            default:
                []
            }
            messages.append(CoachMessage(
                date: baseDate.addingTimeInterval(Double(index * 10)),
                sessionID: sessionID,
                isFromCoach: false,
                text: "用户 \(index)",
                mediaAttachments: attachments,
                turnID: turnID
            ))
            messages.append(CoachMessage(
                date: baseDate.addingTimeInterval(Double(index * 10 + 1)),
                sessionID: sessionID,
                isFromCoach: true,
                text: "回复 \(index)",
                agentStatus: .succeeded,
                turnID: turnID,
                attemptNumber: 1
            ))
            if index == totalExchanges {
                messages.append(CoachMessage(
                    date: baseDate.addingTimeInterval(Double(index * 10 + 2)),
                    sessionID: sessionID,
                    isFromCoach: true,
                    text: "最终回复 \(totalExchanges)",
                    agentStatus: .succeeded,
                    turnID: turnID,
                    attemptNumber: 2
                ))
            }
        }
        messages.append(CoachMessage(
            date: baseDate.addingTimeInterval(Double((totalExchanges + 10) * 10)),
            sessionID: otherSessionID,
            isFromCoach: false,
            text: "其他 Session",
            mediaAttachments: [.init(kind: .image, path: "other.jpg")],
            turnID: UUID()
        ))

        let projection = ConversationContextProjection.make(
            messages: messages,
            sessionID: sessionID,
            excludingTurnID: nil
        )

        XCTAssertEqual(projection.exchanges.count, ConversationContextProjection.defaultMaximumExchangeCount)
        XCTAssertEqual(projection.exchanges.first?.userText, "用户 3")
        XCTAssertEqual(projection.exchanges.last?.userText, "用户 \(totalExchanges)")
        XCTAssertEqual(projection.exchanges.last?.assistantText, "最终回复 \(totalExchanges)")
        XCTAssertEqual(
            projection.exchanges.flatMap(\.mediaAttachments).map(\.path),
            ["recent.jpg", "recent.mov"]
        )
    }

    @MainActor
    func testRemoteTurnRehydratesHistoricalImageInsideSameSession() async throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let spaces = DataSpaceController(
            defaults: defaults,
            isStoredInMemoryOnly: true
        )
        let context = ModelContext(spaces.personalContainer)
        let transport = ContextProjectionMockTransport()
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
        let imageData = UIGraphicsImageRenderer(
            size: CGSize(width: 8, height: 8)
        ).jpegData(withCompressionQuality: 0.8) { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let mediaPath = try MediaStore.saveImage(imageData)
        defer { MediaStore.removeStoredFile(at: mediaPath) }

        let session = ConversationSession()
        let previousTurnID = UUID()
        context.insert(session)
        context.insert(CoachMessage(
            date: .now.addingTimeInterval(-2),
            sessionID: session.id,
            isFromCoach: false,
            text: "看看这张深蹲照片",
            mediaKind: .image,
            mediaPath: mediaPath,
            mediaAttachments: [.init(kind: .image, path: mediaPath)],
            turnID: previousTurnID
        ))
        context.insert(CoachMessage(
            date: .now.addingTimeInterval(-1),
            sessionID: session.id,
            isFromCoach: true,
            text: "我看到了你的深蹲姿势。",
            agentStatus: .succeeded,
            turnID: previousTurnID,
            attemptNumber: 1
        ))
        try context.save()

        let service = ConversationProcessingService()
        XCTAssertTrue(service.submit(
            text: "刚才那张照片里，我的膝盖轨迹怎么样？",
            attachments: [],
            context: ConversationProcessingContext(
                structuredContext: "测试上下文",
                session: session,
                dataSpace: .personal,
                gyms: [],
                equipment: [],
                ai: ai,
                modelContext: context
            ),
            includeLocation: false,
            locationService: LocationContextService()
        ))

        for _ in 0 ..< 100 where service.isProcessing {
            try await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertFalse(service.isProcessing)
        let request = try XCTUnwrap(transport.requests.first)
        let encoded = try JSONEncoder().encode(request)
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        let requestMessages = try XCTUnwrap(object["messages"] as? [[String: Any]])
        XCTAssertEqual(
            requestMessages.compactMap { $0["role"] as? String },
            ["system", "user", "assistant", "user"]
        )
        let historicalContent = try XCTUnwrap(
            requestMessages[1]["content"] as? [[String: Any]]
        )
        XCTAssertTrue(historicalContent.contains {
            $0["type"] as? String == "image_url"
        })
        XCTAssertTrue(
            (historicalContent.first?["text"] as? String)?
                .contains("看看这张深蹲照片") == true
        )
        XCTAssertTrue(
            (historicalContent.first?["text"] as? String)?
                .contains("可供本轮健身房写入引用") == true
        )
        let functions = (object["tools"] as? [[String: Any]])?.compactMap { $0["function"] as? [String: Any] } ?? []
        let gymTool = try XCTUnwrap(functions.first { $0["name"] as? String == "update_gym" })
        XCTAssertTrue((gymTool["description"] as? String)?.contains("media_source=recent_gym_turn") == true)

        let trace = try XCTUnwrap(
            try context.fetch(FetchDescriptor<AgentTrace>()).first
        )
        XCTAssertEqual(trace.imageCount, 1)
        XCTAssertTrue(trace.contextSnapshot.contains("最近 1 个来回"))
        XCTAssertTrue(trace.contextSnapshot.contains("历史视觉帧 1 张"))
    }

    func testLatestInlineCorrectionIsProjectedIntoNextTurnHistory() {
        let sessionID = UUID()
        let turnID = UUID()
        let user = CoachMessage(
            sessionID: sessionID,
            isFromCoach: false,
            text: "记录深蹲",
            turnID: turnID
        )
        let assistant = CoachMessage(
            sessionID: sessionID,
            isFromCoach: true,
            text: "已记录深蹲。",
            agentStatus: .succeeded,
            turnID: turnID,
            attemptNumber: 1
        )
        assistant.recordManualCorrection("训练记录已改为 4组8次60kg")

        let projection = ConversationContextProjection.make(
            messages: [user, assistant],
            sessionID: sessionID,
            excludingTurnID: UUID()
        )

        XCTAssertTrue(
            projection.exchanges.first?.assistantText?
                .contains("用户在回复卡片中的最新修订") == true
        )
        XCTAssertTrue(
            projection.exchanges.first?.assistantText?
                .contains("4组8次60kg") == true
        )
    }

    func testArchivedMediaIsRecoveredOnNaturalPhotoFollowUpsOnly() {
        let receipt1 = ConversationContextProjection.Exchange(
            turnID: UUID(),
            date: Date(timeIntervalSince1970: 100),
            userText: "这是两人份，我吃一半",
            mediaAttachments: [.init(kind: .image, path: "receipt-1.jpg")]
        )
        let receipt2 = ConversationContextProjection.Exchange(
            turnID: UUID(),
            date: Date(timeIntervalSince1970: 200),
            userText: "嫩肉两份",
            mediaAttachments: [.init(kind: .image, path: "receipt-2.jpg")]
        )
        let recentText = ConversationContextProjection.Exchange(
            turnID: UUID(),
            date: Date(timeIntervalSince1970: 300),
            userText: "今晚散步了",
            mediaAttachments: []
        )

        for query in ["我刚刚给你发过什么照片", "那张小票的信息你还能读到吗", "重新看一下图片"] {
            XCTAssertEqual(
                HistoricalMediaSelectionPolicy.selectedTurnIDs(
                    currentText: query,
                    hasCurrentMedia: false,
                    exchanges: [recentText],
                    archived: [receipt1, receipt2]
                ),
                [receipt1.turnID, receipt2.turnID],
                query
            )
        }
        XCTAssertTrue(
            HistoricalMediaSelectionPolicy.selectedTurnIDs(
                currentText: "明天练背怎么安排",
                hasCurrentMedia: false,
                exchanges: [recentText],
                archived: [receipt1, receipt2]
            ).isEmpty
        )
    }

    @MainActor
    func testSessionMediaToolLoadsArchivedPhotoIntoNextReActStepAndEnforcesSessionBoundary() async throws {
        let suiteName = "SomaTests.sessionMedia.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let spaces = DataSpaceController(defaults: defaults, isStoredInMemoryOnly: true)
        let context = ModelContext(spaces.personalContainer)

        let imageData = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
            .jpegData(withCompressionQuality: 0.8) { ctx in
                UIColor.systemOrange.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
        let mediaPath = try MediaStore.saveImage(imageData)
        defer { MediaStore.removeStoredFile(at: mediaPath) }

        let session = ConversationSession()
        let otherSession = ConversationSession()
        let photoTurnID = UUID()
        let otherTurnID = UUID()
        context.insert(session)
        context.insert(otherSession)
        context.insert(CoachMessage(
            date: Date(timeIntervalSince1970: 100),
            sessionID: session.id,
            isFromCoach: false,
            text: "这是两人份，我吃一半",
            mediaKind: .image,
            mediaPath: mediaPath,
            mediaAttachments: [.init(kind: .image, path: mediaPath)],
            turnID: photoTurnID
        ))
        context.insert(CoachMessage(
            date: Date(timeIntervalSince1970: 105),
            sessionID: otherSession.id,
            isFromCoach: false,
            text: "别的会话照片",
            mediaKind: .image,
            mediaPath: mediaPath,
            mediaAttachments: [.init(kind: .image, path: mediaPath)],
            turnID: otherTurnID
        ))
        try context.save()

        // Cross-session access must be rejected.
        let crossSession = AgentSessionMediaRead.load(
            call: AgentToolCall(
                name: .readSessionMedia,
                arguments: AgentToolArguments(turnID: otherTurnID.uuidString)
            ),
            sessionID: session.id,
            excludingTurnID: nil,
            frameLimit: 4,
            in: context
        )
        XCTAssertFalse(crossSession.result.ok)
        XCTAssertEqual(crossSession.result.code, "not_found")
        XCTAssertTrue(crossSession.images.isEmpty)

        // End-to-end ReAct loop: model calls read_session_media and receives image_url on step 2.
        let transport = SessionMediaLoopMockTransport(targetTurnID: photoTurnID)
        let ai = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: transport.load
        )
        ai.configure(provider: .openAI, baseURL: "https://example.com/v1", model: "gpt-4.1-mini")

        let unattached = SessionMediaIndex.unattachedSummary(
            exchanges: [],
            evicted: [
                ConversationContextProjection.Exchange(
                    turnID: photoTurnID,
                    date: Date(timeIntervalSince1970: 100),
                    userText: "这是两人份，我吃一半",
                    mediaAttachments: [.init(kind: .image, path: mediaPath)]
                )
            ],
            loadedCountsByTurnID: [:]
        )
        let outcome = try await ai.runAgent(
            text: "帮我核对一下梅溪徐记的单价",
            images: [],
            hasVideo: false,
            history: [],
            context: "测试上下文",
            unattachedSessionMediaSummary: unattached,
            sessionMediaLoader: { call in
                AgentSessionMediaRead.load(
                    call: call,
                    sessionID: session.id,
                    excludingTurnID: nil,
                    frameLimit: 4,
                    in: context
                )
            },
            execute: { _ in .failure("unexpected") }
        )

        XCTAssertEqual(outcome.finalAnswer, "已重新查看原图并核对完成。")
        XCTAssertEqual(transport.requests.count, 2)

        let step2Encoded = try JSONEncoder().encode(transport.requests[1])
        let step2Object = try XCTUnwrap(JSONSerialization.jsonObject(with: step2Encoded) as? [String: Any])
        let step2Messages = try XCTUnwrap(step2Object["messages"] as? [[String: Any]])
        XCTAssertEqual(
            step2Messages.compactMap { $0["role"] as? String },
            ["system", "user", "assistant", "tool", "user"]
        )
        let injectedContent = try XCTUnwrap(step2Messages.last?["content"] as? [[String: Any]])
        XCTAssertTrue(injectedContent.contains { $0["type"] as? String == "image_url" })
    }

    @MainActor
    func testReactiveOverflowPrunesOldestHalfMediaAndCompactsOldestHalfTurnsOnProviderLimitErrors() async throws {
        let suiteName = "SomaTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let spaces = DataSpaceController(defaults: defaults, isStoredInMemoryOnly: true)
        let context = ModelContext(spaces.personalContainer)
        let session = ConversationSession()
        context.insert(session)

        let imageData = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
            .jpegData(withCompressionQuality: 0.8) { ctx in
                UIColor.systemGreen.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
        let savedPath = try MediaStore.saveImage(imageData)
        defer { MediaStore.removeStoredFile(at: savedPath) }

        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        var historicalTurnIDs: [UUID] = []
        for index in 0 ..< 4 {
            let turnID = UUID()
            historicalTurnIDs.append(turnID)
            context.insert(CoachMessage(
                date: baseDate.addingTimeInterval(Double(index * 10)),
                sessionID: session.id,
                isFromCoach: false,
                text: "历史餐食 \(index)",
                mediaAttachments: [.init(kind: .image, path: savedPath)],
                turnID: turnID
            ))
            context.insert(CoachMessage(
                date: baseDate.addingTimeInterval(Double(index * 10 + 1)),
                sessionID: session.id,
                isFromCoach: true,
                text: "已分析餐食 \(index)",
                agentStatus: .succeeded,
                turnID: turnID
            ))
        }

        let currentTurnID = UUID()
        let currentUserMessage = CoachMessage(
            date: baseDate.addingTimeInterval(100),
            sessionID: session.id,
            isFromCoach: false,
            text: "再帮我汇总一下这一餐",
            mediaAttachments: [.init(kind: .image, path: savedPath)],
            turnID: currentTurnID
        )
        context.insert(currentUserMessage)
        let job = AgentJob(
            turnID: currentTurnID,
            sessionID: session.id,
            userMessageID: currentUserMessage.id,
            dataSpace: .personal,
            backend: .local,
            state: .running,
            userText: currentUserMessage.text,
            mediaAttachments: currentUserMessage.mediaAttachments,
            contextSnapshot: AgentJobContextSnapshot(structuredContext: "", includeLocation: false)
        )
        context.insert(job)
        try context.save()

        let transport = OverflowRecoveryMockTransport()
        let ai = AIService(
            defaults: defaults,
            apiKeyOverride: "test-key",
            agentStreamLoader: transport.load
        )
        ai.configure(provider: .openAI, baseURL: "https://example.com/v1", model: "gpt-4.1-mini")
        let service = ConversationProcessingService()
        let preparedMedia = await service.prepareStoredMedia(currentUserMessage.mediaAttachments)
        await service.runAttempt(
            job: job,
            userMessage: currentUserMessage,
            media: preparedMedia,
            context: ConversationProcessingContext(
                structuredContext: "",
                session: session,
                dataSpace: .personal,
                gyms: [],
                equipment: [],
                ai: ai,
                modelContext: context
            ),
            locationService: nil
        )

        XCTAssertEqual(job.state, .succeeded)
        XCTAssertEqual(transport.coachImageCountsPerAttempt, [5, 3, 3])
        XCTAssertGreaterThanOrEqual(transport.compactionRequestCount, 1)
        XCTAssertTrue(transport.lastCoachAttemptHadHistorySummary)

        let watermarks = ConversationCompactionMiddleware.watermarks(
            sessionID: session.id,
            in: context
        )
        XCTAssertEqual(watermarks.prunedMediaTurnIDs, Set(historicalTurnIDs.prefix(2)))
        XCTAssertEqual(watermarks.forcedEvictedTurnIDs, Set(historicalTurnIDs.prefix(2)))

        let responseMessage = try XCTUnwrap(
            try context.fetch(FetchDescriptor<CoachMessage>())
                .first { $0.isFromCoach && $0.turnID == currentTurnID }
        )
        let compactionItems = responseMessage.agentTurnItems.filter { $0.kind == .compaction }
        XCTAssertEqual(compactionItems.count, 2)
        let modes = compactionItems.compactMap { AgentCompactionMetadata.decode(from: $0.metadata)?.mode }
        XCTAssertEqual(modes, [.mediaPrune, .summary])
        let triggers = compactionItems.compactMap { AgentCompactionMetadata.decode(from: $0.metadata)?.trigger }
        XCTAssertEqual(triggers, [.mediaOverflow, .contextOverflow])
        XCTAssertTrue(compactionItems.allSatisfy { $0.status == .succeeded })
        XCTAssertTrue(compactionItems.allSatisfy { !($0.output?.isEmpty ?? true) })

        let trace = try XCTUnwrap(try context.fetch(FetchDescriptor<AgentTrace>()).first)
        XCTAssertEqual(trace.spans.filter { $0.kind == .compaction }.count, 2)
    }

    func testCompactionSummaryExtractorStripsAnalysisAndHandlesFallbacks() {
        let structured = """
        <analysis>
        1. 内部核对：右肩不适与半碗米饭。
        </analysis>
        <summary>
        ## 1. 用户目标与近期诉求
        - 减脂并维持力量。

        ## 8. 当前对话落点
        - 核算晚餐剩余热量。
        </summary>
        """
        XCTAssertEqual(
            ConversationSummarySource.normalizedModelSummary(structured),
            "## 1. 用户目标与近期诉求\n- 减脂并维持力量。\n\n## 8. 当前对话落点\n- 核算晚餐剩余热量。"
        )

        let unclosedSummary = "<analysis>草稿</analysis>\n<summary>\n## 1. 用户目标\n- 增肌"
        XCTAssertEqual(
            ConversationSummarySource.normalizedModelSummary(unclosedSummary),
            "## 1. 用户目标\n- 增肌"
        )

        let unclosedAnalysisOnly = "<analysis>只写了一半草稿就被截断"
        XCTAssertNil(ConversationSummarySource.normalizedModelSummary(unclosedAnalysisOnly))

        let plainFallback = "## 1. 用户目标\n- 维持训练频率。"
        XCTAssertEqual(
            ConversationSummarySource.normalizedModelSummary(plainFallback),
            plainFallback
        )

        // Character cap applies to the extracted `<summary>`, not the stripped `<analysis>` scratchpad.
        let longAnalysis = String(repeating: "查", count: ConversationSummarySource.maximumSummaryCharacters)
        let summaryWithinLimit = String(repeating: "摘", count: 100)
        let combined = "<analysis>\(longAnalysis)</analysis>\n<summary>\(summaryWithinLimit)</summary>"
        XCTAssertEqual(
            ConversationSummarySource.normalizedModelSummary(combined),
            summaryWithinLimit
        )
    }
}

private final class OverflowRecoveryMockTransport {
    private(set) var coachImageCountsPerAttempt: [Int] = []
    private(set) var compactionRequestCount = 0
    private(set) var lastCoachAttemptHadHistorySummary = false

    func load(
        _ parameters: ChatCompletionParameters,
        _: AIProvider,
        _: String,
        _: String
    ) async throws -> AsyncThrowingStream<ChatCompletionChunkObject, Error> {
        let encoded = try JSONEncoder().encode(parameters)
        let json = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        let messages = json?["messages"] as? [[String: Any]] ?? []
        let isCoachRequest = parameters.tools != nil && !(parameters.tools?.isEmpty ?? true)
        if !isCoachRequest {
            compactionRequestCount += 1
            let data = try JSONSerialization.data(withJSONObject: [
                "id": "chatcmpl_compaction",
                "object": "chat.completion.chunk",
                "choices": [[
                    "index": 0,
                    "delta": ["content": "已压缩较早餐食摘要。"],
                    "finish_reason": "stop"
                ]]
            ])
            let chunk = try JSONDecoder().decode(ChatCompletionChunkObject.self, from: data)
            return AsyncThrowingStream { continuation in
                continuation.yield(chunk)
                continuation.finish()
            }
        }

        let attempt = coachImageCountsPerAttempt.count + 1
        let imageCount = messages.reduce(0) { count, message in
            guard let parts = message["content"] as? [[String: Any]] else { return count }
            return count + parts.count { ($0["type"] as? String) == "image_url" }
        }
        coachImageCountsPerAttempt.append(imageCount)
        lastCoachAttemptHadHistorySummary = messages.contains { message in
            if let text = message["content"] as? String {
                return text.contains("[较早历史摘要：")
            }
            if let parts = message["content"] as? [[String: Any]] {
                return parts.contains { ($0["text"] as? String)?.contains("[较早历史摘要：") == true }
            }
            return false
        }

        if attempt == 1 {
            throw ModelRequestFailure(
                statusCode: 400,
                data: Data(#"{"error":{"code":"invalid_request_error","message":"Too many images: maximum 3 images allowed"}}"#.utf8)
            )
        }
        if attempt == 2 {
            throw ModelRequestFailure(
                statusCode: 400,
                data: Data(#"{"error":{"code":"context_length_exceeded","message":"This model's maximum context length is exceeded"}}"#.utf8)
            )
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "id": "chatcmpl_overflow_recovered",
            "object": "chat.completion.chunk",
            "choices": [[
                "index": 0,
                "delta": ["content": "已在自动压缩后完成汇总。"],
                "finish_reason": "stop"
            ]]
        ])
        let chunk = try JSONDecoder().decode(ChatCompletionChunkObject.self, from: data)
        return AsyncThrowingStream { continuation in
            continuation.yield(chunk)
            continuation.finish()
        }
    }
}

private final class SessionMediaLoopMockTransport {
    let targetTurnID: UUID
    private(set) var requests: [ChatCompletionParameters] = []

    init(targetTurnID: UUID) {
        self.targetTurnID = targetTurnID
    }

    func load(
        _ parameters: ChatCompletionParameters,
        _: AIProvider,
        _: String,
        _: String
    ) async throws -> AsyncThrowingStream<ChatCompletionChunkObject, Error> {
        let step = requests.count + 1
        requests.append(parameters)
        let payload: [String: Any] = if step == 1 {
            [
                "id": "chatcmpl_media_1",
                "object": "chat.completion.chunk",
                "choices": [[
                    "index": 0,
                    "delta": [
                        "tool_calls": [[
                            "index": 0,
                            "id": "call_read_media_1",
                            "type": "function",
                            "function": [
                                "name": "read_session_media",
                                "arguments": "{\"turn_id\":\"\(targetTurnID.uuidString.lowercased())\"}"
                            ]
                        ]]
                    ],
                    "finish_reason": "tool_calls"
                ]]
            ]
        } else {
            [
                "id": "chatcmpl_media_2",
                "object": "chat.completion.chunk",
                "choices": [[
                    "index": 0,
                    "delta": ["content": "已重新查看原图并核对完成。"],
                    "finish_reason": "stop"
                ]]
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        let chunk = try JSONDecoder().decode(ChatCompletionChunkObject.self, from: data)
        return AsyncThrowingStream { continuation in
            continuation.yield(chunk)
            continuation.finish()
        }
    }
}

private final class ContextProjectionMockTransport {
    private(set) var requests: [ChatCompletionParameters] = []

    func load(
        _ parameters: ChatCompletionParameters,
        _: AIProvider,
        _: String,
        _: String
    ) async throws -> AsyncThrowingStream<ChatCompletionChunkObject, Error> {
        requests.append(parameters)
        let data = try JSONSerialization.data(withJSONObject: [
            "id": "chatcmpl_context",
            "object": "chat.completion.chunk",
            "choices": [[
                "index": 0,
                "delta": ["content": "膝盖轨迹需要结合刚才的画面继续判断。"],
                "finish_reason": "stop"
            ]]
        ])
        let chunk = try JSONDecoder().decode(ChatCompletionChunkObject.self, from: data)
        return AsyncThrowingStream { continuation in
            continuation.yield(chunk)
            continuation.finish()
        }
    }
}
