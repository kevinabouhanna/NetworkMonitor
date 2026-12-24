import AppKit
import SwiftUI

/// The app's colours, the same wherever a thing appears (#436): in the
/// popover's figures, the sidebar's icons, the charts, the bars and the map.
///
/// - Data used: blue. Usage History, the popover's Data.
/// - Connections: teal. Connections, the popover's Connections. What went up
///   is orange there (#979).
/// - Blocked: red. Ads and Trackers, the popover's Ads blocked.
/// - A hotspot: orange, wherever one is marked.
/// - The network itself, and Settings: no colour of their own.
///
/// Fixed colours rather than the accent colour, so the meaning doesn't move
/// with a setting; lighter in Dark Mode, so a figure stands out from the
/// dark glass behind it (at least 4.5:1 there, as text should be).
enum AppPalette {
    static let data = dynamic(light: 0x1A6BD8, dark: 0x5AA9FF)
    static let connections = dynamic(light: 0x0A8597, dark: 0x45D3E8)
    /// What went up, in Connections (#979): its map's dashed arcs, and the end
    /// of a row's bar. Set apart from the teal of what came down.
    static let connectionsUpload = dynamic(light: 0xB8540A, dark: 0xFFA14F)
    static func connections(_ direction: DataDirection) -> Color {
        direction == .up ? connectionsUpload : connections
    }
    static let blocked = dynamic(light: 0xD3302C, dark: 0xFF6B66)
    static let hotspot = dynamic(light: 0xD9570F, dark: 0xFF9A3D)
    /// Devices, and what they opened (#1061).
    static let devices = dynamic(light: 0x7A3FC4, dark: 0xC79BFF)
    /// On: ad blocking's switch and shield (#956, #974), the Dock's green.
    static let on = dynamic(light: 0x1E8E3E, dark: 0x30D158)

    /// Blocked, mixed into the window's background: Ads and Trackers' bars
    /// that step back while another is read, and a bar's part that isn't the
    /// row chosen (#536). Mixed rather than translucent, as Usage History's,
    /// since a bar's top is drawn as two overlapping marks.
    static func blockedFaded(_ fade: CGFloat) -> Color { dynamic(light: 0xD3302C, dark: 0xFF6B66, fade: fade) }

    /// The same colours for AppKit.
    static func ns(_ color: Color) -> NSColor { NSColor(color) }

    static func dynamic(light: UInt32, dark: UInt32, fade: CGFloat = 0) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let color = NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                                green: CGFloat((hex >> 8) & 0xFF) / 255,
                                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
            guard fade > 0 else { return color }
            return color.blended(withFraction: fade, of: .windowBackgroundColor) ?? color
        })
    }
}
