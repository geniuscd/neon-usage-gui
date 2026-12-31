import NeonUsageCore
import SwiftUI

/// The dashboard window's content. The accounts live in their own window (`AccountsView`).
struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.isShowingDashboard {
                UsageSplitView()
            } else {
                // Only for the instant before the window hands over to the account list.
                Theme.plane
            }
        }
        .navigationTitle("Neon Usage")
    }
}

private struct UsageSplitView: View {
    @Environment(AppModel.self) private var model

    private var subtitle: String {
        guard let report = model.report else { return model.isLoading ? "Loading…" : model.accountTitle }
        let time = report.generatedAt.formatted(date: .omitted, time: .shortened)
        return model.isLoading ? "Refreshing…" : "\(model.accountTitle) · updated \(time)"
    }

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.sidebarSelection) {
                AllOrganizationsRow(
                    total: model.report == nil ? nil : model.orgCosts.values.reduce(0, +)
                )
                .tag(SidebarItem.all)
                Section("Organizations") {
                    ForEach(model.organizations) { usage in
                        OrgSidebarRow(usage: usage, cost: model.orgCosts[usage.org.id])
                            .tag(SidebarItem.org(usage.org.id))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            DetailView()
        }
        .navigationSplitViewStyle(.balanced)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                AccountMenu()
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(model.isLoading)
                .help("Fetch the latest usage from Neon (⌘R)")
            }
        }
    }
}

/// The toolbar's account switcher: every saved account, and the way back to the list.
private struct AccountMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Menu {
            // An inline picker puts a checkmark beside the account that is open.
            Picker("Account", selection: $model.openAccountID) {
                ForEach(model.settings.accounts) { account in
                    Text(account.name).tag(UUID?.some(account.id))
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Button("Manage Accounts…") { model.showAccounts() }
        } label: {
            Label(model.accountTitle, systemImage: "person.crop.circle")
                .labelStyle(.titleAndIcon)
        }
        .help("Switch to another account")
    }
}

private struct AllOrganizationsRow: View {
    /// `nil` until a report has loaded.
    let total: Double?

