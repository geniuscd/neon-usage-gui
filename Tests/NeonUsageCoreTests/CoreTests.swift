import Foundation
import Testing
@testable import NeonUsageCore

private func date(_ string: String) -> Date { NeonDate.parse(string)! }

private func project(plan: String?, buckets: [(String, String, [Metric: Double])]) -> ProjectUsage {
    ProjectUsage(
        id: "p1", name: "demo", orgId: "org-1", orgName: "Org",
        buckets: buckets.map { UsageBucket(start: date($0.0), end: date($0.1), plan: plan, values: $0.2) }
    )
}

@Suite struct DateTests {
    @Test func floorAndCeilRespectGranularity() {
        let moment = date("2026-12-31T08:29:49Z")
        #expect(NeonDate.string(NeonDate.floor(moment, to: .hourly)) == "2026-12-31T08:00:00Z")
        #expect(NeonDate.string(NeonDate.ceil(moment, to: .hourly)) == "2026-12-31T09:00:00Z")
        #expect(NeonDate.string(NeonDate.ceil(moment, to: .daily)) == "2027-01-01T00:00:00Z")
        #expect(NeonDate.string(NeonDate.floor(moment, to: .monthly)) == "2026-12-01T00:00:00Z")
        #expect(NeonDate.string(NeonDate.ceil(moment, to: .monthly)) == "2027-01-01T00:00:00Z")
    }

    @Test func ceilLeavesBoundariesAlone() {
        let boundary = date("2026-12-31T00:00:00Z")
        #expect(NeonDate.ceil(boundary, to: .daily) == boundary)
    }

    @Test func thisMonthIncludesTheDayInProgress() {
        let query = DateRangePreset.thisMonth.query(now: date("2026-12-31T08:29:49Z"))
        #expect(NeonDate.string(query.from) == "2026-12-01T00:00:00Z")
        #expect(NeonDate.string(query.to) == "2027-01-01T00:00:00Z")
        #expect(query.granularity == .daily)
    }

    @Test func lastMonthFallsBackToMonthlyOutsideDailyLookback() {
        // 31 Jan: 1 Dec is 61 days back, beyond the 60-day daily window.
        let late = DateRangePreset.lastMonth.query(now: date("2027-01-31T12:00:00Z"))
        #expect(late.granularity == .monthly)
        #expect(NeonDate.string(late.from) == "2026-12-01T00:00:00Z")
        #expect(NeonDate.string(late.to) == "2027-01-01T00:00:00Z")

        let early = DateRangePreset.lastMonth.query(now: date("2027-01-05T12:00:00Z"))
        #expect(early.granularity == .daily)
    }

    @Test func last12MonthsCoversTwelveBuckets() {
        let query = DateRangePreset.last12Months.query(now: date("2026-12-31T08:00:00Z"))
        #expect(NeonDate.string(query.from) == "2026-01-01T00:00:00Z")
        #expect(NeonDate.string(query.to) == "2027-01-01T00:00:00Z")
    }

    @Test func durations() {
        #expect(DurationParser.seconds("24h") == 86_400.0)
        #expect(DurationParser.seconds("7d") == 604_800.0)
        #expect(DurationParser.seconds("3mo") == 7_776_000.0)
        #expect(DurationParser.seconds("soon") == nil)
        #expect(DurationParser.seconds("0d") == nil)
    }
}

@Suite struct CostTests {
    @Test func computeAndStorageUseDocumentedConversions() throws {
        // 10 CU-hours and 2 GB-months of root storage on Launch.
        let usage = project(plan: "launch", buckets: [
            ("2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", [
                .computeUnitSeconds: 36_000, .rootBranchBytesMonth: 2_000_000_000,
            ]),
        ])
        let cost = try #require(CostEstimator.cost(for: usage, prices: .standard))
        #expect(abs(cost.compute - 1.06) < 1e-9)
        #expect(abs(cost.storage - 0.70) < 1e-9)
        #expect(abs(cost.total - 1.76) < 1e-9)
    }

