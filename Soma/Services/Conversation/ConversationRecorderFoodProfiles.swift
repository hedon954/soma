import Foundation
import SwiftData

@MainActor
extension ConversationRecorder {
    static func searchFoodProfiles(
        _ arguments: AgentToolArguments,
        in context: ModelContext
    ) -> AgentToolResult {
        try? BusinessIDAllocator.assignMissingIDs(in: context)
        let query = arguments.query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !query.isEmpty else {
            return .failure(
                "query 不能为空。",
                code: "invalid_argument",
                field: "query",
                expected: "non-empty food name or keyword"
            )
        }
        let limit = min(max(arguments.limit ?? 10, 1), 20)
        let matches = FoodProfileStore.search(query: query, limit: limit, in: context)
        let items: [AgentJSONValue] = matches.map { profile in
            .object([
                "food_profile_id": businessIDValue(profile.businessID),
                "canonical_name": .string(profile.canonicalName),
                "variant_spec": profile.variantSpec.map(AgentJSONValue.string) ?? .null,
                "aliases": .array(profile.aliases.map(AgentJSONValue.string)),
                "reference_amount": .number(profile.referenceAmount),
                "reference_unit": .string(profile.referenceUnit.rawValue),
                "serving_grams": profile.servingGrams.map(AgentJSONValue.number) ?? .null,
                "calories": profile.caloriesPerReference.map(AgentJSONValue.number) ?? .null,
                "protein": profile.proteinPerReference.map(AgentJSONValue.number) ?? .null,
                "carbs": profile.carbsPerReference.map(AgentJSONValue.number) ?? .null,
                "fat": profile.fatPerReference.map(AgentJSONValue.number) ?? .null,
                "has_cover_photo": .bool(profile.coverImagePath != nil)
            ])
        }
        return .success(
            items.isEmpty ? "没有匹配的常吃标品。" : "找到 \(items.count) 个常吃标品。",
            data: .object(["items": .array(items)])
        )
    }

    static func saveFoodProfile(
        _ arguments: AgentToolArguments,
        mediaKind: MediaKind,
        mediaPath: String?,
        mediaAttachments: [MediaAttachmentReference],
        in context: ModelContext
    ) -> AgentToolResult {
        guard let name = arguments.canonicalName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty
        else {
            return .failure(
                "canonical_name 不能为空。",
                code: "invalid_argument",
                field: "canonical_name",
                expected: "non-empty product name"
            )
        }
        guard let amount = arguments.referenceAmount, amount > 0, amount.isFinite else {
            return .failure(
                "reference_amount 必须大于 0。",
                code: "invalid_argument",
                field: "reference_amount",
                expected: "positive number"
            )
        }
        guard let rawUnit = arguments.referenceUnit,
              let unit = FoodReferenceUnit.parse(rawUnit)
        else {
            return .failure(
                "reference_unit 必须是 g、mL 或 serving。",
                code: "invalid_argument",
                field: "reference_unit",
                expected: "g | mL | serving"
            )
        }
        if let servingGrams = arguments.servingGrams, servingGrams <= 0 {
            return .failure("serving_grams 必须大于 0。", code: "invalid_argument", field: "serving_grams")
        }

        let resolvedCalories: Double? = if let kcal = arguments.calories {
            Double(kcal)
        } else if let kj = arguments.kilojoules {
            FoodProfileNutritionScaler.kilocalories(fromKilojoules: kj)
        } else {
            nil
        }

        let resolvedMedia = resolvedMediaAttachments(
            mediaAttachments,
            legacyKind: mediaKind,
            legacyPath: mediaPath
        )

        do {
            let result = try FoodProfileStore.saveOrUpdate(
                FoodProfileStore.SaveInput(
                    canonicalName: name,
                    variantSpec: arguments.variantSpec,
                    aliases: arguments.aliases ?? [],
                    referenceAmount: amount,
                    referenceUnit: unit,
                    servingGrams: arguments.servingGrams,
                    caloriesPerReference: resolvedCalories,
                    proteinPerReference: arguments.protein,
                    carbsPerReference: arguments.carbs,
                    fatPerReference: arguments.fat,
                    barcode: arguments.barcode,
                    notes: arguments.note ?? "",
                    sourceAttachments: resolvedMedia
                ),
                in: context
            )
            let profile = result.profile
            let actionText = result.created ? "已沉淀常吃标品" : "已更新同规格标品"
            return .success(
                "\(actionText)：\(profile.displayTitle)（\(profile.referenceSummary)）。",
                data: .object([
                    "food_profile_id": businessIDValue(profile.businessID),
                    "canonical_name": .string(profile.canonicalName),
                    "variant_spec": profile.variantSpec.map(AgentJSONValue.string) ?? .null,
                    "reference_amount": .number(profile.referenceAmount),
                    "reference_unit": .string(profile.referenceUnit.rawValue),
                    "calories": profile.caloriesPerReference.map(AgentJSONValue.number) ?? .null,
                    "has_cover_photo": .bool(profile.coverImagePath != nil),
                    "created": .bool(result.created)
                ])
            )
        } catch {
            return .failure("常吃标品未保存，请重试。", code: "save_failed")
        }
    }
}
