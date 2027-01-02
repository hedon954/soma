import SwiftUI

extension View {
    /// 编辑页保存失败时留在原页并说明原因，草稿由调用方保留。
    func editorSaveFailureAlert(_ message: Binding<String?>) -> some View {
        alert("未能保存", isPresented: Binding(get: { message.wrappedValue != nil }, set: {
            if !$0 {
                message.wrappedValue = nil
            }
        })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
