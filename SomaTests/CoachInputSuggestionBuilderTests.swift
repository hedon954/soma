import Foundation
@testable import Soma
import XCTest

final class CoachInputSuggestionBuilderTests: XCTestCase {
    private let milkID = UUID()
    private let nutsID = UUID()
    private let latteNoSugarID = UUID()
    private let latteHalfSugarID = UUID()
    private let squatID = UUID()

    func testFuzzyLikeMatchesCanonicalNameVariantSpecAliasesAndCJKSubsequenceWithoutNutritionText() {
        let profiles = sampleFoodProfiles()

        // Mid-string LIKE match on canonicalName ("乳糖" inside "低脂无乳糖牛奶")
        let midMatch = CoachInputSuggestionBuilder.foodProfileSuggestions(
            draft: "乳糖",
            foodProfiles: profiles
        )
        XCTAssertEqual(midMatch.map(\.id), [milkID])
        XCTAssertEqual(midMatch.first?.insertionText, "低脂无乳糖牛奶")
        XCTAssertEqual(midMatch.first?.detailLabel, "220 mL 盒装")

        // CJK ordered subsequence match ("低脂牛奶" -> "低脂无乳糖牛奶")
        let subsequenceMatch = CoachInputSuggestionBuilder.foodProfileSuggestions(
            draft: "低脂牛奶",
            foodProfiles: profiles
        )
        XCTAssertEqual(subsequenceMatch.map(\.id), [milkID])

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

    func testExerciseSentencePrefixReplacementAndSuppressionWhileEditingNumbers() {
        let inclineID = UUID()
        let exercises = [
            ExerciseInputSuggestionBuilder.ExerciseInput(id: squatID, name: "卧推"),
            ExerciseInputSuggestionBuilder.ExerciseInput(id: inclineID, name: "上斜哑铃卧推")
        ]
        let capacities = [
            ExerciseInputSuggestionBuilder.RecentCapacityInput(
                exerciseID: squatID,
                date: Date(timeIntervalSince1970: 5000),
                text: "60kg 8×4组"
            ),
            ExerciseInputSuggestionBuilder.RecentCapacityInput(
                exerciseID: inclineID,
                date: Date(timeIntervalSince1970: 6000),
                text: "20kg 10×4组"
            )
        ]

        // 1. 句首动作上下文前缀剥离 + 中文有序子序列匹配 + 局部替换
        let sentenceDraft = "今天练了上斜卧推"
        let sentenceMatches = CoachInputSuggestionBuilder.suggestions(
            draft: sentenceDraft,
            exercises: exercises,
            recentCapacities: capacities,
            foodProfiles: []
        )
        guard case let .exercise(inclineMatch)? = sentenceMatches.first else {
            return XCTFail("Expected incline dumbbell press suggestion")
        }
        XCTAssertEqual(inclineMatch.id, inclineID)
        XCTAssertEqual(inclineMatch.applying(to: sentenceDraft), "今天练了上斜哑铃卧推：20kg 10×4组")

        // 2. 点选后修改重量/组数时，不再反复弹出遮挡编辑
        XCTAssertTrue(
            CoachInputSuggestionBuilder.suggestions(
                draft: "卧推：60kg 8×4组",
                exercises: exercises,
                recentCapacities: capacities,
                foodProfiles: []
            ).isEmpty
        )
        XCTAssertTrue(
            CoachInputSuggestionBuilder.suggestions(
                draft: "卧推：65kg 8×4组",
                exercises: exercises,
                recentCapacities: capacities,
                foodProfiles: []
            ).isEmpty
        )
        XCTAssertTrue(
            CoachInputSuggestionBuilder.suggestions(
                draft: "卧推 65kg",
                exercises: exercises,
                recentCapacities: capacities,
                foodProfiles: []
            ).isEmpty
        )

        // 3. 逗号后继续输入第二个动作，仅替换句尾片段，不清空第一项
        let multiDraft = "卧推：65kg 8×4组，上斜"
        let secondMatches = CoachInputSuggestionBuilder.suggestions(
            draft: multiDraft,
            exercises: exercises,
            recentCapacities: capacities,
            foodProfiles: []
        )
        guard case let .exercise(second)? = secondMatches.first else {
            return XCTFail("Expected second exercise suggestion after comma")
        }
        XCTAssertEqual(
            second.applying(to: multiDraft),
            "卧推：65kg 8×4组，上斜哑铃卧推：20kg 10×4组"
        )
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
