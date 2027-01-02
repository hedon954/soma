import Foundation
import SwiftData

/// ADR 0174：确定性分段上下文包。所有入口使用同一份内容。
@MainActor
enum AgentContextPackBuilder {
    static func build(
        gyms: [GymProfile],
        equipment: [GymEquipment],
        in context: ModelContext,
        sessionID: UUID? = nil,
        businessDate: Date = .now,
        timeZone: TimeZone = .current,
        referenceTime: Date? = nil
    ) -> String {
        try? BusinessIDAllocator.assignMissingIDs(in: context)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let clock = ContextClock(calendar: calendar)
        let dayStart = calendar.startOfDay(for: businessDate)
        func day(_ offset: Int) -> Date {
            calendar.date(byAdding: .day, value: offset, to: dayStart) ?? dayStart
        }
        let dayEnd = day(1)
        let recentStart = day(-AgentContextSelection.recentDays)

        let workouts = fetchWorkouts(from: recentStart, to: dayEnd, in: context)
        let meals = fetchMeals(from: recentStart, to: dayEnd, limit: 120, in: context)
        let olderMeals = fetchMeals(
            from: day(-AgentContextSelection.olderDays), to: recentStart, limit: 400, in: context
        )
        let bodies = fetchRecentManualBodies(before: dayEnd, limit: 14, in: context)
        let latestWeightBody = latestRecordedWeight(before: dayEnd, in: context)
        let profiles = fetchRecent(UserProfile.self, sort: \UserProfile.updatedAt, limit: 1, in: context)
        var programDescriptor = FetchDescriptor<TrainingProgram>(
            predicate: #Predicate { $0.statusRaw == "active" },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        programDescriptor.fetchLimit = 10
        let programs = (try? context.fetch(programDescriptor)) ?? []
        let sessions = fetchRecentSessions(before: dayEnd, limit: 8, in: context)
        let exerciseIDs = Dictionary(
            exerciseDefinitions(for: workouts, in: context).compactMap { definition in
                definition.businessID.map { (definition.id, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )

        let personal = [
            profileLine(profiles.first, latestBody: latestWeightBody),
            EnergyContextPrompt.userFacts(in: context, date: businessDate, calendar: calendar),
            gymLine(gyms: gyms, equipment: equipment),
            activePlanLine(programs: programs, sessions: sessions, in: context) ?? ""
        ]
        let earlierMeals = meals.filter { $0.date < dayStart }.compactMap { mealRow($0, clock: clock, showsDay: true) }
        let earlierWorkouts = workouts.filter { $0.date < dayStart }
            .compactMap { workoutRow($0, exerciseIDs: exerciseIDs, day: clock.day($0.date)) }
        let similar = AgentContextSelection.similarTime(
            olderMeals, around: referenceTime ?? .now, calendar: calendar, date: \.date
        ).compactMap { mealRow($0, clock: clock, showsDay: true) }

        var today: [String] = []
        let todayWorkouts = workouts.filter { $0.date >= dayStart }
            .compactMap { workoutRow($0, exerciseIDs: exerciseIDs, day: nil) }
        let todayMeals = meals.filter { $0.date >= dayStart }.compactMap { mealRow($0, clock: clock, showsDay: false) }
        today.append(block("Session 业务日训练：", todayWorkouts, budget: 700, tool: "list_workouts"))
        today.append(block("Session 业务日饮食：", todayMeals, budget: 600, tool: "list_meals"))
        today.append(activeGuidedLine(sessions: sessions) ?? "")
        if let sessionID {
            let sessionWorkouts = workouts + fetchSessionWorkouts(sessionID, before: recentStart, in: context)
            let sessionMeals = meals + olderMeals.filter { $0.sourceSessionID == sessionID }
            today.append(recentSessionWrites(
                sessionID: sessionID, workouts: sessionWorkouts, meals: sessionMeals, bodies: bodies
            ) ?? "")
        }

        return AgentContextSections.render([
            .init(name: "个人", body: joined(personal)),
            .init(name: "近期饮食", body: block("前 6 天饮食：", earlierMeals, budget: 2400, tool: "list_meals")),
            .init(name: "近期训练", body: block(
                "前 6 天训练（更早记录或周期统计用 list_workouts / get_training_summary）：",
                earlierWorkouts, budget: 2000, tool: "list_workouts"
            )),
            .init(name: "相近时段饮食", body: block("更早在相近钟点的饮食：", similar, budget: 800, tool: "list_meals")),
            .init(name: "身体", body: block("近期手动身体记录：", bodies.prefix(5).compactMap { bodyRow($0, clock: clock) }, budget: 300, tool: "list_body_entries"))
        ] + extraSections(dayEnd: dayEnd, calendar: calendar, in: context) + [
            .init(name: AgentContextSections.todayName, body: joined(today))
        ])
    }

    static func joined(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// `rows` 由新到旧传入，输出按时间正序。
    static func block(_ title: String, _ rows: [String], budget: Int, tool: String) -> String {
        guard !rows.isEmpty else { return "" }
        let fitted = AgentContextSelection.fit(rows, budget: budget)
        var lines = [title] + fitted.kept.reversed().map { "- " + $0 }
        if fitted.omitted > 0 {
            lines.append("另有 \(fitted.omitted) 条未列出，可用 \(tool) 查询。")
        }
        return lines.joined(separator: "\n")
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... 1)))
    }

    private static func mealRow(_ meal: MealEntry, clock: ContextClock, showsDay: Bool) -> String? {
        guard let recordID = meal.businessID else { return nil }
        let items = meal.items
        let content = items.isEmpty ? meal.title : items.prefix(8).map { item in
            [item.name, item.portionDescription].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        }.joined(separator: "、") + (items.count > 8 ? " 等\(items.count)项" : "")
        var facts: [String] = []
        if let calories = meal.calories ?? MealNutritionTotals.derive(from: items).knownCalories {
            facts.append("\(calories)kcal")
        }
        if let protein = meal.protein {
            facts.append("蛋白\(number(protein))g")
        }
        facts.append("record_id: \(recordID)")
        let when = (showsDay ? clock.day(meal.date) + " " : "") + clock.time(meal.date)
        return "\(when) \(meal.mealType.rawValue) \(content.replacingOccurrences(of: "\n", with: " "))（\(facts.joined(separator: "，"))）"
    }

    private static func workoutRow(_ workout: WorkoutEntry, exerciseIDs: [UUID: Int64], day: String?) -> String? {
        guard let recordID = workout.businessID else { return nil }
        let entries = workout.setEntries
        let detail = entries.isEmpty
            ? (workout.setEvidenceSummary ?? workout.durationMinutes.map { "\($0)分钟" } ?? "仅动作")
            : WorkoutHistoryFormatter.text(for: entries, fallbackRestSeconds: workout.restSeconds)
        let exercisePart = workout.exerciseID.flatMap { exerciseIDs[$0] }.map { "，exercise_id: \($0)" } ?? ""
        return (day.map { $0 + " " } ?? "") + "\(workout.exercise) \(detail)（record_id: \(recordID)\(exercisePart)）"
    }

    private static func bodyRow(_ body: BodyEntry, clock: ContextClock) -> String? {
        var facts: [String] = []
        if let weight = body.weight {
            facts.append("体重：\(number(weight))kg")
        }
        if let fat = body.bodyFat {
            facts.append("体脂：\(number(fat))%")
        }
        guard !facts.isEmpty else { return nil }
        let id = body.businessID.map { "（record_id: \($0)）" } ?? ""
        return "\(clock.day(body.date)) \(facts.joined(separator: "，"))\(id)"
    }

    private static func exerciseDefinitions(
        for workouts: [WorkoutEntry],
        in context: ModelContext
    ) -> [ExerciseDefinition] {
        Array(workouts.reduce(into: [UUID: ExerciseDefinition]()) { result, workout in
            if let related = workout.exerciseDefinition {
                result[related.id] = related
                return
            }
            guard let exerciseID = workout.exerciseID,
                  result[exerciseID] == nil
            else {
                return
            }
            var descriptor = FetchDescriptor<ExerciseDefinition>(
                predicate: #Predicate { $0.id == exerciseID }
            )
            descriptor.fetchLimit = 1
            if let definition = try? context.fetch(descriptor).first {
                result[definition.id] = definition
            }
        }.values)
    }

    private static func latestRecordedWeight(before dayEnd: Date, in context: ModelContext) -> BodyEntry? {
        var descriptor = FetchDescriptor<BodyEntry>(
            predicate: #Predicate { $0.weight != nil && $0.date < dayEnd },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private static func profileLine(
        _ profile: UserProfile?,
        latestBody: BodyEntry?
    ) -> String {
        guard let profile else {
            guard let latestBody, let weight = latestBody.weight, weight > 0 else { return "" }
            return "身体信息：最新体重 \(weight.formatted(.number.precision(.fractionLength(0 ... 1))))kg"
                + "（\(latestBody.date.formatted(date: .numeric, time: .omitted))）"
        }
        var parts: [String] = []
        if !profile.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(profile.displayName)
        }
        if let height = profile.height {
            parts.append(String(format: "身高 %.0fcm", height))
        }
        if profile.biologicalSex != .unspecified {
            parts.append("生理性别 \(profile.biologicalSex.rawValue)")
        }
        if let age = profile.currentAge {
            parts.append("年龄 \(age)岁")
        }
        if let latestBody, let weight = latestBody.weight, weight > 0 {
            parts.append(
                "最新体重 \(weight.formatted(.number.precision(.fractionLength(0 ... 1))))kg"
                    + "（\(latestBody.date.formatted(date: .numeric, time: .omitted))）"
            )
        }
        if !profile.fitnessGoal.isEmpty {
            parts.append("目标 \(profile.fitnessGoal)")
        }
        if let deficit = DailyTargetDeficit.contextClause(
            goal: FitnessGoal(rawValue: profile.fitnessGoal), stored: profile.dailyTargetDeficitKilocalories
        ) {
            parts.append(deficit)
        }
        if !profile.healthNotes.isEmpty {
            parts.append("限制 \(profile.healthNotes)")
        }
        guard !parts.isEmpty else { return "" }
        return "身体信息：\(parts.joined(separator: "；"))"
    }

    private static func gymLine(gyms: [GymProfile], equipment: [GymEquipment]) -> String {
        let current = GymSelection.current(in: gyms)
        let others = gyms.filter { $0.id != current?.id }.map(\.name)
        let othersLine = others.isEmpty ? "" : "\(current == nil ? "已有" : "其他")健身房：\(others.joined(separator: "、"))"
        guard let current else { return othersLine }
        let gear = equipment
            .filter { $0.gymID == current.id }
            .map(\.name)
        let gearText = gear.isEmpty ? "" : "；器械：\(gear.prefix(8).joined(separator: "、"))"
        return joined(["当前健身房：\(current.name)\(gearText)", othersLine])
    }

    private static func activePlanLine(
        programs: [TrainingProgram],
        sessions: [WorkoutSession],
        in context: ModelContext
    ) -> String? {
        guard let program = programs.first else { return nil }
        let last = sessions.first {
            $0.programID == program.id && $0.status == .completed
        }
        guard let programID = program.businessID else { return nil }
        var parts = ["当前课程：\(program.name)（program_id: \(programID)）"]
        if let last {
            let done = last.prescriptionSnapshot.count
            parts.append("上次完成 \(done) 个动作快照")
        }
        return parts.joined(separator: "；")
    }

    private static func activeGuidedLine(sessions: [WorkoutSession]) -> String? {
        guard let active = sessions.first(where: {
            [.draft, .active, .paused].contains($0.status)
        }) else {
            return nil
        }
        let name = active.programNameSnapshot ?? "未命名课程"
        guard let sessionID = active.businessID else { return nil }
        return "进行中带练：\(name) [session_id:\(sessionID)]"
    }

    private static func recentSessionWrites(
        sessionID: UUID,
        workouts: [WorkoutEntry],
        meals: [MealEntry],
        bodies: [BodyEntry]
    ) -> String? {
        var items: [String] = []
        for workout in workouts where workout.sourceSessionID == sessionID {
            guard let recordID = workout.businessID else { continue }
            items.append("训练 \(workout.exercise) [record_id:\(recordID)]")
            if items.count >= 5 {
                break
            }
        }
        for meal in meals where meal.sourceSessionID == sessionID {
            guard let recordID = meal.businessID else { continue }
            items.append("饮食 \(meal.title) [record_id:\(recordID)]")
            if items.count >= 5 {
                break
            }
        }
        for body in bodies where body.sourceSessionID == sessionID {
            guard let recordID = body.businessID else { continue }
            items.append("身体 [record_id:\(recordID)]")
            if items.count >= 5 {
                break
            }
        }
        guard !items.isEmpty else { return nil }
        return "本会话近期写入：\(items.joined(separator: "；"))"
    }

    private static func fetchWorkouts(from start: Date, to end: Date, in context: ModelContext) -> [WorkoutEntry] {
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.externalSource == nil && $0.dailyActivityData == nil && $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 150
        return ((try? context.fetch(descriptor)) ?? []).filter { !$0.isDailyActivity }
    }

    private static func fetchSessionWorkouts(_ sessionID: UUID, before end: Date, in context: ModelContext) -> [WorkoutEntry] {
        let target: UUID? = sessionID
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.sourceSessionID == target && $0.date < end },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 5
        return (try? context.fetch(descriptor)) ?? []
    }

    private static func fetchMeals(from start: Date, to end: Date, limit: Int, in context: ModelContext) -> [MealEntry] {
        var descriptor = FetchDescriptor<MealEntry>(
            predicate: #Predicate { $0.date >= start && $0.date < end },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    private static func fetchRecentManualBodies(
        before dayEnd: Date,
        limit: Int,
        in context: ModelContext
    ) -> [BodyEntry] {
        var descriptor = FetchDescriptor<BodyEntry>(
            predicate: #Predicate { $0.externalSource == nil && $0.date < dayEnd },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    private static func fetchRecentSessions(
        before dayEnd: Date,
        limit: Int,
        in context: ModelContext
    ) -> [WorkoutSession] {
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.startedAt < dayEnd },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    private static func fetchRecent<T: PersistentModel>(
        _ type: T.Type,
        sort: KeyPath<T, Date>,
        limit: Int,
        in context: ModelContext
    ) -> [T] {
        var descriptor = FetchDescriptor<T>(
            sortBy: [SortDescriptor(sort, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }
}

private struct ContextClock {
    private let dayFormatter = DateFormatter()
    private let timeFormatter = DateFormatter()

    init(calendar: Calendar) {
        for (formatter, format) in [(dayFormatter, "M/d EEE"), (timeFormatter, "HH:mm")] {
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = format
        }
    }

    func day(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }
}
