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

    /// 仅更新已存在的 `FoodProfile`（含从当前回合或同会话历史原图直接补绑/更换封面图），
    /// 禁止用此工具新建标品——新建必须经 `propose_food_profile` 由用户在卡片点击确认。
    static func updateFoodProfile(
        _ arguments: AgentToolArguments,
        source: TypedAgentToolSource,
        in context: ModelContext
    ) -> AgentToolResult {
        try? BusinessIDAllocator.assignMissingIDs(in: context)
        guard let targetID = arguments.foodProfileID, targetID > 0 else {
            return .failure(
                "update_food_profile 需要有效的 food_profile_id；新建标品请使用 propose_food_profile 生成确认卡。",
                code: "invalid_argument",
                field: "food_profile_id",
                expected: "existing positive Int64 food_profile_id"
            )
        }
        var descriptor = FetchDescriptor<FoodProfile>(
            predicate: #Predicate { $0.businessID == targetID }
        )
        descriptor.fetchLimit = 1
        guard let profile = try? context.fetch(descriptor).first else {
            return .failure("未找到指定常吃标品，请先用 search_food_profiles 查询。", code: "not_found")
        }

        if let failure = applyFoodProfileFieldUpdates(arguments, to: profile) {
            return failure
        }
        let updatedCover = applyFoodProfileCoverUpdateIfRequested(
            arguments,
            source: source,
            to: profile,
            in: context
        )

        profile.updatedAt = .now
        do {
            try context.save()
            let suffix = updatedCover ? "，并已更新封面配图" : ""
            return .success(
                "已更新常吃标品：\(profile.displayTitle)（\(profile.referenceSummary)）\(suffix)。",
                data: .object([
                    "food_profile_id": businessIDValue(profile.businessID),
                    "canonical_name": .string(profile.canonicalName),
                    "variant_spec": profile.variantSpec.map(AgentJSONValue.string) ?? .null,
                    "reference_amount": .number(profile.referenceAmount),
                    "reference_unit": .string(profile.referenceUnit.rawValue),
                    "calories": profile.caloriesPerReference.map(AgentJSONValue.number) ?? .null,
                    "has_cover_photo": .bool(profile.coverImagePath != nil),
                    "updated_cover": .bool(updatedCover)
                ])
            )
        } catch {
            context.rollback()
            return .failure("常吃标品未更新，请重试。", code: "save_failed")
        }
    }

    private static func applyFoodProfileFieldUpdates(
        _ arguments: AgentToolArguments,
        to profile: FoodProfile
    ) -> AgentToolResult? {
        if let name = arguments.canonicalName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            profile.canonicalName = name
        }
        if let rawSpec = arguments.variantSpec {
            let trimmed = rawSpec.trimmingCharacters(in: .whitespacesAndNewlines)
            profile.variantSpec = trimmed.isEmpty ? nil : trimmed
        }
        if let aliases = arguments.aliases {
            let cleaned = aliases.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            profile.aliases = Array(Set(profile.aliases + cleaned)).sorted()
        }
        if let amount = arguments.referenceAmount {
            guard amount > 0, amount.isFinite else {
                return .failure("reference_amount 必须大于 0。", code: "invalid_argument", field: "reference_amount")
            }
            profile.referenceAmount = amount
        }
        if let rawUnit = arguments.referenceUnit {
            guard let unit = FoodReferenceUnit.parse(rawUnit) else {
                return .failure("reference_unit 必须是 g、mL 或 serving。", code: "invalid_argument", field: "reference_unit")
            }
            profile.referenceUnit = unit
        }
        if let servingGrams = arguments.servingGrams {
            guard servingGrams > 0, servingGrams.isFinite else {
                return .failure("serving_grams 必须大于 0。", code: "invalid_argument", field: "serving_grams")
            }
            profile.servingGrams = servingGrams
        }
        applyFoodProfileNutritionUpdates(arguments, to: profile)
        return nil
    }

    private static func applyFoodProfileNutritionUpdates(
        _ arguments: AgentToolArguments,
        to profile: FoodProfile
    ) {
        if let kcal = arguments.calories {
            profile.caloriesPerReference = Double(kcal)
        } else if let kj = arguments.kilojoules {
            profile.caloriesPerReference = FoodProfileNutritionScaler.kilocalories(fromKilojoules: kj)
        }
        if let protein = arguments.protein {
            profile.proteinPerReference = protein
        }
        if let carbs = arguments.carbs {
            profile.carbsPerReference = carbs
        }
        if let fat = arguments.fat {
            profile.fatPerReference = fat
        }
        if let barcode = arguments.barcode?.trimmingCharacters(in: .whitespacesAndNewlines), !barcode.isEmpty {
            profile.barcode = barcode
        }
        if let note = arguments.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            profile.notes = note
        }
    }

    private static func applyFoodProfileCoverUpdateIfRequested(
        _ arguments: AgentToolArguments,
        source: TypedAgentToolSource,
        to profile: FoodProfile,
        in context: ModelContext
    ) -> Bool {
        let requestsPhotoUpdate = arguments.sourceTurnID != nil
            || arguments.sourceImageIndex != nil
            || source.mediaAttachments.contains { $0.kind == .image }
        guard requestsPhotoUpdate else { return false }
        let paths = FoodProfileDraftTool.resolveSourceImagePaths(
            source: source,
            sourceTurnID: arguments.sourceTurnID,
            sourceImageIndex: arguments.sourceImageIndex,
            in: context
        )
        guard !paths.isEmpty else { return false }
        let copy = FoodProfileStore.cloneImageAttachments(
            paths.map { MediaAttachmentReference(kind: .image, path: $0) }
        )
        guard let newCover = copy.coverPath else { return false }
        let oldPaths = Set(profile.mediaAttachments.map(\.path))
            .union(profile.coverImagePath.map { [$0] } ?? [])
        profile.mediaAttachments = copy.cloned
        profile.coverImagePath = newCover
        for oldPath in oldPaths where oldPath != newCover {
            MediaStore.removeStoredFile(at: oldPath)
        }
        return true
    }
}
