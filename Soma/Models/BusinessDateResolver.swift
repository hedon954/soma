import Foundation

enum BusinessDateResolver {
    static func startOfDay(_ date: Date, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.startOfDay(for: date)
    }

    /// 将原始 Turn 的本地时分秒稳定映射到业务日。夏令时缺口由 Calendar 选择下一有效时刻。
    static func defaultOccurredAt(
        turnSentAt: Date,
        businessDate: Date,
        timeZone: TimeZone
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.dateComponents([.year, .month, .day], from: businessDate)
        let time = calendar.dateComponents(
            [.hour, .minute, .second, .nanosecond],
            from: turnSentAt
        )
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = timeZone
        components.year = day.year
        components.month = day.month
        components.day = day.day
        components.hour = time.hour
        components.minute = time.minute
        components.second = time.second
        components.nanosecond = time.nanosecond
        return calendar.date(from: components)
            ?? calendar.nextDate(
                after: startOfDay(businessDate, in: timeZone),
                matching: time,
                matchingPolicy: .nextTime
            )
            ?? startOfDay(businessDate, in: timeZone)
    }
}
