import Foundation
import NeonUsageCore

enum Terminal {
    static let color: Bool = isatty(STDOUT_FILENO) == 1
        && ProcessInfo.processInfo.environment["NO_COLOR"] == nil
        && ProcessInfo.processInfo.environment["TERM"] != "dumb"

    static func bold(_ text: String) -> String { color ? "\u{1B}[1m\(text)\u{1B}[0m" : text }
    static func dim(_ text: String) -> String { color ? "\u{1B}[2m\(text)\u{1B}[0m" : text }
    static func yellow(_ text: String) -> String { color ? "\u{1B}[33m\(text)\u{1B}[0m" : text }
    static func red(_ text: String) -> String { color ? "\u{1B}[31m\(text)\u{1B}[0m" : text }

    /// Progress chatter goes to stderr so stdout stays clean for pipes.
    static func note(_ text: String) {
        guard isatty(STDERR_FILENO) == 1 else { return }
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }
}

enum RowStyle { case plain, header, group, total, muted }

/// Pads plain text first and styles whole lines afterwards, so escape codes never skew widths.
struct TextTable {
    let headers: [String]
    /// Column indexes that hold numbers.
    let rightAligned: Set<Int>
    private var rows: [(cells: [String], style: RowStyle)] = []

    init(headers: [String], rightAligned: Set<Int>) {
        self.headers = headers
        self.rightAligned = rightAligned
    }

    mutating func add(_ cells: [String], style: RowStyle = .plain) {
        rows.append((cells, style))
    }

    func render() -> String {
        var widths = headers.map(\.count)
        for row in rows where row.style != .group {
            for (index, cell) in row.cells.enumerated() where index < widths.count {
                widths[index] = max(widths[index], cell.count)
            }
        }
        func line(_ cells: [String]) -> String {
            cells.enumerated().map { index, cell in
                let padding = String(repeating: " ", count: max(0, widths[index] - cell.count))
                return rightAligned.contains(index) ? padding + cell : cell + padding
            }.joined(separator: "  ")
        }
        var out = [Terminal.dim(line(headers))]
        out.append(Terminal.dim(widths.map { String(repeating: "─", count: $0) }.joined(separator: "  ")))
        for row in rows {
            switch row.style {
            case .group: out.append(Terminal.bold(row.cells.first ?? ""))
            case .header: out.append(Terminal.dim(line(row.cells)))
            case .total: out.append(Terminal.bold(line(row.cells)))
            case .muted: out.append(Terminal.dim(line(row.cells)))
            case .plain: out.append(line(row.cells))
            }
        }
        return out.joined(separator: "\n")
    }
}

/// Per-project numbers shared by the table and the JSON.
struct ProjectLine {
    let project: ProjectUsage
    let totals: [Metric: Double]
    let cost: Cost?

    init(_ project: ProjectUsage, prices: PriceBook) {
        self.project = project
        self.totals = project.totals
        self.cost = CostEstimator.cost(for: project, prices: prices)
    }

    func total(_ metric: Metric) -> Double { totals[metric] ?? 0 }
    var storage: Double { total(.rootBranchBytesMonth) + total(.childBranchBytesMonth) }
}

