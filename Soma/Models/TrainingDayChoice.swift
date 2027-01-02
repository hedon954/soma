import Foundation

/// 某天或「下一次」要练的类型。`isNext` 时 `day` 是最早生效日。
struct TrainingDayChoice: Equatable, Sendable {
    var type: String
    var day: String
    var isNext = false
    var writtenAt: Date

    /// `lastTrained` 是目标日之前最近一次训练。
    func applies(on target: String, lastTrained: String?) -> Bool {
        guard isNext else { return day == target }
        return day <= target && (lastTrained ?? "") < day
    }
}

struct TrainingDayResolution: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case indexed, chosen, inferred, predicted, only
    }

    var type: String?
    var source: Source?
    /// 可选类型，当前结果在前。
    var options: [String] = []
}

/// 一类训练最近几次常做的动作和主要肌群。
struct TrainingTypeProfile: Equatable, Sendable {
    struct Exercise: Equatable, Sendable {
        var key: String
        var name: String
        var muscles: [String]
    }

    static let sampleDays = 5

    var type: String
    var exercises: [Exercise]
    var muscles: [String]

    /// `days` 由近到远。
    init(type: String, days: [[Exercise]]) {
        self.type = type
        let perDay = days.map { day in
            var seen = Set<String>()
            return day.filter { seen.insert($0.key).inserted }
        }
        let all = perDay.flatMap { $0 }
        let byKey = Dictionary(all.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        exercises = Self.ranked(all.map(\.key)).compactMap { byKey[$0] }
        muscles = Self.ranked(perDay.flatMap { day in
            var seen = Set<String>()
            return day.flatMap(\.muscles).filter { seen.insert($0).inserted }
        })
    }

    var line: String {
        let names = exercises.prefix(6).map(\.name).joined(separator: "、")
        let focus = muscles.prefix(3).joined(separator: "、")
        return "\(type)：\(names)" + (focus.isEmpty ? "" : "（\(focus)）")
    }

    private static func ranked(_ values: [String]) -> [String] {
        var counts: [String: (count: Int, order: Int)] = [:]
        for (order, value) in values.enumerated() {
            counts[value, default: (0, order)].count += 1
        }
        return counts.sorted { ($0.value.count, $1.value.order) > ($1.value.count, $0.value.order) }.map(\.key)
    }
}

extension TrainingDayComparison {
    struct Inputs {
        var today: String
        var entries: [TrainingDayEntry]
        var choices: [TrainingDayChoice] = []
        var lastTrained: String?
        var inferred: String?
        var scheduled: String?
        var indexedAt: Date?
    }

    static func choice(on day: String, in choices: [TrainingDayChoice], lastTrained: String?) -> TrainingDayChoice? {
        choices.filter { $0.applies(on: day, lastTrained: lastTrained) }.max { $0.writtenAt < $1.writtenAt }
    }

    /// 定下的优先于预测的；都没有就交给用户选。
    static func resolve(_ input: Inputs, fallback: () -> String? = { nil }) -> TrainingDayResolution {
        let earlier = input.entries.filter { $0.day < input.today }.sorted { $0.day > $1.day }
        let known = types(earlier)
        guard !known.isEmpty else { return TrainingDayResolution() }
        let predicted = [input.scheduled].compactMap { $0 } + (earlier.first?.content.nextCandidates ?? [])
        let indexed = input.entries.first { $0.day == input.today }?.type
        let chosen = choice(on: input.today, in: input.choices, lastTrained: input.lastTrained)
        // 索引生成之后才定下的类型优先于索引。
        let isLater = chosen.map { $0.writtenAt > (input.indexedAt ?? .distantPast) } ?? false
        let ranked: [(String?, TrainingDayResolution.Source)] = [
            (isLater ? chosen?.type : nil, .chosen),
            (indexed, .indexed),
            (chosen?.type, .chosen),
            (input.inferred, .inferred)
        ]
        func first(_ list: [(String?, TrainingDayResolution.Source)]) -> (String, TrainingDayResolution.Source)? {
            list.lazy.compactMap { type, source in type.flatMap { known.contains($0) ? ($0, source) : nil } }.first
        }
        let picked = first(ranked) ?? first([(fallback(), .inferred)] + predicted.map { ($0, .predicted) }
            + [(known.count == 1 ? known[0] : nil, .only)])
        var seen = Set<String>()
        let options = ([picked?.0].compactMap { $0 } + predicted + known).filter { known.contains($0) && seen.insert($0).inserted }
        return TrainingDayResolution(type: picked?.0, source: picked?.1, options: options)
    }

    /// 没有教练参与时的朴素兜底：只有唯一一类重合最多才采用。
    static func overlapping(_ current: Set<String>, in profiles: [TrainingTypeProfile]) -> String? {
        let scored = profiles.map { ($0.type, current.intersection($0.exercises.map(\.key)).count) }.sorted { $0.1 > $1.1 }
        guard let best = scored.first, best.1 > 0, scored.dropFirst().first?.1 != best.1 else { return nil }
        return best.0
    }
}
