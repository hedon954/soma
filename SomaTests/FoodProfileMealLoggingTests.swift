import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class FoodProfileMealLoggingTests: XCTestCase {
    private let nuts = FoodProfileItemSnapshot(
        canonicalName: "每日坚果",
        reference: FoodProfileNutritionReference(
            referenceAmount: 100,
            referenceUnit: .gram,
            servingGrams: 25,
            caloriesPerReference: 606,
            proteinPerReference: 11.2,
            carbsPerReference: 28.4,
            fatPerReference: 50.4
        )
    )
    private let yogurtCup = FoodProfileItemSnapshot(
        canonicalName: "希腊酸奶风味发酵乳",
        reference: FoodProfileNutritionReference(
            referenceAmount: 1,
            referenceUnit: .serving,
            servingGrams: 100,
            caloriesPerReference: 57,
            proteinPerReference: 10,
            carbsPerReference: 4,
            fatPerReference: nil
        )
    )

    func testMissingAmountDefaultsToOneServing() throws {
        let item = try FoodProfileMealItemResolver.resolve(amount: nil, unit: nil, profile: nuts).get()

        XCTAssertEqual(item.name, "每日坚果")
        XCTAssertEqual(item.portionDescription, "1 份，25 g")
        XCTAssertEqual(item.calories, 152)
        XCTAssertEqual(item.protein, 2.8)
        XCTAssertEqual(item.carbs, 7.1)
        XCTAssertEqual(item.fat, 12.6)
    }

    func testMeasureWordIsKeptAndMissingNutritionStaysNil() throws {
        let item = try FoodProfileMealItemResolver.resolve(amount: 2, unit: "杯", profile: yogurtCup).get()

        XCTAssertEqual(item.portionDescription, "2 杯，200 g")
        XCTAssertEqual(item.calories, 114)
        XCTAssertEqual(item.protein, 20)
        XCTAssertNil(item.fat)
    }

    func testGramAmountScalesAgainstReference() throws {
        let item = try FoodProfileMealItemResolver.resolve(amount: 50, unit: "g", profile: nuts).get()

        XCTAssertEqual(item.portionDescription, "50 g")
        XCTAssertEqual(item.calories, 303)
    }

    func testServingWithoutServingSizeRequiresAmount() {
        var perHundredGrams = nuts
        perHundredGrams.reference.servingGrams = nil

        XCTAssertEqual(
            FoodProfileMealItemResolver.resolve(amount: nil, unit: nil, profile: perHundredGrams),
            .failure(.amountRequired)
        )
    }

    func testIncompatibleUnitsAndInvalidInputsAreRejected() {
        XCTAssertEqual(
            FoodProfileMealItemResolver.resolve(amount: 200, unit: "mL", profile: nuts),
            .failure(.unitNotConvertible)
        )
        XCTAssertEqual(
            FoodProfileMealItemResolver.resolve(amount: 0, unit: nil, profile: nuts),
            .failure(.invalidAmount)
        )
        XCTAssertEqual(
            FoodProfileMealItemResolver.resolve(amount: 1, unit: "斤", profile: nuts),
            .failure(.invalidUnit)
        )
    }

    func testCreateMealWithProfileItemsWritesOneRecordFromProfileNutrition() throws {
        let context = try makeContext()
        let nutsID = try saveProfile(nuts, in: context)
        let yogurtID = try saveProfile(yogurtCup, in: context)

        let result = ConversationRecorder.recordMeal(
            AgentToolArguments(
                mealType: "加餐",
                title: "每日坚果 + 希腊酸奶",
                items: [
                    AgentMealItemInput(name: "坚果", calories: 999, foodProfileID: nutsID),
                    AgentMealItemInput(name: "酸奶", foodProfileID: yogurtID, amount: 1, unit: "杯")
                ]
            ),
            sourceText: "每日坚果 + 希腊酸奶",
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )

        XCTAssertTrue(result.ok)
        let meals = try context.fetch(FetchDescriptor<MealEntry>())
        XCTAssertEqual(meals.count, 1)
        XCTAssertEqual(meals.first?.items.map(\.name), ["每日坚果", "希腊酸奶风味发酵乳"])
        XCTAssertEqual(meals.first?.calories, 209)
        XCTAssertEqual(try XCTUnwrap(meals.first?.protein), 12.8, accuracy: 0.001)
    }

    func testUnknownProfileIDFailsWithoutWriting() throws {
        let context = try makeContext()

        let result = ConversationRecorder.recordMeal(
            AgentToolArguments(
                mealType: "加餐",
                title: "坚果",
                items: [AgentMealItemInput(name: "坚果", foodProfileID: 404)]
            ),
            sourceText: "坚果",
            mediaKind: .none,
            mediaPath: nil,
            in: context
        )

        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.code, "not_found")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MealEntry>()), 0)
    }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
        return ModelContext(container)
    }

    private func saveProfile(_ snapshot: FoodProfileItemSnapshot, in context: ModelContext) throws -> Int64 {
        let saved = try FoodProfileStore.saveOrUpdate(
            FoodProfileStore.SaveInput(
                canonicalName: snapshot.canonicalName,
                variantSpec: nil,
                aliases: [],
                referenceAmount: snapshot.reference.referenceAmount,
                referenceUnit: snapshot.reference.referenceUnit,
                servingGrams: snapshot.reference.servingGrams,
                caloriesPerReference: snapshot.reference.caloriesPerReference,
                proteinPerReference: snapshot.reference.proteinPerReference,
                carbsPerReference: snapshot.reference.carbsPerReference,
                fatPerReference: snapshot.reference.fatPerReference,
                barcode: nil,
                notes: "",
                sourceAttachments: []
            ),
            in: context
        )
        return try XCTUnwrap(saved.profile.businessID)
    }
}
