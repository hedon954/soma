@testable import Soma
import XCTest

final class CrashCallStackTrimmerTests: XCTestCase {
    private func thread(_ index: Int, binary: String, frames: Int, attributed: Bool = false) -> CrashCallStackTrimmer.Thread {
        CrashCallStackTrimmer.Thread(index: index, isAttributed: attributed, frames: (0 ..< frames).map {
            .init(binaryName: binary, binaryUUID: "UUID-\(binary)", offset: UInt64($0 * 16), depth: $0)
        })
    }

    func testAttributedThreadSurvivesWhereverItSits() {
        for position in [0, 50, 99] {
            let threads = (0 ..< 100).map { thread($0, binary: "libsystem", frames: 60, attributed: $0 == position) }
            let selection = CrashCallStackTrimmer.select(threads, budget: 6000)
            XCTAssertEqual(selection.threads.first?.index, position)
            XCTAssertEqual(selection.threads.first?.frames.count, 60)
            XCTAssertEqual(selection.threads.count + selection.omittedThreadCount, 100)
            XCTAssertGreaterThan(selection.omittedThreadCount, 0)
        }
    }

    func testThreadsWithAppFramesComeBeforeSystemThreads() {
        let threads = [thread(0, binary: "libsystem", frames: 30), thread(1, binary: "Soma", frames: 30)]
        let selection = CrashCallStackTrimmer.select(threads, budget: 20000)
        XCTAssertEqual(selection.threads.map(\.index), [1, 0])
        XCTAssertFalse(selection.hasAttribution)
    }

    func testParsesNestedMetricKitFrames() throws {
        let raw = """
        {"callStacks":[{"threadAttributed":true,"callStackRootFrames":[{"binaryName":"Soma","binaryUUID":"A","offsetIntoBinaryTextSegment":32,
        "subFrames":[{"binaryName":"UIKitCore","binaryUUID":"B","offsetIntoBinaryTextSegment":8}]}]}]}
        """
        let parsed = try XCTUnwrap(CrashCallStackTrimmer.parse(raw))
        XCTAssertEqual(parsed, [.init(index: 0, isAttributed: true, frames: [
            .init(binaryName: "Soma", binaryUUID: "A", offset: 32, depth: 0),
            .init(binaryName: "UIKitCore", binaryUUID: "B", offset: 8, depth: 1)
        ])])
        XCTAssertNil(CrashCallStackTrimmer.parse("{broken"))
    }

    func testUnparseableStackKeepsBothEndsWithinLimit() {
        let raw = "HEAD" + String(repeating: "栈", count: 5000) + "TAIL"
        let trimmed = CrashCallStackTrimmer.trim(raw, limit: 500)
        XCTAssertLessThanOrEqual(trimmed.count, 500)
        XCTAssertEqual(String(trimmed.prefix(4)), "HEAD")
        XCTAssertEqual(String(trimmed.suffix(4)), "TAIL")
    }
}
