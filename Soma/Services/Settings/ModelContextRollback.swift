import Foundation
import SwiftData

extension ModelContext {
    /// `rollback()` 后已加载对象要到下一次读取才恢复原值，编辑页据此判断是否还有改动。
    func rollback(refreshing model: some PersistentModel) {
        rollback()
        refresh(model)
    }

    private func refresh<Model: PersistentModel>(_ model: Model) {
        let id = model.persistentModelID
        _ = try? fetch(FetchDescriptor<Model>(predicate: #Predicate { $0.persistentModelID == id }))
    }
}
