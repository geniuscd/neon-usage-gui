import Foundation

/// What a chart or stat tile can show. Values are kept in one base unit per measure:
/// USD, CU-hours, byte-months, bytes and branch-hours.
public enum Measure: String, CaseIterable, Codable, Hashable, Sendable {
    case cost, compute, storage, egress, branchHours

    public var title: String {
        switch self {
        case .cost: return "Estimated cost"
        case .compute: return "Compute"
        case .storage: return "Storage"
        case .egress: return "Public egress"
        case .branchHours: return "Child branches"
        }
    }

    public func format(_ value: Double) -> String {
        switch self {
        case .cost: return Fmt.usd(value)
        case .compute: return "\(Fmt.compact(value)) CU-h"
        case .storage: return "\(Fmt.bytes(value))-mo"
        case .egress: return Fmt.bytes(value)
        case .branchHours: return "\(Fmt.grouped(value, decimals: 0)) h"
        }
    }

    /// A divisor and unit label that keep axis ticks readable for values up to `max`.
    public func axisScale(max: Double) -> (divisor: Double, unit: String) {
        switch self {
        case .cost: return (1, "USD")
        case .compute: return (1, "CU-hours")
        case .branchHours: return (1, "branch-hours")
        case .storage, .egress:
            let suffix = self == .storage ? "-months" : ""
            if max >= 1e9 { return (1e9, "GB" + suffix) }
            if max >= 1e6 { return (1e6, "MB" + suffix) }
            return (1e3, "KB" + suffix)
        }
    }
}

public struct MeasureValues: Hashable, Sendable {
    public var cost = 0.0
    public var compute = 0.0
    public var storage = 0.0
    public var egress = 0.0
    public var branchHours = 0.0

    public init() {}

    public subscript(measure: Measure) -> Double {
        switch measure {
        case .cost: return cost
        case .compute: return compute
        case .storage: return storage
        case .egress: return egress
        case .branchHours: return branchHours
        }
    }

    public static func += (lhs: inout MeasureValues, rhs: MeasureValues) {
        lhs.cost += rhs.cost
        lhs.compute += rhs.compute
        lhs.storage += rhs.storage
        lhs.egress += rhs.egress
        lhs.branchHours += rhs.branchHours
    }
}

public struct ProjectRow: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// Neon still reports usage for projects that no longer exist.
    public let isDeleted: Bool
    public let orgId: String
    public let orgName: String
    public let plan: String?
    public let totals: MeasureValues
    /// Instant-restore storage, in byte-months.
    public let restore: Double
    /// `nil` when the project's plan has no rates in the price book.
    public let cost: Cost?
    public let hasUsage: Bool

    // Plain properties so tables can sort on key paths.
    public var costTotal: Double { cost?.total ?? 0 }
    public var compute: Double { totals.compute }
    public var storage: Double { totals.storage }
    public var egress: Double { totals.egress }
    public var branchHours: Double { totals.branchHours }
    public var planName: String { plan ?? "" }
}

public struct SeriesPoint: Hashable, Sendable {
    public let date: Date
    public let value: Double

    public init(date: Date, value: Double) {
        self.date = date
        self.value = value
    }
}

public struct TrendSeries: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let points: [SeriesPoint]

    public var total: Double { points.reduce(0) { $0 + $1.value } }
}

/// Everything the dashboard shows for one report and one scope (all organizations, or one).
public struct Dashboard: Equatable, Sendable {
    public static let otherSeriesID = "__other__"

    public let granularity: Granularity
    public let from: Date
    public let to: Date
    /// Projects of the organizations in scope that returned data, most expensive first.
    public let rows: [ProjectRow]
    /// Every bucket in the range, including those with no usage.
    public let bucketStarts: [Date]
    /// Organizations in scope with no data: not eligible, or failed.
    public let withoutData: [OrgUsage]
    /// False when some usage could not be priced (a plan without rates).
    public let costIsComplete: Bool

    private let perProject: [String: [Date: MeasureValues]]

