import Photos
@testable import Soma
import UIKit
import XCTest

final class PhotoLibrarySaverTests: XCTestCase {
    private struct WriteError: Error {}

    private let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }

    func testAuthorizedOrLimitedAccessWritesImage() async {
        for status in [PHAuthorizationStatus.authorized, .limited] {
            var written = 0
            let saver = PhotoLibrarySaver(
                requestAuthorization: { status },
                write: { _ in written += 1 }
            )
            let outcome = await saver.save(image)
            XCTAssertEqual(outcome, .saved)
            XCTAssertEqual(written, 1)
        }
    }

    func testDeniedAccessDoesNotWrite() async {
        for status in [PHAuthorizationStatus.denied, .restricted, .notDetermined] {
            var written = 0
            let saver = PhotoLibrarySaver(
                requestAuthorization: { status },
                write: { _ in written += 1 }
            )
            let outcome = await saver.save(image)
            XCTAssertEqual(outcome, .permissionDenied)
            XCTAssertEqual(written, 0)
        }
    }

    func testWriteFailureIsReported() async {
        let saver = PhotoLibrarySaver(
            requestAuthorization: { .authorized },
            write: { _ in throw WriteError() }
        )
        let outcome = await saver.save(image)
        XCTAssertEqual(outcome, .failed)
    }
}
