import Foundation
@testable import Soma
import XCTest

final class AgentTurnExerciseReferencesTests: XCTestCase {
    private func encodeResult(_ result: AgentToolResult) throws -> String {
        let data = try JSONEncoder().encode(result)
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    func testExtractsDeduplicatedExerciseIDsFromSucceededToolOutputsWithCap() throws {
        let searchOutput = try encodeResult(.success(
            "找到 3 个动作",
            data: .object([
                "items": .array([
                    .object(["exercise_id": .number(101), "name": .string("高位下拉")]),
                    .object(["exercise_id": .number(102), "name": .string("坐姿划船")]),
                    .object(["exercise_id": .number(101), "name": .string("高位下拉")])
                ])
            ])
        ))
        let failedOutput = try encodeResult(.failure("查询失败"))
        let detailOutput = try encodeResult(.success(
            "读取详情",
            data: .object(["exercise_id": .number(103)])
        ))
        let extraOutput = try encodeResult(.success(
            "更多动作",
            data: .object(["exercise_id": .number(104)])
        ))

        let items = [
            AgentTurnItem(kind: .tool, status: .succeeded, title: "搜索动作", output: searchOutput),
            AgentTurnItem(kind: .tool, status: .failed, title: "搜索动作", output: failedOutput),
            AgentTurnItem(kind: .tool, status: .succeeded, title: "读取训练详情", output: detailOutput),
            AgentTurnItem(kind: .tool, status: .succeeded, title: "读取训练详情", output: extraOutput)
        ]

        XCTAssertEqual(AgentTurnExerciseReferences.extract(from: items, maxCount: 3), [101, 102, 103])
    }

    func testIgnoresNonIntegerOrNonPositiveExerciseIDs() throws {
        let invalidOutput = try encodeResult(.success(
            "边界测试",
            data: .object([
                "items": .array([
                    .object(["exercise_id": .number(0)]),
                    .object(["exercise_id": .number(-5)]),
                    .object(["exercise_id": .number(12.5)]),
                    .object(["exercise_id": .number(88)])
                ])
            ])
        ))
        let items = [AgentTurnItem(kind: .tool, status: .succeeded, title: "搜索动作", output: invalidOutput)]
        XCTAssertEqual(AgentTurnExerciseReferences.extract(from: items), [88])
    }
}
