import Foundation

enum ChineseWeekday {
    private static let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    static func name(for date: Date, calendar: Calendar) -> String {
        let index = calendar.component(.weekday, from: date) - 1
        guard names.indices.contains(index) else { return names[0] }
        return names[index]
    }

    /// 日期与星期使用同一个日历，避免星期落到相邻日。
    static func monthDay(for date: Date, calendar: Calendar) -> String {
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return "\(month)月\(day)日（\(name(for: date, calendar: calendar))）"
    }
}
