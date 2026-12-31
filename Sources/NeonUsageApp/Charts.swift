import Charts
import NeonUsageCore
import SwiftUI

enum TimeLabel {
    private static var utc: TimeZone { TimeZone(identifier: "UTC")! }
    /// en_GB gives a 24-hour clock; a 12-hour label without AM/PM would be ambiguous.
    private static var style: Date.FormatStyle {
        Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: utc)
    }

    /// Short axis label for a bucket start, in UTC like Neon's buckets.
    /// Hourly labels name the day on the first tick and whenever the day changes.
    static func axis(_ date: Date, _ granularity: Granularity, previous: Date? = nil) -> String {
        switch granularity {
        case .hourly:
            let time = date.formatted(style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            let newDay = previous.map { !NeonDate.utc.isDate($0, inSameDayAs: date) } ?? true
            return newDay ? "\(date.formatted(style.day().month(.abbreviated))), \(time)" : time
        case .daily: return date.formatted(style.day().month(.abbreviated))
        case .monthly: return date.formatted(style.month(.abbreviated).year())
        }
    }

    static func tooltip(_ date: Date, _ granularity: Granularity) -> String {
        switch granularity {
        case .hourly:
            return date.formatted(style.day().month(.abbreviated).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) + " UTC"
        case .daily: return date.formatted(style.weekday(.abbreviated).day().month(.abbreviated).year())
        case .monthly: return date.formatted(style.month(.wide).year())
        }
    }

    /// The range in words, for the page header. `to` is exclusive, like Neon's buckets.
    static func period(from: Date, to: Date, _ granularity: Granularity) -> String {
        switch granularity {
        case .hourly:
            let format = style.day().month(.abbreviated).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
            return "\(from.formatted(format)) – \(to.formatted(format)) UTC"
        case .daily:
            let last = NeonDate.add(-1, .daily, to: to)
            return "\(from.formatted(style.day().month(.abbreviated))) – "
                + "\(last.formatted(style.day().month(.abbreviated).year())) · days in UTC"
        case .monthly:
            let last = NeonDate.add(-1, .monthly, to: to)
            return "\(from.formatted(style.month(.abbreviated).year())) – "
                + "\(last.formatted(style.month(.abbreviated).year()))"
        }
    }

    static func per(_ granularity: Granularity) -> String {
        switch granularity {
        case .hourly: return "per hour"
        case .daily: return "per day"
        case .monthly: return "per month"
        }
    }
}

extension EnvironmentValues {
    /// Snapshot mode only: pins the trend tooltip at this fraction (0...1) of the range,
    /// so the hover state can be rendered without a pointer.
    @Entry var pinnedHoverFraction: Double?
}

/// One line of the trend chart: a project (or "Other") with its label and colour resolved.
struct TrendEntry: Identifiable {
    let id: String
    /// Unique in the chart, so it can key the colour scale and be read by VoiceOver.
    let label: String
    let color: Color
    let points: [SeriesPoint]
    /// True when the last point is a day (or hour, or month) that has not ended yet.
    var endsInProgress = false

    /// The part drawn as a solid line: everything that is final.
    var settled: [SeriesPoint] { endsInProgress && points.count > 1 ? Array(points.dropLast()) : points }
    /// The dashed segment into the point that is still growing.
    var inProgress: [SeriesPoint] { endsInProgress && points.count > 1 ? Array(points.suffix(2)) : [] }

    func value(at date: Date) -> Double {
        points.first { $0.date == date }?.value ?? 0
    }
}

/// Usage over time, one line per project. Hovering shows every series at that bucket.
struct TrendChart: View {
    let series: [TrendSeries]
    let slots: [String: Int]
    let measure: Measure
    let granularity: Granularity
    /// A project to bring forward; the other lines step back. `nil` shows all alike.
    var highlighted: String?
    /// True when the range runs up to now, so its last point is still growing.
    var endsInProgress = false

