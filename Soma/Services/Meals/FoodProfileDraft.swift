import Foundation
import SwiftData

struct FoodProfileDraftPayload: Codable, Equatable, Identifiable, Sendable {
    var canonicalName: String
    var variantSpec: String?
    var aliases: [String]
    var referenceAmount: Double
    var referenceUnit: FoodReferenceUnit
    var servingGrams: Double?
    var caloriesPerReference: Double?
    var proteinPerReference: Double?
    var carbsPerReference: Double?
    var fatPerReference: Double?
    var barcode: String?
    var notes: String
    var sourceImagePaths: [String]

    static let code = "food_profile_draft"

    var id: String {
        variantIdentityKey
    }

    var variantIdentityKey: String {
        FoodProfileNutritionScaler.variantKey(
            canonicalName: canonicalName,
            variantSpec: variantSpec,
            referenceAmount: referenceAmount,
            referenceUnit: referenceUnit
        )
    }

    var displayTitle: String {
        if let spec = variantSpec?.trimmingCharacters(in: .whitespacesAndNewlines), !spec.isEmpty {
            return "\(canonicalName) · \(spec)"
        }
        return canonicalName
    }

    var coverImagePath: String? {
        sourceImagePaths.first
    }

    var referenceSummary: String {
        let amount = referenceAmount.formatted(.number.precision(.fractionLength(0 ... 1)))
        var parts = ["每 \(amount) \(referenceUnit.displayName)"]
        if let calories = caloriesPerReference {
            parts.append("\(Int(calories.rounded())) kcal")
        }
        if let protein = proteinPerReference {
            parts.append("蛋白 \(protein.formatted(.number.precision(.fractionLength(0 ... 1))))g")
        }
        if let carbs = carbsPerReference {
            parts.append("碳水 \(carbs.formatted(.number.precision(.fractionLength(0 ... 1))))g")
        }
        if let fat = fatPerReference {
            parts.append("脂肪 \(fat.formatted(.number.precision(.fractionLength(0 ... 1))))g")
        }
        return parts.joined(separator: " · ")
    }

    var servingHint: String? {
        guard let servingGrams, servingGrams > 0, referenceUnit != .serving else { return nil }
        let unitLabel = referenceUnit == .milliliter ? "mL" : "g"
        return "单份约 \(servingGrams.formatted(.number.precision(.fractionLength(0 ... 1)))) \(unitLabel)"
    }

    func saveInput() -> FoodProfileStore.SaveInput {
        FoodProfileStore.SaveInput(
            canonicalName: canonicalName,
            variantSpec: variantSpec,
            aliases: aliases,
            referenceAmount: referenceAmount,
            referenceUnit: referenceUnit,
            servingGrams: servingGrams,
            caloriesPerReference: caloriesPerReference,
            proteinPerReference: proteinPerReference,
            carbsPerReference: carbsPerReference,
            fatPerReference: fatPerReference,
            barcode: barcode,
            notes: notes,
            sourceAttachments: sourceImagePaths.map {
                MediaAttachmentReference(kind: .image, path: $0)
            }
        )
    }

    static func from(_ result: AgentToolResult) -> Self? {
        guard result.ok, result.code == code, let data = result.data,
              let encoded = try? JSONEncoder().encode(data)
        else { return nil }
        return try? JSONDecoder().decode(Self.self, from: encoded)
    }

    static func from(items: [AgentTurnItem]) -> [Self] {
        var indexByKey: [String: Int] = [:]
        var drafts: [Self] = []
        for item in items where item.kind == .tool && item.status == .succeeded {
            guard let output = item.output,
                  let result = try? JSONDecoder().decode(AgentToolResult.self, from: Data(output.utf8)),
                  let payload = Self.from(result)
            else { continue }
            if let index = indexByKey[payload.variantIdentityKey] {
                drafts[index] = payload
            } else {
                indexByKey[payload.variantIdentityKey] = drafts.count
                drafts.append(payload)
            }
        }
        return drafts
    }
}

/// 校验并生成聊天流内的常吃标品推荐确认卡，不直接写入 `FoodProfile`。
@MainActor
enum FoodProfileDraftTool {
    static func propose(
        _ arguments: AgentToolArguments,
        source: TypedAgentToolSource,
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
            return .failure(
                "serving_grams 必须大于 0。",
                code: "invalid_argument",
                field: "serving_grams",
                expected: "positive number"
            )
        }

