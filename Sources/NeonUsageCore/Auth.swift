import Foundation
import Security

public enum CredentialSource: Hashable, Sendable {
    case environment
    /// The API key of a saved account.
    case keychain(account: String)
    case neonCLI(path: String, profile: String)
    /// Invented data, not an account.
    case sampleData

    public var title: String {
        switch self {
        case .environment: return "NEON_API_KEY environment variable"
        case .keychain(let account): return "API key of the account \"\(account)\" (Keychain)"
        case .neonCLI(let path, let profile): return "neon CLI profile \(profile) (\(path))"
        case .sampleData: return "built-in sample data"
        }
    }
}

public struct ResolvedAuth: Sendable {
    public let transport: any NeonTransport
    public let source: CredentialSource
    /// The saved account these credentials come from, if any.
    public let account: Account?
}

public enum AuthResolver {
    /// The credentials of one saved account.
    public static func resolve(
        account: Account,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        readKey: (UUID) -> String? = Keychain.readAPIKey(for:)
    ) throws -> ResolvedAuth {
        switch account.kind {
        case .apiKey:
            guard let key = readKey(account.id) else {
                throw NeonError.noCredentials(
                    "The API key of the account \"\(account.name)\" is no longer in the Keychain. "
                        + "Delete the account and add it again."
                )
            }
            return ResolvedAuth(
                transport: APIKeyTransport(apiKey: key), source: .keychain(account: account.name), account: account
            )
        case .neonCLI:
            let profile = account.cliProfile ?? Account.defaultCLIProfile
            guard let cli = NeonCLILocator.locate(environment: environment, profile: profile) else {
                throw NeonError.noCredentials(
                    "The official neon CLI was not found. Install it with `npm install -g neon`, then run `neon login`."
                )
            }
            return ResolvedAuth(
                transport: cli, source: .neonCLI(path: cli.executable.path, profile: profile), account: account
            )
        }
    }

    /// What the command-line tool signs in with, in this order:
    /// the account named with `--account`; the `NEON_API_KEY` variable; the current
    /// account (the last one opened); the first saved account; and, when no account
    /// was ever saved, the default session of the `neon` CLI.
    public static func resolve(
        settings: AppSettings,
        accountName: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        readKey: (UUID) -> String? = Keychain.readAPIKey(for:)
    ) throws -> ResolvedAuth {
        if let accountName {
            guard let account = settings.account(named: accountName) else {
                let known = settings.accounts.map(\.name).sorted().joined(separator: ", ")
                throw NeonError.noCredentials(
                    "No account is named \"\(accountName)\". "
                        + (known.isEmpty ? "No accounts are saved yet: run `neon-usage accounts add`." : "Saved accounts: \(known).")
                )
            }
            return try resolve(account: account, environment: environment, readKey: readKey)
        }
        if let key = environment["NEON_API_KEY"], !key.isEmpty {
            return ResolvedAuth(transport: APIKeyTransport(apiKey: key), source: .environment, account: nil)
        }
        if let account = settings.currentAccount ?? settings.accounts.first {
            return try resolve(account: account, environment: environment, readKey: readKey)
        }
        if let cli = NeonCLILocator.locate(environment: environment) {
            return ResolvedAuth(
                transport: cli,
                source: .neonCLI(path: cli.executable.path, profile: Account.defaultCLIProfile),
                account: nil
            )
        }
        throw NeonError.noCredentials(
            "No Neon credentials found. Add an account with `neon-usage accounts add`, "
                + "sign in with the official CLI (`neon login`), or set NEON_API_KEY."
        )
    }
}

/// Checks a key by using it, before anything stores it.
public enum APIKeyCheck {
    public static let consoleURL = "https://console.neon.tech/app/settings/api-keys"

    /// The organizations the key can see. Errors are worded for someone pasting a key into a form.
    public static func organizations(for key: String) async throws -> [Organization] {
        do {
            return try await NeonClient(transport: APIKeyTransport(apiKey: key)).organizations()
        } catch NeonError.api(let status, let message) {
            switch status {
            case 401:
                throw NeonError.noCredentials(
                    "Neon rejected this key. Check that the whole key was copied and that it has not been revoked."
                )
            case 403, 404:
                throw NeonError.noCredentials(
                    "This key cannot list organizations (Neon answered \(status): \(message)). "
                        + "Use a personal API key: keys scoped to one organization or project cannot see the others."
                )
            default:
                throw NeonError.api(status: status, message: message)
            }
        }
    }
}

/// API keys live in the login Keychain, one item per account, never in a file.
public enum Keychain {
    static let service = "neon-usage"

    private static func query(for id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "api-key.\(id.uuidString.lowercased())",
        ]
    }

    public static func readAPIKey(for id: UUID) -> String? {
        var query = query(for: id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    public static func saveAPIKey(_ key: String, for id: UUID, label: String) throws {
        let data = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        SecItemDelete(query(for: id) as CFDictionary)
        var attributes = query(for: id)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrLabel as String] = "Neon Usage API key (\(label))"
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw keychainError(status) }
    }

    public static func deleteAPIKey(for id: UUID) throws {
        let status = SecItemDelete(query(for: id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status) }
    }

    private static func keychainError(_ status: OSStatus) -> NeonError {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return NeonError.noCredentials("Keychain: \(message)")
    }
}
