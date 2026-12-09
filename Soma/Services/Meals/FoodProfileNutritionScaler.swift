import Foundation

struct FoodProfileNutritionReference: Equatable, Sendable {
    var referenceAmount: Double
    var referenceUnit: FoodReferenceUnit
    var servingGrams: Double?
    var caloriesPerReference: Double?
    var proteinPerReference: Double?
    var carbsPerReference: Double?
    var fatPerReference: Double?
}

struct ScaledFoodNutrition: Equatable, Sendable {
    var calories: Int?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
}

/// 标品营养确定性缩放、kJ 单次换算与变体唯一键计算（Quadrant 1）。
enum FoodProfileNutritionScaler {
    static let kilojoulesPerKilocalorie = 4.184

    /// kJ → kcal 仅在建档入库时换算一次，避免重复折算。
    static func kilocalories(fromKilojoules kilojoules: Double) -> Double {
        guard kilojoules >= 0, kilojoules.isFinite else { return 0 }
        return (kilojoules / kilojoulesPerKilocalorie * 10).rounded() / 10
    }

    /// 唯一辨识键：规范商品名 + 规格/口味 + 基准量 + 基准单位；不同规格或基准绝不自动合并。
    static func variantKey(
        canonicalName: String,
        variantSpec: String?,
        referenceAmount: Double,
        referenceUnit: FoodReferenceUnit
    ) -> String {
        let nameKey = normalizedToken(canonicalName)
        let specKey = normalizedToken(variantSpec ?? "")
        let amountKey = String(format: "%.3f", referenceAmount)
        return "\(nameKey)|\(specKey)|\(amountKey)|\(referenceUnit.rawValue)"
    }

    /// 按「实际用量 / 标签基准」确定性缩放；缺项保留 `nil`，单位不可换算时返回 `nil` 不猜测。
    static func scale(
        reference: FoodProfileNutritionReference,
        actualAmount: Double,
        actualUnit: FoodReferenceUnit
    ) -> ScaledFoodNutrition? {
        guard reference.referenceAmount > 0,
              actualAmount > 0,
              reference.referenceAmount.isFinite,
              actualAmount.isFinite
        else {
            return nil
        }

        let ratio: Double
        if actualUnit == reference.referenceUnit {
            ratio = actualAmount / reference.referenceAmount
        } else if actualUnit == .serving,
                  reference.referenceUnit == .gram || reference.referenceUnit == .milliliter,
                  let servingGrams = reference.servingGrams,
                  servingGrams > 0
        {
            ratio = (actualAmount * servingGrams) / reference.referenceAmount
        } else if reference.referenceUnit == .serving,
                  actualUnit == .gram || actualUnit == .milliliter,
                  let servingGrams = reference.servingGrams,
                  servingGrams > 0
        {
            ratio = (actualAmount / servingGrams) / reference.referenceAmount
        } else {
            return nil
        }

        return ScaledFoodNutrition(
            calories: reference.caloriesPerReference.map { Int(($0 * ratio).rounded()) },
            protein: reference.proteinPerReference.map { round1($0 * ratio) },
            carbs: reference.carbsPerReference.map { round1($0 * ratio) },
            fat: reference.fatPerReference.map { round1($0 * ratio) }
        )
    }

    private static func round1(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private static func normalizedToken(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
    }
}
