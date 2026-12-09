import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class FoodProfileTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    func testNutritionScalerHandlesSameUnitCrossUnitKJAndPreservesMissingFields() {
        // Single kJ -> kcal conversion
        XCTAssertEqual(FoodProfileNutritionScaler.kilocalories(fromKilojoules: 418.4), 100.0)

        // Same-unit scaling (100 mL -> 480 mL) while fat stays nil
        let ref = FoodProfileNutritionReference(
            referenceAmount: 100,
            referenceUnit: .milliliter,
            servingGrams: 480,
            caloriesPerReference: 44,
            proteinPerReference: 0.8,
            carbsPerReference: 5.0,
            fatPerReference: nil
        )
        let scaled = FoodProfileNutritionScaler.scale(reference: ref, actualAmount: 480, actualUnit: .milliliter)
        XCTAssertEqual(scaled?.calories, 211)
        XCTAssertEqual(scaled?.protein, 3.8)
        XCTAssertEqual(scaled?.carbs, 24.0)
        XCTAssertNil(scaled?.fat)

        // Cross-unit serving -> mL via servingGrams
        let oneCup = FoodProfileNutritionScaler.scale(reference: ref, actualAmount: 1, actualUnit: .serving)
        XCTAssertEqual(oneCup, scaled)

        // Incompatible unit without conversion returns nil instead of guessing
        let incompatible = FoodProfileNutritionScaler.scale(reference: ref, actualAmount: 100, actualUnit: .gram)
        XCTAssertNil(incompatible)
    }

    func testSameNameDifferentVariantNeverAutoMerges() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let first = try FoodProfileStore.saveOrUpdate(
            FoodProfileStore.SaveInput(
                canonicalName: "生椰拿铁",
                variantSpec: "大杯480mL·不另外加糖",
                aliases: ["生椰"],
                referenceAmount: 480,
                referenceUnit: .milliliter,
                servingGrams: 480,
                caloriesPerReference: 210,
                proteinPerReference: 4,
                carbsPerReference: 24,
                fatPerReference: 10,
                barcode: nil,
                notes: "",
                sourceAttachments: []
            ),
            in: context
        )
        let second = try FoodProfileStore.saveOrUpdate(
            FoodProfileStore.SaveInput(
                canonicalName: "生椰拿铁",
                variantSpec: "大杯480mL·半糖",
                aliases: [],
                referenceAmount: 480,
                referenceUnit: .milliliter,
                servingGrams: 480,
                caloriesPerReference: 265,
                proteinPerReference: 4,
                carbsPerReference: 38,
                fatPerReference: 10,
                barcode: nil,
                notes: "",
                sourceAttachments: []
            ),
            in: context
        )

        XCTAssertTrue(first.created)
        XCTAssertTrue(second.created)
        XCTAssertNotEqual(first.profile.id, second.profile.id)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodProfile>()).count, 2)
    }

    func testCoverPhotoUsesIndependentCopyDecoupledFromSourceMeal() throws {
        let container = try makeContainer()
        let context = container.mainContext

        // Create a real stored image via MediaStore (tiny valid 1x1 PNG bytes).
        let pngData = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
            0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
            0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
            0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
            0x44, 0xAE, 0x42, 0x60, 0x82
        ])
        let mealPhotoPath = try MediaStore.saveImage(pngData)
        defer { MediaStore.removeStoredFile(at: mealPhotoPath) }

        let meal = MealEntry(
            mealType: .afternoonSnack,
            title: "无糖希腊酸奶",
            calories: 110,
            protein: 11,
            carbs: 6,
            fat: 4,
            mediaAttachments: [MediaAttachmentReference(kind: .image, path: mealPhotoPath)]
        )
        context.insert(meal)
        try context.save()

        let saved = try FoodProfileStore.saveFromMeal(meal, in: context)
        let coverPath = try XCTUnwrap(saved.profile.coverImagePath)
        XCTAssertNotEqual(coverPath, mealPhotoPath)
        XCTAssertNotNil(MediaStore.url(at: coverPath))

        // Deleting original meal photo must leave FoodProfile cover intact.
        MediaStore.removeStoredFile(at: mealPhotoPath)
        let coverURL = try XCTUnwrap(MediaStore.url(at: coverPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: coverURL.path))

        // Deleting FoodProfile removes its own cover file cleanly.
        try FoodProfileStore.delete(saved.profile, in: context)
        XCTAssertFalse(FileManager.default.fileExists(atPath: coverURL.path))
    }

    func testAgentFoodProfileToolsRoundTripWithKJConversion() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let saveResult = ConversationRecorder.saveFoodProfile(
            AgentToolArguments(
                protein: 3.6,
                carbs: 4.8,
                fat: 0.0,
                canonicalName: "脱脂纯牛奶",
                variantSpec: "250mL 盒装",
                aliases: ["脱脂奶"],
                referenceAmount: 100,
                referenceUnit: "mL",
                servingGrams: 250,
                kilojoules: 146.44
            ),
            mediaKind: .none,
            mediaPath: nil,
            mediaAttachments: [],
            in: context
        )
        XCTAssertTrue(saveResult.ok)

        let searchResult = ConversationRecorder.searchFoodProfiles(
            AgentToolArguments(query: "脱脂奶"),
            in: context
        )
        XCTAssertTrue(searchResult.ok)
        guard case let .object(root)? = searchResult.data,
              case let .array(items)? = root["items"],
              case let .object(first)? = items.first
        else {
            return XCTFail("Expected food profile search hit")
        }
        XCTAssertEqual(first["canonical_name"], .string("脱脂纯牛奶"))
        XCTAssertEqual(first["calories"], .number(35.0))
        XCTAssertEqual(first["reference_unit"], .string("mL"))
    }
}
