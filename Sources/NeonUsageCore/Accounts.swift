import Foundation

public enum AccountKind: String, Codable, Hashable, Sendable {
    /// A Neon API key, kept in the Keychain under this account's id.
    case apiKey
    /// A profile of the official `neon` CLI. Nothing is stored by this tool.
    case neonCLI
}

/// One way of signing in to Neon that the user saved under a name.
/// The record itself holds no secret, so it can live in the settings file.
public struct Account: Codable, Identifiable, Hashable, Sendable {
    public static let defaultCLIProfile = "DEFAULT"

    public let id: UUID
    /// Chosen by the user; unique among the saved accounts.
    public var name: String
    public var kind: AccountKind
    /// The `neon` CLI profile to use. Only for `.neonCLI`.
    public var cliProfile: String?
    /// Who the credential belongs to, as Neon reported it when the account was added.
    public var owner: String?
    public var addedAt: Date

    public init(
        id: UUID = UUID(), name: String, kind: AccountKind,
        cliProfile: String? = nil, owner: String? = nil, addedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.cliProfile = cliProfile
        self.owner = owner
        self.addedAt = addedAt
    }

    /// One line describing how this account signs in, for lists.
    public var summary: String {
        let method: String
        switch kind {
        case .apiKey:
            method = "API key"
        case .neonCLI:
            let profile = cliProfile ?? Self.defaultCLIProfile
            method = profile == Self.defaultCLIProfile ? "Neon CLI" : "Neon CLI profile \(profile)"
        }
        guard let owner, !owner.isEmpty, owner != name else { return method }
        return "\(method) · \(owner)"
    }
}

/// A sign-in known to the official `neon` CLI, as listed by `neon profile list`.
public struct NeonCLIProfile: Decodable, Identifiable, Hashable, Sendable {
    public let name: String
    /// `oauth` for a browser sign-in, `api_key` for a stored key.
    public let auth: String?

    public var id: String { name }

    public init(name: String, auth: String? = nil) {
        self.name = name
        self.auth = auth
    }

    static func decodeList(_ data: Data) throws -> [NeonCLIProfile] {
        do {
            return try JSONDecoder().decode([NeonCLIProfile].self, from: data)
        } catch {
            throw NeonError.decoding("unreadable profile list from the neon CLI")
        }
    }
}

/// Creating and removing accounts. Every credential is used once before it is saved,
/// so an account in the list is one that worked.
public enum AccountSetup {
    /// Checks the key with Neon, stores it in the Keychain and returns the account to save.
    public static func apiKeyAccount(name: String, key: String) async throws -> Account {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 20 else {
            throw NeonError.noCredentials("That does not look like a Neon API key.")
        }
        _ = try await APIKeyCheck.organizations(for: key)
        let user = try? await NeonClient(transport: APIKeyTransport(apiKey: key)).currentUser()
        let owner = user.flatMap(ownerName)
        let account = Account(name: displayName(name, owner: owner), kind: .apiKey, owner: owner)
        try Keychain.saveAPIKey(key, for: account.id, label: account.name)
        return account
    }

    /// Checks that the CLI profile is signed in and returns the account to save.
    public static func cliAccount(
        name: String, profile: String = Account.defaultCLIProfile,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws -> Account {
        guard let cli = NeonCLILocator.locate(environment: environment, profile: profile) else {
            throw NeonError.noCredentials(
                "The official neon CLI was not found. Install it with `npm install -g neon`, then run `neon login`."
            )
        }
        let user = try await NeonClient(transport: cli).currentUser()
        let owner = ownerName(user)
        return Account(
            name: displayName(name, owner: owner), kind: .neonCLI, cliProfile: profile, owner: owner
        )
    }

    /// The profiles of the `neon` CLI on this Mac, or `nil` when the CLI is not installed.
    public static func cliProfiles(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> [NeonCLIProfile]? {
        guard let cli = NeonCLILocator.locate(environment: environment) else { return nil }
        return (try? await cli.profiles()) ?? []
    }

    /// Deletes what this tool stored for the account. A CLI profile is left as it is:
    /// signing the `neon` CLI out is that tool's business (`neon profile remove`).
    public static func discardCredentials(of account: Account) throws {
        if account.kind == .apiKey { try Keychain.deleteAPIKey(for: account.id) }
    }

    private static func ownerName(_ user: NeonUser) -> String? {
        [user.email, user.login, user.name].compactMap { $0 }.first { !$0.isEmpty }
    }

    private static func displayName(_ typed: String, owner: String?) -> String {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        return owner ?? "Neon account"
    }
}
