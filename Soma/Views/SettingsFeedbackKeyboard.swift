import SwiftUI
import UIKit

enum SettingsFeedbackAnchor {
    static let composer = "settings-feedback-composer"
}

private struct SettingsFeedbackFocusChangedKey: EnvironmentKey {
    static let defaultValue: (Bool) -> Void = { _ in }
}

extension EnvironmentValues {
    var settingsFeedbackFocusChanged: (Bool) -> Void {
        get { self[SettingsFeedbackFocusChangedKey.self] }
        set { self[SettingsFeedbackFocusChangedKey.self] = newValue }
    }
}

extension View {
    func settingsFeedbackComposerAnchor() -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: SettingsFeedbackMaxYKey.self,
                    value: proxy.frame(in: .global).maxY
                )
            }
        )
        .id(SettingsFeedbackAnchor.composer)
    }
}

private struct SettingsFeedbackMaxYKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct SettingsFeedbackKeyboardScroll: ViewModifier {
    let isFocused: Bool
    let proxy: ScrollViewProxy
    @State private var composerMaxY: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(SettingsFeedbackMaxYKey.self) { composerMaxY = $0 }
            .onChange(of: isFocused) { _, focused in
                guard focused else { return }
                scrollComposerAboveKeyboard()
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: UIResponder.keyboardWillChangeFrameNotification
                )
            ) { notification in
                guard isFocused else { return }
                scrollComposerAboveKeyboard(keyboardFrame: keyboardFrame(from: notification))
            }
            .onChange(of: composerMaxY) { _, _ in
                guard isFocused else { return }
                scrollComposerAboveKeyboard()
            }
    }

    private func keyboardFrame(from notification: Notification) -> CGRect? {
        notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
    }

    private func scrollComposerAboveKeyboard(keyboardFrame: CGRect? = nil) {
        let keyboardTop = keyboardFrame?.minY
            ?? UIScreen.main.bounds.height
        guard composerMaxY == 0 || composerMaxY > keyboardTop - 8 else { return }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.25)) {
                proxy.scrollTo(SettingsFeedbackAnchor.composer, anchor: .bottom)
            }
        }
    }
}
