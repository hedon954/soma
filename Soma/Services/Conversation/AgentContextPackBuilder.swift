import Foundation
import SwiftData

/// ADR 0047：确定性上下文包，替代两行 structuredContext。
enum AgentContextPackFocus: Sendable {
    case full
    case meals
    case workouts
    case trends

    init(skillID: String?) {
        switch skillID {
        case AgentSkill.nutritionAnalysis.rawValue:
            self = .meals
        case AgentSkill.workoutLogging.rawValue:
            self = .workouts
        case AgentSkill.trendAnalysis.rawValue:
            self = .trends
        default:
            self = .full
        }
    }
}

@MainActor
enum AgentContextPackBuilder {
    static let maximumCharacters = 2800

    static func build(
        gyms: [GymProfile],
        equipment: [GymEquipment],
        in context: ModelContext,
        sessionID: UUID? = nil,
        businessDate: Date = .now,
        timeZone: TimeZone = .current,
        focus: AgentContextPackFocus = .full
    ) -> String {
        try? BusinessIDAllocator.assignMissingIDs(in: context)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let dayStart = calendar.startOfDay(for: businessDate)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? businessDate

        let workouts = fetchRecentWorkouts(
            before: dayEnd,
            limit: 40,
            in: context
        )
        let meals = fetchRecentMeals(
            before: dayEnd,
            limit: 40,
            in: context
        )
        let bodies = fetchRecentManualBodies(
            before: dayEnd,
            limit: 14,
            in: context
        )
        let latestWeightBody = latestRecordedWeight(before: dayEnd, in: context)
        let profiles = fetchRecent(
            UserProfile.self,
            sort: \UserProfile.updatedAt,
            limit: 1,
            in: context
        )
        var programDescriptor = FetchDescriptor<TrainingProgram>(
            predicate: #Predicate { $0.statusRaw == "active" },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        programDescriptor.fetchLimit = 10
        let programs = (try? context.fetch(programDescriptor)) ?? []
        let sessions = fetchRecentSessions(
            before: dayEnd,
            limit: 8,
            in: context
        )
        let definitions = exerciseDefinitions(
            for: workouts,
            in: context
        )

        var sections: [String] = []
        sections.append(profileLine(profiles.first, latestBody: latestWeightBody))
        sections.append(EnergyContextPrompt.userFacts(in: context, date: businessDate, calendar: calendar))
        if focus == .full || focus == .workouts {
            sections.append(gymLine(gyms: gyms, equipment: equipment))
            sections.append(dayWorkoutLine(
                workouts: workouts,
                businessDate: businessDate,
                calendar: calendar,
                definitions: definitions
            ))
        }
        if focus == .full || focus == .meals || focus == .trends {
            sections.append(dayMealLine(
                meals: meals,
                businessDate: businessDate,
                calendar: calendar
            ))
        }
        if focus == .full || focus == .workouts || focus == .trends {
            if let recentDays = recentTrainingDays(
                workouts: workouts,
                calendar: calendar,
                limit: 3
            ) {
                sections.append(recentDays)
            }
        }
        if focus == .full || focus == .trends {
            if let weight = weightTrendLine(bodies: bodies) {
                sections.append(weight)
            }
        }
        if focus == .full || focus == .workouts {
            if let plan = activePlanLine(programs: programs, sessions: sessions, in: context) {
                sections.append(plan)
            }
            if let guided = activeGuidedLine(sessions: sessions) {
                sections.append(guided)
            }
        }
        if let sessionID,
           let writes = recentSessionWrites(
               sessionID: sessionID,
               workouts: workouts,
               meals: meals,
               bodies: bodies
           )
        {
            sections.append(writes)
        }

        return truncate(sections.filter { !$0.isEmpty }.joined(separator: "\n"))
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
        guard let profile else { return "" }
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
        guard let current = GymSelection.current(in: gyms) else { return "" }
        let gear = equipment
            .filter { $0.gymID == current.id }
            .map(\.name)
        let gearText = gear.isEmpty ? "" : "；器械：\(gear.prefix(8).joined(separator: "、"))"
        return "当前健身房：\(current.name)\(gearText)"
    }

    private static func dayWorkoutLine(
        workouts: [WorkoutEntry],
        businessDate: Date,
        calendar: Calendar,
        definitions: [ExerciseDefinition]
    ) -> String {
        let values = workouts.filter {
            calendar.isDate($0.date, inSameDayAs: businessDate)
        }
        guard !values.isEmpty else { return "" }
        let exerciseBusinessIDs = Dictionary(
            uniqueKeysWithValues: definitions.compactMap { definition in
                definition.businessID.map { (definition.id, $0) }
            }
        )
        let rows = values.prefix(12).compactMap { workout -> String? in
            guard let recordID = workout.businessID else { return nil }
            let detail = workout.setEvidenceSummary
                ?? workout.durationMinutes.map { "\($0)分钟" }
                ?? "仅动作"
            let exercisePart = workout.exerciseID
                .flatMap { exerciseBusinessIDs[$0] }
                .map { "，exercise_id: \($0)" } ?? ""
            return "\(workout.exercise)（\(detail)，record_id: \(recordID)\(exercisePart)）"
        }
        return "Session 业务日训练：\(rows.joined(separator: "；"))"
    }

    private static func dayMealLine(
        meals: [MealEntry],
        businessDate: Date,
        calendar: Calendar
    ) -> String {
        let values = meals.filter {
            calendar.isDate($0.date, inSameDayAs: businessDate)
        }
        guard !values.isEmpty else { return "" }
        let rows = values.prefix(12).compactMap { meal -> String? in
            guard let recordID = meal.businessID else { return nil }
            let calories = meal.calories.map { "\($0)kcal，" } ?? ""
            let time = clockText(meal.date, calendar: calendar)
            return "\(meal.mealType) \(meal.title)（\(calories)record_id: \(recordID)，\(time)）"
        }
        return "Session 业务日饮食：\(rows.joined(separator: "；"))"
    }

    private static func recentTrainingDays(
        workouts: [WorkoutEntry],
        calendar: Calendar,
        limit: Int
    ) -> String? {
        let local = workouts.filter { $0.externalSource == nil && !$0.isDailyActivity }
        let grouped = Dictionary(grouping: local) {
            calendar.startOfDay(for: $0.date)
        }
        let days = grouped.keys.sorted(by: >).prefix(limit)
        guard !days.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M/d"
        let lines = days.compactMap { day -> String? in
            let dayWorkouts = grouped[day] ?? []
            let items = dayWorkouts.prefix(4).compactMap { workout -> String? in
                guard let recordID = workout.businessID else { return nil }
                let weight = workout.representativeWeight
                    .map { " \($0.formatted(.number.precision(.fractionLength(0 ... 1))))kg" }
                    ?? ""
                return "\(workout.exercise)\(weight) record_id:\(recordID)"
            }
            guard !items.isEmpty else { return nil }
            let extra = dayWorkouts.count > 4 ? " 等\(dayWorkouts.count)项" : ""
            return "\(formatter.string(from: day)) \(items.joined(separator: "、"))\(extra)"
        }
        guard !lines.isEmpty else { return nil }
        return "最近训练日索引：\(lines.joined(separator: "；"))（完整周期统计或更早记录请调用 get_training_summary / list_workouts）"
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

    private static func weightTrendLine(bodies: [BodyEntry]) -> String? {
        let weights = bodies.compactMap(\.weight).prefix(5)
        guard let latest = weights.first else { return nil }
        if weights.count >= 2, let oldest = weights.last {
            let delta = latest - oldest
            let sign = delta >= 0 ? "+" : ""
            return "体重：\(latest.formatted(.number.precision(.fractionLength(0 ... 1))))kg（近测 \(sign)\(delta.formatted(.number.precision(.fractionLength(0 ... 1))))kg）"
        }
        return "体重：\(latest.formatted(.number.precision(.fractionLength(0 ... 1))))kg"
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

    private static func clockText(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
            .locale(Locale(identifier: "zh_CN"))
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    private static func truncate(_ text: String) -> String {
        guard text.count > maximumCharacters else { return text }
        let end = text.index(text.startIndex, offsetBy: maximumCharacters)
        return String(text[..<end]) + "…"
    }

    private static func fetchRecentWorkouts(
        before dayEnd: Date,
        limit: Int,
        in context: ModelContext
    ) -> [WorkoutEntry] {
        var descriptor = FetchDescriptor<WorkoutEntry>(
            predicate: #Predicate { $0.dailyActivityData == nil && $0.date < dayEnd },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit * 2
        let rows = ((try? context.fetch(descriptor)) ?? []).filter { !$0.isDailyActivity }
        return Array(rows.prefix(limit))
    }

    private static func fetchRecentMeals(
        before dayEnd: Date,
        limit: Int,
        in context: ModelContext
    ) -> [MealEntry] {
        var descriptor = FetchDescriptor<MealEntry>(
            predicate: #Predicate { $0.date < dayEnd },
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
