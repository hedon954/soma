import Foundation

/// ADR 0174：业务快照按固定段名切分，逐段去重。
struct AgentContextSection: Equatable, Sendable {
    var name: String
    var body: String
}

enum AgentContextSections {
    static let marker = "【快照·"
    static let reusedBody = "（沿用前文）"
    static let clearedBody = "（已清空）"
    static let todayName = "当日"

    static func render(_ sections: [AgentContextSection]) -> String {
        sections.compactMap { section in
            let body = section.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return nil }
            return "\(marker)\(section.name)】\n\(body.replacingOccurrences(of: marker, with: "【"))"
        }.joined(separator: "\n")
    }

    /// 不是分段格式时返回 nil，调用方沿用整份比较。
    static func parse(_ text: String) -> [AgentContextSection]? {
        guard text.hasPrefix(marker) else { return nil }
        var sections: [AgentContextSection] = []
        var lines: [Substring] = []
        func flush() {
            guard !sections.isEmpty else { return }
            sections[sections.count - 1].body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            lines = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix(marker), line.hasSuffix("】") {
                flush()
                sections.append(AgentContextSection(name: String(line.dropFirst(marker.count).dropLast()), body: ""))
            } else {
                lines.append(line)
            }
        }
        flush()
        return sections
    }

    static func appending(_ extra: String?, to name: String, in text: String) -> String {
        guard let extra = extra?.trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty else { return text }
        guard var sections = parse(text) else {
            return text.isEmpty ? render([.init(name: name, body: extra)]) : text + "\n" + extra
        }
        if let index = sections.firstIndex(where: { $0.name == name }) {
            sections[index].body += "\n" + extra
        } else {
            sections.append(.init(name: name, body: extra))
        }
        return render(sections)
    }

    static func removing(_ name: String, from text: String) -> String {
        guard let sections = parse(text), sections.contains(where: { $0.name == name }) else { return text }
        return render(sections.filter { $0.name != name })
    }

    /// 按时间顺序吸收一份已发出的快照，得到模型此刻掌握的各段内容。
    static func absorb(_ text: String, into known: inout [String: String]) {
        guard let sections = parse(text) else {
            known = [:]
            return
        }
        for section in sections where section.body != reusedBody {
            known[section.name] = section.body == clearedBody ? nil : section.body
        }
    }

    /// 全部未变时返回 nil。
    static func delta(_ current: [AgentContextSection], known: [String: String]) -> String? {
        let names = Set(current.map(\.name))
        let cleared = known.keys.filter { !names.contains($0) }.sorted()
        guard !cleared.isEmpty || current.contains(where: { known[$0.name] != $0.body }) else { return nil }
        let emitted = current.map { section in
            known[section.name] == section.body ? AgentContextSection(name: section.name, body: reusedBody) : section
        } + cleared.map { AgentContextSection(name: $0, body: clearedBody) }
        return render(emitted)
    }
}

/// 上下文取数的纯规则，只控制规模。
enum AgentContextSelection {
    static let recentDays = 6
    static let olderDays = 60
    static let similarWindowMinutes = 90
    static let similarLimit = 10

    /// `rows` 由新到旧。保留预算内最新的整行。
    static func fit(_ rows: [String], budget: Int) -> (kept: [String], omitted: Int) {
        var used = 0
        var kept: [String] = []
        for row in rows {
            guard used + row.count + 1 <= budget || kept.isEmpty else { break }
            used += row.count + 1
            kept.append(kept.isEmpty && row.count > budget ? String(row.prefix(budget)) + "…" : row)
        }
        return (kept, rows.count - kept.count)
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func clockDistance(_ lhs: Int, _ rhs: Int) -> Int {
        let gap = abs(lhs - rhs) % 1440
        return min(gap, 1440 - gap)
    }

    /// 选取中心取整到小时，减少同一会话内的抖动。
    static func roundedHourMinute(_ date: Date, calendar: Calendar) -> Int {
        ((minuteOfDay(date, calendar: calendar) + 30) / 60 % 24) * 60
    }

    static func similarTime<T>(_ items: [T], around center: Date, calendar: Calendar, date: (T) -> Date) -> [T] {
        let anchor = roundedHourMinute(center, calendar: calendar)
        return Array(items
            .filter { clockDistance(minuteOfDay(date($0), calendar: calendar), anchor) <= similarWindowMinutes }
            .sorted { date($0) > date($1) }
            .prefix(similarLimit))
    }
}