    @Test func scaleComputeIsPricedHigherThanLaunch() throws {
        let buckets: [(String, String, [Metric: Double])] = [
            ("2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", [.computeUnitSeconds: 3600]),
        ]
        let launch = try #require(CostEstimator.cost(for: project(plan: "launch", buckets: buckets), prices: .standard))
        let scale = try #require(CostEstimator.cost(for: project(plan: "scale", buckets: buckets), prices: .standard))
        #expect(abs(launch.compute - 0.106) < 1e-9)
        #expect(abs(scale.compute - 0.222) < 1e-9)
    }

    @Test func publicEgressIsFreeUpToTheMonthlyProjectAllowance() throws {
        // 300 GB + 300 GB in one month: 100 GB over the 500 GB allowance, billed in the second bucket.
        let usage = project(plan: "launch", buckets: [
            ("2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", [.publicNetworkTransferBytes: 300e9]),
            ("2026-12-02T00:00:00Z", "2026-12-03T00:00:00Z", [.publicNetworkTransferBytes: 300e9]),
        ])
        let perBucket = try #require(CostEstimator.bucketCosts(for: usage, prices: .standard))
        #expect(perBucket[0].publicTransfer == 0)
        #expect(abs(perBucket[1].publicTransfer - 9.0) < 1e-9)
    }

    @Test func egressAllowanceResetsEachCalendarMonth() throws {
        let usage = project(plan: "launch", buckets: [
            ("2026-11-30T00:00:00Z", "2026-12-01T00:00:00Z", [.publicNetworkTransferBytes: 400e9]),
            ("2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", [.publicNetworkTransferBytes: 400e9]),
        ])
        let cost = try #require(CostEstimator.cost(for: usage, prices: .standard))
        #expect(cost.publicTransfer == 0)
    }

    @Test func branchHoursWithinTheAllowanceAreFree() throws {
        // 7 child branches for a day = 168 branch-hours; Launch covers 9 × 24 = 216.
        let usage = project(plan: "launch", buckets: [
            ("2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", [.extraBranchesMonth: 168]),
        ])
        let cost = try #require(CostEstimator.cost(for: usage, prices: .standard))
        #expect(cost.extraBranches == 0)
    }

    @Test func branchHoursAboveTheAllowanceAreProratedOver744Hours() throws {
        // 12 child branches for a day = 288; 72 over the allowance; 72 / 744 × $1.50.
        let usage = project(plan: "launch", buckets: [
            ("2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", [.extraBranchesMonth: 288]),
        ])
        let cost = try #require(CostEstimator.cost(for: usage, prices: .standard))
        #expect(abs(cost.extraBranches - 72.0 / 744.0 * 1.5) < 1e-9)
    }

    @Test func unknownPlanHasNoEstimate() {
        let usage = project(plan: "enterprise", buckets: [
            ("2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", [.computeUnitSeconds: 3600]),
        ])
        #expect(CostEstimator.cost(for: usage, prices: .standard) == nil)
    }
}

@Suite struct TransportTests {
    @Test func parsesStatusHeadersAndBodyFromTheCLI() throws {
        let stdout = "HTTP 403 Forbidden\ncontent-type: application/json\nretry-after: 7\n\n{\n  \"message\": \"nope\"\n}\n"
        let result = try NeonCLITransport.parse(stdout: Data(stdout.utf8), stderr: Data(), exitCode: 1)
        #expect(result.status == 403)
        #expect(result.retryAfter == 7)
        #expect(errorMessage(from: result.body, status: result.status) == "nope")
    }

    @Test func cliFailureWithoutAResponseIsACredentialError() {
        #expect(throws: NeonError.self) {
            try NeonCLITransport.parse(stdout: Data(), stderr: Data("ERROR: not logged in".utf8), exitCode: 1)
        }
    }
}

@Suite struct AssemblyTests {
    private let org = Organization(id: "org-1", name: "Org", plan: "launch")

