import AppKit
import SwiftUI

extension Color {
    /// A colour with its own light and dark value, chosen per appearance (not auto-inverted).
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// The chart palette: categorical hues in a fixed, colour-blind-checked order, plus chart chrome.
/// The order is what keeps neighbouring series distinguishable, so slots are never shuffled.
enum Theme {
    static let series: [Color] = [
        Color(light: 0x257DE0, dark: 0x338CED), // blue
        Color(light: 0xF47230, dark: 0xE76624), // orange
        Color(light: 0x00B894, dark: 0x00A888), // aqua
        Color(light: 0xF2A600, dark: 0xD28E05), // yellow
        Color(light: 0xEE7FAC, dark: 0xE24D8B), // magenta
        Color(light: 0x008A17, dark: 0x0AAC23), // green
    ]
    /// "Other" and context marks: a neutral, never a seventh hue.
    static let deemphasis = Color(light: 0x9C9C9C, dark: 0x666666)

    static let surface = Color(light: 0xFFFFFF, dark: 0x191919)
    static let plane = Color(light: 0xF5F5F7, dark: 0x0B0B0B)
    static let ink = Color(light: 0x191919, dark: 0xEFEFEF)
    static let secondaryInk = Color(light: 0x666666, dark: 0x9C9C9C)
    static let grid = Color(light: 0xE7E7E7, dark: 0x303030)
    static let axis = Color(light: 0xC2C2C2, dark: 0x474747)
    static let border = Color(light: 0x0B0B0B, dark: 0xFFFFFF).opacity(0.08)
    /// Lifts a card off the plane in light mode; on the dark plane it is invisible and harmless.
    static let cardShadow = Color.black.opacity(0.05)

    /// The launcher's left pane: a step away from the white list beside it.
    static let launcherSide = Color(light: 0xEDEDED, dark: 0x111111)
    /// A positive tag, as text on a surface.
    static let good = Color(light: 0x008A17, dark: 0x0AAC23)

    /// Account avatars carry white initials, so these are deeper than the chart hues.
    private static let avatars: [Color] = [
        Color(light: 0x257DE0, dark: 0x2E7FD6), // blue
        Color(light: 0xD4531C, dark: 0xD05A26), // burnt orange
        Color(light: 0x00866C, dark: 0x008F74), // teal
        Color(light: 0xC2397A, dark: 0xC8437F), // magenta
        Color(light: 0x6B55C9, dark: 0x7460CF), // violet
        Color(light: 0x008A17, dark: 0x128A26), // green
    ]

    /// The same account always gets the same colour: it is derived from the id's bytes,
    /// not from `hashValue`, which changes on every launch.
    static func avatarColor(for id: UUID) -> Color {
        let bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        let sum = bytes.reduce(0) { $0 + Int($1) }
        return avatars[sum % avatars.count]
    }

    static let warning = Color(light: 0xFBB315, dark: 0xFBB315)
    static let critical = Color(light: 0xDC3C3D, dark: 0xDC3C3D)

    static func seriesColor(slot: Int?) -> Color {
        guard let slot, series.indices.contains(slot) else { return deemphasis }
        return series[slot]
    }
}

struct Card<Content: View>: View {
    let title: String
    var subtitle: String?
    /// True for a card that shares a row with another one and should match its height.
    var fillsHeight = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .cardSurface()
    }
}

extension View {
    /// The white (or near-black) rounded panel that cards and stat tiles sit on.
    func cardSurface(cornerRadius: CGFloat = 14) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Theme.surface)
                .shadow(color: Theme.cardShadow, radius: 10, y: 3)
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Theme.border)
        }
    }
}

/// The app's icon as an image, for the launcher.
enum AppIcon {
    @MainActor static let image: NSImage = {
        // The packaged app carries the icon in its bundle.
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        // `swift run` and the screenshot script start a bare executable from the repository root.
        let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/AppIcon.icns")
        if let image = NSImage(contentsOf: local) { return image }
        return NSApplication.shared.applicationIconImage
    }()
}