    var body: some View {
        HStack(spacing: 8) {
            Label("All organizations", systemImage: "square.stack.3d.up")
            Spacer(minLength: 4)
            if let total {
                Text(Fmt.usd(total))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

/// One organization: its plan and project count, and what it cost over the range.
private struct OrgSidebarRow: View {
    let usage: OrgUsage
    let cost: Double?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(usage.org.name)
                    .lineLimit(1)
                // Hierarchical styles, unlike fixed colours, stay readable on the selected row.
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if usage.status == .ok, let cost {
                Text(Fmt.usd(cost))
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
        .help(usage.status.message ?? "\(usage.projects.count) projects")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(usage.org.name)
        .accessibilityValue(spokenStatus)
    }

    private var planName: String { (usage.org.plan ?? "").capitalized }

    private var projectCount: String {
        "\(usage.projects.count) project\(usage.projects.count == 1 ? "" : "s")"
    }

    private var detail: String {
        switch usage.status {
        case .ok: return "\(planName) · \(projectCount)"
        case .notEligible: return "\(planName) · no usage data"
        case .failed: return "Failed to load"
        }
    }

    private var icon: String {
        switch usage.status {
        case .ok: return "building.2"
        case .notEligible: return "minus.circle"
        case .failed: return "exclamationmark.triangle"
        }
    }

    private var spokenStatus: String {
        switch usage.status {
        case .ok: return "\(planName) plan, \(projectCount), \(cost.map(Fmt.usd) ?? "no") estimated cost"
        case .notEligible: return "\(planName) plan, no consumption data"
        case .failed: return "\(planName) plan, failed to load"
        }
    }
}

private struct DetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let dashboard = model.dashboard {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        PageHeader(title: model.scopeTitle, dashboard: dashboard)
                        if model.isDemo {
                            HStack(spacing: 10) {
                                Banner(
                                    icon: "sparkles", tint: Theme.series[0],
                                    text: "Sample data. These organizations and numbers are invented, not your account."
                                )
                                Button("Accounts…") { model.showAccounts() }
                            }
                        }
                        if let error = model.errorMessage {
                            Banner(
                                icon: "exclamationmark.triangle.fill", tint: Theme.critical,
                                text: "Could not refresh, showing the last data loaded. \(error)"
                            )
                        }
                        if dashboard.rows.isEmpty {
                            NoDataView(dashboard: dashboard)
                        } else {
                            DashboardContent(dashboard: dashboard)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 1400, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                // While reloading, keep the previous render in place instead of flashing empty.
                .opacity(model.isLoading ? 0.55 : 1)
                .animation(.easeInOut(duration: 0.15), value: model.isLoading)
            } else if let error = model.errorMessage {
                ContentUnavailableView {
                    Label("Cannot load \(model.accountTitle)", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await model.refresh() } }
                    Button("Accounts…") { model.showAccounts() }
                }
            } else {
                ProgressView("Loading usage from Neon…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.plane)
    }
}

/// What is on screen and for which period, with the control that changes the period.
private struct PageHeader: View {
    @Environment(AppModel.self) private var model
    let title: String
    let dashboard: Dashboard

    var body: some View {
        @Bindable var model = model
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(TimeLabel.period(from: dashboard.from, to: dashboard.to, dashboard.granularity))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryInk)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Picker("Range", selection: $model.range) {
                ForEach(DateRangePreset.allCases, id: \.self) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("The period to show")
        }
    }
}

/// Reads the model once and hands each card only what it shows, so switching the measure
/// redraws the tiles and the two cards beside each other and leaves the table alone.
private struct DashboardContent: View {
    @Environment(AppModel.self) private var model
    let dashboard: Dashboard

    var body: some View {
        MeasureTiles(dashboard: dashboard, selection: model.measure)
            .equatable()
        TrendAndProjects(
            dashboard: dashboard, measure: model.measure, slots: model.slots,
            showOrganization: model.scope == nil
        )
        // The chart and the cost of every project share the first screen: the row takes
        // what the window has left under the tiles, and the full table starts just below.
        .containerRelativeFrame(.vertical) { height, _ in
            min(680, max(340, height - 292))
        }
        Card(title: "All figures", subtitle: "\(dashboard.rows.count) projects in \(model.scopeTitle) · click a heading to sort") {
            ProjectsTable(rows: dashboard.rows, showOrganization: model.scope == nil)
        }
        Footnotes(dashboard: dashboard)
    }
}

// MARK: - Measure tiles

/// The five totals. They are also the switch for what the chart and the project list measure.
private struct MeasureTiles: View, Equatable {
    let dashboard: Dashboard
    let selection: Measure

    var body: some View {
        // A day that is not over yet would end every sparkline with a drop that means nothing.
        let dropsLast = dashboard.to > Date.now
        Grid(horizontalSpacing: 12) {
            GridRow {
                ForEach(Measure.allCases, id: \.self) { measure in
                    let points = dashboard.totalSeries(measure)
                    MeasureTile(
                        measure: measure,
                        value: measure.format(dashboard.total(measure)),
                        caption: caption(for: measure),
                        points: dropsLast && points.count > 2 ? Array(points.dropLast()) : points,
                        isSelected: measure == selection
                    )
                    .gridCellColumns(measure == .cost ? 2 : 1)
                }
            }
        }
    }

    private func caption(for measure: Measure) -> String {
        switch measure {
        case .cost:
            let cost = dashboard.cost
            let other = cost.total - cost.compute - cost.storage
            var parts = ["Compute \(Fmt.usd(cost.compute))", "Storage \(Fmt.usd(cost.storage))"]
            if other >= 0.005 { parts.append("Other \(Fmt.usd(other))") }
            return parts.joined(separator: " · ")
        case .compute:
            let active = dashboard.activeProjectCount
            return "\(active) active project\(active == 1 ? "" : "s")"
        case .storage: return "All branches"
        case .egress: return "First 500 GB free"
        case .branchHours: return "Over the allowance"
        }
    }
}

private struct MeasureTile: View {
    @Environment(AppModel.self) private var model
    let measure: Measure
    let value: String
    let caption: String
    let points: [SeriesPoint]
    let isSelected: Bool

    @State private var isHovered = false
    // Figures follow the user's text size instead of staying at a fixed point size.
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize = 34.0
    @ScaledMetric(relativeTo: .title) private var valueSize = 21.0

    private var isHero: Bool { measure == .cost }

    /// "1,028 CU-h" as its number and its unit; "$125.59" has no unit.
    private var figure: (number: String, unit: String?) {
        guard let space = value.firstIndex(of: " ") else { return (value, nil) }
        return (String(value[..<space]), String(value[value.index(after: space)...]))
    }

    var body: some View {
        Button {
            model.measure = measure
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(measure.title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Theme.ink : Theme.secondaryInk)
                    .lineLimit(1)
                // The number leads; its unit follows smaller, so a narrow tile never clips it.
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(figure.number)
                        .font(.system(size: isHero ? heroSize : valueSize, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let unit = figure.unit {
                        Text(unit)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Theme.secondaryInk)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if points.count > 1 {
                    Sparkline(points: points, color: isSelected ? Theme.series[0] : Theme.deemphasis)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: 124)
            .cardSurface()
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isSelected ? Theme.series[0] : (isHovered ? Theme.axis : .clear),
                        lineWidth: isSelected ? 2 : 1
                    )
            }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Chart \(measure.title.lowercased())")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(measure.title)
        .accessibilityValue("\(value). \(caption)")
        .accessibilityHint("Shows this measure in the chart and the project list")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Trend chart and project list

/// The chart and, beside it, every project with its cost. Pointing at a project in the list
/// brings its line forward; that state lives here so nothing else redraws.
private struct TrendAndProjects: View {
    let dashboard: Dashboard
    let measure: Measure
    let slots: [String: Int]
    let showOrganization: Bool

    @State private var highlighted: String?

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            TrendCard(dashboard: dashboard, measure: measure, slots: slots, highlighted: highlighted)
                .equatable()
            ProjectListCard(
                dashboard: dashboard, measure: measure, slots: slots,
                showOrganization: showOrganization, highlighted: $highlighted
            )
            .frame(width: 330)
        }
    }
}

private struct TrendCard: View, Equatable {
    let dashboard: Dashboard
    let measure: Measure
    let slots: [String: Int]
    let highlighted: String?

    var body: some View {
        // Lines are drawn in colour-slot order, so a project's colour and layer are stable.
        let named = dashboard.rows.map(\.id).filter { slots[$0] != nil }
            .sorted { (slots[$0] ?? 0) < (slots[$1] ?? 0) }
        let series = dashboard.series(measure, named: named)
        let unit = measure.axisScale(max: series.flatMap(\.points).map(\.value).max() ?? 0).unit
        let endsInProgress = dashboard.to > Date.now

        Card(
            title: "\(measure.title) over time",
            subtitle: "\(unit) \(TimeLabel.per(dashboard.granularity)), by project · UTC"
                + (endsInProgress ? " · dotted: still in progress" : ""),
            fillsHeight: true
        ) {
            if series.isEmpty {
                EmptyChartNote(text: "No \(measure.title.lowercased()) in this range.")
                    .frame(maxHeight: .infinity)
            } else {
                TrendChart(
                    series: series, slots: slots, measure: measure, granularity: dashboard.granularity,
                    highlighted: highlighted, endsInProgress: endsInProgress
                )
            }
        }
    }
}

/// Every project in scope with its estimated cost, ranked by the selected measure.
/// It is also the chart's legend: each dot is the colour of that project's line.
private struct ProjectListCard: View {
    let dashboard: Dashboard
    let measure: Measure
    let slots: [String: Int]
    let showOrganization: Bool
    @Binding var highlighted: String?

    private var ranked: [ProjectRow] {
        dashboard.rows.sorted { a, b in
            let (x, y) = (a.totals[measure], b.totals[measure])
            if x != y { return x > y }
            if a.costTotal != b.costTotal { return a.costTotal > b.costTotal }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    var body: some View {
        let rows = ranked
        let peak = rows.first?.totals[measure] ?? 0
        let total = dashboard.total(measure)
        Card(
            title: "Cost by project",
            subtitle: measure == .cost
                ? "\(rows.count) projects, most expensive first"
                : "\(rows.count) projects, ranked by \(measure.title.lowercased())",
            fillsHeight: true
        ) {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows) { row in
                        ProjectListRow(
                            row: row, measure: measure,
                            color: Theme.seriesColor(slot: slots[row.id]),
                            fraction: peak > 0 ? row.totals[measure] / peak : 0,
                            share: total > 0 ? row.totals[measure] / total : 0,
                            showOrganization: showOrganization,
                            isHighlighted: highlighted == row.id
                        )
                        .onHover { inside in
                            let next = inside ? row.id : (highlighted == row.id ? nil : highlighted)
                            if next != highlighted { highlighted = next }
                        }
                    }
                }
            }
            // Rows carry their own inset for the hover background; this lines their text up
            // with the card's title.
            .padding(.horizontal, -8)
        }
    }
}

private struct ProjectListRow: View {
    let row: ProjectRow
    let measure: Measure
    let color: Color
    /// The project's value over the largest one: the length of its bar.
    let fraction: Double
    /// The project's value over the total of all projects.
    let share: Double
    let showOrganization: Bool
    let isHighlighted: Bool

    private var costText: String {
        guard row.hasUsage else { return "—" }
        return row.cost.map { Fmt.usd($0.total) } ?? "no rates"
    }

    private var context: String {
        let plan = row.plan?.capitalized
        if showOrganization { return [row.orgName, plan].compactMap { $0 }.joined(separator: " · ") }
        return plan ?? ""
    }

    /// What the bar measures, in words: the share of the total cost, or the measure's value.
    private var barText: String {
        guard row.hasUsage else { return "no usage" }
        if measure != .cost { return measure.format(row.totals[measure]) }
        if share > 0, share < 0.01 { return "<1%" }
        return "\(Int((share * 100).rounded()))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(row.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if row.isDeleted {
                    Text("deleted")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize()
                }
                Spacer(minLength: 8)
                Text(costText)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
            }
            HStack(spacing: 8) {
                Text(context)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(barText)
                    .monospacedDigit()
                    .fixedSize()
            }
            .font(.caption)
            .foregroundStyle(Theme.secondaryInk)
            .padding(.leading, 16)
            Capsule()
                .fill(Theme.grid)
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { geometry in
                        Capsule()
                            .fill(color)
                            .frame(width: fraction > 0 ? max(4, geometry.size.width * fraction) : 0)
                    }
                }
                .padding(.leading, 16)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(isHighlighted ? Theme.plane : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showOrganization ? "\(row.name), \(row.orgName)" : row.name)
        .accessibilityValue(
            measure == .cost
                ? "\(costText), \(barText) of the total"
                : "\(costText), \(barText) \(measure.title.lowercased())"
        )
    }
}

