import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class MovementAssessmentLaneTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    func testChatAndWorkflowLanesClaimConcurrentlyWithoutBlockingEachOther() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let now = Date()

        let workflowJob = AgentJob(
            turnID: UUID(),
            sessionID: UUID(),
            userMessageID: UUID(),
            dataSpace: .personal,
            lane: .workflow,
            state: .queued,
            userText: "评估深蹲视频",
            mediaAttachments: [],
            contextSnapshot: AgentJobContextSnapshot(structuredContext: "", includeLocation: false),
            createdAt: now
        )
        let chatJob = AgentJob(
            turnID: UUID(),
            sessionID: UUID(),
            userMessageID: UUID(),
            dataSpace: .personal,
            lane: .chat,
            state: .queued,
            userText: "中午吃了鸡胸肉沙拉",
            mediaAttachments: [],
            contextSnapshot: AgentJobContextSnapshot(structuredContext: "", includeLocation: false),
            createdAt: now.addingTimeInterval(1)
        )
        context.insert(workflowJob)
        context.insert(chatJob)
        try context.save()

        // Claiming workflow lane first must NOT block chat lane.
        let claimedWorkflow = try AgentJobStore.claimNext(
            dataSpace: .personal,
            lane: .workflow,
            owner: "workflow-runner",
            now: now.addingTimeInterval(2),
            in: context
        )
        XCTAssertEqual(claimedWorkflow?.id, workflowJob.id)
        XCTAssertEqual(claimedWorkflow?.lane, .workflow)

        let claimedChat = try AgentJobStore.claimNext(
            dataSpace: .personal,
            lane: .chat,
            owner: "chat-runner",
            now: now.addingTimeInterval(3),
            in: context
        )
        XCTAssertEqual(claimedChat?.id, chatJob.id)
        XCTAssertEqual(claimedChat?.lane, .chat)

        // Even if workflow job becomes staged/failed, a second queued chat job can still be claimed.
        try workflowJob.transition(to: .staged, at: now.addingTimeInterval(4))
        try chatJob.transition(to: .succeeded, at: now.addingTimeInterval(4))
        let nextChat = AgentJob(
            turnID: UUID(),
            sessionID: UUID(),
            userMessageID: UUID(),
            dataSpace: .personal,
            lane: .chat,
            state: .queued,
            userText: "晚上吃了牛肉面",
            mediaAttachments: [],
            contextSnapshot: AgentJobContextSnapshot(structuredContext: "", includeLocation: false),
            createdAt: now.addingTimeInterval(5)
        )
        context.insert(nextChat)
        try context.save()

        let claimedNextChat = try AgentJobStore.claimNext(
            dataSpace: .personal,
            lane: .chat,
            owner: "chat-runner",
            now: now.addingTimeInterval(6),
            in: context
        )
        XCTAssertEqual(claimedNextChat?.id, nextChat.id)
    }

    func testWorkflowSubSessionIsHiddenFromDailyHistoryAndEntryResolution() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12)))

        let coachSession = ConversationSession(startedAt: now.addingTimeInterval(-60), title: "日常会话", kind: .coach)
        let workflowSession = ConversationSession(startedAt: now, title: "动作评估 · 深蹲", kind: .workflow)
        context.insert(coachSession)
        context.insert(workflowSession)
        context.insert(CoachMessage(date: now, sessionID: workflowSession.id, isFromCoach: false, text: "评估子会话消息"))
        try context.save()

        let history = ConversationSessionHistory()
        history.loadIfNeeded(in: context)
        XCTAssertEqual(history.sessions.map(\.id), [coachSession.id])

        let resolved = try ConversationSessionStore.resolveForEntry(
            messages: context.fetch(FetchDescriptor<CoachMessage>()),
            sessions: context.fetch(FetchDescriptor<ConversationSession>()),
            now: now,
            in: context
        )
        XCTAssertEqual(resolved.id, coachSession.id)
        XCTAssertEqual(resolved.kind, .coach)
    }

    func testStartAssessmentInitializesStage1AnchorsSingleOverviewCardAndCascadeDeletes() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let now = Date()
        let exercise = ExerciseDefinition(
            canonicalName: "高脚杯深蹲",
            primaryMuscles: [MuscleGroup.quadriceps.rawValue, MuscleGroup.gluteal.rawValue]
        )
        let originSession = ConversationSession(startedAt: now, kind: .coach)
        context.insert(exercise)
        context.insert(originSession)
        try context.save()

        // Enforce strict read-only tool boundary on assessment workflow.
        XCTAssertTrue(MovementAssessmentPlanner.allowedReadOnlyTools.allSatisfy { !$0.isMutation })

        let runner = MovementAssessmentRunner()
        let assessment = try runner.startAssessment(
            exercise: exercise,
            exerciseName: exercise.canonicalName,
            dataSpace: .demo,
            originSession: originSession,
            in: context,
            now: now
        )

        XCTAssertEqual(assessment.status, .waitingForVideo)
        XCTAssertEqual(assessment.planSteps.count, 5)
        XCTAssertEqual(assessment.completedStepCount, 2)
        XCTAssertNotNil(assessment.originMessageID)

        // Exactly one overview card anchored in originSession.
        let originSessionID = originSession.id
        let originMessages = try context.fetch(FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.sessionID == originSessionID }
        ))
        XCTAssertEqual(originMessages.count, 1)
        if case let .movementAssessmentOverview(ref)? = originMessages.first?.systemEvent {
            XCTAssertEqual(ref.assessmentID, assessment.id)
        } else {
            XCTFail("Expected movementAssessmentOverview system event in origin session")
        }

        // Dedicated child session has the opening cues message and kind == .workflow.
        let childSessionID = assessment.childSessionID
        let childSessions = try context.fetch(FetchDescriptor<ConversationSession>(
            predicate: #Predicate { $0.id == childSessionID }
        ))
        XCTAssertEqual(childSessions.first?.kind, .workflow)
        let childMessages = try context.fetch(FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.sessionID == childSessionID }
        ))
        XCTAssertEqual(childMessages.count, 1)

        // Cascade delete cleans up assessment, child session, and child messages cleanly.
        try runner.deleteAssessment(assessment, in: context)
        XCTAssertTrue(try context.fetch(FetchDescriptor<MovementAssessment>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<ConversationSession>(
            predicate: #Predicate { $0.id == childSessionID }
        )).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.sessionID == childSessionID }
        )).isEmpty)
    }
}
