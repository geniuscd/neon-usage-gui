import NeonUsageCore
import SwiftUI

private enum SidebarItem: Hashable {
    case all
    case org(String)
}

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    private var selection: Binding<SidebarItem?> {
        Binding(
            get: { model.scope.map(SidebarItem.org) ?? .all },
            set: { item in
                if case .org(let id) = item { model.scope = id } else { model.scope = nil }
            }
        )
    }

    private var subtitle: String {
        guard let report = model.report else { return model.isLoading ? "Loading…" : "" }
        let time = report.generatedAt.formatted(date: .omitted, time: .shortened)
        return model.isLoading ? "Refreshing…" : "\(model.scopeTitle) · updated \(time)"
    }

    var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                Label("All organizations", systemImage: "square.stack.3d.up")
                    .tag(SidebarItem.all)
                Section("Organizations") {
                    ForEach(model.organizations) { usage in
                        OrgSidebarRow(usage: usage)
                            .tag(SidebarItem.org(usage.org.id))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            DetailView()
        }
        .navigationTitle("Neon Usage")
        .navigationSubtitle(subtitle)
        .toolbar {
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
        .task {
            if model.report == nil { await model.refresh() }
            model.scheduleAutoRefresh()
        }
    }
}

private struct OrgSidebarRow: View {
    let usage: OrgUsage

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(usage.status == .ok ? Theme.secondaryInk : Theme.deemphasis)
                .frame(width: 18)
            Text(usage.org.name)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text((usage.org.plan ?? "").capitalized)
                .font(.caption)
                .foregroundStyle(Theme.secondaryInk)
        }
        .help(usage.status.message ?? "\(usage.projects.count) projects")
    }

    private var icon: String {
        switch usage.status {
        case .ok: return "building.2"
        case .notEligible: return "minus.circle"
        case .failed: return "exclamationmark.triangle"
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
                        FilterRow()
                        if model.isDemo {
                            HStack(spacing: 10) {
                                Banner(
                                    icon: "sparkles", tint: Theme.series[0],
                                    text: "Sample data. These organizations and numbers are invented, not your account."
                                )
                                Button("Sign In…") { Task { await model.leaveDemo() } }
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
                    .frame(maxWidth: 1180, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                // While reloading, keep the previous render in place instead of flashing empty.
                .opacity(model.isLoading ? 0.55 : 1)
                .animation(.easeInOut(duration: 0.15), value: model.isLoading)
            } else if model.needsCredentials {
                WelcomeView()
            } else if let error = model.errorMessage {
                ContentUnavailableView {
                    Label("Cannot load Neon usage", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { Task { await model.refresh() } }
                    SettingsLink { Text("Open Settings…") }
                }
            } else {
                ProgressView("Loading usage from Neon…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.plane)
    }
}

private struct FilterRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Picker("Range", selection: $model.range) {
                ForEach(DateRangePreset.allCases, id: \.self) { preset in
                    Text(preset.title).tag(preset)
                }
            }
            .labelsHidden()
            .fixedSize()

            Picker("Measure", selection: $model.measure) {
                ForEach(Measure.allCases, id: \.self) { measure in
                    Text(measure.title).tag(measure)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Spacer(minLength: 0)
        }
    }
}

private struct DashboardContent: View {
    @Environment(AppModel.self) private var model
    let dashboard: Dashboard

    var body: some View {
        let measure = model.measure
        let slots = model.slots
        let named = dashboard.rows.map(\.id).filter { slots[$0] != nil }
            .sorted { (slots[$0] ?? 0) < (slots[$1] ?? 0) }
        let series = dashboard.series(measure, named: named)

        Grid(horizontalSpacing: 12) {
            GridRow {
                StatTile(
                    label: "Estimated cost",
                    value: Fmt.usd(dashboard.total(.cost)),
                    caption: costCaption,
                    points: dashboard.totalSeries(.cost),
                    isHero: true
                )
                .gridCellColumns(2)
                StatTile(
                    label: "Compute",
                    value: Measure.compute.format(dashboard.total(.compute)),
                    caption: "\(dashboard.activeProjectCount) active project\(dashboard.activeProjectCount == 1 ? "" : "s")",
                    points: dashboard.totalSeries(.compute)
                )
                StatTile(
                    label: "Storage",
                    value: Measure.storage.format(dashboard.total(.storage)),
                    caption: "Root and child branches",
                    points: dashboard.totalSeries(.storage)
                )
                StatTile(
                    label: "Public egress",
                    value: Measure.egress.format(dashboard.total(.egress)),
                    caption: "500 GB free per project",
                    points: dashboard.totalSeries(.egress)
                )
            }
        }

        Card(
            title: "\(measure.title) over time",
            subtitle: "\(measure.axisScale(max: series.flatMap(\.points).map(\.value).max() ?? 0).unit) "
                + "\(TimeLabel.per(dashboard.granularity)), by project · UTC · the latest point is still in progress"
        ) {
            if series.isEmpty {
                EmptyChartNote(text: "No \(measure.title.lowercased()) in this range.")
            } else {
                TrendChart(series: series, slots: slots, measure: measure, granularity: dashboard.granularity)
            }
        }

        let ranked = dashboard.ranked(measure)
        Card(
            title: "\(measure.title) by project",
            subtitle: ranked.count > 10 ? "Top 10 of \(ranked.count); the table below lists all of them" : nil
        ) {
            if ranked.isEmpty {
                EmptyChartNote(text: "No \(measure.title.lowercased()) in this range.")
            } else {
                RankedBars(items: barItems(Array(ranked.prefix(10))), measure: measure)
            }
        }

        Card(title: "Projects", subtitle: "\(dashboard.rows.count) in \(model.scopeTitle) · click a heading to sort") {
            ProjectsTable(rows: dashboard.rows, showOrganization: model.scope == nil)
        }

        Footnotes(dashboard: dashboard)
    }

    private var costCaption: String {
        let cost = dashboard.cost
        let other = cost.total - cost.compute - cost.storage
        var parts = ["Compute \(Fmt.usd(cost.compute))", "Storage \(Fmt.usd(cost.storage))"]
        if other >= 0.005 { parts.append("Other \(Fmt.usd(other))") }
        return parts.joined(separator: " · ")
    }

    /// Bar labels must be unique; two projects can share a name across organizations.
    private func barItems(_ rows: [ProjectRow]) -> [RankedBars.Item] {
        let counts = Dictionary(grouping: rows, by: \.name).mapValues(\.count)
        return rows.map { row in
            let label = (counts[row.name] ?? 0) > 1 ? "\(row.name) (\(row.orgName))" : row.name
            return RankedBars.Item(id: row.id, label: label, value: row.totals[model.measure])
        }
    }
}

private struct StatTile: View {
    let label: String
    let value: String
    let caption: String
    let points: [SeriesPoint]
    var isHero = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryInk)
                .lineLimit(1)
            Text(value)
                .font(.system(size: isHero ? 48 : 26, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption)
                .font(.caption)
                .foregroundStyle(Theme.secondaryInk)
                .lineLimit(2)
            Spacer(minLength: 0)
            if points.count > 1 {
                Sparkline(points: points)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 164)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
        .accessibilityElement(children: .combine)
    }
}

/// The table twin of the charts: every value, sortable, and it always fits the card's width.
private struct ProjectsTable: View {
    enum Column: String, CaseIterable {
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
    }

    let rows: [ProjectRow]
    let showOrganization: Bool
    @State private var sortColumn = Column.cost
    @State private var ascending = false

    private var columns: [Column] {
        Column.allCases.filter { showOrganization || $0 != .organization }
    }

    private var sorted: [ProjectRow] {
        let ordered = rows.sorted { a, b in
            switch sortColumn {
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
                    header(column)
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
                        cell(column, row)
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

    private func header(_ column: Column) -> some View {
        Button {
            if sortColumn == column {
                ascending.toggle()
            } else {
                sortColumn = column
                ascending = !column.isNumeric
            }
        } label: {
            HStack(spacing: 3) {
                Text(column.rawValue)
                    .font(.caption.weight(sortColumn == column ? .semibold : .regular))
                    .foregroundStyle(sortColumn == column ? Theme.ink : Theme.secondaryInk)
                    .lineLimit(1)
                    .fixedSize()
                if sortColumn == column {
                    Image(systemName: ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(column.rawValue.lowercased())")
        .accessibilityLabel("Sort by \(column.rawValue)")
    }

    @ViewBuilder
    private func cell(_ column: Column, _ row: ProjectRow) -> some View {
        switch column {
        case .name:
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
        case .organization:
            text(row.orgName)
        case .plan:
            text(row.plan?.capitalized ?? "—")
        case .cost:
            number(row.hasUsage ? (row.cost.map { Fmt.usd($0.total) } ?? "no rates") : "—")
        case .compute:
            number(row.hasUsage ? Measure.compute.format(row.compute) : "—")
        case .storage:
            number(row.hasUsage ? Measure.storage.format(row.storage) : "—")
        case .restore:
            number(row.hasUsage ? Measure.storage.format(row.restore) : "—")
        case .egress:
            number(row.hasUsage ? Measure.egress.format(row.egress) : "—")
        case .branchHours:
            number(row.hasUsage ? Measure.branchHours.format(row.branchHours) : "—")
        }
    }

    private func text(_ value: String) -> some View {
        Text(value)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Theme.ink)
    }

    private func number(_ value: String) -> some View {
        Text(value)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Theme.ink)
    }
}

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

private struct Banner: View {
    let icon: String
    let tint: Color
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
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

/// First run: nothing to sign in with yet. Offers both ways in, without a trip to Settings.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var problem: String?
    @State private var isConnecting = false

    private var canConnect: Bool {
        key.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 && !isConnecting
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Connect to Neon")
                        .font(.largeTitle.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    Text("Neon Usage reads your consumption from the Neon API and shows it per project, "
                        + "across every organization you belong to. Pick one way to sign in.")
                        .foregroundStyle(Theme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Card(
                    title: "Paste an API key",
                    subtitle: "Create a personal key in the Neon Console. It is checked with Neon, "
                        + "then kept in your macOS Keychain, never in a file."
                ) {
                    HStack(spacing: 10) {
                        SecureField("Neon API key", text: $key, prompt: Text("napi_…"))
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { if canConnect { connect() } }
                        Button("Connect") { connect() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(!canConnect)
                        if isConnecting { ProgressView().controlSize(.small) }
                    }
                    if let url = URL(string: APIKeyCheck.consoleURL) {
                        Link("Open the API keys page in the Neon Console", destination: url)
                            .font(.callout)
                    }
                    if let problem {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.critical)
                            Text(problem)
                                .font(.callout)
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Card(
                    title: "Or use the Neon CLI",
                    subtitle: "If the official neon command-line tool is signed in on this Mac, "
                        + "Neon Usage uses that session and stores no key at all."
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("npm install -g neon\nneon login")
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(Theme.ink)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.plane, in: RoundedRectangle(cornerRadius: 6))
                        Button("Check Again") {
                            // Look everywhere again, whatever sign-in method was chosen before.
                            model.settings.authMode = .automatic
                            Task { await model.refresh() }
                        }
                        .disabled(model.isLoading)
                    }
                }

                HStack {
                    Button("Look Around with Sample Data") { model.loadDemo() }
                        .buttonStyle(.link)
                    Spacer()
                }
                Text("Not affiliated with Neon. Consumption data is available for organizations on a paid plan.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryInk)
            }
            .padding(28)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func connect() {
        isConnecting = true
        problem = nil
        let pasted = key
        Task {
            problem = await model.connect(apiKey: pasted)
            isConnecting = false
            if problem == nil { key = "" }
        }
    }
}
