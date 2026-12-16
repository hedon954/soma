import SwiftUI

/// 教练会话离开最新消息后出现「回到最新」。iOS 17 没有滚动几何回调，
/// 无法知道是否已在底部，因此不显示，避免按钮常驻。
enum CoachJumpToLatestPolicy {
    static func isVisible(
        position: CoachMessageScrollPosition,
        canObservePosition: Bool,
        didFinishInitialScroll: Bool
    ) -> Bool {
        guard canObservePosition, didFinishInitialScroll, position.contentFitsViewport == false else {
            return false
        }
        return !position.isNearBottom
    }

    static var canObservePosition: Bool {
        if #available(iOS 18.0, *) {
            return true
        }
        return false
    }
}

struct CoachJumpToLatestButton: View {
    let isVisible: Bool
    let action: () -> Void

    var body: some View {
        if isVisible {
            Button(action: action) {
                Image(systemName: "arrow.down")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 36, height: 36)
                    .background(AppTheme.cardBackground, in: Circle())
                    .overlay(Circle().stroke(AppTheme.separator, lineWidth: 1))
                    .frame(width: AppTheme.minimumTapTarget, height: AppTheme.minimumTapTarget)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 12)
            .padding(.bottom, 6)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            .accessibilityLabel("回到最新消息")
            .accessibilityIdentifier("coach-jump-to-latest")
        }
    }
}
