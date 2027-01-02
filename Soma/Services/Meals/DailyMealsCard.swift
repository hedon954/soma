import Foundation
import SwiftData

struct DailyMealsCardPayload: Codable, Equatable, Sendable {
    static let code = "daily_meals_card"

    var date: String
    var recordIDs: [Int64]
    var totalCalories: Int?
    var caloriesComplete: Bool

    enum CodingKeys: String, CodingKey {
        case date
        case recordIDs = "record_ids"
        case totalCalories = "total_calories"
        case caloriesComplete = "calories_complete"
    }

    func rows(from snapshots: [MealCardSnapshot]) -> [MealCardSnapshot] {
        recordIDs.compactMap { id in snapshots.first { $0.recordID == id } }
            .sorted { ($0.occurredAt ?? .distantPast, $0.recordID) < ($1.occurredAt ?? .distantPast, $1.recordID) }
    }

    static func totals(_ rows: [MealCardSnapshot]) -> MealNutritionTotals {
        MealNutritionTotals.derive(from: rows.flatMap(\.itemsOrWholeMeal))
    }
}

extension MealCardSnapshot {
    var itemsOrWholeMeal: [MealItem] {
        items.isEmpty ? [MealItem(name: title, calories: calories, protein: protein, carbs: carbs, fat: fat)] : items
    }
}

@MainActor
extension ConversationRecorder {
    static func showDailyMeals(_ arguments: AgentToolArguments, source: TypedAgentToolSource, in context: ModelContext) -> AgentToolResult {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AgentTimestamp.timeZone
        var day = source.date
        if let raw = arguments.date {
            let formatter = ISO8601DateFormatter()
            formatter.timeZone = calendar.timeZone
            formatter.formatOptions = [.withFullDate]
            guard let parsed = formatter.date(from: raw) else {
                return .failure("date 必须是 yyyy-MM-dd。", code: "invalid_argument", field: "date")
            }
            day = parsed
        }
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let meals = (try? context.fetch(FetchDescriptor<MealEntry>(
            predicate: #Predicate { $0.date >= start && $0.date < end }, sortBy: [SortDescriptor(\.date)]
        ))) ?? []
        for meal in meals {
            MealCardSnapshotStore.capture(meal, turnID: source.turnID, replacingExisting: false, in: context)
        }
        try? context.save()

        let rows = meals.map(MealCardSnapshot.init(meal:)).sorted {
            ($0.occurredAt ?? start, $0.recordID) < ($1.occurredAt ?? start, $1.recordID)
        }
        let totals = DailyMealsCardPayload.totals(rows)
        let payload = DailyMealsCardPayload(
            date: AgentTimestamp.day(start), recordIDs: rows.map(\.recordID),
            totalCalories: totals.knownCalories, caloriesComplete: totals.caloriesIsComplete
        )
        let energy = totals.knownCalories.map { "，合计\(totals.caloriesIsComplete ? "" : "至少") \($0) kcal" } ?? ""
        let summary = rows.isEmpty ? "\(payload.date) 没有饮食记录" : "\(payload.date) 共 \(rows.count) 餐\(energy)"
        return .success("已向用户展示全天饮食卡：\(summary)。", code: DailyMealsCardPayload.code, data: .encoding(payload))
    }
}
