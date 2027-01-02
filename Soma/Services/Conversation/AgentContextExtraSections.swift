import Foundation
import SwiftData

extension AgentContextPackBuilder {
    static func extraSections(dayEnd: Date, calendar: Calendar, in context: ModelContext) -> [AgentContextSection] {
        [
            .init(name: CoachMemoryStore.directoryName, body: CoachMemoryStore.directory(in: context)),
            .init(name: "训练日索引", body: trainingDays(before: dayEnd, calendar: calendar, in: context)),
            .init(name: "常练动作", body: frequentExercises(before: dayEnd, calendar: calendar, in: context))
        ]
    }

    private static func frequentExercises(before end: Date, calendar: Calendar, in context: ModelContext) -> String {
        let start = calendar.date(byAdding: .day, value: -90, to: end) ?? end
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.externalSource == nil && $0.dailyActivityData == nil && $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1500
        var counts: [UUID: (count: Int, order: Int)] = [:]
        for (order, workout) in ((try? context.fetch(descriptor)) ?? []).enumerated() {
            guard let id = workout.exerciseID else { continue }
            counts[id, default: (0, order)].count += 1
        }
        guard !counts.isEmpty else { return "" }
        let rows = ExerciseLibraryStore.activeDefinitions(in: context)
            .compactMap { exercise -> (rank: (count: Int, order: Int), text: String)? in
                guard let rank = counts[exercise.id], let id = exercise.businessID else { return nil }
                return (rank, "\(exercise.canonicalName)(exercise_id: \(id))")
            }
            .sorted { $0.rank.count != $1.rank.count ? $0.rank.count > $1.rank.count : $0.rank.order < $1.rank.order }
            .map(\.text)
        guard !rows.isEmpty else { return "" }
        let fitted = AgentContextSelection.fit(Array(rows.prefix(40)), budget: 800)
        let omitted = rows.count - fitted.kept.count
        return "近 90 天练过的动作（按次数）：" + fitted.kept.joined(separator: "、")
            + (omitted > 0 ? "\n另有 \(omitted) 个未列出，可用 search_exercises 查询。" : "")
    }

    private static func trainingDays(before end: Date, calendar: Calendar, in context: ModelContext) -> String {
        let today = TrainingDayKey.key(end.addingTimeInterval(-1), calendar: calendar)
        let entries = TrainingDayStore.entries(in: context).filter { $0.day <= today }
        let rows = entries.prefix(10).map { "\($0.day) \($0.type)\($0.content.nature == .deload ? "（减载）" : "")" }
        let arrangements = TrainingDayStore.activeArrangements(on: today, in: context).prefix(3).map {
            "训练安排 arrangement_id=\($0.businessID ?? 0)：\($0.startDay) 至 \($0.endDay) \($0.content)"
        }
        let types = TrainingDayComparison.types(entries).filter { type in !entries.prefix(10).contains { $0.type == type } }
        return joined([
            block("最近训练日（日期 类型）：", rows, budget: 500, tool: "list_training_days"),
            types.isEmpty ? "" : "更早的其他类型：" + types.prefix(8).joined(separator: "、")
        ] + arrangements)
    }
}
