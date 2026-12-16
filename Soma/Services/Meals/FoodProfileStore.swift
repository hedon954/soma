import Foundation
import SwiftData

/// 管理本地常吃标品档案的 CRUD 与配图独立所有权（ADR 0160）。
@MainActor
enum FoodProfileStore {
    struct SaveInput {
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
        var sourceAttachments: [MediaAttachmentReference]
    }

    /// 将首次上传的实拍图复制为独立 `MediaStore` 文件，确保删餐/删会话不影响标品配图。
    static func cloneImageAttachments(
        _ attachments: [MediaAttachmentReference]
    ) -> (coverPath: String?, cloned: [MediaAttachmentReference]) {
        var cloned: [MediaAttachmentReference] = []
        for attachment in attachments where attachment.kind == .image {
            guard let sourceURL = MediaStore.url(at: attachment.path),
                  let data = try? Data(contentsOf: sourceURL),
                  let copiedPath = try? MediaStore.saveImage(data)
            else { continue }
            cloned.append(MediaAttachmentReference(kind: .image, path: copiedPath))
        }
        return (cloned.first?.path, cloned)
    }

    @discardableResult
    static func saveOrUpdate(
        _ input: SaveInput,
        in context: ModelContext,
        now: Date = .now
    ) throws -> (profile: FoodProfile, created: Bool) {
        let trimmedName = input.canonicalName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSpec = input.variantSpec?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSpec = trimmedSpec?.isEmpty == true ? nil : trimmedSpec
        let targetKey = FoodProfileNutritionScaler.variantKey(
            canonicalName: trimmedName,
            variantSpec: cleanSpec,
            referenceAmount: input.referenceAmount,
            referenceUnit: input.referenceUnit
        )

        let existingProfiles = (try? context.fetch(FetchDescriptor<FoodProfile>())) ?? []
        if let matched = existingProfiles.first(where: { $0.variantIdentityKey == targetKey }) {
            let mergedAliases = Array(Set(matched.aliases + input.aliases.map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty })).sorted()
            matched.aliases = mergedAliases
            matched.servingGrams = input.servingGrams ?? matched.servingGrams
            matched.caloriesPerReference = input.caloriesPerReference ?? matched.caloriesPerReference
            matched.proteinPerReference = input.proteinPerReference ?? matched.proteinPerReference
            matched.carbsPerReference = input.carbsPerReference ?? matched.carbsPerReference
            matched.fatPerReference = input.fatPerReference ?? matched.fatPerReference
            if let barcode = input.barcode?.trimmingCharacters(in: .whitespacesAndNewlines), !barcode.isEmpty {
                matched.barcode = barcode
            }
            if !input.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                matched.notes = input.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if matched.coverImagePath == nil, !input.sourceAttachments.isEmpty {
                let copy = cloneImageAttachments(input.sourceAttachments)
                if !copy.cloned.isEmpty {
                    matched.mediaAttachments = copy.cloned
                    matched.coverImagePath = copy.coverPath
                }
            }
            matched.updatedAt = now
            if matched.businessID == nil {
                try BusinessIDAllocator.assign(matched, namespace: "food_profile", in: context)
            }
            try context.save()
            return (matched, false)
        }

        let copy = cloneImageAttachments(input.sourceAttachments)
        let cleanAliases = Array(Set(input.aliases.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty })).sorted()
        let profile = FoodProfile(
            canonicalName: trimmedName,
            variantSpec: cleanSpec,
            aliases: cleanAliases,
            referenceAmount: input.referenceAmount,
            referenceUnit: input.referenceUnit,
            servingGrams: input.servingGrams,
            caloriesPerReference: input.caloriesPerReference,
            proteinPerReference: input.proteinPerReference,
            carbsPerReference: input.carbsPerReference,
            fatPerReference: input.fatPerReference,
            barcode: input.barcode?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
                ? nil
                : input.barcode?.trimmingCharacters(in: .whitespacesAndNewlines),
            coverImagePath: copy.coverPath,
            mediaAttachments: copy.cloned,
            notes: input.notes.trimmingCharacters(in: .whitespacesAndNewlines),
            updatedAt: now
        )
        context.insert(profile)
        try BusinessIDAllocator.assign(profile, namespace: "food_profile", in: context)
        try context.save()
        return (profile, true)
    }

    @discardableResult
    static func saveFromMeal(
        _ meal: MealEntry,
        in context: ModelContext,
        now: Date = .now
    ) throws -> (profile: FoodProfile, created: Bool) {
        try saveOrUpdate(
            SaveInput(
                canonicalName: meal.title,
                variantSpec: meal.items.count == 1 ? meal.items.first?.portionDescription : nil,
                aliases: [],
                referenceAmount: 1,
                referenceUnit: .serving,
                servingGrams: nil,
                caloriesPerReference: meal.calories.map(Double.init),
                proteinPerReference: meal.protein,
                carbsPerReference: meal.carbs,
                fatPerReference: meal.fat,
                barcode: nil,
                notes: meal.notes,
                sourceAttachments: meal.mediaAttachments
            ),
            in: context,
            now: now
        )
    }

    static func search(
        query: String,
        limit: Int = 10,
        in context: ModelContext
    ) -> [FoodProfile] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let descriptor = FetchDescriptor<FoodProfile>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        let all = (try? context.fetch(descriptor)) ?? []
        guard !trimmed.isEmpty else {
            return Array(all.prefix(limit))
        }
        let fields = all.map { profile in
            FoodProfileSearchFields(
                canonicalName: profile.canonicalName,
                variantSpec: profile.variantSpec,
                aliases: profile.aliases,
                barcode: profile.barcode,
                updatedAt: profile.updatedAt
            )
        }
        return FoodProfileSearchMatcher.rankedIndices(query: trimmed, candidates: fields)
            .prefix(limit)
            .map { all[$0] }
    }

    static func delete(_ profile: FoodProfile, in context: ModelContext) throws {
        var paths = Set(profile.mediaAttachments.map(\.path))
        if let cover = profile.coverImagePath {
            paths.insert(cover)
        }
        context.delete(profile)
        try context.save()
        for path in paths {
            MediaStore.removeStoredFile(at: path)
        }
    }
}
