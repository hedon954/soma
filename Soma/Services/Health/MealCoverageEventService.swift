import Foundation
import SwiftData

struct MealSkipTimelineEvent: Codable, Equatable, Sendable {
    enum Action: String, Codable, Equatable, Sendable {
        case markedSkipped
        case revertedSkip
    }

    var eventID: UUID
    var action: Action
    var businessDay: Date
    var mealType: MealType
    var targetSkipToken: UUID
    var revertedAt: Date?
}

enum CoachSystemEvent: Codable, Equatable, Sendable {
    case mealSkip(MealSkipTimelineEvent)
    case movementAssessmentOverview(MovementAssessmentOverviewRef)
}

enum MealSkipRevertStatus: Equatable, Sendable {
    case available
    case alreadyReverted
    case supersededOrRecorded
}

/// 原子化管理饮食「没吃」标记与聊天时间线持久化事件卡（ADR 0159）。
@MainActor
enum MealCoverageEventService {
    @discardableResult
    static func markSkipped(
        day: Date,
        meal: MealType,
        in session: ConversationSession?,
        context: ModelContext,
        calendar: Calendar = .current,
        now: Date = .now
    ) throws -> CoachMessage? {
        let start = calendar.startOfDay(for: day)
        guard start <= now, MealCoverage.mainMeals.contains(meal) else { return nil }
        let token = UUID()
        do {
            try MealCoverageStore.setSkipped(
                true,
                meal: meal,
                day: start,
                skipToken: token,
                in: context,
                calendar: calendar,
                now: now,
                save: false
            )
            var eventMessage: CoachMessage?
            if let session {
                let message = CoachMessage(
                    date: now,
                    sessionID: session.id,
                    isFromCoach: true,
                    text: ""
                )
                message.systemEvent = .mealSkip(MealSkipTimelineEvent(
                    eventID: UUID(),
                    action: .markedSkipped,
                    businessDay: start,
                    mealType: meal,
                    targetSkipToken: token,
                    revertedAt: nil
                ))
                context.insert(message)
                session.updatedAt = max(session.updatedAt, now)
                eventMessage = message
            }
            try context.save()
            return eventMessage
        } catch {
            context.rollback()
            throw error
        }
    }

    static func revertStatus(
        for event: MealSkipTimelineEvent,
        in context: ModelContext,
        calendar: Calendar = .current
    ) -> MealSkipRevertStatus {
        guard event.action == .markedSkipped else { return .alreadyReverted }
        if event.revertedAt != nil {
            return .alreadyReverted
        }
        let start = calendar.startOfDay(for: event.businessDay)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let mealRaw = event.mealType.rawValue
        var mealDescriptor = FetchDescriptor<MealEntry>(
            predicate: #Predicate {
                $0.date >= start && $0.date < end && $0.mealTypeRaw == mealRaw
            }
        )
        mealDescriptor.fetchLimit = 1
        if (try? context.fetch(mealDescriptor))?.isEmpty == false {
            return .supersededOrRecorded
        }
        guard let entry = try? EnergyEvidenceStore.contextEntry(for: start, in: context, calendar: calendar),
              let skipped = try? MealCoverageStore.skipped(entry),
              skipped.contains(event.mealType),
              MealCoverageStore.activeSkipToken(for: event.mealType, in: entry) == event.targetSkipToken
        else {
            return .supersededOrRecorded
        }
        return .available
    }

    @discardableResult
    static func revertSkip(
        message: CoachMessage,
        in session: ConversationSession?,
        context: ModelContext,
        calendar: Calendar = .current,
        now: Date = .now
    ) throws -> Bool {
        guard case let .mealSkip(event)? = message.systemEvent,
              event.action == .markedSkipped,
              revertStatus(for: event, in: context, calendar: calendar) == .available
        else {
            return false
        }
        do {
            try MealCoverageStore.setSkipped(
                false,
                meal: event.mealType,
                day: event.businessDay,
                in: context,
                calendar: calendar,
                now: now,
                save: false
            )
            var updatedEvent = event
            updatedEvent.revertedAt = now
            message.systemEvent = .mealSkip(updatedEvent)

            let targetSessionID = session?.id ?? message.sessionID
            if let targetSessionID {
                let receipt = CoachMessage(
                    date: now,
                    sessionID: targetSessionID,
                    isFromCoach: true,
                    text: ""
                )
                receipt.systemEvent = .mealSkip(MealSkipTimelineEvent(
                    eventID: UUID(),
                    action: .revertedSkip,
                    businessDay: calendar.startOfDay(for: event.businessDay),
                    mealType: event.mealType,
                    targetSkipToken: event.targetSkipToken,
                    revertedAt: now
                ))
                context.insert(receipt)
                if let session {
                    session.updatedAt = max(session.updatedAt, now)
                }
            }
            try context.save()
            return true
        } catch {
            context.rollback()
            throw error
        }
    }
}
