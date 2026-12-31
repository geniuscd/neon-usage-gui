import Foundation
import NeonUsageCore
import Observation

/// What the sidebar can select: everything, or one organization.
enum SidebarItem: Hashable {
    case all
    case org(String)
}

@MainActor
@Observable
final class AppModel {
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            if persists { try? settings.save() }
            if settings.autoRefreshMinutes != oldValue.autoRefreshMinutes { scheduleAutoRefresh() }
            if settings.prices != oldValue.prices { rebuildDashboard() }
        }
    }

    var range: DateRangePreset {
        didSet { if range != oldValue { Task { await refresh() } } }
    }
    var measure: Measure = .cost
    /// An organization id, or `nil` for all organizations.
    var scope: String? {
        didSet { if scope != oldValue { rebuildDashboard() } }
    }

    private(set) var report: UsageReport?
    /// The report shaped for the current scope and prices. Stored, not computed, so the
    /// views that read it are invalidated only when it really changes.
    private(set) var dashboard: Dashboard?
    /// Estimated cost per organization id over the range, whatever the scope is, for the sidebar.
    private(set) var orgCosts: [String: Double] = [:]
    /// The most expensive projects of all organizations, whatever the scope is, for the menu bar.
    private(set) var topProjects: [ProjectRow] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var credentialSource: CredentialSource?
    /// The account whose usage is on screen. `nil` shows the account list instead.
    private(set) var account: Account?
    /// True while the dashboard shows invented sample data instead of an account.
    private(set) var isDemo = false

    /// Colour slot per project. Once a project has a colour it keeps it, so changing
    /// the range, the measure or the organization never repaints a line.
    private var globalSlots: [String: Int] = [:]
    private var scopedSlots: [String: [String: Int]] = [:]

    private var generation = 0
    private var autoRefreshTask: Task<Void, Never>?
    private var hasStarted = false
    /// False for previews and screenshots, which must never write the user's settings file.
    private let persists: Bool

    init(settings: AppSettings = .load(), persists: Bool = true) {
        self.settings = settings
        self.range = settings.defaultRange
        self.persists = persists
    }

    /// The model the app starts with. When the user asked to go straight to the account
    /// they used last, that account is open from the first moment, so the dashboard window
    /// is the one that appears and the account list never flashes by.
    static func atLaunch() -> AppModel {
        let model = AppModel()
        if model.settings.openLastAccountAtLaunch { model.account = model.settings.currentAccount }
        return model
    }

    /// A model already showing the sample data, for previews.
    /// It reads and writes nothing on disk, in the Keychain or on the network.
    static var sample: AppModel {
        let model = sampleAccounts
        model.loadDemo()
        return model
    }

    /// A model sitting on the account list, with invented accounts in it.
    static var sampleAccounts: AppModel {
        var settings = AppSettings()
        settings.accounts = SampleData.accounts
        settings.currentAccountID = SampleData.accounts.first?.id
        return AppModel(settings: settings, persists: false)
    }

    /// True when there is a dashboard to show: an account is open, or the sample data is.
    var isShowingDashboard: Bool { account != nil || isDemo }

    /// The estimated cost of every organization over the range; `nil` until a report has loaded.
    var totalCost: Double? { report == nil ? nil : orgCosts.values.reduce(0, +) }

    /// What the toolbar calls the thing on screen.
    var accountTitle: String { isDemo ? "Sample data" : (account?.name ?? "Accounts") }

    // MARK: Accounts

    /// Called when a window appears; only the first call does anything.
    /// Loads the account that `atLaunch()` opened, if there is one.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        scheduleAutoRefresh()
        if CommandLine.arguments.contains("--demo") {
            // `open -a "Neon Usage" --args --demo` goes straight to the sample data.
            loadDemo()
        } else if account != nil, report == nil {
            await refresh()
        }
    }

    /// Shows this account's usage and remembers it as the current one.
    func open(_ account: Account) async {
        select(account)
        await refresh()
    }

    /// The same without waiting for the data: the account is open when this returns and
    /// its usage loads behind. For callers that open a window right after.
    func startOpening(_ account: Account) {
        select(account)
        Task { await refresh() }
    }

    private func select(_ account: Account) {
        clearDashboard()
        isDemo = false
        self.account = account
        settings.currentAccountID = account.id
    }

    /// Goes back to the account list.
    func showAccounts() {
        clearDashboard()
        isDemo = false
        account = nil
    }

    /// Checks an API key with Neon and saves it as a new account.
    func addAPIKeyAccount(name: String, key: String) async -> Result<Account, AccountError> {
        do {
            let created = try await AccountSetup.apiKeyAccount(name: name, key: key)
            return .success(settings.add(created))
        } catch {
            return .failure(AccountError(error))
        }
    }

    /// Checks that a `neon` CLI profile is signed in and saves it as a new account.
    func addCLIAccount(name: String, profile: String) async -> Result<Account, AccountError> {
        if let existing = settings.cliAccount(profile: profile) {
            return .failure(AccountError(
                message: "The neon CLI profile \(profile) is already saved as \"\(existing.name)\"."
            ))
        }
        do {
            let created = try await AccountSetup.cliAccount(name: name, profile: profile)
            return .success(settings.add(created))
        } catch {
            return .failure(AccountError(error))
        }
    }

    /// Removes the account and, for an API key account, its key in the Keychain.
    func delete(_ account: Account) {
        // A key that cannot be removed should not keep the account in the list.
        try? AccountSetup.discardCredentials(of: account)
        if self.account?.id == account.id { showAccounts() }
        settings.removeAccount(id: account.id)
    }

    func rename(_ account: Account, to name: String) {
        guard settings.renameAccount(id: account.id, to: name) else { return }
        if self.account?.id == account.id { self.account = settings.accounts.first { $0.id == account.id } }
    }

    private func clearDashboard() {
        generation += 1
        isLoading = false
        errorMessage = nil
        credentialSource = nil
        report = nil
        scope = nil
        dashboard = nil
        orgCosts = [:]
        topProjects = []
        globalSlots = [:]
        scopedSlots = [:]
    }

    // MARK: Loading

    func refresh() async {
        if isDemo {
            loadDemo()
            return
        }
        guard let account else { return }
        generation += 1
        let current = generation
        isLoading = true
        defer { if current == generation { isLoading = false } }
        do {
            // Finding the neon CLI can start a login shell, so it stays off the main thread.
            let auth = try await Task.detached { try AuthResolver.resolve(account: account) }.value
            let service = UsageService(transport: auth.transport)
            let loaded = try await service.report(
                query: range.query(), excluding: Set(settings.excludedOrgIDs)
            )
            guard current == generation else { return }
            credentialSource = auth.source
            errorMessage = nil
            show(loaded)
        } catch {
            guard current == generation else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
    }

    /// Shows invented sample data, for looking around without a Neon account.
    func loadDemo() {
        if !isDemo {
            // Sample projects get their own colours; real ones start fresh afterwards.
            clearDashboard()
            account = nil
        }
        generation += 1
        isDemo = true
        isLoading = false
        errorMessage = nil
        credentialSource = .sampleData
        show(SampleData.report(query: range.query()))
    }

    private func show(_ loaded: UsageReport) {
        report = loaded
        if let scope, !loaded.orgs.contains(where: { $0.org.id == scope }) { self.scope = nil }
        assignSlots()
        rebuildDashboard()
    }

    private func rebuildDashboard() {
        guard let report else {
            dashboard = nil
            orgCosts = [:]
            topProjects = []
            return
        }
        let all = Dashboard(report: report, scope: nil, prices: settings.prices)
        dashboard = scope == nil ? all : Dashboard(report: report, scope: scope, prices: settings.prices)
        orgCosts = Dictionary(grouping: all.rows, by: \.orgId)
            .mapValues { rows in rows.reduce(0) { $0 + $1.costTotal } }
        // Rows come most expensive first.
        topProjects = Array(all.rows.prefix(5).filter { $0.costTotal > 0 })
    }

    func scheduleAutoRefresh() {
        autoRefreshTask?.cancel()
        let minutes = settings.autoRefreshMinutes
        guard minutes > 0 else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    // MARK: Derived data

    var organizations: [OrgUsage] { report?.orgs ?? [] }

    var scopeTitle: String {
        guard let scope, let org = organizations.first(where: { $0.org.id == scope }) else {
            return "All organizations"
        }
        return org.org.name
    }

    /// Every organization the account can see, including those left out in Settings.
    var knownOrganizations: [Organization] {
        guard let report else { return [] }
        return (report.orgs.map(\.org) + report.excluded)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Projections for controls

    /// The sidebar's selection, as a projection of `scope`.
    var sidebarSelection: SidebarItem? {
        get { scope.map(SidebarItem.org) ?? .all }
        set {
            if case .org(let id) = newValue { scope = id } else { scope = nil }
        }
    }

    /// The open account, for menus. Choosing another one opens it.
    var openAccountID: UUID? {
        get { account?.id }
        set {
            guard newValue != account?.id,
                  let target = settings.accounts.first(where: { $0.id == newValue }) else { return }
            Task { await open(target) }
        }
    }

    /// Whether an organization is fetched and counted. Changing it reloads.
    subscript(includesOrganization id: String) -> Bool {
        get { !settings.excludedOrgIDs.contains(id) }
        set {
            var excluded = settings.excludedOrgIDs.filter { $0 != id }
            if !newValue { excluded.append(id) }
            guard excluded != settings.excludedOrgIDs else { return }
            settings.excludedOrgIDs = excluded
            Task { await refresh() }
        }
    }

    /// One rate of one plan in the price book. Negative input is clamped to zero.
    subscript(rate keyPath: WritableKeyPath<PlanRates, Double>, plan plan: String) -> Double {
        get { settings.prices.plans[plan]?[keyPath: keyPath] ?? 0 }
        set { settings.prices.plans[plan]?[keyPath: keyPath] = max(0, newValue) }
    }

    // MARK: Colours

    /// Colour slot of each project that gets its own line in the current scope.
    var slots: [String: Int] { scopedSlots[scope ?? ""] ?? [:] }

    private func assignSlots() {
        guard let report else { return }
        let all = Dashboard(report: report, scope: nil, prices: settings.prices)
        fill(&globalSlots, with: all.rows)
        for org in report.orgs {
            let scoped = Dashboard(report: report, scope: org.org.id, prices: settings.prices)
            var slots = scopedSlots[org.org.id] ?? [:]
            // Keep the colour a project has in the all-organizations view where it is free.
            for row in scoped.rows where slots[row.id] == nil {
                if let slot = globalSlots[row.id], !slots.values.contains(slot) { slots[row.id] = slot }
            }
            fill(&slots, with: scoped.rows)
            scopedSlots[org.org.id] = slots
        }
        scopedSlots[""] = globalSlots
    }

    /// Hands the lowest free slots to the highest-ranked projects that have none yet.
    private func fill(_ slots: inout [String: Int], with rows: [ProjectRow]) {
        for row in rows where row.hasUsage && slots[row.id] == nil {
            let used = Set(slots.values)
            guard let free = Theme.series.indices.first(where: { !used.contains($0) }) else { return }
            slots[row.id] = free
        }
    }
}

/// A failure while adding an account, worded for the form that shows it.
struct AccountError: Error, Equatable {
    let message: String

    init(message: String) { self.message = message }

    init(_ error: Error) {
        message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    }
}
