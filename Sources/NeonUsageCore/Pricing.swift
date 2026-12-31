import Foundation

/// Neon's billing conventions, from neon.com/docs/introduction/usage-calculations.
public enum Billing {
    /// Neon bills in decimal gigabytes.
    public static let bytesPerGB = 1_000_000_000.0
    /// A billing month is always 31 × 24 hours, whatever the calendar says.
    public static let hoursPerMonth = 744.0
}

public struct PlanRates: Codable, Hashable, Sendable {
    public var computePerCUHour: Double
    /// Root and child branch storage share one rate.
    public var storagePerGBMonth: Double
    public var instantRestorePerGBMonth: Double
    public var snapshotPerGBMonth: Double
    /// Free public egress per project per calendar month.
    public var publicTransferIncludedGB: Double
    public var publicTransferPerGB: Double
    public var privateTransferPerGB: Double
    /// Child branches included per project (the plan's branch count minus the root).
    public var includedChildBranches: Double
    public var extraBranchPerMonth: Double

    public init(
        computePerCUHour: Double, storagePerGBMonth: Double, instantRestorePerGBMonth: Double,
        snapshotPerGBMonth: Double, publicTransferIncludedGB: Double, publicTransferPerGB: Double,
        privateTransferPerGB: Double, includedChildBranches: Double, extraBranchPerMonth: Double
    ) {
        self.computePerCUHour = computePerCUHour
        self.storagePerGBMonth = storagePerGBMonth
        self.instantRestorePerGBMonth = instantRestorePerGBMonth
        self.snapshotPerGBMonth = snapshotPerGBMonth
        self.publicTransferIncludedGB = publicTransferIncludedGB
        self.publicTransferPerGB = publicTransferPerGB
        self.privateTransferPerGB = privateTransferPerGB
        self.includedChildBranches = includedChildBranches
        self.extraBranchPerMonth = extraBranchPerMonth
    }

    // Published rates read from neon.com/pricing and neon.com/docs/introduction/plans
    // on 2026-12-31. They are editable in Settings because Neon changes them.
    public static let launch = PlanRates(
        computePerCUHour: 0.106, storagePerGBMonth: 0.35, instantRestorePerGBMonth: 0.20,
        snapshotPerGBMonth: 0.09, publicTransferIncludedGB: 500, publicTransferPerGB: 0.09,
        privateTransferPerGB: 0, includedChildBranches: 9, extraBranchPerMonth: 1.50
    )
    public static let scale = PlanRates(
        computePerCUHour: 0.222, storagePerGBMonth: 0.35, instantRestorePerGBMonth: 0.20,
        snapshotPerGBMonth: 0.09, publicTransferIncludedGB: 500, publicTransferPerGB: 0.09,
        privateTransferPerGB: 0.01, includedChildBranches: 24, extraBranchPerMonth: 1.50
    )
    /// Documented as Scale's rates with Launch's compute price.
    public static let agent: PlanRates = {
        var rates = PlanRates.scale
        rates.computePerCUHour = 0.106
        return rates
    }()
}

public struct PriceBook: Codable, Hashable, Sendable {
    /// Keyed by Neon's lowercase plan name (`launch`, `scale`, …).
    public var plans: [String: PlanRates]

    public init(plans: [String: PlanRates]) {
        self.plans = plans
    }

    public static let standard = PriceBook(plans: ["launch": .launch, "scale": .scale, "agent": .agent])

    /// `nil` for plans with no known public rates (enterprise, custom contracts).
    public func rates(for plan: String?) -> PlanRates? {
        guard let plan else { return nil }
        return plans[plan.lowercased()]
    }
}

public struct Cost: Hashable, Sendable {
    public var compute = 0.0
    public var storage = 0.0
    public var instantRestore = 0.0
    public var snapshots = 0.0
    public var publicTransfer = 0.0
    public var privateTransfer = 0.0
    public var extraBranches = 0.0

    public init() {}

    public var total: Double {
        compute + storage + instantRestore + snapshots + publicTransfer + privateTransfer + extraBranches
    }

    public static func + (lhs: Cost, rhs: Cost) -> Cost {
        var out = lhs
        out.compute += rhs.compute
        out.storage += rhs.storage
        out.instantRestore += rhs.instantRestore
        out.snapshots += rhs.snapshots
        out.publicTransfer += rhs.publicTransfer
        out.privateTransfer += rhs.privateTransfer
        out.extraBranches += rhs.extraBranches
        return out
    }
}

/// Turns usage into an estimate using Neon's documented formulas. It is an estimate:
/// allowances are applied only to the usage inside the queried range, and Neon notes
/// that daily and monthly buckets can slightly understate billable branch-hours.
public enum CostEstimator {
    /// One cost per bucket, in the same order as `project.buckets`.
    /// `nil` when any bucket is on a plan with no rates in the price book.
    public static func bucketCosts(for project: ProjectUsage, prices: PriceBook) -> [Cost]? {
        var costs: [Cost] = []
        costs.reserveCapacity(project.buckets.count)
        // Public egress is free up to an allowance per project per calendar month.
        var egressSoFar: [String: Double] = [:]

        for bucket in project.buckets {
            guard let rates = prices.rates(for: bucket.plan) else { return nil }
            func value(_ metric: Metric) -> Double { bucket.values[metric] ?? 0 }
            func gb(_ metric: Metric) -> Double { value(metric) / Billing.bytesPerGB }

            var cost = Cost()
            cost.compute = value(.computeUnitSeconds) / 3600 * rates.computePerCUHour
            cost.storage = (gb(.rootBranchBytesMonth) + gb(.childBranchBytesMonth)) * rates.storagePerGBMonth
            cost.instantRestore = gb(.instantRestoreBytesMonth) * rates.instantRestorePerGBMonth
            cost.snapshots = gb(.snapshotStorageBytesMonth) * rates.snapshotPerGBMonth
            cost.privateTransfer = gb(.privateNetworkTransferBytes) * rates.privateTransferPerGB

            let month = NeonDate.monthKey(bucket.start)
            let before = egressSoFar[month] ?? 0
            let after = before + gb(.publicNetworkTransferBytes)
            egressSoFar[month] = after
            let billableGB = max(0, after - rates.publicTransferIncludedGB)
                - max(0, before - rates.publicTransferIncludedGB)
            cost.publicTransfer = billableGB * rates.publicTransferPerGB

            // `extra_branches_month` is child-branch-hours; the plan covers some per hour.
            let hours = bucket.end.timeIntervalSince(bucket.start) / 3600
            let billableBranchHours = max(0, value(.extraBranchesMonth) - rates.includedChildBranches * hours)
            cost.extraBranches = billableBranchHours / Billing.hoursPerMonth * rates.extraBranchPerMonth

            costs.append(cost)
        }
        return costs
    }

    public static func cost(for project: ProjectUsage, prices: PriceBook) -> Cost? {
        bucketCosts(for: project, prices: prices)?.reduce(Cost(), +)
    }
}
