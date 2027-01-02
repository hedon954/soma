import Foundation
import SwiftData

extension TrainingDayStore {
    static func lastTrained(before day: String, calendar: Calendar = .current, in context: ModelContext) -> String? {
        guard let end = TrainingDayKey.date(day, calendar: calendar) else { return nil }
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.externalSource == nil && $0.dailyActivityData == nil && $0.date < end },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 5
        return (try? context.fetch(descriptor))?.first { !$0.isDailyActivity }.map { TrainingDayKey.key($0.date, calendar: calendar) }
    }

    /// 各类型最近几次的特征，按最近出现排序。
    static func profiles(before day: String, entries: [TrainingDayEntry], limit: Int = 8, calendar: Calendar = .current, in context: ModelContext) -> [TrainingTypeProfile] {
        let earlier = entries.filter { $0.day < day }.sorted { $0.day > $1.day }
        let samples = TrainingDayComparison.types(earlier).prefix(limit).map { type in
            (type, earlier.filter { $0.type == type }.prefix(TrainingTypeProfile.sampleDays).map(\.day))
        }
        guard let oldest = samples.flatMap(\.1).min(),
              let start = TrainingDayKey.date(oldest, calendar: calendar), let end = TrainingDayKey.date(day, calendar: calendar) else { return [] }
        let byDay = Dictionary(grouping: workouts(from: start, to: end, in: context)) { TrainingDayKey.key($0.date, calendar: calendar) }
        return samples.map { type, days in
            TrainingTypeProfile(type: type, days: days.map { sample in
                (byDay[sample] ?? []).map {
                    .init(key: $0.exerciseID?.uuidString ?? $0.exercise, name: $0.exercise, muscles: $0.exerciseDefinition?.primaryMuscles ?? [])
                }
            })
        }
    }

    // MARK: - 选择

    private static func choices(in context: ModelContext) -> [TrainingArrangement] {
        arrangements(in: context).filter { $0.dayType != nil && $0.isInferred != true }
    }

    /// 当天定下的类型。
    static func chosen(on day: String, calendar: Calendar = .current, in context: ModelContext) -> TrainingArrangement? {
        let stored = choices(in: context)
        guard !stored.isEmpty else { return nil }
        let last = lastTrained(before: day, calendar: calendar, in: context)
        return stored.filter { $0.choice?.applies(on: day, lastTrained: last) == true }.max { $0.createdAt < $1.createdAt }
    }

    static func inferred(on day: String, in context: ModelContext) -> String? {
        arrangements(in: context).first { $0.isInferred == true && $0.startDay == day }?.dayType
    }

    /// 今天及以后仍有效的选择。
    static func activeChoices(from today: String, calendar: Calendar = .current, in context: ModelContext) -> [TrainingArrangement] {
        let stored = choices(in: context)
        guard !stored.isEmpty else { return [] }
        let last = lastTrained(before: today, calendar: calendar, in: context) ?? ""
        return stored.filter { $0.isForNext ? last < $0.startDay : $0.startDay >= today }.sorted { $0.startDay < $1.startDay }
    }

    static func choice(slot day: String?, in context: ModelContext) -> TrainingArrangement? {
        choices(in: context).first { day == nil ? $0.isForNext : !$0.isForNext && $0.startDay == day }
    }

    /// `day` 为空表示下一次：今天练过就从明天算起。同一时段后写覆盖先写。
    @discardableResult
    static func choose(
        _ type: String, on day: String?, today: String, turnID: UUID? = nil, now: Date = .now,
        calendar: Calendar = .current, in context: ModelContext
    ) throws -> TrainingArrangement {
        var start = day ?? today
        if day == nil, !workouts(on: today, calendar: calendar, in: context).isEmpty {
            start = TrainingDayKey.offset(today, by: 1, calendar: calendar)
        }
        let item = try upsertChoice(choice(slot: day, in: context), type: type, start: start, end: day ?? "", turnID: turnID, now: now, in: context)
        try commit(context)
        return item
    }

    /// 不单独保存，随训练记录一起提交。
    static func infer(_ type: String, on day: String, turnID: UUID?, in context: ModelContext) throws {
        let stored = arrangements(in: context).filter { $0.isInferred == true }
        let existing = stored.first { $0.startDay == day }
        guard existing?.dayType != type else { return }
        let horizon = TrainingDayKey.offset(day, by: -30)
        for stale in stored where stale.startDay < horizon {
            context.delete(stale)
        }
        try upsertChoice(existing, type: type, start: day, end: day, turnID: turnID, now: .now, in: context).isInferred = true
    }

    private static func upsertChoice(
        _ existing: TrainingArrangement?, type: String, start: String, end: String, turnID: UUID?, now: Date, in context: ModelContext
    ) throws -> TrainingArrangement {
        let item = try existing ?? insertArrangement(content: "", start: start, end: end, nature: nil, turnID: turnID, in: context)
        item.content = "练\(type)"
        item.dayType = type
        item.startDay = start
        item.endDay = end
        item.sourceTurnID = turnID
        item.createdAt = now
        return item
    }
}