    private func consumption(_ json: String) throws -> [RawProjectConsumption] {
        try NeonClient.decode(RawConsumptionResponse.self, from: Data(json.utf8)).projects ?? []
    }

    @Test func buildsBucketsNamesAndUnusedProjects() throws {
        let raw = try consumption("""
        {"projects":[{"project_id":"p1","periods":[{"period_id":"x","period_plan":"launch","consumption":[
          {"timeframe_start":"2026-12-30T00:00:00Z","timeframe_end":"2026-12-31T00:00:00Z","metrics":[
            {"metric_name":"compute_unit_seconds","value":615},
            {"metric_name":"functions_invocations","value":3}]}]}]},
          {"project_id":"gone","periods":[]}]}
        """)
        let usage = UsageService.assemble(
            org: org,
            projects: .success([Project(id: "p1", name: "alpha"), Project(id: "p2", name: "idle")]),
            consumption: .success(raw)
        )
        #expect(usage.status == .ok)
        #expect(usage.projects.map(\.id) == ["p1", "gone", "p2"])
        let first = usage.projects[0]
        #expect(first.name == "alpha")
        #expect(first.plan == "launch")
        #expect(first.totals == [.computeUnitSeconds: 615])
        #expect(usage.projects[1].name == nil)
        #expect(usage.projects[2].hasUsage == false)
    }

    @Test func planRefusalIsNotEligibleAndKeepsTheProjectList() {
        let free = Organization(id: "org-2", name: "Free org", plan: "free")
        let usage = UsageService.assemble(
            org: free,
            projects: .success([Project(id: "p9", name: "small")]),
            consumption: .failure(NeonError.api(
                status: 403, message: "This endpoint is not available. It is included with Launch plans and above."
            ))
        )
        guard case .notEligible = usage.status else {
            Issue.record("expected notEligible, got \(usage.status)")
            return
        }
        #expect(usage.projects.map(\.name) == ["small"])
    }

    @Test func otherErrorsAreFailures() {
        let usage = UsageService.assemble(
            org: org, projects: .success([]),
            consumption: .failure(NeonError.api(status: 500, message: "boom"))
        )
        guard case .failed = usage.status else {
            Issue.record("expected failed, got \(usage.status)")
            return
        }
    }
}

@Suite struct FormatTests {
    @Test func bytesUseDecimalUnits() {
        #expect(Fmt.bytes(0) == "0 B")
        #expect(Fmt.bytes(999) == "999 B")
        #expect(Fmt.bytes(1_000) == "1.00 KB")
        #expect(Fmt.bytes(106_030_971_840) == "106 GB")
        #expect(Fmt.bytes(45_394_230) == "45.4 MB")
    }

    @Test func money() {
        #expect(Fmt.usd(0) == "$0.00")
        #expect(Fmt.usd(1234.5) == "$1,234.50")
        #expect(Fmt.usd(-0.5) == "-$0.50")
    }
}

@Suite struct DashboardTests {
    private func report() -> UsageReport {
        func bucket(_ day: Int, _ seconds: Double, egress: Double = 0) -> UsageBucket {
            UsageBucket(
                start: date(String(format: "2026-12-%02dT00:00:00Z", day)),
                end: date(String(format: "2026-12-%02dT00:00:00Z", day + 1)),
                plan: "launch",
                values: [.computeUnitSeconds: seconds, .publicNetworkTransferBytes: egress]
            )
        }
        let big = ProjectUsage(id: "big", name: "Big", orgId: "o1", orgName: "One", buckets: [bucket(1, 36_000), bucket(3, 36_000)])
        let small = ProjectUsage(id: "small", name: "Small", orgId: "o1", orgName: "One", buckets: [bucket(2, 3_600, egress: 2e9)])
        let idle = ProjectUsage(id: "idle", name: "Idle", orgId: "o1", orgName: "One", buckets: [])
        let ghost = ProjectUsage(id: "ghost", name: nil, orgId: "o1", orgName: "One", buckets: [])
        let other = ProjectUsage(id: "other", name: "Elsewhere", orgId: "o2", orgName: "Two", buckets: [bucket(1, 7_200)])
        let freeProject = ProjectUsage(id: "f", name: "Hobby", orgId: "o3", orgName: "Free", buckets: [])
        return UsageReport(
            from: date("2026-12-01T00:00:00Z"), to: date("2026-12-04T00:00:00Z"), granularity: .daily,
            generatedAt: date("2026-12-03T12:00:00Z"),
            orgs: [
                OrgUsage(org: Organization(id: "o1", name: "One", plan: "launch"), status: .ok, projects: [small, big, idle, ghost]),
                OrgUsage(org: Organization(id: "o2", name: "Two", plan: "launch"), status: .ok, projects: [other]),
                OrgUsage(org: Organization(id: "o3", name: "Free", plan: "free"), status: .notEligible("no"), projects: [freeProject]),
            ]
        )
    }