enum ReportTable {
    static func print(_ report: UsageReport, prices: PriceBook, sort: SortKey, showAll: Bool) {
        let window = "\(stamp(report.from)) → \(stamp(report.to)) UTC · \(report.granularity.rawValue)"
        Swift.print("")
        Swift.print(Terminal.bold("Neon usage by project") + Terminal.dim("  \(window)"))
        Swift.print("")

        var table = TextTable(
            headers: ["PROJECT", "PLAN", "COMPUTE", "STORAGE", "RESTORE", "EGRESS", "BRANCH-H", "EST. COST"],
            rightAligned: [2, 3, 4, 5, 6, 7]
        )
        var grand: [Metric: Double] = [:]
        var grandCost = 0.0
        var grandCostKnown = true
        var hidden = 0

        func cells(_ label: String, _ plan: String, _ totals: [Metric: Double], _ cost: Double?) -> [String] {
            func value(_ metric: Metric) -> Double { totals[metric] ?? 0 }
            let storage = value(.rootBranchBytesMonth) + value(.childBranchBytesMonth)
            return [
                label, plan,
                Metric.computeUnitSeconds.format(value(.computeUnitSeconds)),
                Metric.rootBranchBytesMonth.format(storage),
                Metric.instantRestoreBytesMonth.format(value(.instantRestoreBytesMonth)),
                Metric.publicNetworkTransferBytes.format(value(.publicNetworkTransferBytes)),
                Metric.extraBranchesMonth.format(value(.extraBranchesMonth)),
                cost.map(Fmt.usd) ?? "—",
            ]
        }

        for orgUsage in report.orgs {
            guard case .ok = orgUsage.status else { continue }
            let lines = orgUsage.projects
                .filter { $0.name != nil || $0.hasUsage }
                .map { ProjectLine($0, prices: prices) }
            let visible = sorted(lines.filter { showAll || $0.project.hasUsage }, by: sort)
            hidden += lines.count - visible.count
            table.add(["\(orgUsage.org.name)  ·  \(orgUsage.org.plan ?? "?")  ·  \(orgUsage.org.id)"], style: .group)
            if visible.isEmpty {
                table.add(["  no usage in this range", "", "", "", "", "", "", ""], style: .muted)
            }
            var orgTotals: [Metric: Double] = [:]
            var orgCost = 0.0
            var orgCostKnown = true
            for line in lines {
                for (metric, value) in line.totals { orgTotals[metric, default: 0] += value }
                if let cost = line.cost { orgCost += cost.total } else if line.project.hasUsage { orgCostKnown = false }
            }
            for line in visible {
                let label = "  " + clip(line.project.displayName, 30) + (line.project.name == nil ? " (deleted)" : "")
                table.add(cells(label, line.project.plan ?? "—", line.totals, line.cost?.total))
            }
            if visible.count > 1 {
                table.add(cells("  subtotal", "", orgTotals, orgCostKnown ? orgCost : nil), style: .muted)
            }
            for (metric, value) in orgTotals { grand[metric, default: 0] += value }
            grandCost += orgCost
            grandCostKnown = grandCostKnown && orgCostKnown
        }
        table.add(cells("TOTAL", "", grand, grandCostKnown ? grandCost : nil), style: .total)
        Swift.print(table.render())

        Swift.print("")
        for orgUsage in report.orgs {
            switch orgUsage.status {
            case .ok:
                break
            case .notEligible(let message):
                let count = orgUsage.projects.count
                Swift.print(Terminal.yellow("skipped ") + "\(orgUsage.org.name) (\(orgUsage.org.plan ?? "?"), "
                    + "\(count) project\(count == 1 ? "" : "s")): \(message)")
            case .failed(let message):
                Swift.print(Terminal.red("failed  ") + "\(orgUsage.org.name): \(message)")
            }
        }
        if hidden > 0 {
            Swift.print(Terminal.dim("\(hidden) project\(hidden == 1 ? "" : "s") with no usage hidden (use --all)."))
        }
        Swift.print(Terminal.dim(
            "Cost is an estimate from published plan rates; allowances apply only to usage inside this range."
        ))
    }

    private static func sorted(_ lines: [ProjectLine], by key: SortKey) -> [ProjectLine] {
        lines.sorted { a, b in
            switch key {
            case .name:
                return a.project.displayName.localizedCaseInsensitiveCompare(b.project.displayName) == .orderedAscending
            case .compute:
                return a.total(.computeUnitSeconds) > b.total(.computeUnitSeconds)
            case .storage:
                return a.storage > b.storage
            case .egress:
                return a.total(.publicNetworkTransferBytes) > b.total(.publicNetworkTransferBytes)
            case .cost:
                let (x, y) = (a.cost?.total ?? -1, b.cost?.total ?? -1)
                return x == y ? a.total(.computeUnitSeconds) > b.total(.computeUnitSeconds) : x > y
            }
        }
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }

    private static func stamp(_ date: Date) -> String {
        String(NeonDate.string(date).prefix(16)).replacingOccurrences(of: "T", with: " ")
    }
}

enum ReportJSON {
    static func string(_ object: Any) throws -> String {
        let data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        return String(decoding: data, as: UTF8.self)
    }

    static func render(_ report: UsageReport, prices: PriceBook, source: CredentialSource) throws -> String {
        func metrics(_ totals: [Metric: Double]) -> [String: Any] {
            Dictionary(uniqueKeysWithValues: totals.map { ($0.key.rawValue, $0.value as Any) })
        }
        func costObject(_ cost: Cost?) -> Any {
            guard let cost else { return NSNull() }
            return [
                "total": round(cost.total), "compute": round(cost.compute), "storage": round(cost.storage),
                "instant_restore": round(cost.instantRestore), "snapshots": round(cost.snapshots),
                "public_transfer": round(cost.publicTransfer), "private_transfer": round(cost.privateTransfer),
                "extra_branches": round(cost.extraBranches),
            ] as [String: Any]
        }

        var grand: [Metric: Double] = [:]
        var grandCost = 0.0
        var grandCostKnown = true
        var organizations: [[String: Any]] = []

        for orgUsage in report.orgs {
            var orgTotals: [Metric: Double] = [:]
            var orgCost = 0.0
            var orgCostKnown = true
            var projects: [[String: Any]] = []
            for project in orgUsage.projects {
                let line = ProjectLine(project, prices: prices)
                for (metric, value) in line.totals { orgTotals[metric, default: 0] += value }
                if let cost = line.cost { orgCost += cost.total } else if project.hasUsage { orgCostKnown = false }
                projects.append([
                    "id": project.id,
                    "name": project.name as Any? ?? NSNull(),
                    "plan": project.plan as Any? ?? NSNull(),
                    "totals": metrics(line.totals),
                    "estimated_cost_usd": costObject(line.cost),
                    "series": project.buckets.map { bucket in
                        [
                            "start": NeonDate.string(bucket.start),
                            "end": NeonDate.string(bucket.end),
                            "plan": bucket.plan as Any? ?? NSNull(),
                            "values": metrics(bucket.values),
                        ] as [String: Any]
                    },
                ])
            }
            let (status, message): (String, Any) = {
                switch orgUsage.status {
                case .ok: return ("ok", NSNull())
                case .notEligible(let text): return ("not_eligible", text)
                case .failed(let text): return ("failed", text)
                }
            }()
            let isOK = status == "ok"
            if isOK {
                for (metric, value) in orgTotals { grand[metric, default: 0] += value }
                grandCost += orgCost
                grandCostKnown = grandCostKnown && orgCostKnown
            }
            organizations.append([
                "id": orgUsage.org.id,
                "name": orgUsage.org.name,
                "plan": orgUsage.org.plan as Any? ?? NSNull(),
                "status": status,
                "message": message,
                "totals": metrics(orgTotals),
                "estimated_cost_usd": isOK && orgCostKnown ? round(orgCost) as Any : NSNull(),
                "projects": projects,
            ])
        }

        return try string([
            "range": [
                "from": NeonDate.string(report.from),
                "to": NeonDate.string(report.to),
                "granularity": report.granularity.rawValue,
            ],
            "generated_at": NeonDate.string(report.generatedAt),
            "credentials": source.title,
            "totals": metrics(grand),
            "estimated_cost_usd": grandCostKnown ? round(grandCost) as Any : NSNull(),
            "organizations": organizations,
        ] as [String: Any])
    }

    /// Four decimals: enough for cents without float noise.
    private static func round(_ value: Double) -> Double {
        (value * 10_000).rounded() / 10_000
    }
}
