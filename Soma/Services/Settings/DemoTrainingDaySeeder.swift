import Foundation
import SwiftData

extension DemoSeeder {
    private static let trainingDayKey = "demo.trainingDays.v1"

    /// 演示空间预置索引，不调用模型。
    static func seedTrainingDaysIfNeeded(in context: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: trainingDayKey), !ScriptedModelFixture.generatesTrainingDays else { return }
        let groups = Dictionary(grouping: TrainingDayStore.workouts(from: .distantPast, to: .distantFuture, in: context)) { TrainingDayKey.key($0.date) }
        guard !groups.isEmpty else { return }
        let today = TrainingDayKey.key(.now)
        var seen: [String: Int] = [:]
        for day in groups.keys.sorted(by: >) {
            guard let workouts = groups[day], let first = workouts.first, TrainingDayStore.index(day, in: context) == nil else { continue }
            let isLegs = first.exercise.contains("深蹲")
            let type = isLegs ? "下肢" : "背部"
            if day < today {
                seen[type, default: 0] += 1
            }
            // 每类最近的过去一天设为减载，用来展示跳过减载日。
            let deload = day < today && seen[type] == 1
            let index = TrainingDayIndex(dayKey: day, status: .ready)
            index.content = TrainingDayContent(
                summary: deload ? "\(first.exercise)轻量恢复" : "以\(first.exercise)为主的\(type)训练",
                nature: deload ? .deload : .regular,
                tags: [.init(key: "部位", value: type), .init(key: "器械", value: isLegs ? "杠铃" : "器械")],
                primaryTag: type, nextCandidates: [isLegs ? "背部" : "下肢"]
            )
            index.inputFingerprint = TrainingDayStore.fingerprint(workouts)
            index.generatedAt = .now
            context.insert(index)
        }
        // 预置一条「下一次」的选择，演示定下的类型。
        let choice = TrainingArrangement(content: "练下肢", startDay: TrainingDayKey.offset(today, by: 1), endDay: "")
        choice.dayType = "下肢"
        context.insert(choice)
        try? BusinessIDAllocator.assignMissingIDs(in: context)
        try? context.save()
        UserDefaults.standard.set(true, forKey: trainingDayKey)
    }
}
