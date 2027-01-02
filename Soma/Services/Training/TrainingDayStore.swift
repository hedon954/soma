import CryptoKit
import Foundation
import SwiftData

@MainActor
enum TrainingDayStore {
    static func index(_ day: String, in context: ModelContext) -> TrainingDayIndex? {
        var descriptor = FetchDescriptor<TrainingDayIndex>(predicate: #Predicate { $0.dayKey == day })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    static func indexes(limit: Int = 400, in context: ModelContext) -> [TrainingDayIndex] {
        var descriptor = FetchDescriptor<TrainingDayIndex>(sortBy: [SortDescriptor(\.dayKey, order: .reverse)])
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    static func entries(in context: ModelContext) -> [TrainingDayEntry] {
        indexes(in: context).filter(\.hasContent).map { TrainingDayEntry(day: $0.dayKey, content: $0.content) }
    }

    static func workouts(from start: Date, to end: Date, in context: ModelContext) -> [WorkoutEntry] {
        let descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.externalSource == nil && $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date), SortDescriptor(\.businessID)]
        )
        return ((try? context.fetch(descriptor)) ?? []).filter { !$0.isDailyActivity }
    }

    static func workouts(on day: String, calendar: Calendar = .current, in context: ModelContext) -> [WorkoutEntry] {
        guard let start = TrainingDayKey.date(day, calendar: calendar),
              let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return workouts(from: start, to: end, in: context)
    }

    static func marks(since start: Date, calendar: Calendar = .current, in context: ModelContext) -> [UUID: TrainingDayReconciliation.Mark] {
        Dictionary(workouts(from: start, to: .distantFuture, in: context).map {
            ($0.id, .init(day: TrainingDayKey.key($0.date, calendar: calendar), fingerprint: fingerprint([$0])))
        }, uniquingKeysWith: { first, _ in first })
    }

    static func fingerprint(_ workouts: [WorkoutEntry]) -> String {
        let text = workouts.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }.map { workout in
            [workout.id.uuidString, "\(Int(workout.date.timeIntervalSince1970))", workout.exercise,
             WorkoutReceiptFormatter.text(workout.setEntries), "\(workout.durationMinutes ?? 0)", workout.notes].joined(separator: "|")
        }.joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func exerciseKeys(_ workouts: [WorkoutEntry]) -> Set<String> {
        Set(workouts.map { $0.exerciseID?.uuidString ?? $0.exercise })
    }

    // MARK: - 写入

    static func saveManual(_ content: TrainingDayContent, day: String, in context: ModelContext) throws {
        let target = index(day, in: context) ?? {
            let created = TrainingDayIndex(dayKey: day, status: .ready)
            created.inputFingerprint = fingerprint(workouts(on: day, in: context))
            context.insert(created)
            return created
        }()
        let next = content.normalized()
        target.manualFields.formUnion(next.changedFields(from: target.content))
        target.content = next
        try commit(context)
    }

    static func commit(_ context: ModelContext) throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    // MARK: - 安排

    static func arrangements(in context: ModelContext) -> [TrainingArrangement] {
        (try? context.fetch(FetchDescriptor<TrainingArrangement>(sortBy: [SortDescriptor(\.startDay, order: .reverse)]))) ?? []
    }

    /// 生效中和即将开始的安排。
    static func activeArrangements(on day: String, in context: ModelContext) -> [TrainingArrangement] {
        let horizon = TrainingDayKey.offset(day, by: 30)
        return arrangements(in: context).filter { $0.dayType == nil && $0.endDay >= day && $0.startDay <= horizon }.sorted { $0.startDay < $1.startDay }
    }

    @discardableResult
    static func insertArrangement(
        content: String, start: String, end: String, nature: TrainingDayNature?, turnID: UUID? = nil, in context: ModelContext
    ) throws -> TrainingArrangement {
        let item = TrainingArrangement(content: content, startDay: start, endDay: end, nature: nature, sourceTurnID: turnID)
        context.insert(item)
        try BusinessIDAllocator.assign(item, namespace: "training_arrangement", in: context)
        return item
    }

    static func delete(_ arrangement: TrainingArrangement, in context: ModelContext) throws {
        context.delete(arrangement)
        try commit(context)
    }

    // MARK: - 对照

    static func resolve(today: String, entries: [TrainingDayEntry], calendar: Calendar = .current, in context: ModelContext) -> TrainingDayResolution {
        guard !entries.isEmpty else { return TrainingDayResolution() }
        let workouts = workouts(on: today, calendar: calendar, in: context)
        var current = exerciseKeys(workouts)
        var program: String?
        var scheduled: String?
        if let session = activeGuidedSession(in: context) {
            current.formUnion(session.prescriptionSnapshot.map(\.exerciseID.uuidString))
            program = session.programID.flatMap { type(ofProgram: $0, entries: entries, calendar: calendar, in: context) }
        } else if current.isEmpty, let date = TrainingDayKey.date(today, calendar: calendar) {
            scheduled = dueProgram(on: date, calendar: calendar, in: context)
                .flatMap { type(ofProgram: $0, entries: entries, calendar: calendar, in: context) }
        } else {
            program = workouts.lazy.compactMap { $0.sourceWorkoutSessionID.flatMap { session($0, in: context)?.programID } }.first
                .flatMap { type(ofProgram: $0, entries: entries, calendar: calendar, in: context) }
        }
        let stored = arrangements(in: context)
        let input = TrainingDayComparison.Inputs(
            today: today, entries: entries,
            choices: stored.filter { $0.isInferred != true }.compactMap(\.choice),
            lastTrained: lastTrained(before: today, calendar: calendar, in: context),
            inferred: current.isEmpty ? nil : stored.first { $0.isInferred == true && $0.startDay == today }?.dayType,
            scheduled: scheduled,
            indexedAt: index(today, in: context)?.generatedAt
        )
        return TrainingDayComparison.resolve(input) {
            guard !current.isEmpty else { return nil }
            return program ?? TrainingDayComparison.overlapping(current, in: profiles(before: today, entries: entries, calendar: calendar, in: context))
        }
    }

    static func session(_ id: UUID, in context: ModelContext) -> WorkoutSession? {
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    private static func activeGuidedSession(in context: ModelContext) -> WorkoutSession? {
        var descriptor = FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 5
        return ((try? context.fetch(descriptor)) ?? []).first { [.active, .paused].contains($0.status) }
    }

    private static func type(ofProgram id: UUID, entries: [TrainingDayEntry], calendar: Calendar, in context: ModelContext) -> String? {
        let target: UUID? = id
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.programID == target }, sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 10
        for session in (try? context.fetch(descriptor)) ?? [] where session.status == .completed {
            let day = TrainingDayKey.key(session.startedAt, calendar: calendar)
            if let entry = entries.first(where: { $0.day == day }) {
                return entry.type
            }
        }
        return nil
    }

    private static func dueProgram(on date: Date, calendar: Calendar, in context: ModelContext) -> UUID? {
        let active = TrainingScheduleStatus.active.rawValue
        var descriptor = FetchDescriptor<TrainingSchedule>(
            predicate: #Predicate { $0.statusRaw == active }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let schedule = (try? context.fetch(descriptor))?.first,
              let days = try? TrainingContentCompiler.days(scheduleID: schedule.id, slots: schedule.slots, in: context, validating: false),
              !days.isEmpty else { return nil }
        let completions = (try? TrainingScheduleStore.facts(for: schedule, in: context, calendar: calendar))?.completions ?? []
        let resolution = TrainingScheduleResolver.resolve(
            anchor: schedule.anchorDate, slots: days.map(\.slot), today: date, closures: schedule.closures,
            completions: completions, reanchorRequired: schedule.reanchorRequired, calendar: calendar
        )
        if case let .due(programID, _, _) = resolution.attention {
            return programID
        }
        return nil
    }
}
