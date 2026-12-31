import Foundation

/// Invented organizations and projects, so the app and the CLI can be explored (and
/// screenshotted) without a Neon account. The numbers are generated, not measured.
public enum SampleData {
    private struct Profile {
        let id: String
        let name: String
        /// CU-hours per day at the baseline.
        let compute: Double
        /// Stored gigabytes: root branch, child branches.
        let rootGB: Double
        let childGB: Double
        /// Public egress, gigabytes per day.
        let egressGB: Double
        let childBranches: Double
        /// How strongly usage follows a weekly rhythm (0 = flat).
        let rhythm: Double
        /// Day index after which usage steps up, as a deploy would cause.
        let stepDay: Int?
    }

    private static let acme: [Profile] = [
        .init(id: "demo-storefront", name: "storefront-api", compute: 17.5, rootGB: 6.2, childGB: 1.4,
              egressGB: 9.0, childBranches: 6, rhythm: 0.22, stepDay: nil),
        .init(id: "demo-analytics", name: "analytics", compute: 9.5, rootGB: 21.0, childGB: 0.6,
              egressGB: 1.2, childBranches: 2, rhythm: 0.08, stepDay: 17),
        .init(id: "demo-auth", name: "auth-service", compute: 4.8, rootGB: 0.9, childGB: 0.2,
              egressGB: 0.4, childBranches: 3, rhythm: 0.12, stepDay: nil),
        .init(id: "demo-staging", name: "staging", compute: 1.1, rootGB: 2.1, childGB: 3.8,
              egressGB: 0.1, childBranches: 12, rhythm: 0.6, stepDay: nil),
        .init(id: "demo-docs", name: "docs-search", compute: 0.35, rootGB: 0.3, childGB: 0,
              egressGB: 0.05, childBranches: 1, rhythm: 0.1, stepDay: nil),
    ]
    private static let northwind: [Profile] = [
        .init(id: "demo-warehouse", name: "warehouse", compute: 6.4, rootGB: 38.0, childGB: 2.2,
              egressGB: 3.1, childBranches: 4, rhythm: 0.3, stepDay: nil),
        .init(id: "demo-reporting", name: "reporting", compute: 2.2, rootGB: 4.4, childGB: 0.3,
              egressGB: 0.7, childBranches: 1, rhythm: 0.45, stepDay: 9),
    ]

    /// Invented saved accounts, for screenshots and previews of the account list.
    public static let accounts: [Account] = [
        Account(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, name: "Acme Labs",
            kind: .apiKey, owner: "dana@acme.example", addedAt: Date(timeIntervalSince1970: 1_790_000_000)
        ),
        Account(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000002")!, name: "Northwind (client)",
            kind: .neonCLI, cliProfile: "northwind", owner: "dana@northwind.example",
            addedAt: Date(timeIntervalSince1970: 1_792_000_000)
        ),
        Account(
            id: UUID(uuidString: "00000000-0000-4000-8000-000000000003")!, name: "Personal",
            kind: .neonCLI, cliProfile: Account.defaultCLIProfile, owner: "dana@example.com",
            addedAt: Date(timeIntervalSince1970: 1_795_000_000)
        ),
    ]

    public static func report(query: UsageQuery, now: Date = Date()) -> UsageReport {
        let acmeOrg = Organization(id: "org-demo-acme", name: "Acme Labs", plan: "launch")
        let northwindOrg = Organization(id: "org-demo-northwind", name: "Northwind", plan: "scale")
        let hobbyOrg = Organization(id: "org-demo-hobby", name: "Side Projects", plan: "free")

        func usages(_ profiles: [Profile], _ org: Organization) -> [ProjectUsage] {
            profiles.map { profile in
                ProjectUsage(
                    id: profile.id, name: profile.name, orgId: org.id, orgName: org.name,
                    buckets: buckets(for: profile, plan: org.plan, query: query, now: now)
                )
            }
        }
        let hobby = ["weekend-blog", "recipe-box"].enumerated().map { index, name in
            ProjectUsage(id: "demo-hobby-\(index)", name: name, orgId: hobbyOrg.id, orgName: hobbyOrg.name, buckets: [])
        }
        return UsageReport(
            from: query.from, to: query.to, granularity: query.granularity, generatedAt: now,
            orgs: [
                OrgUsage(org: acmeOrg, status: .ok, projects: usages(acme, acmeOrg)),
                OrgUsage(org: northwindOrg, status: .ok, projects: usages(northwind, northwindOrg)),
                OrgUsage(
                    org: hobbyOrg,
                    status: .notEligible("This endpoint is not available. It is included with Launch plans and above."),
                    projects: hobby
                ),
            ]
        )
    }

    private static func buckets(for profile: Profile, plan: String?, query: UsageQuery, now: Date) -> [UsageBucket] {
        var out: [UsageBucket] = []
        var start = query.from
        while start < query.to, start < now {
            let end = NeonDate.add(1, query.granularity, to: start)
            let hours = end.timeIntervalSince(start) / 3600
            // The bucket in progress has only been running for part of its length.
            let elapsed = min(1, max(0, now.timeIntervalSince(start) / end.timeIntervalSince(start)))
            let days = hours / 24 * elapsed

            let dayIndex = Int(start.timeIntervalSince1970 / 86_400)
            let weekly = sin(Double(dayIndex) * 2 * .pi / 7)
            let hourly = query.granularity == .hourly
                ? sin(Double(Int(start.timeIntervalSince1970 / 3600) % 24) / 24 * 2 * .pi - 1.2) * 0.35 : 0
            let wobble = noise(profile.id, Int(start.timeIntervalSince1970 / 3600)) * 0.12
            let dayOfMonth = NeonDate.utc.component(.day, from: start)
            let step = profile.stepDay.map { dayOfMonth >= $0 ? 1.45 : 1.0 } ?? 1.0
            let level = max(0.05, (1 + weekly * profile.rhythm + hourly + wobble) * step)

            out.append(UsageBucket(start: start, end: end, plan: plan, values: [
                .computeUnitSeconds: (profile.compute * level * days * 3600).rounded(),
                // Stored bytes accrue as byte-months: a full 744-hour month of 1 GB is 1e9.
                .rootBranchBytesMonth: (profile.rootGB * 1e9 * hours * elapsed / Billing.hoursPerMonth).rounded(),
                .childBranchBytesMonth: (profile.childGB * 1e9 * hours * elapsed / Billing.hoursPerMonth).rounded(),
                .instantRestoreBytesMonth: (profile.rootGB * 0.04 * 1e9 * hours * elapsed / Billing.hoursPerMonth).rounded(),
                .publicNetworkTransferBytes: (profile.egressGB * level * days * 1e9).rounded(),
                .extraBranchesMonth: (profile.childBranches * hours * elapsed).rounded(),
            ]))
            start = end
        }
        return out
    }

    /// A repeatable value in -1...1, so the sample charts look the same on every launch.
    private static func noise(_ seed: String, _ index: Int) -> Double {
        var hash: UInt64 = 1_469_598_103_934_665_603
        for byte in "\(seed)#\(index)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
        }
        return Double(hash % 20_001) / 10_000 - 1
    }
}
