import Foundation
import SwiftData

struct TrainingDayArrangementOutput: Decodable, Equatable {
    var content: String
    var startDay: String
    var endDay: String
    var nature: String?

    enum CodingKeys: String, CodingKey {
        case content, nature
        case startDay = "start_day"
        case endDay = "end_day"
    }
}

struct TrainingDayIndexOutput: Decodable, Equatable {
    typealias Arrangement = TrainingDayArrangementOutput

    var content: TrainingDayContent
    var arrangements: [Arrangement]

    enum CodingKeys: String, CodingKey {
        case summary, nature, tags, arrangements
        case primaryTag = "primary_tag"
        case nextCandidates = "next_candidates"
    }

    init(content: TrainingDayContent, arrangements: [Arrangement] = []) {
        self.content = content
        self.arrangements = arrangements
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        content = try TrainingDayContent(
            summary: values.decode(String.self, forKey: .summary),
            nature: values.decode(TrainingDayNature.self, forKey: .nature),
            tags: values.decodeIfPresent([TrainingDayTag].self, forKey: .tags) ?? [],
            primaryTag: values.decodeIfPresent(String.self, forKey: .primaryTag) ?? "",
            nextCandidates: values.decodeIfPresent([String].self, forKey: .nextCandidates) ?? []
        ).normalized()
        arrangements = (try? values.decodeIfPresent([Arrangement].self, forKey: .arrangements)) ?? []
    }

    static func parse(_ text: String) throws -> TrainingDayIndexOutput {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let output = try? JSONDecoder().decode(Self.self, from: Data(text[start ... end].utf8)),
              !output.content.primaryTag.isEmpty, !output.content.summary.isEmpty
        else { throw TrainingDayIndexError.invalidOutput }
        return output
    }
}

enum TrainingDayIndexError: PresentableDomainError {
    case invalidOutput

    var errorDescription: String? {
        "模型返回的训练日整理结果无法识别，请稍后重试。"
    }
}

@MainActor
enum TrainingDayIndexGenerator {
    typealias Completion = @MainActor (_ system: String, _ user: String) async throws -> String

    enum Outcome: Equatable {
        case saved, stale, removed
    }

    static func completion(_ ai: AIService) -> Completion {
        { system, user in
            try await ai.completeTextPrompt(system: system, user: user, reason: "训练日索引", tier: .standard, recoverFinalAnswer: true)
        }
    }

    /// 结果返回时输入已变则丢弃。`overwrite` 为用户确认后的整体覆盖。
    static func generate(
        day: String, overwrite: Bool = false, now: Date = .now, calendar: Calendar = .current,
        in context: ModelContext, complete: Completion
    ) async throws -> Outcome {
        let workouts = TrainingDayStore.workouts(on: day, calendar: calendar, in: context)
        guard !workouts.isEmpty else {
            if let index = TrainingDayStore.index(day, in: context) {
                context.delete(index)
                try TrainingDayStore.commit(context)
            }
            return .removed
        }
        let fingerprint = TrainingDayStore.fingerprint(workouts)
        let prompt = userPrompt(day: day, workouts: workouts, overwrite: overwrite, now: now, calendar: calendar, in: context)
        let output = try await TrainingDayIndexOutput.parse(complete(SomaPrompt.text("training_day_index_system_prompt"), prompt))
        try Task.checkCancellation()
        guard TrainingDayStore.fingerprint(TrainingDayStore.workouts(on: day, calendar: calendar, in: context)) == fingerprint else {
            return .stale
        }
        let index = TrainingDayStore.index(day, in: context) ?? {
            let created = TrainingDayIndex(dayKey: day)
            context.insert(created)
            return created
        }()
        if overwrite {
            index.manualFields = []
        }
        var saved = output.content.keeping(index.manualFields, of: index.content)
        let known = Set(TrainingDayStore.entries(in: context).filter { $0.day != day }.map(\.type) + [saved.primaryTag])
        saved.nextCandidates = saved.nextCandidates.filter(known.contains)
        index.content = saved
        index.inputFingerprint = fingerprint
        index.generatedAt = now
        index.status = .ready
        try storeArrangements(output.arrangements, day: day, calendar: calendar, in: context)
        try TrainingDayStore.commit(context)
        return .saved
    }