    /// Two projects in different organizations can share a name; the chart needs distinct labels.
    private var entries: [TrendEntry] {
        var seen: [String: Int] = [:]
        return series.map { item in
            let count = (seen[item.name] ?? 0) + 1
            seen[item.name] = count
            return TrendEntry(
                id: item.id,
                label: count == 1 ? item.name : "\(item.name) (\(count))",
                color: Theme.seriesColor(slot: item.id == Dashboard.otherSeriesID ? nil : slots[item.id]),
                points: item.points,
                endsInProgress: endsInProgress
            )
        }
    }

    /// About six evenly spaced bucket starts; explicit so labels sit on UTC boundaries.
    private static func ticks(_ all: [Date]) -> [Date] {
        guard all.count > 7 else { return all }
        let step = Int((Double(all.count) / 6).rounded(.up))
        return stride(from: 0, to: all.count, by: step).map { all[$0] }
    }

    var body: some View {
        let entries = entries
        let peak = entries.flatMap(\.points).map(\.value).max() ?? 0
        let scale = measure.axisScale(max: peak)
        let ticks = Self.ticks(entries.first?.points.map(\.date) ?? [])

        // Only a project that has a line can be brought forward.
        let focus = entries.contains { $0.id == highlighted } ? highlighted : nil

        Chart {
            ForEach(entries) { entry in
                ForEach(entry.settled, id: \.date) { point in
                    LineMark(
                        x: .value("Time", point.date),
                        y: .value(scale.unit, point.value / scale.divisor),
                        series: .value("Project", entry.label)
                    )
                    // Colour by series, so VoiceOver and the audio graph name each line.
                    .foregroundStyle(by: .value("Project", entry.label))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                // The unfinished day would read as a sudden drop if it were drawn like the rest.
                ForEach(entry.inProgress, id: \.date) { point in
                    LineMark(
                        x: .value("Time", point.date),
                        y: .value(scale.unit, point.value / scale.divisor),
                        series: .value("Part", "\(entry.label), in progress")
                    )
                    .foregroundStyle(by: .value("Project", entry.label))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [1, 5]))
                    .accessibilityHidden(true)
                }
                // A range of a single day has no line to draw, only a point.
                if entry.points.count == 1, let only = entry.points.first {
                    PointMark(
                        x: .value("Time", only.date),
                        y: .value(scale.unit, only.value / scale.divisor)
                    )
                    .foregroundStyle(by: .value("Project", entry.label))
                }
            }
        }
        // Each project keeps the colour slot it was given, whatever its rank is today.
        .chartForegroundStyleScale(
            domain: entries.map(\.label),
            range: entries.map { focus == nil || focus == $0.id ? $0.color : $0.color.opacity(0.18) }
        )
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        let index = ticks.firstIndex(of: date) ?? 0
                        Text(TimeLabel.axis(date, granularity, previous: index > 0 ? ticks[index - 1] : nil))
                    }
                }
                .foregroundStyle(Theme.secondaryInk)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Theme.grid)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(axisLabel(number))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(Theme.secondaryInk)
            }
        }
        .chartOverlay { proxy in
            TrendHoverLayer(
                proxy: proxy, entries: entries, measure: measure,
                granularity: granularity, divisor: scale.divisor
            )
        }
        .frame(minHeight: 180, maxHeight: .infinity)
        .accessibilityLabel("\(measure.title) over time by project")
    }

    /// `$2`, `$0.50`, `120`: whole ticks drop their decimals.
    private func axisLabel(_ number: Double) -> String {
        let whole = number.rounded() == number
        let text = whole ? Fmt.grouped(number, decimals: 0) : Fmt.compact(number)
        return measure == .cost ? "$\(text)" : text
    }
}

/// The crosshair, the dots and the tooltip. It owns the hover state, so moving the pointer
/// redraws this layer only and never the chart underneath.
private struct TrendHoverLayer: View {
    let proxy: ChartProxy
    let entries: [TrendEntry]
    let measure: Measure
    let granularity: Granularity
    let divisor: Double

