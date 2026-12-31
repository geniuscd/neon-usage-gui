import Foundation

public enum Fmt {
    private static let posix = Locale(identifier: "en_US_POSIX")

    public static func number(_ value: Double, decimals: Int) -> String {
        String(format: "%.\(decimals)f", locale: posix, value)
    }

    /// Three significant-ish digits: 0.42, 4.20, 42.0, 420.
    public static func compact(_ value: Double) -> String {
        let magnitude = abs(value)
        if magnitude == 0 { return "0" }
        if magnitude >= 100 { return grouped(value, decimals: 0) }
        if magnitude >= 10 { return number(value, decimals: 1) }
        return number(value, decimals: 2)
    }

    public static func grouped(_ value: Double, decimals: Int) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = decimals
        formatter.maximumFractionDigits = decimals
        return formatter.string(from: NSNumber(value: value)) ?? number(value, decimals: decimals)
    }

    /// Decimal units, matching how Neon bills (1 GB = 10^9 bytes).
    public static func bytes(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var scaled = abs(value)
        var index = 0
        while scaled >= 1000, index < units.count - 1 {
            scaled /= 1000
            index += 1
        }
        let text = index == 0 ? number(scaled, decimals: 0) : compact(scaled)
        return "\(value < 0 ? "-" : "")\(text) \(units[index])"
    }

    public static func usd(_ value: Double) -> String {
        let sign = value < 0 ? "-" : ""
        return "\(sign)$\(grouped(abs(value), decimals: 2))"
    }
}

extension Metric {
    public var title: String {
        switch self {
        case .computeUnitSeconds: return "Compute"
        case .rootBranchBytesMonth: return "Root branch storage"
        case .childBranchBytesMonth: return "Child branch storage"
        case .instantRestoreBytesMonth: return "Instant restore"
        case .snapshotStorageBytesMonth: return "Snapshots"
        case .publicNetworkTransferBytes: return "Public egress"
        case .privateNetworkTransferBytes: return "Private egress"
        case .extraBranchesMonth: return "Child branches"
        }
    }

    public var shortTitle: String {
        switch self {
        case .computeUnitSeconds: return "COMPUTE"
        case .rootBranchBytesMonth: return "ROOT"
        case .childBranchBytesMonth: return "CHILD"
        case .instantRestoreBytesMonth: return "RESTORE"
        case .snapshotStorageBytesMonth: return "SNAPSHOT"
        case .publicNetworkTransferBytes: return "EGRESS"
        case .privateNetworkTransferBytes: return "PRIV EGR"
        case .extraBranchesMonth: return "BRANCH-H"
        }
    }

    /// The unit the raw API value is converted to for charts.
    public var unit: String {
        switch self {
        case .computeUnitSeconds: return "CU-hours"
        case .rootBranchBytesMonth, .childBranchBytesMonth, .instantRestoreBytesMonth,
             .snapshotStorageBytesMonth: return "GB-months"
        case .publicNetworkTransferBytes, .privateNetworkTransferBytes: return "GB"
        case .extraBranchesMonth: return "branch-hours"
        }
    }

    /// Raw API value → the charting unit above.
    public func converted(_ raw: Double) -> Double {
        switch self {
        case .computeUnitSeconds: return raw / 3600
        case .extraBranchesMonth: return raw
        default: return raw / Billing.bytesPerGB
        }
    }

    /// Raw API value → a short human string with an adaptive unit.
    public func format(_ raw: Double) -> String {
        switch self {
        case .computeUnitSeconds:
            return "\(Fmt.compact(raw / 3600)) CU-h"
        case .rootBranchBytesMonth, .childBranchBytesMonth, .instantRestoreBytesMonth, .snapshotStorageBytesMonth:
            return "\(Fmt.bytes(raw))-mo"
        case .publicNetworkTransferBytes, .privateNetworkTransferBytes:
            return Fmt.bytes(raw)
        case .extraBranchesMonth:
            return "\(Fmt.grouped(raw, decimals: 0)) h"
        }
    }
}
