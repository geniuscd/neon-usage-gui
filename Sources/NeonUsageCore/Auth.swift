import Foundation
import Security

public enum AuthMode: String, Codable, CaseIterable, Hashable, Sendable {
    /// `NEON_API_KEY`, then a key saved in the Keychain, then the neon CLI session.
    case automatic
    case apiKey
    case neonCLI

    public var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .apiKey: return "API key"
        case .neonCLI: return "Neon CLI session"
        }
    }
}

public enum CredentialSource: Hashable, Sendable {
    case environment
    case keychain
    case neonCLI(path: String)

    public var title: String {
        switch self {
        case .environment: return "NEON_API_KEY environment variable"
        case .keychain: return "API key saved in the Keychain"
        case .neonCLI(let path): return "neon CLI session (\(path))"
        }
    }
}

public struct ResolvedAuth: Sendable {
    public let transport: any NeonTransport
    public let source: CredentialSource
}

public enum AuthResolver {
    public static func resolve(
        mode: AuthMode = .automatic,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> ResolvedAuth {
        func fromKey() -> ResolvedAuth? {
            if let key = environment["NEON_API_KEY"], !key.isEmpty {
                return ResolvedAuth(transport: APIKeyTransport(apiKey: key), source: .environment)
            }
            if let key = Keychain.readAPIKey() {
                return ResolvedAuth(transport: APIKeyTransport(apiKey: key), source: .keychain)
            }
            return nil
        }
        func fromCLI() -> ResolvedAuth? {
            guard let cli = NeonCLILocator.locate(environment: environment) else { return nil }
            return ResolvedAuth(transport: cli, source: .neonCLI(path: cli.executable.path))
        }

        switch mode {
        case .apiKey:
            if let auth = fromKey() { return auth }
            throw NeonError.noCredentials(
                "No API key found. Save one in Settings or with `neon-usage auth set-key`, or set NEON_API_KEY."
            )
        case .neonCLI:
            if let auth = fromCLI() { return auth }
            throw NeonError.noCredentials(
                "The official neon CLI was not found. Install it with `npm install -g neon`, then run `neon login`."
            )
        case .automatic:
            if let auth = fromKey() ?? fromCLI() { return auth }
            throw NeonError.noCredentials(
                "No Neon credentials found. Either run `neon login` with the official CLI, "
                    + "or save an API key (Settings, or `neon-usage auth set-key`)."
            )
        }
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

/// The API key lives in the login Keychain, never in a file.
public enum Keychain {
    static let service = "neon-usage"
    static let account = "neon-api-key"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public static func readAPIKey() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    public static var hasAPIKey: Bool {
        var query = baseQuery
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    public static func saveAPIKey(_ key: String) throws {
        let data = Data(key.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        SecItemDelete(baseQuery as CFDictionary)
        var attributes = baseQuery
        attributes[kSecValueData as String] = data
        attributes[kSecAttrLabel as String] = "Neon Usage API key"
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw keychainError(status) }
    }

    public static func deleteAPIKey() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status) }
    }

    private static func keychainError(_ status: OSStatus) -> NeonError {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
        return NeonError.noCredentials("Keychain: \(message)")
    }
}
