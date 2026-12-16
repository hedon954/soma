import Foundation
import SwiftData

enum FoodReferenceUnit: String, CaseIterable, Codable, Identifiable, Sendable {
    case gram = "g"
    case milliliter = "mL"
    case serving

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .gram: "g"
        case .milliliter: "mL"
        case .serving: "份"
        }
    }

    static func parse(_ raw: String) -> FoodReferenceUnit? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "g", "gram", "grams", "克":
            return .gram
        case "ml", "milliliter", "milliliters", "毫升":
            return .milliliter
        case "serving", "servings", "份", "杯", "瓶", "盒", "袋", "包", "罐", "个", "支":
            return .serving
        default:
            return nil
        }
    }
}

/// ADR 0160：带营养成分表的本地常吃标品档案。
/// 唯一键为 `(canonicalName, variantSpec, referenceAmount, referenceUnit)`，同名不同规格不自动合并；
/// 配图独立存放在本地 `MediaStore`，不与原 `MealEntry` 共享删除生命周期。
@Model
final class FoodProfile: BusinessIdentifiedModel {
    var id: UUID
    var businessID: Int64?
    var canonicalName: String
    var variantSpec: String?
    var aliasesData: Data
    var referenceAmount: Double
    var referenceUnitRaw: String
    var servingGrams: Double?
    var caloriesPerReference: Double?
    var proteinPerReference: Double?
    var carbsPerReference: Double?
    var fatPerReference: Double?
    var barcode: String?
    var coverImagePath: String?
    var mediaAttachmentsData: Data
    var notes: String
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        businessID: Int64? = nil,
        canonicalName: String,
        variantSpec: String? = nil,
        aliases: [String] = [],
        referenceAmount: Double = 100,
        referenceUnit: FoodReferenceUnit = .gram,
        servingGrams: Double? = nil,
        caloriesPerReference: Double? = nil,
        proteinPerReference: Double? = nil,
        carbsPerReference: Double? = nil,
        fatPerReference: Double? = nil,
        barcode: String? = nil,
        coverImagePath: String? = nil,
        mediaAttachments: [MediaAttachmentReference] = [],
        notes: String = "",
        updatedAt: Date = .now
    ) {
        self.id = id
        self.businessID = businessID
        self.canonicalName = canonicalName
        self.variantSpec = variantSpec
        aliasesData = (try? JSONEncoder().encode(aliases)) ?? Data()
        self.referenceAmount = referenceAmount
        referenceUnitRaw = referenceUnit.rawValue
        self.servingGrams = servingGrams
        self.caloriesPerReference = caloriesPerReference
        self.proteinPerReference = proteinPerReference
        self.carbsPerReference = carbsPerReference
        self.fatPerReference = fatPerReference
        self.barcode = barcode
        self.coverImagePath = coverImagePath
        mediaAttachmentsData = MediaAttachmentStorage.encode(mediaAttachments)
        self.notes = notes
        self.updatedAt = updatedAt
    }

    var referenceUnit: FoodReferenceUnit {
        get { FoodReferenceUnit(rawValue: referenceUnitRaw) ?? .gram }
        set { referenceUnitRaw = newValue.rawValue }
    }

    var aliases: [String] {
        get {
            guard !aliasesData.isEmpty else { return [] }
            return (try? JSONDecoder().decode([String].self, from: aliasesData)) ?? []
        }
        set {
            aliasesData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    var mediaAttachments: [MediaAttachmentReference] {
        get {
            MediaAttachmentStorage.decode(
                mediaAttachmentsData,
                legacyKind: coverImagePath == nil ? .none : .image,
                legacyPath: coverImagePath
            )
        }
        set {
            mediaAttachmentsData = MediaAttachmentStorage.encode(newValue)
            if let firstImage = newValue.first(where: { $0.kind == .image }) {
                coverImagePath = firstImage.path
            } else if newValue.isEmpty {
                coverImagePath = nil
            }
        }
    }

    var displayTitle: String {
        if let spec = variantSpec?.trimmingCharacters(in: .whitespacesAndNewlines), !spec.isEmpty {
            return "\(canonicalName) · \(spec)"
        }
        return canonicalName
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

    var nutritionReference: FoodProfileNutritionReference {
        FoodProfileNutritionReference(
            referenceAmount: referenceAmount,
            referenceUnit: referenceUnit,
            servingGrams: servingGrams,
            caloriesPerReference: caloriesPerReference,
            proteinPerReference: proteinPerReference,
            carbsPerReference: carbsPerReference,
            fatPerReference: fatPerReference
        )
    }

    var variantIdentityKey: String {
        FoodProfileNutritionScaler.variantKey(
            canonicalName: canonicalName,
            variantSpec: variantSpec,
            referenceAmount: referenceAmount,
            referenceUnit: referenceUnit
        )
    }
}
