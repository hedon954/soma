import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class TrainingDayIndexTests: XCTestCase {
    private func entry(_ day: Int, _ type: String, _ nature: TrainingDayNature = .regular, next: [String] = []) -> TrainingDayEntry {
        TrainingDayEntry(day: String(format: "2026-05-%02d", day),
                         content: .init(summary: "s", nature: nature, tags: [.init(key: "k", value: type)], primaryTag: type, nextCandidates: next))
    }

    private func output(_ type: String = "推", _ nature: String = "regular") -> String {
        #"{"summary":"自动摘要","nature":"\#(nature)","tags":[{"key":"分化","value":"\#(type)"}],"primary_tag":"\#(type)","next_candidates":["拉"]}"#
    }

    private func seed(_ store: ToolHarness, daysAgo: Int, _ name: String = "虚构推") throws -> String {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: .now))!.addingTimeInterval(36000)
        try store.logWorkout(store.exercise(name), date: date)
        return TrainingDayKey.key(date)
    }

    private func index(_ day: String, _ type: String, _ nature: TrainingDayNature = .regular, in store: ToolHarness) throws {
        let index = TrainingDayIndex(dayKey: day, status: .ready)
        index.content = TrainingDayContent(summary: "s", nature: nature, primaryTag: type).normalized()
        index.inputFingerprint = TrainingDayStore.fingerprint(TrainingDayStore.workouts(on: day, in: store.context))
        store.context.insert(index)
        try store.context.save()
    }

    func testSelectionSkipsDeloads() {
        let entries = [entry(1, "推"), entry(5, "推", .deload), entry(8, "推", .deload), entry(9, "拉", .deload), entry(10, "推")]
        let picked = TrainingDayComparison.select("推", before: "2026-05-10", in: entries)
        XCTAssertEqual(picked.entry?.day, "2026-05-01")
        XCTAssertEqual(picked.skippedDeloads.map(\.day), ["2026-05-08", "2026-05-05"])
        let only = TrainingDayComparison.select("拉", before: "2026-05-10", in: entries)
        XCTAssertTrue(only.onlyDeloads)
        XCTAssertEqual(only.entry?.day, "2026-05-09")
        XCTAssertNil(TrainingDayComparison.select("腿", before: "2026-05-10", in: entries).entry)
    }

    func testCandidateOrdering() {
        let entries = [entry(1, "推"), entry(3, "拉"), entry(5, "腿", next: ["推", "未知"])]
        let sets = ["2026-05-01": Set(["a"]), "2026-05-03": ["b", "c"], "2026-05-05": ["d"]]
        func pick(_ entries: [TrainingDayEntry], _ current: Set<String> = [], scheduled: String? = nil) -> [String] {
            TrainingDayComparison.candidates(entries: entries, today: "2026-05-07", current: current, exercises: { sets[$0] ?? [] }, scheduled: scheduled)
        }
        XCTAssertEqual(pick(entries), ["推", "腿", "拉"])
        XCTAssertEqual(pick(entries, scheduled: "拉"), ["拉", "推", "腿"])
        XCTAssertEqual(pick(entries, ["c"]), ["拉", "腿", "推"])
        XCTAssertEqual(pick(entries + [entry(7, "拉")], ["a"]).first, "拉")
    }

    func testReconciliationCoversMovesAndSparesPreLaunchHistory() {
        let moved = UUID()
        let removed = UUID()
        let old = [moved: TrainingDayReconciliation.Mark(day: "2026-05-01", fingerprint: "1"), removed: .init(day: "2026-05-02", fingerprint: "1")]
        let new = [moved: TrainingDayReconciliation.Mark(day: "2026-05-03", fingerprint: "2")]
        XCTAssertEqual(TrainingDayReconciliation.affectedDays(old: old, new: new), ["2026-05-01", "2026-05-02", "2026-05-03"])
        XCTAssertEqual(TrainingDayReconciliation.startupDays(marks: old, indexed: [], since: "2026-05-02"), ["2026-05-02"])
    }

    func testStaleResultIsDroppedAndManualFieldsSurvive() async throws {
        let store = try ToolHarness()
        let day = try seed(store, daysAgo: 1)
        let stale = try await TrainingDayIndexGenerator.generate(day: day, in: store.context) { _, _ in
            _ = try self.seed(store, daysAgo: 1, "虚构拉")
            return self.output()
        }
        XCTAssertEqual(stale, .stale)
        XCTAssertNil(TrainingDayStore.index(day, in: store.context))

        _ = try await TrainingDayIndexGenerator.generate(day: day, in: store.context) { _, _ in self.output() }
        let index = try XCTUnwrap(TrainingDayStore.index(day, in: store.context))
        var edited = index.content
        edited.nature = .deload
        try TrainingDayStore.saveManual(edited, day: day, in: store.context)
        _ = try await TrainingDayIndexGenerator.generate(day: day, in: store.context) { _, _ in self.output("上肢") }
        XCTAssertEqual(index.content.nature, .deload)
        XCTAssertEqual(index.primaryTag, "上肢")
        _ = try await TrainingDayIndexGenerator.generate(day: day, overwrite: true, in: store.context) { _, _ in self.output() }
        XCTAssertEqual(index.content.nature, .regular)
        XCTAssertTrue(index.manualFields.isEmpty)
    }

    func testSchedulerBackfillsInOrderRetriesAndCleansUp() async throws {
        let store = try ToolHarness()
        let older = try seed(store, daysAgo: 5)
        let newer = try seed(store, daysAgo: 3)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "index.\(UUID())"))
        let scheduler = TrainingDayIndexScheduler(defaults: defaults, quietPeriod: 0, retryDelay: 0)
        var calls: [String] = []
        var fails = false
        scheduler.bind(context: store.context) { _, user in
            calls.append(user.contains("# 训练日 \(older)") ? older : newer)
            if fails {
                return "无效"
            }
            return self.output()
        }
        await scheduler.waitUntilIdle()
        XCTAssertTrue(calls.isEmpty)
        XCTAssertTrue(scheduler.offersBackfill)

        scheduler.startBackfill()
        await scheduler.waitUntilIdle()
        XCTAssertEqual(calls, [older, newer])

        fails = true
        _ = try seed(store, daysAgo: 3, "虚构拉")
        scheduler.reconcileChanges()
        await scheduler.waitUntilIdle()
        XCTAssertEqual(calls.count, 5)
        let kept = try XCTUnwrap(TrainingDayStore.index(newer, in: store.context))
        XCTAssertEqual(kept.status, .failed)
        XCTAssertEqual(kept.primaryTag, "推")

        for workout in TrainingDayStore.workouts(on: older, in: store.context) {
            store.context.delete(workout)
        }
        try store.context.save()
        scheduler.reconcileChanges()
        XCTAssertNil(TrainingDayStore.index(older, in: store.context))
    }

    func testToolsUseSharedSelectionAndExcludeImportedWorkouts() throws {
        let store = try ToolHarness()
        let regular = try seed(store, daysAgo: 6)
        let deload = try seed(store, daysAgo: 2)
        try index(regular, "推", in: store)
        try index(deload, "推", .deload, in: store)
        let imported = try WorkoutEntry(date: XCTUnwrap(TrainingDayKey.date(regular)), exercise: "导入", externalSource: "health")
        store.context.insert(imported)

        let card = try XCTUnwrap(store.run(.showTrainingDay, ["day_type": "推"]).decodedData(TrainingDayCardPayload.self))
        XCTAssertEqual(card.date, regular)
        XCTAssertEqual(card.skippedDeloadDates, [deload])
        XCTAssertEqual(card.exercises.count, 1)
        XCTAssertEqual(try store.run(.listTrainingDays, ["nature": "deload"]).data?["items"]?.arrayValue.count, 1)
        let detailed = try store.run(.listTrainingDays, ["include_sets": true]).data?["items"]?.arrayValue ?? []
        XCTAssertEqual(detailed.map { $0["exercises"]?.arrayValue.count }, [1, 1])

        let saved = try store.run(.saveTrainingArrangement, ["content": "减载周", "date_from": "2026-05-04", "date_to": "2026-05-10", "nature": "deload"])
        let id = try XCTUnwrap(saved.data?["arrangement_id"]?.intValue)
        XCTAssertEqual(TrainingDayStore.activeArrangements(on: "2026-05-01", in: store.context).count, 1)

        let copy = try ToolHarness()
        try PersonalDataSnapshot.capture(from: store.context).replace(in: copy.context, mediaPathMapping: [:])
        XCTAssertEqual(TrainingDayStore.entries(in: copy.context).count, 2)
        XCTAssertTrue(try copy.run(.saveTrainingArrangement, ["arrangement_id": id, "cancel": true]).ok)
        XCTAssertTrue(try copy.all(TrainingArrangement.self).isEmpty)
    }
}
