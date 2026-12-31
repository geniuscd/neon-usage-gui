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

    static func per(_ granularity: Granularity) -> String {
        switch granularity {
        case .hourly: return "per hour"
        case .daily: return "per day"
        case .monthly: return "per month"
        }
    }
}

/// Usage over time, one line per project. Hovering shows every series at that bucket.
struct TrendChart: View {
    let series: [TrendSeries]
    let slots: [String: Int]
    let measure: Measure
    let granularity: Granularity

    @State private var hover: Date?

    private var dates: [Date] { series.first?.points.map(\.date) ?? [] }
    private var peak: Double { series.flatMap(\.points).map(\.value).max() ?? 0 }

    private func color(_ item: TrendSeries) -> Color {
        Theme.seriesColor(slot: item.id == Dashboard.otherSeriesID ? nil : slots[item.id])
    }

    /// About six evenly spaced bucket starts; explicit so labels sit on UTC boundaries.
    private var ticks: [Date] {
        let all = dates
        guard all.count > 7 else { return all }
        let step = Int((Double(all.count) / 6).rounded(.up))
        return stride(from: 0, to: all.count, by: step).map { all[$0] }
    }

    var body: some View {
        let scale = measure.axisScale(max: peak)
        VStack(alignment: .leading, spacing: 10) {
            Chart {
                ForEach(series) { item in
                    ForEach(item.points, id: \.date) { point in
                        LineMark(
                            x: .value("Time", point.date),
                            y: .value(scale.unit, point.value / scale.divisor),
                            series: .value("Project", item.id)
                        )
                        .foregroundStyle(color(item))
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                }
                if let hover {
                    RuleMark(x: .value("Time", hover))
                        .foregroundStyle(Theme.axis)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    ForEach(series) { item in
                        if let point = item.points.first(where: { $0.date == hover }) {
                            PointMark(
                                x: .value("Time", point.date),
                                y: .value(scale.unit, point.value / scale.divisor)
                            )
                            .symbolSize(64)
                            .foregroundStyle(Theme.surface)
                            PointMark(
                                x: .value("Time", point.date),
                                y: .value(scale.unit, point.value / scale.divisor)
                            )
                            .symbolSize(30)
                            .foregroundStyle(color(item))
                        }
                    }
                }
            }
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
                GeometryReader { geometry in
                    let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero
                    ZStack(alignment: .topLeading) {
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    let pointed: Date? = proxy.value(atX: location.x - plot.origin.x)
                                    hover = pointed.flatMap(nearest)
                                case .ended:
                                    hover = nil
                                }
                            }
                        if let hover, let x = proxy.position(forX: hover) {
                            let width: CGFloat = 230
                            let anchor = plot.origin.x + x
                            let onLeft = anchor + 12 + width > geometry.size.width
                            TrendTooltip(
                                title: TimeLabel.tooltip(hover, granularity),
                                rows: tooltipRows(at: hover),
                                total: series.count > 1 ? measure.format(total(at: hover)) : nil
                            )
                            .frame(width: width, alignment: .leading)
                            .offset(x: onLeft ? anchor - 12 - width : anchor + 12, y: plot.origin.y)
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .frame(height: 240)

            if series.count > 1 {
                FlowLayout(spacing: 14, lineSpacing: 6) {
                    ForEach(series) { item in
                        HStack(spacing: 6) {
                            Capsule()
                                .fill(color(item))
                                .frame(width: 14, height: 3)
                            Text(item.name)
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryInk)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(measure.title) over time by project")
    }

    /// `$2`, `$0.50`, `120`: whole ticks drop their decimals.
    private func axisLabel(_ number: Double) -> String {
        let whole = number.rounded() == number
        let text = whole ? Fmt.grouped(number, decimals: 0) : Fmt.compact(number)
        return measure == .cost ? "$\(text)" : text
    }

    private func nearest(_ date: Date) -> Date? {
        dates.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
    }

    private func value(_ item: TrendSeries, at date: Date) -> Double {
        item.points.first { $0.date == date }?.value ?? 0
    }

    private func total(at date: Date) -> Double {
        series.reduce(0) { $0 + value($1, at: date) }
    }

    private func tooltipRows(at date: Date) -> [TrendTooltip.Row] {
        series
            .map { item in
                let amount = value(item, at: date)
                return TrendTooltip.Row(
                    id: item.id, name: item.name, value: measure.format(amount), sort: amount, color: color(item)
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
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }
}

/// Projects ranked on one baseline. One hue for every bar: length already carries the value.
struct RankedBars: View {
    struct Item: Identifiable {
        let id: String
        let label: String
        let value: Double
    }

    let items: [Item]
    let measure: Measure

    @State private var hovered: String?

    var body: some View {
        let peak = items.map(\.value).max() ?? 0
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            ForEach(items) { item in
                GridRow {
                    // The column is as wide as its longest (clipped) name, no wider.
                    Text(item.label.count > 34 ? String(item.label.prefix(33)) + "…" : item.label)
                        .font(.callout)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .fixedSize()
                        .gridColumnAlignment(.leading)
                    GeometryReader { geometry in
                        // Room is kept at the tip so the value is never clipped.
                        let track = max(0, geometry.size.width - 96)
                        let width = peak > 0 ? max(2, track * item.value / peak) : 2
                        HStack(spacing: 6) {
                            UnevenRoundedRectangle(
                                topLeadingRadius: 0, bottomLeadingRadius: 0,
                                bottomTrailingRadius: 4, topTrailingRadius: 4
                            )
                            .fill(Theme.series[0])
                            .opacity(hovered == nil || hovered == item.id ? 1 : 0.45)
                            .frame(width: width, height: 14)
                            Text(measure.format(item.value))
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(Theme.ink)
                                .fixedSize()
                        }
                        .frame(maxHeight: .infinity, alignment: .center)
                    }
                    .frame(height: 18)
                }
                .contentShape(Rectangle())
                .onHover { inside in hovered = inside ? item.id : (hovered == item.id ? nil : hovered) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.label)
                .accessibilityValue(measure.format(item.value))
            }
        }
    }
}

/// A quiet trend line for a stat tile.
struct Sparkline: View {
    let points: [SeriesPoint]

    var body: some View {
        Chart(points, id: \.date) { point in
            LineMark(x: .value("Time", point.date), y: .value("Value", point.value))
                .foregroundStyle(Theme.deemphasis)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .frame(height: 26)
        .accessibilityHidden(true)
    }
}

/// Lays children out left to right and wraps to a new line when the row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let frames = arrange(subviews, in: width)
        let height = frames.map(\.maxY).max() ?? 0
        let used = frames.map(\.maxX).max() ?? 0
        return CGSize(width: width == .infinity ? used : width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, in: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}