// MARK: - Projects table

private enum ProjectColumn: String, CaseIterable {
    case name = "Project"
    case organization = "Organization"
    case plan = "Plan"
    case cost = "Est. cost"
    case compute = "Compute"
    case storage = "Storage"
    case restore = "Restore"
    case egress = "Egress"
    case branchHours = "Branch-hours"

    var isNumeric: Bool {
        switch self {
        case .name, .organization, .plan: return false
        default: return true
        }
    }

    /// What the cell shows. Projects with nothing in the range get a dash, not a zero.
    func text(for row: ProjectRow) -> String {
        if isNumeric, !row.hasUsage { return "—" }
        switch self {
        case .name: return row.name
        case .organization: return row.orgName
        case .plan: return row.plan?.capitalized ?? "—"
        case .cost: return row.cost.map { Fmt.usd($0.total) } ?? "no rates"
        case .compute: return Measure.compute.format(row.compute)
        case .storage: return Measure.storage.format(row.storage)
        case .restore: return Measure.storage.format(row.restore)
        case .egress: return Measure.egress.format(row.egress)
        case .branchHours: return Measure.branchHours.format(row.branchHours)
        }
    }

    func areInIncreasingOrder(_ a: ProjectRow, _ b: ProjectRow) -> Bool {
        switch self {
        case .name: return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        case .organization: return a.orgName.localizedCaseInsensitiveCompare(b.orgName) == .orderedAscending
        case .plan: return a.planName < b.planName
        case .cost: return a.costTotal < b.costTotal
        case .compute: return a.compute < b.compute
        case .storage: return a.storage < b.storage
        case .restore: return a.restore < b.restore
        case .egress: return a.egress < b.egress
        case .branchHours: return a.branchHours < b.branchHours
        }
    }
}