    private static func storeArrangements(_ items: [TrainingDayIndexOutput.Arrangement], day: String, calendar: Calendar, in context: ModelContext) throws {
        var existing = TrainingDayStore.arrangements(in: context).filter { $0.dayType == nil }
        for item in items.prefix(3) {
            let content = String(item.content.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
            guard !content.isEmpty, TrainingDayKey.date(item.startDay, calendar: calendar) != nil,
                  TrainingDayKey.date(item.endDay, calendar: calendar) != nil,
                  item.startDay <= item.endDay, item.endDay >= day else { continue }
            let nature = item.nature.flatMap(TrainingDayNature.init(rawValue:))
            // 同一时段、同一性质的安排视为重复提取。
            guard !existing.contains(where: { $0.startDay <= item.endDay && item.startDay <= $0.endDay && ($0.nature == nature || $0.content == content) })
            else { continue }
            try existing.append(TrainingDayStore.insertArrangement(content: content, start: item.startDay, end: item.endDay, nature: nature, in: context))
        }
    }

    // MARK: - 输入

    static func userPrompt(day: String, workouts: [WorkoutEntry], overwrite: Bool, now: Date, calendar: Calendar, in context: ModelContext) -> String {
        let entries = TrainingDayStore.entries(in: context)
        let since = TrainingDayKey.offset(day, by: -180, calendar: calendar)
        let others = entries.filter { $0.day != day && $0.day >= since }
        var arrangements = TrainingDayStore.activeArrangements(on: day, in: context).prefix(5).map(arrangementLine)
        if let chosen = TrainingDayStore.chosen(on: day, calendar: calendar, in: context)?.dayType {
            arrangements.insert("- 用户事先定下当天练：\(chosen)", at: 0)
        } else if let inferred = TrainingDayStore.inferred(on: day, in: context) {
            arrangements.insert("- 教练记录时判断当天类型：\(inferred)", at: 0)
        }
        arrangements += TrainingDayStore.activeChoices(from: TrainingDayKey.offset(day, by: 1, calendar: calendar), calendar: calendar, in: context)
            .filter { !$0.isForNext }.prefix(3).map { "- 用户定下 \($0.startDay) 练：\($0.dayType ?? "")" }
        return SomaPrompt.text("training_day_index_user_prompt", [
            "day": TrainingDayKey.labeled(day, calendar: calendar),
            "today_note": day == TrainingDayKey.key(now, calendar: calendar) ? "（今天）" : "",
            "workouts": String(detail(workouts, in: context).prefix(2400)),
            "existing": existing(day: day, overwrite: overwrite, in: context),
            "vocabulary": vocabulary(others, before: day, calendar: calendar, in: context),
            "history": history(before: day, entries: others, calendar: calendar, in: context),
            "arrangements": arrangements.isEmpty ? "无" : arrangements.joined(separator: "\n"),
            "chat": chat(day: day, calendar: calendar, in: context)
        ])
    }

    static func arrangementLine(_ item: TrainingArrangement) -> String {
        "- \(item.startDay) 至 \(item.endDay)：\(item.content)" + (item.nature.map { "（\($0.rawValue)）" } ?? "")
    }

    static func sets(_ workout: WorkoutEntry) -> String {
        let entries = workout.setEntries
        if entries.isEmpty {
            return workout.durationMinutes.map { "\($0)分钟" } ?? "仅动作"
        }
        return WorkoutReceiptFormatter.text(entries, fallbackRest: workout.restSeconds)
    }

    private static func detail(_ workouts: [WorkoutEntry], in context: ModelContext) -> String {
        var lines = workouts.prefix(15).map { workout -> String in
            let muscles = workout.exerciseDefinition?.primaryMuscles.prefix(3).joined(separator: "、") ?? ""
            var line = "- \(workout.exercise)\(muscles.isEmpty ? "" : "[\(muscles)]")：\(sets(workout))"
            if let minutes = workout.durationMinutes, !workout.setEntries.isEmpty {
                line += "，\(minutes)分钟"
            }
            if !workout.notes.isEmpty {
                line += "，备注：\(workout.notes.prefix(60))"
            }
            return line
        }
        lines.append(totals(workouts))
        let programs = Set(workouts.compactMap(\.sourceWorkoutSessionID)).compactMap { TrainingDayStore.session($0, in: context)?.programNameSnapshot }
        if !programs.isEmpty {
            lines.append("课程：\(programs.sorted().joined(separator: "、"))")
        }
        return lines.joined(separator: "\n")
    }

    private static func totals(_ workouts: [WorkoutEntry]) -> String {
        let sets = workouts.compactMap(\.setCount).reduce(0, +)
        let volume = workouts.compactMap(\.estimatedVolume).reduce(0, +)
        return "合计 \(workouts.count) 个动作、\(sets) 组" + (volume > 0 ? "、容量 \(Int(volume))kg" : "")
    }

    private static func existing(day: String, overwrite: Bool, in context: ModelContext) -> String {
        guard let index = TrainingDayStore.index(day, in: context), index.hasContent else { return "无" }
        let content = index.content
        let tags = content.tags.map { "\($0.key)=\($0.value)" }.joined(separator: "，")
        var text = "summary=\(content.summary)；nature=\(content.nature.rawValue)；primary_tag=\(content.primaryTag)；tags: \(tags)"
        let manual = index.manualFields
        if !overwrite, !manual.isEmpty {
            text += "\n用户手动改过：\(manual.map { $0 == .primaryTag ? "primary_tag" : $0.rawValue }.sorted().joined(separator: "、"))"
        }
        return text
    }

    private static func vocabulary(_ entries: [TrainingDayEntry], before day: String, calendar: Calendar, in context: ModelContext) -> String {
        guard !entries.isEmpty else { return "无" }
        func counted(_ values: [String], _ limit: Int) -> String {
            Dictionary(grouping: values, by: { $0 }).map { ($0.key, $0.value.count) }
                .sorted { ($0.1, $1.0) > ($1.1, $0.0) }.prefix(limit).map { "\($0.0)×\($0.1)" }.joined(separator: "、")
        }
        let profiles = TrainingDayStore.profiles(before: day, entries: entries, calendar: calendar, in: context).map { "- " + $0.line }
        let order = entries.filter { $0.day < day }.sorted { $0.day < $1.day }.suffix(20).map { "\(TrainingDayKey.labeled($0.day, calendar: calendar)) \($0.type)" }
        return "类型：\(counted(entries.map(\.type), 15))\n标签：\(counted(entries.flatMap { $0.content.tags.map { "\($0.key)=\($0.value)" } }, 25))"
            + "\n各类型近几次常做的动作（主要肌群）：\n" + profiles.joined(separator: "\n")
            + "\n此前训练顺序（由早到晚）：\n" + order.joined(separator: "\n")
    }

    private static func history(before day: String, entries: [TrainingDayEntry], calendar: Calendar, in context: ModelContext) -> String {
        guard let end = TrainingDayKey.date(day, calendar: calendar), let start = calendar.date(byAdding: .day, value: -60, to: end) else { return "无" }
        let byDay = Dictionary(grouping: TrainingDayStore.workouts(from: start, to: end, in: context)) { TrainingDayKey.key($0.date, calendar: calendar) }
        let indexed = Dictionary(entries.map { ($0.day, $0) }, uniquingKeysWith: { first, _ in first })
        var days = Array(byDay.keys.sorted(by: >).prefix(8))
        for type in TrainingDayComparison.types(entries.filter { $0.day < day }).prefix(6) {
            if let sample = TrainingDayComparison.select(type, before: day, in: entries).entry, !days.contains(sample.day) {
                days.append(sample.day)
            }
        }
        guard !days.isEmpty else { return "无" }
        return days.sorted(by: >).map { key in
            let workouts = byDay[key] ?? TrainingDayStore.workouts(on: key, calendar: calendar, in: context)
            let label = indexed[key].map { "[\($0.type)|\($0.content.nature.rawValue)]" } ?? "[未索引]"
            let body = workouts.prefix(6).map { "\($0.exercise) \(sets($0))" }.joined(separator: " / ")
            return "- \(key) \(label) \(totals(workouts))：\(body.prefix(260))"
        }.joined(separator: "\n")
    }

    private static func chat(day: String, calendar: Calendar, in context: ModelContext) -> String {
        guard let start = TrainingDayKey.date(day, calendar: calendar), let end = calendar.date(byAdding: .day, value: 1, to: start) else { return "无" }
        let coach = ConversationSessionKind.coach.rawValue
        var sessions = FetchDescriptor<ConversationSession>(
            predicate: #Predicate { $0.kindRaw == coach && ($0.businessDate ?? $0.startedAt) >= start && ($0.businessDate ?? $0.startedAt) < end }
        )
        sessions.fetchLimit = 3
        var lines: [String] = []
        for session in (try? context.fetch(sessions)) ?? [] {
            let id: UUID? = session.id
            var descriptor = FetchDescriptor<CoachMessage>(predicate: #Predicate { $0.sessionID == id }, sortBy: [SortDescriptor(\.date, order: .reverse)])
            descriptor.fetchLimit = 30
            let messages = ((try? context.fetch(descriptor)) ?? []).reversed().filter {
                !$0.text.isEmpty && $0.deviceReadKindRaw == nil && !$0.isSystemEventMessage
            }
            lines += messages.map { "\($0.isFromCoach ? "教练" : "用户")：\($0.text.prefix($0.isFromCoach ? 120 : 200))" }
        }
        return lines.isEmpty ? "无" : String(lines.joined(separator: "\n").suffix(1500))
    }
}
