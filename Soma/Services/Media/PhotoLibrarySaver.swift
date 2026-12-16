import Photos
import UIKit

enum PhotoSaveOutcome: Equatable {
    case saved
    case permissionDenied
    case failed
}

/// 用户主动保存图片到系统相册的唯一入口（ADR 0164），只申请「仅添加照片」权限。
struct PhotoLibrarySaver {
    var requestAuthorization: () async -> PHAuthorizationStatus
    var write: (UIImage) async throws -> Void

    static let live = PhotoLibrarySaver(
        requestAuthorization: {
            await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        },
        write: { image in
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
        }
    )

    func save(_ image: UIImage) async -> PhotoSaveOutcome {
        let status = await requestAuthorization()
        guard status == .authorized || status == .limited else {
            return .permissionDenied
        }
        do {
            try await write(image)
            return .saved
        } catch {
            return .failed
        }
    }
}
