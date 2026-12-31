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
    static let plane = Color(light: 0xF9F9F9, dark: 0x0B0B0B)
    static let ink = Color(light: 0x191919, dark: 0xEFEFEF)
    static let secondaryInk = Color(light: 0x666666, dark: 0x9C9C9C)
    static let grid = Color(light: 0xE7E7E7, dark: 0x303030)
    static let axis = Color(light: 0xC2C2C2, dark: 0x474747)
    static let border = Color(light: 0x0B0B0B, dark: 0xFFFFFF).opacity(0.10)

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
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
    }
}
