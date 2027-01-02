import Foundation
import SwiftData

struct TrainingDayCardPayload: Codable, Equatable, Sendable {
    struct Exercise: Codable, Equatable, Sendable {
        var name: String
        var sets: String
        var details: [String]?
    }

    static let code = "training_day_card"

    var date: String
    var referenceDate: String
    var dayType: String?
    var nature: TrainingDayNature?
    var summary: String?
    var tags: [TrainingDayTag]
    var exercises: [Exercise]
    var skippedDeloadDates: [String]
    var onlyDeloads: Bool

    enum CodingKeys: String, CodingKey {
        case date, nature, summary, tags, exercises
        case referenceDate = "reference_date"
        case dayType = "day_type"
        case skippedDeloadDates = "skipped_deload_dates"
        case onlyDeloads = "only_deloads"
    }

    @MainActor
    static func make(
        day: String, reference: String, selection: TrainingDayComparison.Selection? = nil, includesDetails: Bool = false,
        calendar: Calendar = .current, in context: ModelContext
    ) -> TrainingDayCardPayload? {
        let workouts = TrainingDayStore.workouts(on: day, calendar: calendar, in: context)
        guard !workouts.isEmpty else { return nil }
        let content = TrainingDayStore.index(day, in: context).flatMap { $0.hasContent ? $0.content : nil }
        return TrainingDayCardPayload(
            date: day, referenceDate: reference, dayType: content?.primaryTag, nature: content?.nature,
            summary: content?.summary, tags: content?.tags ?? [],
            exercises: workouts.map { workout in
                let entries = workout.setEntries
                return Exercise(
                    name: workout.exercise,
                    sets: entries.isEmpty ? TrainingDayIndexGenerator.sets(workout) : WorkoutHistoryFormatter.text(for: workout),
                    details: includesDetails ? entries.map(detail) : nil
                )
            },
            skippedDeloadDates: selection?.skippedDeloads.map(\.day) ?? [], onlyDeloads: selection?.onlyDeloads ?? false
        )
    }

    private static func detail(_ entry: WorkoutSetEvidence) -> String {
        let side = entry.side.flatMap { $0 == .none ? nil : $0.rawValue }
        let weight = entry.externalWeightKG.map { "\($0.formatted(.number.grouping(.never)))kg" }
        let target = entry.reps.map { "\($0)次" } ?? entry.durationSeconds.map { "\($0)秒" }
        let rest = entry.restSeconds.flatMap { $0 > 0 ? "休\($0)秒" : nil }
        return [side, weight, target, rest].compactMap { $0 }.joined(separator: " ")
    }
}