/// The table twin of the charts: every value, sortable, and it always fits the card's width.
private struct ProjectsTable: View {
    let rows: [ProjectRow]
    let showOrganization: Bool
    @State private var sortColumn = ProjectColumn.cost
    @State private var ascending = false

    private var columns: [ProjectColumn] {
        ProjectColumn.allCases.filter { showOrganization || $0 != .organization }
    }

    private var sorted: [ProjectRow] {
        let ordered = rows.sorted(by: sortColumn.areInIncreasingOrder)
        return ascending ? ordered : ordered.reversed()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid
            ScrollView(.horizontal) {
                grid.padding(.bottom, 10)
            }
        }
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
            GridRow {
                ForEach(columns, id: \.self) { column in
                    SortHeader(column: column, sortColumn: $sortColumn, ascending: $ascending)
                        .gridColumnAlignment(column.isNumeric ? .trailing : .leading)
                }
            }
            .padding(.bottom, 7)
            Rectangle()
                .fill(Theme.axis)
                .frame(height: 1)
                .gridCellUnsizedAxes(.horizontal)
            ForEach(sorted) { row in
                GridRow {
                    ForEach(columns, id: \.self) { column in
                        ProjectCell(column: column, row: row)
                    }
                }
                .padding(.vertical, 7)
                Rectangle()
                    .fill(Theme.grid)
                    .frame(height: 1)
                    .gridCellUnsizedAxes(.horizontal)
            }
        }
    }
}

