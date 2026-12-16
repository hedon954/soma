import SwiftUI
import UIKit

/// 长按保存或拷贝的图片来源；总是取原图而不是界面里的缩略图。
enum SaveableImageSource {
    case storedPath(String)
    case bundleResource(String)
    case rendered(UIImage)

    func loadOriginal() async -> UIImage? {
        switch self {
        case let .rendered(image):
            return image
        case let .storedPath(path):
            guard let url = MediaStore.url(at: path) else { return nil }
            return await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: url.path)
            }.value
        case let .bundleResource(name):
            if let url = Bundle.main.url(forResource: name, withExtension: nil) {
                return await Task.detached(priority: .userInitiated) {
                    UIImage(contentsOfFile: url.path)
                }.value
            }
            return UIImage(named: name)
        }
    }
}

/// ADR 0164：所有照片与渲染图共用的长按菜单「保存到相册」「拷贝图片」。
/// 成功在图片上短暂显示勾选并触感反馈；无权限或失败用系统弹窗，弹窗在 Sheet 和全屏查看器里同样可见。
struct SaveableImageModifier: ViewModifier {
    let source: SaveableImageSource?
    var saver = PhotoLibrarySaver.live

    @State private var confirmation: Int = 0
    @State private var showsConfirmation = false
    @State private var failure: PhotoSaveOutcome?

    func body(content: Content) -> some View {
        if let source {
            content
                .contextMenu {
                    Button {
                        Task { await save(source) }
                    } label: {
                        Label("保存到相册", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        Task { await copy(source) }
                    } label: {
                        Label("拷贝图片", systemImage: "doc.on.doc")
                    }
                }
                .accessibilityAction(named: "保存到相册") {
                    Task { await save(source) }
                }
                .accessibilityAction(named: "拷贝图片") {
                    Task { await copy(source) }
                }
                .overlay {
                    if showsConfirmation {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(.ultraThinMaterial, in: Circle())
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                            .accessibilityHidden(true)
                    }
                }
                .sensoryFeedback(.success, trigger: confirmation)
                .alert(
                    failure == .permissionDenied ? "无法保存到相册" : "保存失败",
                    isPresented: Binding(
                        get: { failure != nil },
                        set: {
                            if !$0 {
                                failure = nil
                            }
                        }
                    )
                ) {
                    if failure == .permissionDenied {
                        Button("去设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                    Button("好", role: .cancel) {}
                } message: {
                    Text(failure == .permissionDenied
                        ? "没有相册写入权限。请在系统设置中允许 Soma 添加照片。"
                        : "这张图片没有保存，请稍后重试。")
                }
        } else {
            content
        }
    }

    @MainActor
    private func save(_ source: SaveableImageSource) async {
        guard let image = await source.loadOriginal() else {
            failure = .failed
            return
        }
        let outcome = await saver.save(image)
        if outcome == .saved {
            confirm(announcement: "已保存到相册")
        } else {
            failure = outcome
        }
    }

    @MainActor
    private func copy(_ source: SaveableImageSource) async {
        guard let image = await source.loadOriginal() else {
            failure = .failed
            return
        }
        UIPasteboard.general.image = image
        confirm(announcement: "已拷贝图片")
    }

    @MainActor
    private func confirm(announcement: String) {
        confirmation += 1
        UIAccessibility.post(notification: .announcement, argument: announcement)
        withAnimation(.easeOut(duration: 0.2)) { showsConfirmation = true }
        let current = confirmation
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard current == confirmation else { return }
            withAnimation(.easeIn(duration: 0.2)) { showsConfirmation = false }
        }
    }
}

extension View {
    func saveableImage(_ source: SaveableImageSource?) -> some View {
        modifier(SaveableImageModifier(source: source))
    }
}