@MainActor
extension ConversationRecorder {
    private static var trainingCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AgentTimestamp.timeZone
        return calendar
    }

    private static func invalidDay(_ field: String) -> AgentToolResult {
        .failure("\(field) 必须是 yyyy-MM-dd。", code: "invalid_argument", field: field)
    }

    private static func unknownType(_ entries: [TrainingDayEntry]) -> AgentToolResult {
        let types = TrainingDayComparison.types(entries)
        return .failure(
            types.isEmpty ? "还没有训练日索引，请改用 list_workouts 或传 date。" : "没有这个训练日类型。可用类型：\(types.joined(separator: "、"))",
            code: "not_found", field: "day_type"
        )
    }

    static func listTrainingDays(_ arguments: AgentToolArguments, in context: ModelContext) -> AgentToolResult {
        for (field, value) in [("date_from", arguments.dateFrom), ("date_to", arguments.dateTo)] {
            if let value, TrainingDayKey.date(value) == nil {
                return invalidDay(field)
            }
        }
        let entries = TrainingDayStore.entries(in: context)
        if let type = arguments.dayType, !entries.contains(where: { $0.type == type }) {
            return unknownType(entries)
        }
        let matches = entries.filter { entry in
            (arguments.dayType == nil || entry.type == arguments.dayType)
                && (arguments.nature == nil || entry.content.nature.rawValue == arguments.nature)
                && entry.day >= (arguments.dateFrom ?? "") && entry.day <= (arguments.dateTo ?? "9999")
                && (arguments.tag.map { tag in entry.content.tags.contains { $0.value == tag || $0.key == tag } } ?? true)
        }
        let includesSets = arguments.includeSets == true
        let limit = includesSets ? min(max(arguments.limit ?? 6, 1), 8) : min(max(arguments.limit ?? 10, 1), 30)
        let offset = min(cursorOffset(arguments.cursor), matches.count)
        let items = matches.enumerated().map { position, entry in
            var item = trainingDayJSON(entry)
            if includesSets, (offset ..< offset + limit).contains(position) {
                item["exercises"] = .array(TrainingDayStore.workouts(on: entry.day, calendar: trainingCalendar, in: context).map {
                    .string("\($0.exercise)：\(TrainingDayIndexGenerator.sets($0))")
                })
            }
            return item
        }
        var result = pagedResult(items, noun: "训练日", arguments: arguments, limit: limit)
        if case var .object(data)? = result.data {
            data["available_types"] = .array(TrainingDayComparison.types(entries).map(AgentJSONValue.string))
            result.data = .object(data)
        }
        return result
    }

    private static func trainingDayJSON(_ entry: TrainingDayEntry) -> [String: AgentJSONValue] {
        [
            "date": .string(entry.day), "day_type": .string(entry.type), "nature": .string(entry.content.nature.rawValue),
            "summary": .string(entry.content.summary),
            "tags": .array(entry.content.tags.map { .string("\($0.key)=\($0.value)") })
        ]
    }

    static func showTrainingDay(_ arguments: AgentToolArguments, source: TypedAgentToolSource, in context: ModelContext) -> AgentToolResult {
        let calendar = trainingCalendar
        let today = TrainingDayKey.key(source.date, calendar: calendar)
        var selection: TrainingDayComparison.Selection?
        var basis = ""
        let day: String
        if let date = arguments.date {
            guard TrainingDayKey.date(date, calendar: calendar) != nil else { return invalidDay("date") }
            day = date
        } else {
            let entries = TrainingDayStore.entries(in: context)
            if let type = arguments.dayType, !entries.contains(where: { $0.type == type }) {
                return unknownType(entries)
            }
            let resolved = TrainingDayStore.resolve(today: today, entries: entries, calendar: calendar, in: context)
            guard let type = arguments.dayType ?? resolved.type else {
                if resolved.options.isEmpty {
                    return .failure("还没有可对照的训练日，请改用 list_workouts 或传 date。", code: "not_found", field: "day_type")
                }
                return .failure(
                    "今天练哪类还不确定。能从对话判断就传 day_type，否则问用户。可选：\(resolved.options.joined(separator: "、"))",
                    code: "day_type_required", field: "day_type"
                )
            }
            if arguments.dayType == nil, resolved.source == .predicted {
                basis = "按预计今天练「\(type)」选取。"
            }
            let picked = TrainingDayComparison.select(type, before: today, in: entries)
            guard let entry = picked.entry else {
                return .failure("「\(type)」在今天之前没有可对照的训练。", code: "not_found", field: "day_type")
            }
            selection = picked
            day = entry.day
        }
        guard let payload = TrainingDayCardPayload.make(day: day, reference: today, selection: selection, includesDetails: true, calendar: calendar, in: context) else {
            return .failure("\(day) 没有训练记录。", code: "not_found", field: "date")
        }
        var note = basis
        if !payload.skippedDeloadDates.isEmpty {
            note += "已跳过更近的减载日 \(payload.skippedDeloadDates.joined(separator: "、"))。"
        } else if payload.onlyDeloads {
            note += "该类型只有减载日。"
        }
        return .success("已向用户展示 \(day) 的训练对照卡。\(note)", code: TrainingDayCardPayload.code, data: .encoding(payload))
    }

    /// 带 `day_type` 的安排表示某天或下一次练哪类。
    private static func saveTrainingChoice(_ arguments: AgentToolArguments, existing: TrainingArrangement?, source: TypedAgentToolSource,
                                           in context: ModelContext) throws -> AgentToolResult
    {
        let calendar = trainingCalendar
        let today = TrainingDayKey.key(source.date, calendar: calendar)
        var day = arguments.dateFrom
        if day == nil, let existing, !existing.isForNext {
            day = existing.startDay
        }
        if let day {
            guard TrainingDayKey.date(day, calendar: calendar) != nil else { return invalidDay("date_from") }
        }
        if arguments.cancel == true {
            let target = existing ?? (day == nil ? TrainingDayStore.choice(slot: nil, in: context) : TrainingDayStore.chosen(on: day ?? today, calendar: calendar, in: context))
            guard let target else { return .failure("这里没有定下的训练类型。", code: "not_found", field: "arrangement_id") }
            let content = target.content
            try TrainingDayStore.delete(target, in: context)
            return .success("已取消：\(content)。")
        }
        let entries = TrainingDayStore.entries(in: context)
        let type = (arguments.dayType ?? existing?.dayType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard entries.contains(where: { $0.type == type }) else { return unknownType(entries) }
        if let end = arguments.dateTo, end != day {
            return .failure("带 day_type 的安排只对应一天，请省略 date_to；跨多天的安排另存一条。", code: "invalid_argument", field: "date_to")
        }
        if let day, day < today {
            return .failure("只能为今天或以后定下训练类型。", code: "invalid_argument", field: "date_from")
        }
        if let existing, existing !== TrainingDayStore.choice(slot: day, in: context) {
            context.delete(existing)
        }
        let item = try TrainingDayStore.choose(type, on: day, today: today, turnID: source.turnID, calendar: calendar, in: context)
        return .success("已定下：\(day ?? "下一次")练「\(type)」。", data: .object(["arrangement_id": businessIDValue(item.businessID), "day_type": .string(type)]))
    }

    /// 类型无效时忽略，不影响记录本身。
    static func inferTrainingType(_ type: String?, on date: Date, turnID: UUID?, in context: ModelContext) {
        guard let type = type?.trimmingCharacters(in: .whitespacesAndNewlines), !type.isEmpty,
              TrainingDayStore.entries(in: context).contains(where: { $0.type == type }) else { return }
        try? TrainingDayStore.infer(type, on: TrainingDayKey.key(date, calendar: trainingCalendar), turnID: turnID, in: context)
    }

    static func saveTrainingArrangement(_ arguments: AgentToolArguments, source: TypedAgentToolSource, in context: ModelContext) -> AgentToolResult {
        var existing: TrainingArrangement?
        if let id = arguments.arrangementID {
            guard let found = TrainingDayStore.arrangements(in: context).first(where: { $0.businessID == id && $0.isInferred != true }) else {
                return .failure("没有找到这条安排。", code: "not_found", field: "arrangement_id")
            }
            existing = found
        }
        do {
            let cancelsChoice = existing == nil && arguments.cancel == true && arguments.dateFrom != nil
            if arguments.dayType != nil || existing?.dayType != nil || cancelsChoice {
                return try saveTrainingChoice(arguments, existing: existing, source: source, in: context)
            }
            if arguments.cancel == true {
                guard let existing else { return .failure("取消安排需要 arrangement_id。", code: "invalid_argument", field: "arrangement_id") }
                let content = existing.content
                try TrainingDayStore.delete(existing, in: context)
                return .success("已取消训练安排：\(content)。")
            }
            let content = String((arguments.content ?? existing?.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
            let start = arguments.dateFrom ?? existing?.startDay ?? ""
            let end = arguments.dateTo ?? existing?.endDay ?? start
            guard !content.isEmpty else { return .failure("content 不能为空。", code: "invalid_argument", field: "content") }
            guard TrainingDayKey.date(start) != nil else { return invalidDay("date_from") }
            guard TrainingDayKey.date(end) != nil, start <= end else {
                return .failure("date_to 必须是不早于 date_from 的 yyyy-MM-dd。", code: "invalid_argument", field: "date_to")
            }
            let nature = arguments.nature.flatMap(TrainingDayNature.init(rawValue:)) ?? existing?.nature
            let item: TrainingArrangement
            if let existing {
                existing.content = content
                existing.startDay = start
                existing.endDay = end
                existing.nature = nature
                item = existing
            } else {
                item = try TrainingDayStore.insertArrangement(content: content, start: start, end: end, nature: nature, turnID: source.turnID, in: context)
            }
            try TrainingDayStore.commit(context)
            return .success("已记下训练安排：\(start) 至 \(end) \(content)。", data: .object(["arrangement_id": businessIDValue(item.businessID)]))
        } catch {
            context.rollback()
            return .failure("训练安排未保存，请重试。", code: "save_failed")
        }
    }
}
