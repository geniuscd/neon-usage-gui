import ArgumentParser
import Foundation
import NeonUsageCore

@main
struct NeonUsageCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "neon-usage",
        abstract: "Neon consumption per project, across every organization you belong to.",
        version: NeonUsageVersion.current,
        subcommands: [UsageCommand.self, OrgsCommand.self, AuthCommand.self],
        defaultSubcommand: UsageCommand.self
    )
}

// MARK: - usage

enum SortKey: String, ExpressibleByArgument, CaseIterable {
    case cost, compute, storage, egress, name
}

struct UsageCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "usage",
        abstract: "Usage and estimated cost per project (default: this month so far)."
    )

    @Option(help: "Look back this far from now: 24h, 7d, 4w, 3mo.")
    var last: String?

    @Option(help: "Start of the range: 2026-12-01 or a full ISO 8601 time (UTC).")
    var from: String?

    @Option(help: "End of the range (default: now).")
    var to: String?

    @Option(help: "A whole calendar month, e.g. 2026-11.")
    var month: String?

    @Option(help: "hourly (last 168 h), daily (last 60 d) or monthly (last year). Default: chosen from the range.")
    var granularity: Granularity?

    @Option(name: .customLong("org"), help: "Only this organization (name or id). Repeatable.")
    var orgs: [String] = []

    @Option(help: "Sort projects by cost, compute, storage, egress or name.")
    var sort: SortKey = .cost

    @Flag(help: "Also list projects with no usage in the range.")
    var all = false

    @Flag(help: "Print JSON (with the per-bucket series) instead of a table.")
    var json = false

    func run() async throws {
        let settings = AppSettings.load()
        let query = try buildQuery(settings: settings)
        let auth = try AuthResolver.resolve(mode: settings.authMode)
        let service = UsageService(transport: auth.transport)

        if !json { Terminal.note("Fetching usage via \(auth.source.title)…") }
        var report = try await service.report(query: query, excluding: Set(settings.excludedOrgIDs))
        if !orgs.isEmpty {
            let wanted = orgs.map { $0.lowercased() }
            let kept = report.orgs.filter { wanted.contains($0.org.id.lowercased()) || wanted.contains($0.org.name.lowercased()) }
            guard !kept.isEmpty else {
                throw ValidationError("No organization matches \(orgs.joined(separator: ", ")). Run `neon-usage orgs`.")
            }
            report = UsageReport(
                from: report.from, to: report.to, granularity: report.granularity,
                generatedAt: report.generatedAt, orgs: kept, excluded: report.excluded
            )
        }

        if json {
            print(try ReportJSON.render(report, prices: settings.prices, source: auth.source))
        } else {
            ReportTable.print(report, prices: settings.prices, sort: sort, showAll: all)
        }
        if report.orgs.contains(where: { if case .failed = $0.status { return true } else { return false } }) {
            throw ExitCode(1)
        }
    }

    private func buildQuery(settings: AppSettings) throws -> UsageQuery {
        let now = Date()
        if let month {
            guard last == nil, from == nil, to == nil else {
                throw ValidationError("--month cannot be combined with --last, --from or --to.")
            }
            guard month.count == 7, let start = NeonDate.parseUserInput(month + "-01") else {
                throw ValidationError("--month must look like 2026-11.")
            }
            let end = min(NeonDate.add(1, .monthly, to: start), NeonDate.ceil(now, to: .daily))
            guard end > start else { throw ValidationError("--month \(month) is in the future.") }
            let withinDaily = now.timeIntervalSince(start) < 59 * 86_400
            return UsageQuery(from: start, to: withinDaily ? end : NeonDate.add(1, .monthly, to: start),
                              granularity: granularity ?? (withinDaily ? .daily : .monthly))
        }

        guard last != nil || from != nil || to != nil else {
            var query = settings.defaultRange.query(now: now)
            if let granularity {
                query = UsageQuery(from: query.from, to: query.to, granularity: granularity)
            }
            return query
        }

        var end = now
        if let to {
            guard let parsed = NeonDate.parseUserInput(to) else { throw ValidationError("Cannot read --to \(to).") }
            end = parsed
        }
        let start: Date
        if let from {
            guard let parsed = NeonDate.parseUserInput(from) else { throw ValidationError("Cannot read --from \(from).") }
            start = parsed
        } else if let last {
            guard let seconds = DurationParser.seconds(last) else {
                throw ValidationError("Cannot read --last \(last). Use 24h, 7d, 4w or 3mo.")
            }
            start = end.addingTimeInterval(-seconds)
        } else {
            start = NeonDate.floor(end, to: .monthly)
        }
        guard start < end else { throw ValidationError("The range is empty: --from must be before --to.") }
        let span = end.timeIntervalSince(start)
        let chosen = granularity ?? (span <= 48 * 3600 ? .hourly : span <= 59 * 86_400 ? .daily : .monthly)
        return UsageQuery(from: start, to: end, granularity: chosen)
    }
}

