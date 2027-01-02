import Foundation
import SwiftData

struct MealCardSnapshot: Codable, Equatable, Sendable {
    var recordID: Int64
    var mealTypeRaw: String
    var title: String
    var calories: Int?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var items: [MealItem]
    var glycemicSpeedRaw: String?
    var glycemicAssessment: String
    var recommendedEatingOrder: String
    var occurredAt: Date?

    var mealType: MealType {
        MealType(rawValue: mealTypeRaw) ?? .lunch
    }

    init(meal: MealEntry) {
        recordID = meal.businessID ?? 0
        mealTypeRaw = meal.mealType.rawValue
        title = meal.title
        calories = meal.calories
        protein = meal.protein
        carbs = meal.carbs
        fat = meal.fat
        items = meal.items
        glycemicSpeedRaw = meal.glycemicSpeedRaw
        glycemicAssessment = meal.glycemicAssessment
        recommendedEatingOrder = meal.recommendedEatingOrder
        occurredAt = meal.date
    }
}

@MainActor
enum MealCardSnapshotStore {
    static func capture(
        _ meal: MealEntry,
        turnID: UUID?,
        replacingExisting: Bool,
        in context: ModelContext
    ) {
        guard let turnID, let recordID = meal.businessID, recordID > 0 else { return }
        var descriptor = FetchDescriptor<CoachMessage>(
            predicate: #Predicate { $0.turnID == turnID && $0.isFromCoach }
        )
        descriptor.fetchLimit = 1
        guard let message = try? context.fetch(descriptor).first else { return }
        message.storeMealCardSnapshot(MealCardSnapshot(meal: meal), replacingExisting: replacingExisting)
    }

    static func capture(
        _ meal: MealEntry,
        on message: CoachMessage?,
        replacingExisting: Bool
    ) {
        guard let message else { return }
        message.storeMealCardSnapshot(MealCardSnapshot(meal: meal), replacingExisting: replacingExisting)
    }
}
