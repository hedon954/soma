@testable import Soma
import XCTest

final class RecordWriteClaimGuardTests: XCTestCase {
    func testRewritesSaveClaimWhenNoWriteSucceeded() {
        let presented = RecordWriteClaimGuard.presentedAnswer(
            answer: "早餐已记下：2 个鸡蛋。需要我把它写进饮食记录吗？",
            userText: "早餐 2 个鸡蛋",
            successfulWrite: false
        )
        XCTAssertEqual(presented, RecordWriteClaimGuard.unsavedNotice)
    }

    func testKeepsAnswerWhenWriteSucceeded() {
        let answer = "早餐已记下：2 个鸡蛋。"
        let presented = RecordWriteClaimGuard.presentedAnswer(
            answer: answer,
            userText: "早餐 2 个鸡蛋",
            successfulWrite: true
        )
        XCTAssertEqual(presented, answer)
    }

    func testDoesNotRewriteHistoricalQuestion() {
        let answer = "上次早餐已经记下的是示例麦片。"
        let presented = RecordWriteClaimGuard.presentedAnswer(
            answer: answer,
            userText: "上次早餐吃了什么",
            successfulWrite: false
        )
        XCTAssertEqual(presented, answer)
    }

    func testFailedWriteObservationDoesNotCountAsSuccess() {
        let observation = AgentObservation(
            step: 1,
            action: AgentToolCall(name: .createMeal, arguments: .init()),
            result: .failure("饮食记录未保存，请重试。", code: "save_failed")
        )
        let presented = RecordWriteClaimGuard.presentedAnswer(
            answer: "早餐已记下。",
            userText: "早餐一份示例麦片",
            observations: [observation]
        )
        XCTAssertEqual(presented, RecordWriteClaimGuard.unsavedNotice)
    }
}