    @Environment(\.pinnedHoverFraction) private var pinnedFraction
    @State private var hover: Date?

    private var dates: [Date] { entries.first?.points.map(\.date) ?? [] }

    private var pinned: Date? {
        let dates = dates
        guard let pinnedFraction, !dates.isEmpty else { return nil }
        let index = Int((Double(dates.count - 1) * min(1, max(0, pinnedFraction))).rounded())
        return dates[index]
    }

    var body: some View {
        GeometryReader { geometry in
            let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            let pointed: Date? = proxy.value(atX: location.x - plot.origin.x)
                            let snapped = pointed.flatMap(nearest)
                            // Most pointer moves stay on the same bucket: skip those writes.
                            if snapped != hover { hover = snapped }
                        case .ended:
                            if hover != nil { hover = nil }
                        }
                    }
                if let date = hover ?? pinned, let x = proxy.position(forX: date) {
                    let anchor = plot.origin.x + x
                    Group {
                        Rectangle()
                            .fill(Theme.axis)
                            .frame(width: 1, height: plot.height)
                            .offset(x: anchor - 0.5, y: plot.origin.y)
                        ForEach(entries) { entry in
                            if let y = proxy.position(forY: entry.value(at: date) / divisor) {
                                // The surface-coloured ring keeps overlapping dots apart.
                                Circle()
                                    .fill(entry.color)
                                    .frame(width: 7, height: 7)
                                    .padding(2)
                                    .background(Theme.surface, in: .circle)
                                    .position(x: anchor, y: plot.origin.y + y)
                            }
                        }
                        let width: CGFloat = 230
                        let onLeft = anchor + 12 + width > geometry.size.width
                        TrendTooltip(
                            title: TimeLabel.tooltip(date, granularity),
                            rows: tooltipRows(at: date),
                            total: entries.count > 1 ? measure.format(total(at: date)) : nil
                        )
                        .frame(width: width, alignment: .leading)
                        .offset(x: onLeft ? anchor - 12 - width : anchor + 12, y: plot.origin.y)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        // Pointer-only decoration: the same values are in the chart and in the table.
        .accessibilityHidden(true)
    }

    private func nearest(_ date: Date) -> Date? {
        dates.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
    }

    private func total(at date: Date) -> Double {
        entries.reduce(0) { $0 + $1.value(at: date) }
    }

    private func tooltipRows(at date: Date) -> [TrendTooltip.Row] {
        entries
            .map { entry in
                let amount = entry.value(at: date)
                return TrendTooltip.Row(
                    id: entry.id, name: entry.label, value: measure.format(amount), sort: amount, color: entry.color
                )
            }
            .sorted { $0.sort > $1.sort }
    }
}

struct TrendTooltip: View {
    struct Row: Identifiable {
        let id: String
        let name: String
        let value: String
        let sort: Double
        let color: Color
    }

    let title: String
    let rows: [Row]
    let total: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.secondaryInk)
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Capsule()
                        .fill(row.color)
                        .frame(width: 10, height: 3)
                    Text(row.value)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                    Text(row.name)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            if let total {
                Divider()
                HStack(spacing: 6) {
                    Text(total)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                    Text("Total")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
        }
        .padding(10)
        .background(Theme.surface, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) }
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }
}

/// A quiet trend line for a measure tile. Decoration only: the tile states the total.
struct Sparkline: View {
    let points: [SeriesPoint]
    var color = Theme.deemphasis

    var body: some View {
        Chart(points, id: \.date) { point in
            AreaMark(x: .value("Time", point.date), y: .value("Total", point.value))
                .foregroundStyle(
                    LinearGradient(colors: [color.opacity(0.22), color.opacity(0)], startPoint: .top, endPoint: .bottom)
                )
            LineMark(x: .value("Time", point.date), y: .value("Total", point.value))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .frame(height: 26)
        .accessibilityHidden(true)
    }
}