extension Granularity: ExpressibleByArgument {}

// MARK: - orgs

struct OrgsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "orgs",
        abstract: "List the organizations your credentials can see."
    )

    @Flag(help: "Print JSON.")
    var json = false

    func run() async throws {
        let settings = AppSettings.load()
        let auth = try AuthResolver.resolve(mode: settings.authMode)
        let orgs = try await NeonClient(transport: auth.transport).organizations()
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if json {
            let payload = orgs.map { ["id": $0.id, "name": $0.name, "plan": $0.plan as Any? ?? NSNull()] as [String: Any] }
            print(try ReportJSON.string(payload))
            return
        }
        var table = TextTable(headers: ["ORGANIZATION", "ID", "PLAN", "CONSUMPTION DATA"], rightAligned: [])
        for org in orgs {
            let excluded = settings.excludedOrgIDs.contains(org.id)
            let eligible = org.plan?.lowercased() != "free"
            table.add([org.name, org.id, org.plan ?? "—",
                       excluded ? "excluded in settings" : eligible ? "yes" : "no (Free plan)"])
        }
        Swift.print(table.render())
    }
}

// MARK: - auth

struct AuthCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "auth",
        abstract: "Show or change how neon-usage signs in to Neon.",
        subcommands: [Status.self, SetKey.self, ClearKey.self],
        defaultSubcommand: Status.self
    )

    struct Status: AsyncParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Show which credentials are in use and who they belong to.")

        func run() async throws {
            let settings = AppSettings.load()
            Swift.print("mode     \(settings.authMode.title)")
            let auth = try AuthResolver.resolve(mode: settings.authMode)
            Swift.print("source   \(auth.source.title)")
            let client = NeonClient(transport: auth.transport)
            if let user = try? await client.currentUser() {
                Swift.print("account  \(user.email ?? user.login ?? user.id)")
            }
            let orgs = try await client.organizations()
            Swift.print("orgs     \(orgs.count): \(orgs.map(\.name).sorted().joined(separator: ", "))")
        }
    }

    struct SetKey: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "set-key",
            abstract: "Save a Neon API key in the macOS Keychain (typed at a hidden prompt, or piped on stdin)."
        )

        func run() async throws {
            let key: String
            if isatty(STDIN_FILENO) == 1 {
                guard let typed = getpass("Neon API key: ") else { throw ValidationError("No key entered.") }
                key = String(cString: typed).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                key = (readLine(strippingNewline: true) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard key.count >= 20 else { throw ValidationError("That does not look like a Neon API key.") }
            // Check the key before storing it, using the key itself.
            let orgs = try await APIKeyCheck.organizations(for: key)
            try Keychain.saveAPIKey(key)
            Swift.print("Saved to the Keychain. The key can see \(orgs.count) organization\(orgs.count == 1 ? "" : "s").")
        }
    }

    struct ClearKey: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "clear-key",
            abstract: "Remove the saved API key from the Keychain."
        )

        func run() throws {
            try Keychain.deleteAPIKey()
            Swift.print("Removed the saved API key.")
        }
    }
}
