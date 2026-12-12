import AppKit

/// The menu bar item with **Menu bar: Icon** (#904): NetworkMonitor's two
/// arrows, as on the app icon, 18 points wide.
///
/// Most of the time in one color: a template picture, which AppKit draws like
/// the icons beside it, light or dark with the bar and when it's highlighted.
/// A speed test colors it in the test's colors, and Block Everything in red,
/// as they color the speeds: the down arrow in download's color, the up arrow
/// in upload's, darkened on a light bar (`MenuBarTints.onBar`).
///
/// Drawn when it changes, not with every figure: `AppDelegate` keeps the one
/// it showed and sets a new picture only for another.
public enum MenuBarIcon: Equatable {
    /// One color, following the bar.
    case plain
    /// In these colors: a speed test's, or Block Everything's red.
    case tinted(MenuBarTints)

    /// The icon's width, in points: the arrows' own grid, square.
    public static let side: CGFloat = 18

    /// The down arrow at the left and the up arrow at the right, on the
    /// 18-point grid with y running down: a shaft 2.5 wide and a head 8 wide,
    /// each arrow 14 tall, the up arrow the down one turned round.
    static func arrows() -> (down: NSBezierPath, up: NSBezierPath) {
        func path(_ points: [(CGFloat, CGFloat)]) -> NSBezierPath {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: points[0].0, y: points[0].1))
            for point in points.dropFirst() { path.line(to: NSPoint(x: point.0, y: point.1)) }
            path.close()
            return path
        }
        let down = path([(4.25, 2), (6.75, 2), (6.75, 10.5), (9.5, 10.5), (5.5, 16), (1.5, 10.5), (4.25, 10.5)])
        let up = path([(11.25, 16), (13.75, 16), (13.75, 7.5), (16.5, 7.5), (12.5, 2), (8.5, 7.5), (11.25, 7.5)])
        return (down, up)
    }

    /// The picture the status item shows: as tall as the readout's, with the
    /// arrows centred in it.
    public var image: NSImage {
        let size = NSSize(width: Self.side, height: MenuBarTitle.menuBarHeight)
        let icon = self
        let image = NSImage(size: size, flipped: true) { rect in
            let colors: (down: NSColor, up: NSColor)
            switch icon {
            case .plain:
                colors = (.black, .black)
            case .tinted(let tints):
                // In the bar's appearance as it's drawn, like the readout (#672).
                let onBar = tints.onBar(dark: MenuBarTitle.isDark(NSAppearance.currentDrawing()))
                colors = (onBar.down, onBar.up)
            }
            let arrows = Self.arrows()
            let shift = AffineTransform(translationByX: 0, byY: (rect.height - Self.side) / 2)
            arrows.down.transform(using: shift)
            arrows.up.transform(using: shift)
            colors.down.setFill()
            arrows.down.fill()
            colors.up.setFill()
            arrows.up.fill()
            return true
        }
        // Never kept as a bitmap, so a tinted one is drawn in the bar's
        // appearance each time; a template one AppKit colors itself.
        image.cacheMode = .never
        image.isTemplate = self == .plain
        image.accessibilityDescription = "NetworkMonitor"
        return image
    }

    /// The speeds as the icon's tooltip: the readout's two lines on one, in
    /// the order **Speed on top** sets, without the spaces that keep the
    /// readout's width.
    public static func tooltip(_ readout: SpeedReadout) -> String {
        let lines = readout.uploadFirst ? [readout.up, readout.down] : [readout.down, readout.up]
        return lines.map { $0.split(separator: " ").joined(separator: " ") }.joined(separator: "   ")
    }
}
