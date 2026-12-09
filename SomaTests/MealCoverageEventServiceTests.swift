import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class MealCoverageEventServiceTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    func testMarkSkippedAndSingleUseIdempotentRevert() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let session = ConversationSession(title: "今日教练", businessDate: today)
        context.insert(session)
        try context.save()

        let skipCard = try XCTUnwrap(MealCoverageEventService.markSkipped(
            day: today,
            meal: .lunch,
            in: session,
            context: context,
            calendar: calendar,
            now: now
        ))
        guard case let .mealSkip(skipEvent)? = skipCard.systemEvent else {
            return XCTFail("Expected mealSkip system event")
        }
        XCTAssertEqual(skipEvent.action, .markedSkipped)
        XCTAssertEqual(skipEvent.mealType, .lunch)
        XCTAssertEqual(
            MealCoverageEventService.revertStatus(for: skipEvent, in: context, calendar: calendar),
            .available
        )

        // Appending more chat messages does NOT disable reverting the earlier skip card.
        context.insert(CoachMessage(date: now.addingTimeInterval(10), sessionID: session.id, isFromCoach: false, text: "晚上练胸"))
        context.insert(CoachMessage(date: now.addingTimeInterval(11), sessionID: session.id, isFromCoach: true, text: "好的"))
        try context.save()

        // First revert succeeds and appends a revertedSkip receipt.
        let reverted = try MealCoverageEventService.revertSkip(
            message: skipCard,
            in: session,
            context: context,
            calendar: calendar,
            now: now.addingTimeInterval(20)
        )
        XCTAssertTrue(reverted)
        let entryAfterRevert = try EnergyEvidenceStore.contextEntry(for: today, in: context, calendar: calendar)
        XCTAssertFalse(try MealCoverageStore.skipped(entryAfterRevert).contains(.lunch))

        // Second tap on the same card is strictly idempotent with zero extra messages.
        let countAfterFirstRevert = try context.fetch(FetchDescriptor<CoachMessage>()).count
        let secondRevert = try MealCoverageEventService.revertSkip(
            message: skipCard,
            in: session,
            context: context,
            calendar: calendar,
            now: now.addingTimeInterval(25)
        )
        XCTAssertFalse(secondRevert)
        XCTAssertEqual(try context.fetch(FetchDescriptor<CoachMessage>()).count, countAfterFirstRevert)
    }

    func testStaleCardCannotRevertAfterRemarkOrRecordedMeal() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let session = ConversationSession(title: "今日教练", businessDate: today)
        context.insert(session)
        try context.save()

        let oldCard = try XCTUnwrap(MealCoverageEventService.markSkipped(
            day: today,
            meal: .dinner,
            in: session,
            context: context,
            calendar: calendar,
            now: now
        ))
        // Re-marking generates a new token, invalidating the old card.
        let newerCard = try XCTUnwrap(MealCoverageEventService.markSkipped(
            day: today,
            meal: .dinner,
            in: session,
            context: context,
            calendar: calendar,
            now: now.addingTimeInterval(5)
        ))
        guard case let .mealSkip(oldEvent)? = oldCard.systemEvent,
              case let .mealSkip(newEvent)? = newerCard.systemEvent
        else { return XCTFail("Expected mealSkip events") }

        XCTAssertEqual(
            MealCoverageEventService.revertStatus(for: oldEvent, in: context, calendar: calendar),
            .supersededOrRecorded
        )
        XCTAssertEqual(
            MealCoverageEventService.revertStatus(for: newEvent, in: context, calendar: calendar),
            .available
        )
        XCTAssertFalse(try MealCoverageEventService.revertSkip(
            message: oldCard,
            in: session,
            context: context,
            calendar: calendar,
            now: now.addingTimeInterval(10)
        ))

        // Recording an actual dinner invalidates the newer skip card too.
        context.insert(MealEntry(date: now.addingTimeInterval(15), mealType: .dinner, title: "牛肉饭", calories: 550))
        try context.save()
        XCTAssertEqual(
            MealCoverageEventService.revertStatus(for: newEvent, in: context, calendar: calendar),
            .supersededOrRecorded
        )
        XCTAssertFalse(try MealCoverageEventService.revertSkip(
            message: newerCard,
            in: session,
            context: context,
            calendar: calendar,
            now: now.addingTimeInterval(20)
        ))
    }
}
