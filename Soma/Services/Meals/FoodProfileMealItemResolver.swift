import Foundation

struct FoodProfileItemSnapshot: Equatable, Sendable {
    var canonicalName: String
    var reference: FoodProfileNutritionReference
}

enum FoodProfileItemResolutionError: Error, Equatable {
    case invalidAmount
    case invalidUnit
    /// 按份记录，但档案是 g/mL 基准且没有单份克重，无法换算。
    case amountRequired
    case unitNotConvertible
}

/// 把引用常吃标品的饮食菜品解析为带营养快照的 `MealItem`（ADR 0162）。
/// 未给用量按 1 份；营养只来自档案缩放，档案缺失的项保持 `nil`。
enum FoodProfileMealItemResolver {
    static func resolve(
        id: UUID = UUID(),
        amount: Double?,
        unit rawUnit: String?,
        profile: FoodProfileItemSnapshot
    ) -> Result<MealItem, FoodProfileItemResolutionError> {
        let actualAmount = amount ?? 1
        guard actualAmount > 0, actualAmount.isFinite else {
            return .failure(.invalidAmount)
        }
        let trimmedUnit = rawUnit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let unit: FoodReferenceUnit
        if trimmedUnit.isEmpty {
            unit = .serving
        } else if let parsed = FoodReferenceUnit.parse(trimmedUnit) {
            unit = parsed
        } else {
            return .failure(.invalidUnit)
        }

        let reference = profile.reference
        guard let scaled = FoodProfileNutritionScaler.scale(
            reference: reference,
            actualAmount: actualAmount,
            actualUnit: unit
        ) else {
            let servingNeedsSize = unit == .serving
                && reference.referenceUnit != .serving
                && reference.servingGrams == nil
            return .failure(servingNeedsSize ? .amountRequired : .unitNotConvertible)
        }

        return .success(MealItem(
            id: id,
            name: profile.canonicalName,
            portionDescription: portion(amount: actualAmount, unit: unit, rawUnit: trimmedUnit, reference: reference),
            calories: scaled.calories,
            protein: scaled.protein,
            carbs: scaled.carbs,
            fat: scaled.fat
        ))
    }

    private static func portion(
        amount: Double,
        unit: FoodReferenceUnit,
        rawUnit: String,
        reference: FoodProfileNutritionReference
    ) -> String {
        switch unit {
        case .gram, .milliliter:
            return "\(number(amount)) \(unit.displayName)"
        case .serving:
            let word = rawUnit.isEmpty || FoodReferenceUnit(rawValue: rawUnit) == .serving
                || rawUnit.lowercased().hasPrefix("serving") ? "份" : rawUnit
            let base = "\(number(amount)) \(word)"
            guard let servingGrams = reference.servingGrams else { return base }
            let sizeUnit = reference.referenceUnit == .milliliter ? "mL" : "g"
            return "\(base)，\(number(amount * servingGrams)) \(sizeUnit)"
        }
    }

    private static func number(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }
}
