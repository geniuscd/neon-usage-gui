import Foundation

public enum NeonDate {
    /// Neon buckets and bills in UTC.
    public static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    public static func parse(_ string: String) -> Date? {
        if let date = try? Date(string, strategy: .iso8601) { return date }
        return try? Date(string, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// `2026-12-01T00:00:00Z`
    public static func string(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    /// Accepts `2026-12-01` or a full ISO 8601 timestamp.
    public static func parseUserInput(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        if trimmed.count == 10 { return parse(trimmed + "T00:00:00Z") }
        return parse(trimmed)
    }

    public static func floor(_ date: Date, to granularity: Granularity) -> Date {
        let components: Set<Calendar.Component>
        switch granularity {
        case .hourly: components = [.year, .month, .day, .hour]
        case .daily: components = [.year, .month, .day]
        case .monthly: components = [.year, .month]
        }
        return utc.date(from: utc.dateComponents(components, from: date)) ?? date
    }

    /// The next bucket boundary at or after `date`. Neon rounds `to` down, so the
    /// bucket in progress is only returned when `to` is its *end*.
    public static func ceil(_ date: Date, to granularity: Granularity) -> Date {
        let floored = floor(date, to: granularity)
        if floored == date { return date }
        return add(1, granularity, to: floored)
    }

    public static func add(_ count: Int, _ granularity: Granularity, to date: Date) -> Date {
        let component: Calendar.Component
        switch granularity {
        case .hourly: component = .hour
        case .daily: component = .day
        case .monthly: component = .month
        }
        return utc.date(byAdding: component, value: count, to: date) ?? date
    }

    /// `2026-12` for grouping buckets by billing month.
    public static func monthKey(_ date: Date) -> String {
        let c = utc.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }
}

public struct UsageQuery: Hashable, Sendable {
    public var from: Date
    public var to: Date
    public var granularity: Granularity
    public var metrics: [Metric]

    public init(from: Date, to: Date, granularity: Granularity, metrics: [Metric] = Metric.allCases) {
        self.from = NeonDate.floor(from, to: granularity)
        self.to = NeonDate.ceil(to, to: granularity)
        self.granularity = granularity
        self.metrics = metrics
    }
}

public enum DateRangePreset: String, Codable, CaseIterable, Hashable, Sendable {
    case last24Hours
    case last7Days
    case last30Days
    case thisMonth
    case lastMonth
    case last12Months

    public var title: String {
        switch self {
        case .last24Hours: return "Last 24 hours"
        case .last7Days: return "Last 7 days"
        case .last30Days: return "Last 30 days"
        case .thisMonth: return "This month"
        case .lastMonth: return "Last month"
        case .last12Months: return "Last 12 months"
        }
    }

    public func query(now: Date = Date(), metrics: [Metric] = Metric.allCases) -> UsageQuery {
        switch self {
        case .last24Hours:
            let to = NeonDate.ceil(now, to: .hourly)
            return UsageQuery(from: NeonDate.add(-24, .hourly, to: to), to: to, granularity: .hourly, metrics: metrics)
        case .last7Days:
            let to = NeonDate.ceil(now, to: .daily)
            return UsageQuery(from: NeonDate.add(-7, .daily, to: to), to: to, granularity: .daily, metrics: metrics)
        case .last30Days:
            let to = NeonDate.ceil(now, to: .daily)
            return UsageQuery(from: NeonDate.add(-30, .daily, to: to), to: to, granularity: .daily, metrics: metrics)
        case .thisMonth:
            return UsageQuery(
                from: NeonDate.floor(now, to: .monthly),
                to: NeonDate.ceil(now, to: .daily),
                granularity: .daily,
                metrics: metrics
            )
        case .lastMonth:
            let thisMonth = NeonDate.floor(now, to: .monthly)
            let from = NeonDate.add(-1, .monthly, to: thisMonth)
            // Daily data only reaches back 60 days; late in a long month the start of
            // the previous month falls outside it, so fall back to one monthly bucket.
            let daily = now.timeIntervalSince(from) < 59 * 86_400
            return UsageQuery(from: from, to: thisMonth, granularity: daily ? .daily : .monthly, metrics: metrics)
        case .last12Months:
            let thisMonth = NeonDate.floor(now, to: .monthly)
            return UsageQuery(
                from: NeonDate.add(-11, .monthly, to: thisMonth),
                to: NeonDate.add(1, .monthly, to: thisMonth),
                granularity: .monthly,
                metrics: metrics
            )
        }
    }
}

public enum DurationParser {
    /// `24h`, `7d`, `4w`, `3mo` → seconds.
    public static func seconds(_ raw: String) -> TimeInterval? {
        let text = raw.trimmingCharacters(in: .whitespaces).lowercased()
        let units: [(suffix: String, seconds: TimeInterval)] = [
            ("mo", 30 * 86_400), ("w", 7 * 86_400), ("d", 86_400), ("h", 3600),
        ]
        for unit in units where text.hasSuffix(unit.suffix) {
            let number = text.dropLast(unit.suffix.count)
            guard let count = Int(number), count > 0 else { return nil }
            return TimeInterval(count) * unit.seconds
        }
        return nil
    }
}
