import Foundation

struct TrainingDayEntry: Equatable, Identifiable, Sendable {
    var day: String
    var content: TrainingDayContent

    var id: String {
        day
    }

    var type: String {
        content.primaryTag
    }
}

/// 三个入口共用的对照日选取。
enum TrainingDayComparison {
    struct Selection: Equatable, Sendable {
        var entry: TrainingDayEntry?
        var skippedDeloads: [TrainingDayEntry] = []
        var onlyDeloads = false
    }

    /// 按最近出现排序的类型。
    static func types(_ entries: [TrainingDayEntry]) -> [String] {
        var seen = Set<String>()
        return entries.sorted { $0.day > $1.day }.map(\.type).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 候选类型，首个为默认。`current` 是今天已练或正在带练的动作。
    static func candidates(
        entries: [TrainingDayEntry], today: String, current: Set<String>,
        exercises: (String) -> Set<String>, scheduled: String? = nil
    ) -> [String] {
        let earlier = entries.filter { $0.day < today }.sorted { $0.day > $1.day }
        let known = types(earlier)
        var preferred: [String] = []
        if let indexed = entries.first(where: { $0.day == today }) {
            preferred = [indexed.type]
        } else if !current.isEmpty {
            let scored = known.enumerated().compactMap { order, type -> (type: String, overlap: Int, order: Int)? in
                guard let sample = select(type, before: today, in: earlier).entry else { return nil }
                return (type, exercises(sample.day).intersection(current).count, order)
            }
            if let best = scored.max(by: { ($0.overlap, -$0.order) < ($1.overlap, -$1.order) }), best.overlap > 0 {
                preferred = [best.type]
            } else if let scheduled {
                preferred = [scheduled]
            }
        } else {
            preferred = [scheduled].compactMap { $0 } + (earlier.first?.content.nextCandidates ?? [])
        }
        var seen = Set<String>()
        return (preferred + known).filter { known.contains($0) && seen.insert($0).inserted }
    }

    static func select(_ type: String, before day: String, in entries: [TrainingDayEntry]) -> Selection {
        let matches = entries.filter { $0.type == type && $0.day < day }.sorted { $0.day > $1.day }
        guard let index = matches.firstIndex(where: { $0.content.nature == .regular }) else {
            return Selection(entry: matches.first, onlyDeloads: !matches.isEmpty)
        }
        return Selection(entry: matches[index], skippedDeloads: Array(matches[..<index]))
    }

    static func entryTitle(for type: String) -> String {
        guard let first = type.first else { return "上次同类训练" }
        return first.isASCII ? "上次 \(type)" : "上次\(type)"
    }

    static func earlier(than entry: TrainingDayEntry, in entries: [TrainingDayEntry]) -> TrainingDayEntry? {
        entries.filter { $0.type == entry.type && $0.day < entry.day }.max { $0.day < $1.day }
    }
}

/// 用「记录 → 日期与指纹」表找出受影响的日期。
enum TrainingDayReconciliation {
    struct Mark: Equatable, Sendable {
        var day: String
        var fingerprint: String
    }

    static func affectedDays(old: [UUID: Mark], new: [UUID: Mark]) -> Set<String> {
        var days = Set<String>()
        for (id, mark) in new where old[id] != mark {
            days.insert(mark.day)
            if let previous = old[id] {
                days.insert(previous.day)
            }
        }
        for (id, mark) in old where new[id] == nil {
            days.insert(mark.day)
        }
        return days
    }

    /// 启动时只处理已有索引或功能启用之后的日子。
    static func startupDays(marks: [UUID: Mark], indexed: Set<String>, since: String) -> Set<String> {
        Set(marks.values.map(\.day)).union(indexed).filter { indexed.contains($0) || $0 >= since }
    }
}
