import Foundation

// MARK: - Account objects

public struct Organization: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let handle: String?
    public let plan: String?

    public init(id: String, name: String, handle: String? = nil, plan: String? = nil) {
        self.id = id
        self.name = name
        self.handle = handle
        self.plan = plan
    }
}

public struct Project: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let regionId: String?
    public let pgVersion: Int?
    public let orgId: String?

    public init(id: String, name: String, regionId: String? = nil, pgVersion: Int? = nil, orgId: String? = nil) {
        self.id = id
        self.name = name
        self.regionId = regionId
        self.pgVersion = pgVersion
        self.orgId = orgId
    }
}

public struct NeonUser: Codable, Sendable {
    public let id: String
    public let email: String?
    public let name: String?
    public let login: String?
}

// MARK: - Metrics

/// The Postgres consumption metrics of `GET /consumption_history/v2/projects`.
public enum Metric: String, Codable, CaseIterable, Hashable, Sendable {
    case computeUnitSeconds = "compute_unit_seconds"
    case rootBranchBytesMonth = "root_branch_bytes_month"
    case childBranchBytesMonth = "child_branch_bytes_month"
    case instantRestoreBytesMonth = "instant_restore_bytes_month"
    case snapshotStorageBytesMonth = "snapshot_storage_bytes_month"
    case publicNetworkTransferBytes = "public_network_transfer_bytes"
    case privateNetworkTransferBytes = "private_network_transfer_bytes"
    case extraBranchesMonth = "extra_branches_month"
}

public enum Granularity: String, Codable, CaseIterable, Hashable, Sendable {
    case hourly, daily, monthly

    /// How far back Neon keeps data at this granularity.
    public var maxLookback: TimeInterval {
        switch self {
        case .hourly: return 168 * 3600
        case .daily: return 60 * 86_400
        case .monthly: return 366 * 86_400
        }
    }
}

// MARK: - Raw API payloads

struct RawOrganizationsResponse: Decodable {
    let organizations: [Organization]?
}

struct RawPagination: Decodable {
    let cursor: String?
}

struct RawProjectsResponse: Decodable {
    let projects: [Project]?
    let pagination: RawPagination?
}

struct RawConsumptionResponse: Decodable {
    let projects: [RawProjectConsumption]?
    let pagination: RawPagination?
}

struct RawProjectConsumption: Decodable {
    let projectId: String
    let periods: [RawPeriod]?
}

struct RawPeriod: Decodable {
    let periodId: String?
    let periodPlan: String?
    let consumption: [RawTimeframe]?
}

struct RawTimeframe: Decodable {
    let timeframeStart: Date
    let timeframeEnd: Date
    let metrics: [RawMetricValue]?
}

struct RawMetricValue: Decodable {
    let metricName: String
    let value: Double
}

// MARK: - Report

/// One time bucket of one project, as billed under one plan.
public struct UsageBucket: Hashable, Sendable {
    public let start: Date
    public let end: Date
    public let plan: String?
    public var values: [Metric: Double]

    public init(start: Date, end: Date, plan: String?, values: [Metric: Double]) {
        self.start = start
        self.end = end
        self.plan = plan
        self.values = values
    }
}

public struct ProjectUsage: Identifiable, Hashable, Sendable {
    public let id: String
    /// `nil` when the project no longer exists (Neon still reports its usage).
    public let name: String?
    public let orgId: String
    public let orgName: String
    public let buckets: [UsageBucket]

    public init(id: String, name: String?, orgId: String, orgName: String, buckets: [UsageBucket]) {
        self.id = id
        self.name = name
        self.orgId = orgId
        self.orgName = orgName
        self.buckets = buckets.sorted { $0.start < $1.start }
    }

    public var displayName: String { name ?? id }

    /// The plan of the most recent bucket.
    public var plan: String? { buckets.last?.plan }

    public var totals: [Metric: Double] {
        var out: [Metric: Double] = [:]
        for bucket in buckets {
            for (metric, value) in bucket.values {
                out[metric, default: 0] += value
            }
        }
        return out
    }

    public func total(_ metric: Metric) -> Double { totals[metric] ?? 0 }

    public var hasUsage: Bool { buckets.contains { !$0.values.isEmpty } }
}

public enum OrgStatus: Hashable, Sendable {
    case ok
    /// Neon refuses consumption data for this organization's plan.
    case notEligible(String)
    case failed(String)

    public var message: String? {
        switch self {
        case .ok: return nil
        case .notEligible(let m), .failed(let m): return m
        }
    }
}

public struct OrgUsage: Identifiable, Hashable, Sendable {
    public let org: Organization
    public let status: OrgStatus
    public let projects: [ProjectUsage]

    public var id: String { org.id }

    public init(org: Organization, status: OrgStatus, projects: [ProjectUsage]) {
        self.org = org
        self.status = status
        self.projects = projects
    }
}

public struct UsageReport: Equatable, Sendable {
    public let from: Date
    public let to: Date
    public let granularity: Granularity
    public let generatedAt: Date
    public let orgs: [OrgUsage]
    /// Organizations the user chose to leave out; nothing was fetched for them.
    public let excluded: [Organization]

    public init(
        from: Date, to: Date, granularity: Granularity, generatedAt: Date,
        orgs: [OrgUsage], excluded: [Organization] = []
    ) {
        self.from = from
        self.to = to
        self.granularity = granularity
        self.generatedAt = generatedAt
        self.orgs = orgs
        self.excluded = excluded
    }

    public var projects: [ProjectUsage] { orgs.flatMap(\.projects) }
}
