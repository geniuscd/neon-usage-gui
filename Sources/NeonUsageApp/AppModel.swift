import Foundation
import NeonUsageCore
import Observation

@MainActor
@Observable
final class AppModel {
    var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            try? settings.save()
            if settings.autoRefreshMinutes != oldValue.autoRefreshMinutes { scheduleAutoRefresh() }
        }
    }

    var range: DateRangePreset {
        didSet { if range != oldValue { Task { await refresh() } } }
    }
    var measure: Measure = .cost
    /// An organization id, or `nil` for all organizations.
    var scope: String?

    private(set) var report: UsageReport?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var credentialSource: CredentialSource?
    /// True when the last load failed because there is nothing to sign in with.
    private(set) var needsCredentials = false
    /// True while the dashboard shows invented sample data instead of an account.
    private(set) var isDemo = false

    /// Colour slot per project. Once a project has a colour it keeps it, so changing
    /// the range, the measure or the organization never repaints a line.
    private var globalSlots: [String: Int] = [:]
    private var scopedSlots: [String: [String: Int]] = [:]

    private var generation = 0
    private var autoRefreshTask: Task<Void, Never>?

    init(settings: AppSettings = .load()) {
        self.settings = settings
        self.range = settings.defaultRange
    }

    // MARK: Loading

    func refresh() async {
        if isDemo {
            loadDemo()
            return
        }
        generation += 1
        let current = generation
        isLoading = true
        defer { if current == generation { isLoading = false } }
        do {
            let auth = try AuthResolver.resolve(mode: settings.authMode)
            let service = UsageService(transport: auth.transport)
            let loaded = try await service.report(
                query: range.query(), excluding: Set(settings.excludedOrgIDs)
            )
            guard current == generation else { return }
            credentialSource = auth.source
            report = loaded
            errorMessage = nil
            needsCredentials = false
            if let scope, !loaded.orgs.contains(where: { $0.org.id == scope }) { self.scope = nil }
            assignSlots()
        } catch {
            guard current == generation else { return }
            errorMessage = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            if case NeonError.noCredentials = error { needsCredentials = true } else { needsCredentials = false }
        }
    }

    /// Shows invented sample data, for looking around without a Neon account.
    func loadDemo() {
        generation += 1
        isDemo = true
        isLoading = false
        errorMessage = nil
        needsCredentials = false
        credentialSource = nil
        // Sample projects get their own colours; real ones start fresh afterwards.
        globalSlots = [:]
        scopedSlots = [:]
        report = DemoData.report(query: range.query())
        if let scope, report?.orgs.contains(where: { $0.org.id == scope }) != true { self.scope = nil }
        assignSlots()
    }

    /// Leaves the sample data and goes back to signing in.
    func leaveDemo() async {
        isDemo = false
        report = nil
        scope = nil
        globalSlots = [:]
        scopedSlots = [:]
        await refresh()
    }

    /// Verifies a pasted API key with Neon, stores it in the Keychain, then loads usage.
    /// Returns a message to show when the key was not accepted.
    func connect(apiKey: String) async -> String? {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await APIKeyCheck.organizations(for: key)
            try Keychain.saveAPIKey(key)
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
        // A key was just provided on purpose, so make sure it is the one used.
        if settings.authMode == .neonCLI { settings.authMode = .automatic }
        if isDemo {
            await leaveDemo()
        } else {
            await refresh()
        }
        return nil
    }

    func scheduleAutoRefresh() {
        autoRefreshTask?.cancel()
        let minutes = settings.autoRefreshMinutes
        guard minutes > 0 else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    // MARK: Derived data

    var dashboard: Dashboard? {
        report.map { Dashboard(report: $0, scope: scope, prices: settings.prices) }
    }

    var organizations: [OrgUsage] { report?.orgs ?? [] }

    var scopeTitle: String {
        guard let scope, let org = organizations.first(where: { $0.org.id == scope }) else {
            return "All organizations"
        }
        return org.org.name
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
