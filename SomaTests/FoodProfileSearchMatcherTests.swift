import Foundation
@testable import Soma
import XCTest

final class FoodProfileSearchMatcherTests: XCTestCase {
    private let milk = FoodProfileSearchFields(
        canonicalName: "伊利金典鲜牛奶",
        variantSpec: "450mL瓶装",
        aliases: ["金典"],
        barcode: "6907992512570",
        updatedAt: Date(timeIntervalSince1970: 100)
    )
    private let smallMilk = FoodProfileSearchFields(
        canonicalName: "伊利金典鲜牛奶",
        variantSpec: "250mL盒装",
        aliases: [],
        barcode: nil,
        updatedAt: Date(timeIntervalSince1970: 300)
    )
    private let yogurt = FoodProfileSearchFields(
        canonicalName: "希腊酸奶风味发酵乳",
        variantSpec: "100g单杯",
        aliases: [],
        barcode: nil,
        updatedAt: Date(timeIntervalSince1970: 200)
    )
    private let nuts = FoodProfileSearchFields(
        canonicalName: "蠢萌逗每日坚果（混合坚果仁）",
        variantSpec: "25g袋装",
        aliases: [],
        barcode: nil,
        updatedAt: Date(timeIntervalSince1970: 50)
    )

    private var candidates: [FoodProfileSearchFields] {
        [milk, smallMilk, yogurt, nuts]
    }

    func testAbbreviatedChineseNameMatchesByOrderedSubsequence() {
        XCTAssertEqual(FoodProfileSearchMatcher.rankedIndices(query: "金典牛奶", candidates: candidates), [1, 0])
        XCTAssertEqual(FoodProfileSearchMatcher.rankedIndices(query: "希腊酸奶", candidates: candidates), [2])
        XCTAssertEqual(FoodProfileSearchMatcher.rankedIndices(query: "每日坚果", candidates: candidates), [3])
    }

    func testQuantityTokensDoNotExcludeButPreferMatchingSpec() {
        XCTAssertEqual(FoodProfileSearchMatcher.rankedIndices(query: "牛奶 450mL", candidates: candidates), [0, 1])
        XCTAssertEqual(FoodProfileSearchMatcher.rankedIndices(query: "金典鲜牛奶 一瓶", candidates: candidates), [1, 0])
    }

    func testEveryDescriptiveTokenMustMatch() {
        XCTAssertEqual(FoodProfileSearchMatcher.rankedIndices(query: "希腊 牛奶", candidates: candidates), [])
        XCTAssertEqual(FoodProfileSearchMatcher.rankedIndices(query: "可乐", candidates: candidates), [])
    }

    func testWholeQueryContainmentRanksBeforeSubsequenceMatches() {
        let latte = FoodProfileSearchFields(
            canonicalName: "瑞幸生椰拿铁",
            variantSpec: nil,
            aliases: ["生椰"],
            barcode: nil,
            updatedAt: Date(timeIntervalSince1970: 10)
        )
        let coconutWater = FoodProfileSearchFields(
            canonicalName: "生榨椰子汁",
            variantSpec: nil,
            aliases: [],
            barcode: nil,
            updatedAt: Date(timeIntervalSince1970: 999)
        )
        XCTAssertEqual(
            FoodProfileSearchMatcher.rankedIndices(query: "生椰", candidates: [coconutWater, latte]),
            [1, 0]
        )
    }

    func testBarcodeStillMatches() {
        XCTAssertEqual(FoodProfileSearchMatcher.rankedIndices(query: "6907992512570", candidates: candidates), [0])
    }
}
