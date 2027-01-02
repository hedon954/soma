import Foundation
import SwiftData

enum TrainingDayNature: String, Codable, CaseIterable, Identifiable, Sendable {
    case regular, deload

    var id: String {
        rawValue
    }

    var title: String {
        self == .regular ? "常规" : "减载"
    }
}

struct TrainingDayTag: Codable, Hashable, Sendable {
    var key: String
    var value: String
}

enum TrainingDayIndexStatus: String, Codable, Sendable {
    case pending, ready, failed
}

enum TrainingDayField: String, CaseIterable, Sendable {
    case summary, nature, tags, primaryTag
}

/// 索引内容的值类型，供生成、编辑和对照共用。
struct TrainingDayContent: Equatable, Sendable {
    var summary = ""
    var nature = TrainingDayNature.regular
    var tags: [TrainingDayTag] = []
    var primaryTag = ""
    var nextCandidates: [String] = []

    static let tagLimit = 5
    static let candidateLimit = 3

    /// 只做体积和一致性约束：主标签必须是某个标签值。
    func normalized() -> TrainingDayContent {
        func clean(_ text: String, _ limit: Int) -> String {
            String(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(limit))
        }
        var result = self
        result.summary = clean(summary, 80)
        var seen = Set<TrainingDayTag>()
        result.tags = Array(tags.map { TrainingDayTag(key: clean($0.key, 12), value: clean($0.value, 16)) }
            .filter { !$0.key.isEmpty && !$0.value.isEmpty && seen.insert($0).inserted }.prefix(Self.tagLimit))
        result.primaryTag = clean(primaryTag, 16)
        if result.primaryTag.isEmpty {
            result.primaryTag = result.tags.first?.value ?? ""
        } else if !result.tags.contains(where: { $0.value == result.primaryTag }) {
            result.tags = Array(([TrainingDayTag(key: "类型", value: result.primaryTag)] + result.tags).prefix(Self.tagLimit))
        }
        var names = Set<String>()
        result.nextCandidates = Array(nextCandidates.map { clean($0, 16) }.filter { !$0.isEmpty && names.insert($0).inserted }.prefix(Self.candidateLimit))
        return result
    }

    func changedFields(from old: TrainingDayContent) -> Set<TrainingDayField> {
        var fields = Set<TrainingDayField>()
        if summary != old.summary {
            fields.insert(.summary)
        }
        if nature != old.nature {
            fields.insert(.nature)
        }
        if tags != old.tags {
            fields.insert(.tags)
        }
        if primaryTag != old.primaryTag {
            fields.insert(.primaryTag)
        }
        return fields
    }

    /// 自动更新保留用户手动改过的字段。
    func keeping(_ manual: Set<TrainingDayField>, of current: TrainingDayContent) -> TrainingDayContent {
        var result = self
        if manual.contains(.summary) {
            result.summary = current.summary
        }
        if manual.contains(.nature) {
            result.nature = current.nature
        }
        if manual.contains(.tags) {
            result.tags = current.tags
        }
        if manual.contains(.primaryTag) || (manual.contains(.tags) && !current.tags.contains { $0.value == result.primaryTag }) {
            result.primaryTag = current.primaryTag
        }
        return result.normalized()
    }
}

enum TrainingDayCoding {
    static func encode(_ value: some Encodable) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    static func decode<T: Decodable>(_ data: Data) -> T? {
        data.isEmpty ? nil : try? JSONDecoder().decode(T.self, from: data)
    }
}

enum TrainingDayKey {
    static func key(_ date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard key.count == 10, parts.count == 3 else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        guard let date = gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              Self.key(date, calendar: gregorian) == key else { return nil }
        return date
    }

    static func offset(_ key: String, by days: Int, calendar: Calendar = .current) -> String {
        guard let date = date(key, calendar: calendar) else { return key }
        return Self.key(calendar.date(byAdding: .day, value: days, to: date) ?? date, calendar: calendar)
    }

    static func labeled(_ key: String, calendar: Calendar = .current) -> String {
        guard let date = date(key, calendar: calendar) else { return key }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return "\(key) \(ChineseWeekday.name(for: date, calendar: gregorian))"
    }

    static func distance(from earlier: String, to later: String, calendar: Calendar = .current) -> Int {
        guard let start = date(earlier, calendar: calendar), let end = date(later, calendar: calendar) else { return 0 }
        return calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }
}

/// ADR 0181：每个训练日一条索引。
@Model
final class TrainingDayIndex {
    @Attribute(.unique) var dayKey: String
    var summary: String
    var natureRaw: String
    var tagsData: Data
    var primaryTag: String
    var nextCandidatesData: Data
    var manualFieldsRaw: String
    var inputFingerprint: String
    var generatedAt: Date?
    var statusRaw: String

    init(dayKey: String, status: TrainingDayIndexStatus = .pending) {
        self.dayKey = dayKey
        summary = ""
        natureRaw = TrainingDayNature.regular.rawValue
        tagsData = Data()
        primaryTag = ""
        nextCandidatesData = Data()
        manualFieldsRaw = ""
        inputFingerprint = ""
        statusRaw = status.rawValue
    }

    var status: TrainingDayIndexStatus {
        get { TrainingDayIndexStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    var hasContent: Bool {
        !primaryTag.isEmpty
    }

    var content: TrainingDayContent {
        get {
            TrainingDayContent(
                summary: summary, nature: TrainingDayNature(rawValue: natureRaw) ?? .regular,
                tags: TrainingDayCoding.decode(tagsData) ?? [], primaryTag: primaryTag,
                nextCandidates: TrainingDayCoding.decode(nextCandidatesData) ?? []
            )
        }
        set {
            summary = newValue.summary
            natureRaw = newValue.nature.rawValue
            tagsData = TrainingDayCoding.encode(newValue.tags)
            primaryTag = newValue.primaryTag
            nextCandidatesData = TrainingDayCoding.encode(newValue.nextCandidates)
        }
    }

    var manualFields: Set<TrainingDayField> {
        get { Set(manualFieldsRaw.split(separator: ",").compactMap { TrainingDayField(rawValue: String($0)) }) }
        set { manualFieldsRaw = newValue.map(\.rawValue).sorted().joined(separator: ",") }
    }
}

@Model
final class TrainingArrangement: BusinessIdentifiedModel {
    var id: UUID
    var businessID: Int64?
    var content: String
    var startDay: String
    var endDay: String
    var natureRaw: String?
    var sourceTurnID: UUID?
    var createdAt: Date
    /// 有值时这是一条「练哪类」的选择；`endDay` 为空表示下一次。
    var dayType: String?
    /// 教练记录训练时顺带判断的类型，区别于用户定下的。
    var isInferred: Bool?

    init(id: UUID = UUID(), content: String, startDay: String, endDay: String, nature: TrainingDayNature? = nil, sourceTurnID: UUID? = nil, createdAt: Date = .now) {
        self.id = id
        self.content = content
        self.startDay = startDay
        self.endDay = endDay
        natureRaw = nature?.rawValue
        self.sourceTurnID = sourceTurnID
        self.createdAt = createdAt
    }

    var nature: TrainingDayNature? {
        get { natureRaw.flatMap(TrainingDayNature.init(rawValue:)) }
        set { natureRaw = newValue?.rawValue }
    }

    func covers(_ day: String) -> Bool {
        startDay <= day && day <= endDay
    }

    var isForNext: Bool {
        dayType != nil && endDay.isEmpty
    }

    var choice: TrainingDayChoice? {
        dayType.map { TrainingDayChoice(type: $0, day: startDay, isNext: isForNext, writtenAt: createdAt) }
    }
}
