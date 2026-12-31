import Foundation

/// Preferences shared by the CLI and the app. Contains no secrets.
public struct AppSettings: Codable, Equatable, Sendable {
    /// Saved sign-ins. Their API keys are in the Keychain, not here.
    public var accounts: [Account] = []
    /// The account opened most recently. The command-line tool uses it by default.
    public var currentAccountID: UUID?
    /// When true the app skips the account list at launch and opens the current account.
    public var openLastAccountAtLaunch = false
    public var defaultRange: DateRangePreset = .thisMonth
    /// 0 turns auto-refresh off. Neon updates consumption about every 15 minutes.
    public var autoRefreshMinutes: Int = 0
    public var excludedOrgIDs: [String] = []
    public var prices: PriceBook = .standard
    /// Shows the app in the menu bar, where it keeps running after its windows are closed.
    public var showMenuBarIcon = true
    /// Shows the estimated cost beside the menu bar icon.
    public var showCostInMenuBar = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try container.decodeIfPresent([Account].self, forKey: .accounts) ?? []
        currentAccountID = try container.decodeIfPresent(UUID.self, forKey: .currentAccountID)
        openLastAccountAtLaunch = try container.decodeIfPresent(Bool.self, forKey: .openLastAccountAtLaunch) ?? false
        defaultRange = try container.decodeIfPresent(DateRangePreset.self, forKey: .defaultRange) ?? .thisMonth
        autoRefreshMinutes = try container.decodeIfPresent(Int.self, forKey: .autoRefreshMinutes) ?? 0
        excludedOrgIDs = try container.decodeIfPresent([String].self, forKey: .excludedOrgIDs) ?? []
        prices = try container.decodeIfPresent(PriceBook.self, forKey: .prices) ?? .standard
        showMenuBarIcon = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        showCostInMenuBar = try container.decodeIfPresent(Bool.self, forKey: .showCostInMenuBar) ?? true
    }

    // MARK: Accounts

    public var currentAccount: Account? {
        accounts.first { $0.id == currentAccountID }
    }

    /// Names are compared without regard to case, so `--account work` finds "Work".
    public func account(named name: String) -> Account? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return accounts.first { $0.name.lowercased() == wanted }
    }

    /// The account that already uses this `neon` CLI profile, if there is one.
    /// One profile is one sign-in, so listing it twice would only be confusing.
    public func cliAccount(profile: String) -> Account? {
        accounts.first { $0.kind == .neonCLI && ($0.cliProfile ?? Account.defaultCLIProfile) == profile }
    }

    /// `name` if no other account uses it, otherwise `name 2`, `name 3`…
    public func availableName(_ name: String, excluding id: UUID? = nil) -> String {
        let taken = Set(accounts.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        var number = 2
        while taken.contains("\(name) \(number)".lowercased()) { number += 1 }
        return "\(name) \(number)"
    }

    /// Saves the account under a name no other account has, and returns it as saved.
    @discardableResult
    public mutating func add(_ account: Account) -> Account {
        var account = account
        account.name = availableName(account.name)
        accounts.append(account)
        return account
    }

    public mutating func removeAccount(id: UUID) {
        accounts.removeAll { $0.id == id }
        if currentAccountID == id { currentAccountID = nil }
    }

    /// Returns false when the name is empty; a name already in use gets a number appended.
    @discardableResult
    public mutating func renameAccount(id: UUID, to name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = accounts.firstIndex(where: { $0.id == id }) else { return false }
        accounts[index].name = availableName(name, excluding: id)
        return true
    }

    // MARK: Storage

    public static var fileURL: URL {
        if let override = ProcessInfo.processInfo.environment["NEON_USAGE_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: override).appendingPathComponent("settings.json")
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("NeonUsage/settings.json")
    }

    /// Missing or unreadable settings fall back to defaults.
    public static func load(from url: URL = fileURL) -> AppSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
