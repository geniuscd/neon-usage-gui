import Foundation

/// Builds one report covering every organization the credentials can see.
public struct UsageService: Sendable {
    public let client: NeonClient

    public init(client: NeonClient) {
        self.client = client
    }

    public init(transport: any NeonTransport) {
        self.client = NeonClient(transport: transport)
    }

    /// Fails only when the organization list itself cannot be read. A problem with
    /// one organization is recorded in that organization's `status`.
    public func report(
        query: UsageQuery,
        excluding excluded: Set<String> = [],
        now: Date = Date()
    ) async throws -> UsageReport {
        let everyone = try await client.organizations()
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let organizations = everyone.filter { !excluded.contains($0.id) }

        let usages = await withTaskGroup(of: (Int, OrgUsage).self) { group in
            for (index, org) in organizations.enumerated() {
                group.addTask { (index, await self.usage(for: org, query: query)) }
            }
            var collected: [(Int, OrgUsage)] = []
            for await item in group { collected.append(item) }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return UsageReport(
            from: query.from, to: query.to, granularity: query.granularity, generatedAt: now,
            orgs: usages, excluded: everyone.filter { excluded.contains($0.id) }
        )
    }

    func usage(for org: Organization, query: UsageQuery) async -> OrgUsage {
        async let projectList = capture { try await client.projects(orgId: org.id) }
        async let consumption = capture { try await client.consumption(orgId: org.id, query: query) }
        let (projectsResult, consumptionResult) = await (projectList, consumption)
        return Self.assemble(org: org, projects: projectsResult, consumption: consumptionResult)
    }

    static func assemble(
        org: Organization,
        projects projectsResult: Result<[Project], Error>,
        consumption consumptionResult: Result<[RawProjectConsumption], Error>
    ) -> OrgUsage {
        let known = (try? projectsResult.get()) ?? []
        let names = Dictionary(known.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

        func empty(_ project: Project) -> ProjectUsage {
            ProjectUsage(id: project.id, name: project.name, orgId: org.id, orgName: org.name, buckets: [])
        }

        switch consumptionResult {
        case .success(let raw):
            var usages = raw.map { item in
                ProjectUsage(
                    id: item.projectId,
                    name: names[item.projectId],
                    orgId: org.id,
                    orgName: org.name,
                    buckets: buckets(from: item)
                )
            }
            // Projects Neon lists but reports no consumption for still belong in the picture.
            let reported = Set(usages.map(\.id))
            usages += known.filter { !reported.contains($0.id) }.map(empty)
            return OrgUsage(org: org, status: .ok, projects: usages)
        case .failure(let error):
            return OrgUsage(org: org, status: classify(error, org: org), projects: known.map(empty))
        }
    }

    static func buckets(from raw: RawProjectConsumption) -> [UsageBucket] {
        var out: [UsageBucket] = []
        for period in raw.periods ?? [] {
            for timeframe in period.consumption ?? [] {
                var values: [Metric: Double] = [:]
                for entry in timeframe.metrics ?? [] {
                    // Metrics this tool does not model (functions, AI gateway, …) are skipped.
                    guard let metric = Metric(rawValue: entry.metricName) else { continue }
                    values[metric, default: 0] += entry.value
                }
                out.append(UsageBucket(
                    start: timeframe.timeframeStart, end: timeframe.timeframeEnd,
                    plan: period.periodPlan, values: values
                ))
            }
        }
        return out
    }

    static func classify(_ error: Error, org: Organization) -> OrgStatus {
        let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        if case NeonError.api(let status, let apiMessage) = error, status == 403 {
            let aboutPlan = apiMessage.localizedCaseInsensitiveContains("plan")
            if aboutPlan || org.plan?.lowercased() == "free" {
                return .notEligible(apiMessage)
            }
        }
        return .failed(message)
    }
}

private func capture<T: Sendable>(_ operation: @Sendable () async throws -> T) async -> Result<T, Error> {
    do {
        return .success(try await operation())
    } catch {
        return .failure(error)
    }
}
