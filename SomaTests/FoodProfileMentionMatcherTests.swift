import Foundation
@testable import Soma
import XCTest

final class FoodProfileMentionMatcherTests: XCTestCase {
    private func profile(
        _ name: String,
        spec: String? = nil,
        aliases: [String] = [],
        updatedAt: TimeInterval = 0
    ) -> FoodProfileSearchFields {
        FoodProfileSearchFields(
            canonicalName: name,
            variantSpec: spec,
            aliases: aliases,
            barcode: nil,
            updatedAt: Date(timeIntervalSince1970: updatedAt)
        )
    }

    func testFullNamesAndAliasesInTextAreMentionedInTextOrder() {
        let candidates = [
            profile("希腊酸奶风味发酵乳"),
            profile("蠢萌逗每日坚果（混合坚果仁）", aliases: ["每日坚果"]),
            profile("伊利金典鲜牛奶")
        ]

        XCTAssertEqual(
            FoodProfileMentionMatcher.mentionedIndices(in: "早餐 每日坚果 + 希腊酸奶风味发酵乳", candidates: candidates),
            [1, 0]
        )
    }

    func testPartialNamesAndSingleCharacterAliasesAreNotMentions() {
        let candidates = [
            profile("伊利金典鲜牛奶", aliases: ["奶"]),
            profile("希腊酸奶风味发酵乳")
        ]

        XCTAssertEqual(
            FoodProfileMentionMatcher.mentionedIndices(in: "喝了一杯金典牛奶和希腊酸奶", candidates: candidates),
            []
        )
    }

    func testSameNameVariantsAreAllListedAndCapped() {
        let candidates = (0 ..< 7).map { index in
            profile("生椰拿铁", spec: "规格\(index)", updatedAt: TimeInterval(index))
        }

        XCTAssertEqual(
            FoodProfileMentionMatcher.mentionedIndices(in: "一杯生椰拿铁", candidates: candidates),
            [6, 5, 4, 3, 2]
        )
    }
}
