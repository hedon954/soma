import Foundation
import SwiftData

extension AgentContextPackBuilder {
    static func extraSections(dayEnd: Date, calendar: Calendar, in context: ModelContext) -> [AgentContextSection] {
        [
            .init(name: CoachMemoryStore.directoryName, body: CoachMemoryStore.directory(in: context)),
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
}