    @Test func allScopeRanksByCostAndDropsEmptyDeletedProjects() {
        let dashboard = Dashboard(report: report(), scope: nil, prices: .standard)
        #expect(dashboard.rows.map(\.id) == ["big", "other", "small", "idle"])
        #expect(dashboard.bucketStarts.count == 3)
        #expect(dashboard.withoutData.map(\.org.id) == ["o3"])
        #expect(dashboard.activeProjectCount == 3)
        #expect(abs(dashboard.total(.compute) - 23) < 1e-9)
        #expect(abs(dashboard.total(.cost) - 23 * 0.106) < 1e-9)
        #expect(dashboard.costIsComplete)
    }

    @Test func scopeLimitsToOneOrganization() {
        let dashboard = Dashboard(report: report(), scope: "o2", prices: .standard)
        #expect(dashboard.rows.map(\.id) == ["other"])
        #expect(dashboard.withoutData.isEmpty)
        let free = Dashboard(report: report(), scope: "o3", prices: .standard)
        #expect(free.rows.isEmpty)
        #expect(free.withoutData.count == 1)
    }

    @Test func seriesFillGapsWithZeroAndFoldTheRestIntoOther() {
        let dashboard = Dashboard(report: report(), scope: nil, prices: .standard)
        let series = dashboard.series(.compute, named: ["big"])
        #expect(series.map(\.id) == ["big", Dashboard.otherSeriesID])
        #expect(series[0].points.map(\.value) == [10, 0, 10])
        #expect(series[1].points.map(\.value) == [2, 1, 0])
        #expect(series[1].name == "Other (2 projects)")
        // The parts always add up to the whole.
        let whole = dashboard.totalSeries(.compute).map(\.value)
        #expect(whole == [12, 1, 10])
    }

    @Test func seriesSkipProjectsWithNothingForTheMeasure() {
        let dashboard = Dashboard(report: report(), scope: nil, prices: .standard)
        let egress = dashboard.series(.egress, named: ["big", "small"])
        #expect(egress.map(\.id) == ["small"])
        #expect(dashboard.ranked(.egress).map(\.id) == ["small"])
    }

    @Test func unpricedPlanIsFlaggedNotSilentlyZero() {
        let bucket = UsageBucket(
            start: date("2026-12-01T00:00:00Z"), end: date("2026-12-02T00:00:00Z"),
            plan: "enterprise", values: [.computeUnitSeconds: 3600]
        )
        let project = ProjectUsage(id: "e", name: "Ent", orgId: "o9", orgName: "Nine", buckets: [bucket])
        let report = UsageReport(
            from: date("2026-12-01T00:00:00Z"), to: date("2026-12-02T00:00:00Z"), granularity: .daily,
            generatedAt: date("2026-12-01T12:00:00Z"),
            orgs: [OrgUsage(org: Organization(id: "o9", name: "Nine", plan: "enterprise"), status: .ok, projects: [project])]
        )
        let dashboard = Dashboard(report: report, scope: nil, prices: .standard)
        #expect(dashboard.costIsComplete == false)
        #expect(dashboard.rows[0].cost == nil)
        #expect(dashboard.total(.compute) == 1)
    }
}