    public init(report: UsageReport, scope: String?, prices: PriceBook) {
        granularity = report.granularity
        from = report.from
        to = report.to

        var starts: [Date] = []
        var cursor = report.from
        while cursor < report.to, starts.count < 2000 {
            starts.append(cursor)
            cursor = NeonDate.add(1, report.granularity, to: cursor)
        }
        bucketStarts = starts

        let inScope = report.orgs.filter { scope == nil || $0.org.id == scope }
        withoutData = inScope.filter { $0.status != .ok }

        var rows: [ProjectRow] = []
        var perProject: [String: [Date: MeasureValues]] = [:]
        var complete = true

        for orgUsage in inScope where orgUsage.status == .ok {
            // A deleted project with nothing in the range has neither a name nor numbers to show.
            for project in orgUsage.projects where project.name != nil || project.hasUsage {
                let bucketCosts = CostEstimator.bucketCosts(for: project, prices: prices)
                if bucketCosts == nil, project.hasUsage { complete = false }

                var byDate: [Date: MeasureValues] = [:]
                var totals = MeasureValues()
                var restore = 0.0
                for (index, bucket) in project.buckets.enumerated() {
                    func raw(_ metric: Metric) -> Double { bucket.values[metric] ?? 0 }
                    var values = MeasureValues()
                    values.cost = bucketCosts?[index].total ?? 0
                    values.compute = raw(.computeUnitSeconds) / 3600
                    values.storage = raw(.rootBranchBytesMonth) + raw(.childBranchBytesMonth)
                    values.egress = raw(.publicNetworkTransferBytes)
                    values.branchHours = raw(.extraBranchesMonth)
                    byDate[bucket.start, default: MeasureValues()] += values
                    totals += values
                    restore += raw(.instantRestoreBytesMonth)
                }
                perProject[project.id] = byDate
                rows.append(ProjectRow(
                    id: project.id, name: project.displayName, isDeleted: project.name == nil,
                    orgId: project.orgId, orgName: project.orgName, plan: project.plan,
                    totals: totals, restore: restore,
                    cost: bucketCosts?.reduce(Cost(), +), hasUsage: project.hasUsage
                ))
            }
        }
        self.rows = rows.sorted {
            $0.costTotal == $1.costTotal ? $0.compute > $1.compute : $0.costTotal > $1.costTotal
        }
        self.perProject = perProject
        costIsComplete = complete
    }

    public func total(_ measure: Measure) -> Double {
        rows.reduce(0) { $0 + $1.totals[measure] }
    }

    /// The itemised estimate for everything in scope.
    public var cost: Cost {
        rows.compactMap(\.cost).reduce(Cost(), +)
    }

    public var activeProjectCount: Int { rows.filter(\.hasUsage).count }

    /// Projects with a non-zero value, largest first.
    public func ranked(_ measure: Measure) -> [ProjectRow] {
        rows.filter { $0.totals[measure] > 0 }.sorted { $0.totals[measure] > $1.totals[measure] }
    }

    /// The whole scope summed per bucket.
    public func totalSeries(_ measure: Measure) -> [SeriesPoint] {
        bucketStarts.map { date in
            SeriesPoint(date: date, value: perProject.values.reduce(0) { $0 + ($1[date]?[measure] ?? 0) })
        }
    }

    /// One series per requested project, in the order given, and everything else folded into "Other".
    /// Projects with nothing to show for this measure are left out.
    public func series(_ measure: Measure, named ids: [String]) -> [TrendSeries] {
        let names = Dictionary(rows.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var out: [TrendSeries] = []
        for id in ids {
            guard let byDate = perProject[id], let name = names[id] else { continue }
            let points = bucketStarts.map { SeriesPoint(date: $0, value: byDate[$0]?[measure] ?? 0) }
            if points.contains(where: { $0.value > 0 }) {
                out.append(TrendSeries(id: id, name: name, points: points))
            }
        }
        let chosen = Set(ids)
        let rest = perProject.filter { !chosen.contains($0.key) }
        let otherPoints = bucketStarts.map { date in
            SeriesPoint(date: date, value: rest.values.reduce(0) { $0 + ($1[date]?[measure] ?? 0) })
        }
        if otherPoints.contains(where: { $0.value > 0 }) {
            let count = rest.filter { entry in entry.value.values.contains { $0[measure] > 0 } }.count
            out.append(TrendSeries(
                id: Self.otherSeriesID, name: "Other (\(count) project\(count == 1 ? "" : "s"))", points: otherPoints
            ))
        }
        return out
    }
}
