import ArgumentParser
import Foundation
import NeonUsageCore

@main
struct NeonUsageCLI: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "neon-usage",
        abstract: "Neon consumption per project, across every organization you belong to.",
        version: NeonUsageVersion.current,
        subcommands: [UsageCommand.self, OrgsCommand.self, AccountsCommand.self],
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

    @Flag(help: "Show invented sample data instead of your account. Needs no sign-in.")
    var demo = false

    @Option(help: "Sign in with this saved account (see `neon-usage accounts`).")
    var account: String?

    func run() async throws {
        let settings = AppSettings.load()
        let query = try buildQuery(settings: settings)
        let source: CredentialSource
        var report: UsageReport
        if demo {
            source = .sampleData
            if !json { Terminal.note("Sample data: these organizations and numbers are invented.") }
            report = SampleData.report(query: query)
        } else {
            let auth = try AuthResolver.resolve(settings: settings, accountName: account)
            source = auth.source
            if !json { Terminal.note("Fetching usage via \(auth.source.title)…") }
            report = try await UsageService(transport: auth.transport)
                .report(query: query, excluding: Set(settings.excludedOrgIDs))
        }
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
            print(try ReportJSON.render(report, prices: settings.prices, source: source))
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

    @Option(help: "Sign in with this saved account (see `neon-usage accounts`).")
    var account: String?

    func run() async throws {
        let settings = AppSettings.load()
        let auth = try AuthResolver.resolve(settings: settings, accountName: account)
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

// MARK: - accounts

struct AccountsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "accounts",
        abstract: "List, add, switch or remove the Neon accounts neon-usage can sign in with.",
        subcommands: [List.self, Add.self, Use.self, Remove.self],
        defaultSubcommand: List.self
    )

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Show the saved accounts and which credentials a command would use right now."
        )

        func run() async throws {
            let settings = AppSettings.load()
            if settings.accounts.isEmpty {
                Swift.print("No accounts are saved. Add one with `neon-usage accounts add <name>`.")
            } else {
                var table = TextTable(headers: ["", "ACCOUNT", "SIGNS IN WITH", "BELONGS TO"], rightAligned: [])
                for account in settings.accounts {
                    let method = account.kind == .apiKey
                        ? "API key (Keychain)"
                        : "neon CLI profile \(account.cliProfile ?? Account.defaultCLIProfile)"
                    table.add([account.id == settings.currentAccountID ? "*" : "", account.name, method, account.owner ?? "—"])
                }
                Swift.print(table.render())
                Swift.print("* is the current account, used when --account is not given.")
            }
            Swift.print("")
            let auth = try AuthResolver.resolve(settings: settings)
            Swift.print("In use now: \(auth.source.title)")
            let client = NeonClient(transport: auth.transport)
            if let user = try? await client.currentUser() {
                Swift.print("Signed in as: \(user.email ?? user.login ?? user.id)")
            }
            let orgs = try await client.organizations()
            Swift.print("Organizations: \(orgs.count) (\(orgs.map(\.name).sorted().joined(separator: ", ")))")
        }
    }

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Save an account: an API key (typed at a hidden prompt, or piped on stdin), or a neon CLI profile."
        )

        @Argument(help: "A name for the account, e.g. work. Defaults to the account's email.")
        var name: String?

        @Flag(name: .customLong("cli"), help: "Use the official neon CLI's sign-in instead of an API key.")
        var useCLI = false

        @Option(help: "The neon CLI profile to use with --cli (default: DEFAULT).")
        var profile: String?

        func run() async throws {
            var settings = AppSettings.load()
            let created: Account
            if useCLI || profile != nil {
                let wanted = profile ?? Account.defaultCLIProfile
                if let existing = settings.cliAccount(profile: wanted) {
                    throw ValidationError("The neon CLI profile \(wanted) is already saved as \"\(existing.name)\".")
                }
                created = try await AccountSetup.cliAccount(
                    name: name ?? "", profile: profile ?? Account.defaultCLIProfile
                )
            } else {
                let key: String
                if isatty(STDIN_FILENO) == 1 {
                    guard let typed = getpass("Neon API key: ") else { throw ValidationError("No key entered.") }
                    key = String(cString: typed)
                } else {
                    key = readLine(strippingNewline: true) ?? ""
                }
                // The key is checked with Neon before anything is stored.
                created = try await AccountSetup.apiKeyAccount(name: name ?? "", key: key)
            }
            let saved = settings.add(created)
            if settings.currentAccountID == nil { settings.currentAccountID = saved.id }
            try settings.save()
            Swift.print("Added the account \"\(saved.name)\" (\(saved.summary)).")
            if settings.currentAccountID != saved.id {
                Swift.print("Make it the current one with `neon-usage accounts use \"\(saved.name)\"`.")
            }
        }
    }

    struct Use: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Make an account the current one, used when --account is not given."
        )

        @Argument(help: "The account's name.")
        var name: String

        func run() throws {
            var settings = AppSettings.load()
            guard let account = settings.account(named: name) else {
                throw ValidationError("No account is named \"\(name)\". Run `neon-usage accounts`.")
            }
            settings.currentAccountID = account.id
            try settings.save()
            Swift.print("\"\(account.name)\" is now the current account.")
        }
    }

    struct Remove: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Delete a saved account and, for an API key account, its key in the Keychain."
        )

        @Argument(help: "The account's name.")
        var name: String

        func run() throws {
            var settings = AppSettings.load()
            guard let account = settings.account(named: name) else {
                throw ValidationError("No account is named \"\(name)\". Run `neon-usage accounts`.")
            }
            try AccountSetup.discardCredentials(of: account)
            settings.removeAccount(id: account.id)
            try settings.save()
            Swift.print("Removed the account \"\(account.name)\".")
            if account.kind == .neonCLI {
                Swift.print("The neon CLI itself is still signed in; `neon profile remove` signs it out.")
            }
        }
    }
}
