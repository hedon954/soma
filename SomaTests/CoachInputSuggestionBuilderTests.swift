import Foundation
@testable import Soma
import XCTest

final class CoachInputSuggestionBuilderTests: XCTestCase {
    private let milkID = UUID()
    private let nutsID = UUID()
    private let latteNoSugarID = UUID()
    private let latteHalfSugarID = UUID()
    private let squatID = UUID()

    func testFuzzyLikeMatchesCanonicalNameVariantSpecAndAliasesWithoutNutritionText() {
        let profiles = sampleFoodProfiles()

        // Mid-string LIKE match on canonicalName ("乳糖" inside "低脂无乳糖牛奶")
        let midMatch = CoachInputSuggestionBuilder.foodProfileSuggestions(
            draft: "乳糖",
            foodProfiles: profiles
        )
        XCTAssertEqual(midMatch.map(\.id), [milkID])
        XCTAssertEqual(midMatch.first?.insertionText, "低脂无乳糖牛奶")
        XCTAssertEqual(midMatch.first?.detailLabel, "220 mL 盒装")

        // Alias match ("生椰" -> both latte variants, disambiguated with variantSpec!)
        let aliasMatch = CoachInputSuggestionBuilder.foodProfileSuggestions(
            draft: "生椰",
            foodProfiles: profiles
        )
        XCTAssertEqual(Set(aliasMatch.map(\.id)), [latteNoSugarID, latteHalfSugarID])
        XCTAssertEqual(
            Set(aliasMatch.map(\.insertionText)),
            ["生椰拿铁（大杯480mL·不另加糖）", "生椰拿铁（大杯480mL·半糖）"]
        )
    }

    func testTrailingTokenReplacementPreservesEarlierMultiFoodSentence() throws {
        let profiles = sampleFoodProfiles()
        let draft = "早饭：低脂无乳糖牛奶 220mL，每日坚"
        let suggestions = CoachInputSuggestionBuilder.foodProfileSuggestions(
            draft: draft,
            foodProfiles: profiles
        )
        let nutSuggestion = try XCTUnwrap(suggestions.first)
        XCTAssertEqual(nutSuggestion.id, nutsID)
        XCTAssertEqual(
            nutSuggestion.applying(to: draft),
            "早饭：低脂无乳糖牛奶 220mL，每日坚果"
        )

        // After replacing, the exact completed name no longer re-triggers the same suggestion.
        let afterReplace = nutSuggestion.applying(to: draft)
        XCTAssertTrue(
            CoachInputSuggestionBuilder.foodProfileSuggestions(
                draft: afterReplace,
                foodProfiles: profiles
            ).isEmpty
        )

        // Trailing meal verb prefix ("早饭喝了低脂") also isolates the food token cleanly.
        let verbDraft = "早饭喝了低脂"
        let milkSuggestion = try XCTUnwrap(
            CoachInputSuggestionBuilder.foodProfileSuggestions(
                draft: verbDraft,
                foodProfiles: profiles
            ).first
        )
        XCTAssertEqual(milkSuggestion.applying(to: verbDraft), "早饭喝了低脂无乳糖牛奶")
    }

    func testTrailingWhitespaceOrPureQuantitySuppressesFoodSuggestions() {
        let profiles = sampleFoodProfiles()
        XCTAssertTrue(CoachInputSuggestionBuilder.foodProfileSuggestions(draft: "低脂无乳糖牛奶 ", foodProfiles: profiles).isEmpty)
        XCTAssertTrue(CoachInputSuggestionBuilder.foodProfileSuggestions(draft: "低脂无乳糖牛奶 220ml", foodProfiles: profiles).isEmpty)
        XCTAssertTrue(CoachInputSuggestionBuilder.foodProfileSuggestions(draft: "25g", foodProfiles: profiles).isEmpty)
    }

    func testUnifiedSuggestionsMixExercisesAndFoodProfilesAndRespectPreferredKind() {
        let exercises = [
            ExerciseInputSuggestionBuilder.ExerciseInput(id: squatID, name: "牛奶箱深蹲")
        ]
        let profiles = sampleFoodProfiles()

        let defaultMix = CoachInputSuggestionBuilder.suggestions(
            draft: "牛奶",
            exercises: exercises,
            recentCapacities: [],
            foodProfiles: profiles,
            preferredKind: nil
        )
        XCTAssertEqual(defaultMix.count, 2)
        // Prefix match ("牛奶箱深蹲") beats mid-string match ("低脂无乳糖牛奶") when no shortcut is selected.
        XCTAssertEqual(defaultMix.first?.kind, .exercise)

        // When meal shortcut is selected, food profiles rank ahead of exercises.
        let mealPreferred = CoachInputSuggestionBuilder.suggestions(
            draft: "牛奶",
            exercises: exercises,
            recentCapacities: [],
            foodProfiles: profiles,
            preferredKind: .foodProfile
        )
        XCTAssertEqual(mealPreferred.first?.kind, .foodProfile)
    }

    private func sampleFoodProfiles() -> [FoodProfileSuggestionInput] {
        [
            FoodProfileSuggestionInput(
                id: milkID,
                canonicalName: "低脂无乳糖牛奶",
                variantSpec: "220 mL 盒装",
                aliases: ["舒化奶"],
                updatedAt: Date(timeIntervalSince1970: 1000)
            ),
            FoodProfileSuggestionInput(
                id: nutsID,
                canonicalName: "每日坚果",
                variantSpec: "25g 小包",
                aliases: ["混合坚果"],
                updatedAt: Date(timeIntervalSince1970: 2000)
            ),
            FoodProfileSuggestionInput(
                id: latteNoSugarID,
                canonicalName: "生椰拿铁",
                variantSpec: "大杯480mL·不另加糖",
                aliases: ["生椰"],
                updatedAt: Date(timeIntervalSince1970: 3000)
            ),
            FoodProfileSuggestionInput(
                id: latteHalfSugarID,
                canonicalName: "生椰拿铁",
                variantSpec: "大杯480mL·半糖",
                aliases: ["生椰"],
                updatedAt: Date(timeIntervalSince1970: 2500)
            )
        ]
    }
}
