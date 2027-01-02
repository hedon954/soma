import Foundation

/// 面向模型的时间统一输出为带本地偏移的 ISO 8601。
enum AgentTimestamp {
    @TaskLocal static var timeZone: TimeZone = .current

    static func string(_ date: Date, in zone: TimeZone = timeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = zone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func day(_ date: Date, in zone: TimeZone = timeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = zone
        formatter.formatOptions = [.withFullDate]
        return formatter.string(from: date)
    }
}

extension AgentJob {
    var businessTimeZone: TimeZone {
        businessTimeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
    }

    func apply(backfill: MealBackfillTarget?) {
        guard let backfill else { return }
        var snapshot = contextSnapshot
        snapshot?.mealBackfill = backfill
        contextSnapshot = snapshot
    }
}
