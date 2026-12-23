import Foundation
import SwiftData

enum MealItemResolution {
    case items([MealItem])
    case failure(AgentToolResult)
}

@MainActor
extension ConversationRecorder {
    /// `create_meal` / `update_meal` 共用：引用 `food_profile_id` 的菜品由本机按档案缩放（ADR 0162），
    /// 其余菜品沿用模型给出的值。
    static func resolveMealItems(
        _ inputs: [AgentMealItemInput],
        in context: ModelContext
    ) -> MealItemResolution {
        var items: [MealItem] = []
        for input in inputs {
            guard let profileID = input.foodProfileID else {
                items.append(input.model)
                continue
            }
            var descriptor = FetchDescriptor<FoodProfile>(
                predicate: #Predicate { $0.businessID == profileID }
            )
            descriptor.fetchLimit = 1
            guard let profile = try? context.fetch(descriptor).first else {
                return .failure(.failure(
                    "没有找到 food_profile_id=\(profileID) 的常吃标品，请先用 search_food_profiles 查询。",
                    code: "not_found",
                    field: "items.food_profile_id"
                ))
            }
            let snapshot = FoodProfileItemSnapshot(
                canonicalName: profile.canonicalName,
                reference: profile.nutritionReference
            )
            let itemID = input.id.flatMap(UUID.init(uuidString:)) ?? UUID()
            switch FoodProfileMealItemResolver.resolve(
                id: itemID,
                amount: input.amount,
                unit: input.unit,
                profile: snapshot
            ) {
            case let .success(item):
                items.append(item)
            case let .failure(error):
                return .failure(failure(for: error, profile: profile))
            }
        }
        let inRange = items.allSatisfy { item in
            !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && item.calories.map { (0 ... 10000).contains($0) } ?? true
                && [item.protein, item.carbs, item.fat]
                .compactMap { $0 }
                .allSatisfy { (0 ... 1000).contains($0) }
        }
        guard inRange else {
            return .failure(.failure("items 包含空名称或超出范围的营养值。"))
        }
        if let missing = items.first(where: { $0.calories == nil }) {
            return .failure(.failure(
                "「\(missing.name)」缺少大卡，请填写数字或 0。",
                code: "invalid_argument",
                field: "items.calories",
                expected: "integer kilocalories, 0 allowed"
            ))
        }
        return .items(items)
    }

    /// `update_meal` 传了 items 时整表替换并重算总量；返回非空即校验失败，记录未改动。
    static func applyMealItems(
        _ inputs: [AgentMealItemInput]?,
        to entry: MealEntry,
        in context: ModelContext
    ) -> AgentToolResult? {
        guard let inputs else { return nil }
        switch resolveMealItems(inputs, in: context) {
        case let .items(items):
            entry.replaceItemsAndDeriveTotals(items)
            return nil
        case let .failure(result):
            return result
        }
    }

    private static func failure(
        for error: FoodProfileItemResolutionError,
        profile: FoodProfile
    ) -> AgentToolResult {
        switch error {
        case .invalidAmount:
            .failure("标品用量必须大于 0。", code: "invalid_argument", field: "items.amount")
        case .invalidUnit:
            .failure(
                "标品用量单位无法识别。",
                code: "invalid_argument",
                field: "items.unit",
                expected: "g、mL、serving 或份、杯、瓶、盒、袋、包、罐、个、支"
            )
        case .amountRequired:
            .failure(
                "「\(profile.displayTitle)」档案是\(profile.referenceSummary)，没有单份克重，按份无法换算；请询问用户的克数或毫升数。",
                code: "amount_required",
                field: "items.amount"
            )
        case .unitNotConvertible:
            .failure(
                "「\(profile.displayTitle)」档案基准是\(profile.referenceUnit.displayName)，与所给单位无法换算。",
                code: "unit_not_convertible",
                field: "items.unit"
            )
        }
    }
}
