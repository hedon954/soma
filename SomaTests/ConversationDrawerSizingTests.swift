@testable import Soma
import XCTest

final class ConversationDrawerSizingTests: XCTestCase {
    func testWidthFollowsWidestContentWithinLimits() {
        func width(_ title: CGFloat, _ time: CGFloat, header: CGFloat = 100) -> CGFloat {
            let content = ConversationDrawerSizing.contentWidth(rows: [.init(title: 40, time: 40), .init(title: title, time: time)], checkmark: 20, header: header)
            return ConversationDrawerSizing.resolve(content: content, container: 400)
        }
        XCTAssertEqual(width(120, 80), 202)
        XCTAssertEqual(width(60, 180), 226)
        XCTAssertEqual(width(20, 20, header: 150), 186)
        XCTAssertEqual(width(900, 80), 336)
        XCTAssertEqual(ConversationDrawerSizing.resolve(content: 900, container: 800), 340)
    }

    func testWidthOnlyGrowsWhileOpen() {
        var sizing = ConversationDrawerSizing()
        sizing.include(240)
        sizing.include(200)
        XCTAssertEqual(sizing.width(including: 180), 240)
        XCTAssertEqual(sizing.width(including: 260), 260)
    }
}