private struct SortHeader: View {
    let column: ProjectColumn
    @Binding var sortColumn: ProjectColumn
    @Binding var ascending: Bool

    private var isActive: Bool { sortColumn == column }

    var body: some View {
        Button {
            if isActive {
                ascending.toggle()
            } else {
                sortColumn = column
                // Names read best A to Z, numbers largest first.
                ascending = !column.isNumeric
            }
        } label: {
            HStack(spacing: 3) {
                Text(column.rawValue)
                    .font(.caption.weight(isActive ? .semibold : .regular))
                    .foregroundStyle(isActive ? Theme.ink : Theme.secondaryInk)
                    .lineLimit(1)
                    .fixedSize()
                if isActive {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .imageScale(.small)
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Sort by \(column.rawValue.lowercased())")
        .accessibilityLabel("Sort by \(column.rawValue)")
        .accessibilityValue(isActive ? (ascending ? "ascending" : "descending") : "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct ProjectCell: View {
    let column: ProjectColumn
    let row: ProjectRow

    var body: some View {
        if column == .name {
            HStack(spacing: 6) {
                Text(row.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.ink)
                if row.isDeleted {
                    Text("deleted")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize()
                }
            }
            // The name column absorbs whatever width the numbers leave.
            .frame(minWidth: 130, idealWidth: 130, maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        } else {
            let text = column.text(for: row)
            Text(text)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Theme.ink)
                // Without the column name a bare number means nothing when read aloud.
                .accessibilityLabel(column.rawValue)
                .accessibilityValue(text == "—" ? "none" : text)
        }
    }
}

// MARK: - Notes and empty states

private struct NoDataView: View {
    let dashboard: Dashboard

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dashboard.withoutData.isEmpty {
                Banner(icon: "tray", tint: Theme.deemphasis, text: "No projects found.")
            }
            ForEach(dashboard.withoutData) { usage in
                Card(
                    title: "No consumption data for \(usage.org.name)",
                    subtitle: usage.status.message
                ) {
                    if usage.projects.isEmpty {
                        Text("This organization has no projects.")
                            .foregroundStyle(Theme.secondaryInk)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Its projects:")
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryInk)
                            ForEach(usage.projects) { project in
                                Text(project.displayName)
                                    .foregroundStyle(Theme.ink)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct Footnotes: View {
    let dashboard: Dashboard

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(dashboard.withoutData) { usage in
                switch usage.status {
                case .failed(let message):
                    Banner(
                        icon: "exclamationmark.triangle.fill", tint: Theme.critical,
                        text: "\(usage.org.name) failed to load and is missing from these totals. \(message)"
                    )
                case .notEligible:
                    Banner(
                        icon: "minus.circle", tint: Theme.deemphasis,
                        text: "\(usage.org.name) is on the \((usage.org.plan ?? "free").capitalized) plan, "
                            + "so Neon provides no consumption data for its \(usage.projects.count) "
                            + "project\(usage.projects.count == 1 ? "" : "s")."
                    )
                case .ok:
                    EmptyView()
                }
            }
            if !dashboard.costIsComplete {
                Banner(
                    icon: "exclamationmark.triangle.fill", tint: Theme.warning,
                    text: "Some usage is on a plan with no rates in Settings, so it is not included in the cost."
                )
            }
            Text("Cost is an estimate from the plan rates in Settings, not an invoice. "
                + "Allowances are applied only to the usage inside the selected range.")
                .font(.caption)
                .foregroundStyle(Theme.secondaryInk)
        }
    }
}

struct Banner: View {
    let icon: String
    let tint: Color
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // Decorative: the sentence beside it carries the meaning.
            Image(systemName: icon)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct EmptyChartNote: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(Theme.secondaryInk)
            .frame(maxWidth: .infinity, minHeight: 80)
    }
}

// MARK: - Previews

#Preview("Dashboard") {
    DashboardView()
        .environment(AppModel.sample)
        .frame(width: 1240, height: 860)
}
