import Foundation
import SwiftData

/// `ScriptedModelFixture` 使用的虚构记录。`SOMA_UI_COACH_DATA` 取 meals、memory 或 training。
@MainActor
enum ScriptedCoachDataFixture {
    private static var didSeed = false

    static func seedIfRequested(in context: ModelContext) {
        guard ScriptedModelFixture.isRequested, !didSeed, let mode = ProcessInfo.processInfo.environment["SOMA_UI_COACH_DATA"] else { return }
        didSeed = true
        switch mode {
        case "meals": seedMeals(in: context)
        case "memory": seedMemory(in: context)
        case "training": seedTraining(in: context)
        case "training-unknown": seedTraining(in: context, predicts: false)
        case "guided":
            seedTraining(in: context)
            seedGuidedSession(in: context)
        default: break
        }
        try? context.save()
    }

    private static func time(daysAgo: Int, hour: Double) -> Date {
        let today = Calendar.current.startOfDay(for: .now)
        return (Calendar.current.date(byAdding: .day, value: -daysAgo, to: today) ?? today).addingTimeInterval(hour * 3600)
    }

    private static func seedMeals(in context: ModelContext) {
        let meals = [
            MealEntry(date: time(daysAgo: 0, hour: 8), mealType: .breakfast, title: "燕麦牛奶和鸡蛋", items: [
                MealItem(name: "燕麦牛奶", portionDescription: "一碗", calories: 280, protein: 12),
                MealItem(name: "水煮蛋", portionDescription: "1 个", calories: 75, protein: 6)
            ]),
            MealEntry(date: time(daysAgo: 0, hour: 12.5), mealType: .lunch, title: "鸡胸肉杂粮饭", items: [
                MealItem(name: "鸡胸肉杂粮饭", portionDescription: "一份", calories: 620, protein: 45)
            ])
        ]
        for (index, meal) in meals.enumerated() {
            meal.replaceItemsAndDeriveTotals(meal.items)
            meal.businessID = Int64(9001 + index)
            context.insert(meal)
        }
    }

    private static func seedMemory(in context: ModelContext) {
        let evidence = CoachMemoryEvidence(
            userQuote: "我说拉船都是指单臂哑铃划船", previousUnderstanding: "坐姿划船", correctedResult: "单臂哑铃划船",
            recordedAt: time(daysAgo: 2, hour: 19), recordType: .workout, recordID: 9999
        )
        _ = try? CoachMemoryStore.save(nil, topic: "拉船指哪个动作", usage: "用户说「拉船」时", conclusion: "用户说「拉船」指的是单臂哑铃划船。", evidence: evidence, in: context)
        _ = try? CoachMemoryStore.save(nil, topic: "下午喝蛋白粉算哪餐", usage: "下午记录蛋白粉时", conclusion: "下午五点多喝的蛋白粉记为加餐。", now: time(daysAgo: 3, hour: 17), in: context)
    }

    /// 用「推」开练，确认对照默认跟随正在练的类型。
    private static func seedGuidedSession(in context: ModelContext) {
        do {
            let prescriptions = try ["杠铃卧推", "哑铃肩推"].enumerated().map { index, name in
                let exercise = try ExerciseLibraryStore.resolveOrCreateExact(canonicalName: name, in: context)
                return TemplateExercisePrescription(exerciseID: exercise.id, exerciseName: name, order: index + 1,
                                                    targetSets: 3, targetReps: 8, targetWeightKG: 40, targetRestSeconds: 120)
            }
            let program = try TrainingPlanStore.createProgram(name: "虚构推举课", prescriptions: prescriptions, in: context)
            _ = try TrainingPlanStore.startSession(program: program, in: context)
        } catch {
            assertionFailure("\(error)")
        }
    }

    private static func seedTraining(in context: ModelContext, predicts: Bool = true) {
        let legs: [(String, Double, Int)] = [("杠铃深蹲", 80, 6), ("罗马尼亚硬拉", 60, 8), ("腿举", 140, 10)]
        let push: [(String, Double, Int)] = [("杠铃卧推", 60, 8), ("哑铃肩推", 16, 10)]
        let days = [(12, true, false), (10, false, false), (7, true, false), (5, false, false), (2, true, true)]
        for (ago, isLegs, deload) in days {
            let sets = deload ? 2 : 4
            var workouts: [WorkoutEntry] = []
            for (index, item) in (isLegs ? legs : push).enumerated() {
                let weight = deload ? item.1 * 0.75 : item.1
                let entries = (1 ... sets).map {
                    WorkoutSetEvidence(logicalSetIndex: $0, side: WorkoutEffortSide.none, targetKind: .repetitions, reps: item.2, externalWeightKG: weight)
                }
                let workout = WorkoutEntry(date: time(daysAgo: ago, hour: 18 + Double(index) * 0.3), exercise: item.0,
                                           sets: sets, reps: item.2, weight: weight, setEntries: entries)
                context.insert(workout)
                workouts.append(workout)
            }
            guard !ScriptedModelFixture.generatesTrainingDays else { continue }
            let type = isLegs ? "下肢" : "推"
            let entry = TrainingDayIndex(dayKey: TrainingDayKey.key(time(daysAgo: ago, hour: 18)), status: .ready)
            entry.content = TrainingDayContent(
                summary: deload ? "下肢减量恢复" : isLegs ? "以深蹲为主的下肢训练" : "胸肩推举训练", nature: deload ? .deload : .regular,
                tags: [.init(key: "分化", value: type), .init(key: "器械", value: "杠铃")], primaryTag: type, nextCandidates: predicts ? [isLegs ? (deload ? "下肢" : "推") : "下肢"] : []
            )
            entry.inputFingerprint = TrainingDayStore.fingerprint(workouts)
            entry.generatedAt = .now
            context.insert(entry)
        }
        ExerciseLibraryStore.migrateLegacyWorkoutNames(in: context)
        try? BusinessIDAllocator.assignMissingIDs(in: context)
        context.insert(TrainingArrangement(content: "下周减载", startDay: TrainingDayKey.key(time(daysAgo: -3, hour: 0)),
                                           endDay: TrainingDayKey.key(time(daysAgo: -9, hour: 0)), nature: .deload))
    }
}
