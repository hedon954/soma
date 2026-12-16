import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class AgentWriteGuardTests: XCTestCase {
    func testExplicitMergeAuthorizesDeletingMergedRecords() {
        XCTAssertTrue(RecordDeletionPolicy.hasExplicitIntent("合并成一条数据"))
        XCTAssertTrue(RecordDeletionPolicy.hasExplicitIntent("把这两条并成一条"))
        XCTAssertTrue(RecordDeletionPolicy.hasExplicitIntent("删掉早上那条"))
        XCTAssertFalse(RecordDeletionPolicy.hasExplicitIntent("这是一顿。你应该直接用标品里面的数据"))
    }
}