        let trimmedSpec = arguments.variantSpec?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSpec = trimmedSpec?.isEmpty == true ? nil : trimmedSpec
        let targetKey = FoodProfileNutritionScaler.variantKey(
            canonicalName: name,
            variantSpec: cleanSpec,
            referenceAmount: amount,
            referenceUnit: unit
        )
        let existingProfiles = (try? context.fetch(FetchDescriptor<FoodProfile>())) ?? []
        if let existing = existingProfiles.first(where: { $0.variantIdentityKey == targetKey }) {
            let profileID = existing.businessID.map(String.init) ?? "未知"
            return AgentToolResult(
                ok: true,
                code: "food_profile_exists",
                message: "常吃标品中已存在同规格档案「\(name)」（food_profile_id: \(profileID)）。"
                    + "补充单份容量或纠正营养请调用 update_food_profile，不要再生成确认卡。",
                data: .object([
                    "food_profile_id": existing.businessID.map { .number(Double($0)) } ?? .null,
                    "canonical_name": .string(existing.canonicalName),
                    "serving_grams": existing.servingGrams.map(AgentJSONValue.number) ?? .null
                ])
            )
        }

        let resolvedCalories: Double? = if let kcal = arguments.calories {
            Double(kcal)
        } else if let kj = arguments.kilojoules {
            FoodProfileNutritionScaler.kilocalories(fromKilojoules: kj)
        } else {
            nil
        }

        let imagePaths = resolveSourceImagePaths(
            source: source,
            sourceTurnID: arguments.sourceTurnID,
            sourceImageIndex: arguments.sourceImageIndex,
            in: context
        )
        let cleanAliases = Array(Set((arguments.aliases ?? []).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty })).sorted()
        let cleanBarcode = arguments.barcode?.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload = FoodProfileDraftPayload(
            canonicalName: name,
            variantSpec: cleanSpec,
            aliases: cleanAliases,
            referenceAmount: amount,
            referenceUnit: unit,
            servingGrams: arguments.servingGrams,
            caloriesPerReference: resolvedCalories,
            proteinPerReference: arguments.protein,
            carbsPerReference: arguments.carbs,
            fatPerReference: arguments.fat,
            barcode: cleanBarcode?.isEmpty == true ? nil : cleanBarcode,
            notes: arguments.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            sourceImagePaths: imagePaths
        )

        guard let encoded = try? JSONEncoder().encode(payload),
              let jsonValue = try? JSONDecoder().decode(AgentJSONValue.self, from: encoded)
        else {
            return .failure("标品推荐草稿编码失败。", code: "internal_error")
        }

        return AgentToolResult(
            ok: true,
            code: FoodProfileDraftPayload.code,
            message: "已生成常吃标品推荐卡「\(payload.displayTitle)」，等待用户点击确认存入。",
            data: jsonValue
        )
    }

    /// 优先按可选 `source_turn_id` 定位指定历史回合原图；未指定时先取当前回合图片，
    /// 若本轮是跨轮追问回答（无新图），自动回溯同一会话最近一条带图用户消息；
    /// 并按可选 1-based `source_image_index` 精确选取该标品对应的实拍图。
    static func resolveSourceImagePaths(
        source: TypedAgentToolSource,
        sourceTurnID: String? = nil,
        sourceImageIndex: Int?,
        in context: ModelContext
    ) -> [String] {
        var candidates: [String] = []

        if let rawTurnID = sourceTurnID?.trimmingCharacters(in: .whitespacesAndNewlines),
           let targetTurnID = UUID(uuidString: rawTurnID)
        {
            var turnDescriptor = FetchDescriptor<CoachMessage>(
                predicate: #Predicate { $0.turnID == targetTurnID && !$0.isFromCoach },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
            turnDescriptor.fetchLimit = 4
            let matched = (try? context.fetch(turnDescriptor)) ?? []
            for message in matched {
                let images = message.mediaAttachments.filter { $0.kind == .image }.map(\.path)
                if !images.isEmpty {
                    candidates = images
                    break
                }
            }
        }

        if candidates.isEmpty {
            candidates = ConversationRecorder.resolvedMediaAttachments(
                source.mediaAttachments,
                legacyKind: source.mediaKind,
                legacyPath: source.mediaPath
            ).filter { $0.kind == .image }.map(\.path)
        }

        if candidates.isEmpty, let sessionID = source.sessionID {
            var descriptor = FetchDescriptor<CoachMessage>(
                predicate: #Predicate { $0.sessionID == sessionID && !$0.isFromCoach },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
            descriptor.fetchLimit = 20
            let recentUserMessages = (try? context.fetch(descriptor)) ?? []
            for message in recentUserMessages {
                let images = message.mediaAttachments.filter { $0.kind == .image }.map(\.path)
                if !images.isEmpty {
                    candidates = images
                    break
                }
            }
        }

        guard !candidates.isEmpty else { return [] }
        if let index = sourceImageIndex, (1 ... candidates.count).contains(index) {
            return [candidates[index - 1]]
        }
        return [candidates[0]]
    }
}
