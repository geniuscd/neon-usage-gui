import Foundation

/// Preferences shared by the CLI and the app. Contains no secrets.
public struct AppSettings: Codable, Equatable, Sendable {
    public var authMode: AuthMode = .automatic
    public var defaultRange: DateRangePreset = .thisMonth
    /// 0 turns auto-refresh off. Neon updates consumption about every 15 minutes.
    public var autoRefreshMinutes: Int = 0
    public var excludedOrgIDs: [String] = []
    public var prices: PriceBook = .standard

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        authMode = try container.decodeIfPresent(AuthMode.self, forKey: .authMode) ?? .automatic
        defaultRange = try container.decodeIfPresent(DateRangePreset.self, forKey: .defaultRange) ?? .thisMonth
        autoRefreshMinutes = try container.decodeIfPresent(Int.self, forKey: .autoRefreshMinutes) ?? 0
        excludedOrgIDs = try container.decodeIfPresent([String].self, forKey: .excludedOrgIDs) ?? []
        prices = try container.decodeIfPresent(PriceBook.self, forKey: .prices) ?? .standard
    }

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
