@testable import Soma
import SwiftData
import XCTest

@MainActor
final class TrainingDayChoiceTests: XCTestCase {
    private let today = "2026-05-10"

    private func entry(_ day: String, _ type: String, next: [String] = []) -> TrainingDayEntry {
        TrainingDayEntry(day: day, content: .init(summary: "s", tags: [.init(key: "k", value: type)], primaryTag: type, nextCandidates: next))
    }

    private func choice(_ type: String, _ day: String, next: Bool = false, at second: Double = 0) -> TrainingDayChoice {
        TrainingDayChoice(type: type, day: day, isNext: next, writtenAt: Date(timeIntervalSince1970: second))
    }

    private func resolve(_ input: TrainingDayComparison.Inputs, fallback: String? = nil) -> [String?] {
        let result = TrainingDayComparison.resolve(input) { fallback }
        return [result.type, result.source.map { "\($0)" }]
    }

    func testPriority() {
        var input = TrainingDayComparison.Inputs(today: today, entries: [entry("2026-05-01", "推"), entry("2026-05-03", "拉"), entry("2026-05-05", "腿")])
        XCTAssertEqual(resolve(input), [nil, nil])
        XCTAssertEqual(TrainingDayComparison.resolve(input).options, ["腿", "拉", "推"])

        input.entries[2].content.nextCandidates = ["未知", "推"]
        XCTAssertEqual(resolve(input), ["推", "predicted"])
        input.scheduled = "拉"
        XCTAssertEqual(resolve(input), ["拉", "predicted"])
        XCTAssertEqual(resolve(input, fallback: "腿"), ["腿", "inferred"])
        input.inferred = "推"
        XCTAssertEqual(resolve(input, fallback: "腿"), ["推", "inferred"])
        input.choices = [choice("拉", today, at: 1), choice("腿", "2026-05-08", next: true, at: 2)]
        XCTAssertEqual(resolve(input), ["腿", "chosen"])
        input.entries.append(entry(today, "拉"))
        input.indexedAt = Date(timeIntervalSince1970: 3)
        XCTAssertEqual(resolve(input), ["拉", "indexed"])
        input.choices.append(choice("推", today, at: 4))
        XCTAssertEqual(resolve(input), ["推", "chosen"])

        XCTAssertEqual(resolve(.init(today: today, entries: [entry("2026-05-01", "全身")])), ["全身", "only"])
    }

    func testExpiry() {
        let dated = choice("推", today)
        XCTAssertTrue(dated.applies(on: today, lastTrained: nil))
        XCTAssertFalse(dated.applies(on: "2026-05-11", lastTrained: nil))

        let next = choice("推", today, next: true)
        XCTAssertFalse(next.applies(on: "2026-05-09", lastTrained: nil))
        XCTAssertTrue(next.applies(on: "2026-05-14", lastTrained: "2026-05-09"))
        XCTAssertFalse(next.applies(on: "2026-05-14", lastTrained: "2026-05-12"))
    }

    func testFallbackNeedsUniqueOverlap() {
        func profile(_ type: String, _ keys: [String]) -> TrainingTypeProfile {
            TrainingTypeProfile(type: type, days: [keys.map { .init(key: $0, name: $0, muscles: []) }])
        }
        let profiles = [profile("推", ["a", "b"]), profile("拉", ["b", "c"])]
        XCTAssertEqual(TrainingDayComparison.overlapping(["a", "b"], in: profiles), "推")
        XCTAssertNil(TrainingDayComparison.overlapping(["b"], in: profiles))
        XCTAssertNil(TrainingDayComparison.overlapping(["z"], in: profiles))
    }

    func testToolsShareAndPersistChoice() async throws {
        let store = try ToolHarness()
        let now = TrainingDayKey.key(.now)
        let push = try store.exercise("虚构推")
        let pull = try store.exercise("虚构拉")
        for (ago, exercise, type) in [(4, push, "推"), (2, pull, "拉")] {
            let date = Date.now.addingTimeInterval(Double(-ago) * 86400)
            try store.logWorkout(exercise, date: date)
            let index = TrainingDayIndex(dayKey: TrainingDayKey.key(date), status: .ready)
            index.content = TrainingDayContent(summary: "s", primaryTag: type).normalized()
            store.context.insert(index)
        }
        try store.context.save()
        func resolved() -> String? {
            TrainingDayStore.resolve(today: now, entries: TrainingDayStore.entries(in: store.context), in: store.context).type
        }

        XCTAssertEqual(try store.run(.showTrainingDay).code, "day_type_required")
        XCTAssertFalse(try store.run(.saveTrainingArrangement, ["day_type": "腿"]).ok)

        let workout: [String: Any] = try ["exercise_id": XCTUnwrap(push.businessID), "target_kind": "repetitions", "laterality": "none", "set_entries": ToolHarness.sets()]
        XCTAssertTrue(try store.run(.createWorkout, ["workouts": [workout], "day_type": "拉"]).ok)
        XCTAssertEqual(resolved(), "拉")

        let first = try store.run(.saveTrainingArrangement, ["day_type": "拉", "date_from": now])
        let second = try store.run(.saveTrainingArrangement, ["day_type": "推", "date_from": now])
        XCTAssertEqual(first.data?["arrangement_id"], second.data?["arrangement_id"])
        XCTAssertEqual(try store.run(.showTrainingDay).decodedData(TrainingDayCardPayload.self)?.dayType, "推")

        XCTAssertTrue(try store.run(.saveTrainingArrangement, ["day_type": "拉"]).ok)
        XCTAssertEqual(TrainingDayStore.choice(slot: nil, in: store.context)?.startDay, TrainingDayKey.offset(now, by: 1))

        let copy = try ToolHarness()
        try PersonalDataSnapshot.capture(from: store.context).replace(in: copy.context, mediaPathMapping: [:])
        XCTAssertEqual(TrainingDayStore.chosen(on: now, in: copy.context)?.dayType, "推")
        XCTAssertEqual(TrainingDayStore.inferred(on: now, in: copy.context), "拉")
        XCTAssertNotNil(TrainingDayStore.choice(slot: nil, in: copy.context))

        let generated = Date.now.addingTimeInterval(1)
        _ = try await TrainingDayIndexGenerator.generate(day: now, now: generated, in: store.context) { _, _ in
            #"{"summary":"s","nature":"regular","tags":[{"key":"k","value":"拉"}],"primary_tag":"拉"}"#
        }
        XCTAssertEqual(resolved(), "拉")
        try TrainingDayStore.choose("推", on: now, today: now, now: generated.addingTimeInterval(1), in: store.context)
        XCTAssertEqual(resolved(), "推")
        let index = try XCTUnwrap(TrainingDayStore.index(now, in: store.context))
        XCTAssertEqual(index.primaryTag, "拉")
        XCTAssertTrue(index.manualFields.isEmpty)

        XCTAssertTrue(try store.run(.saveTrainingArrangement, ["date_from": now, "cancel": true]).ok)
        XCTAssertNil(TrainingDayStore.chosen(on: now, in: store.context))
    }
}
