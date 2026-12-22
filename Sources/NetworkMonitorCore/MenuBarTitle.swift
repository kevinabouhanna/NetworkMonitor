import AppKit

/// Builds the status item's title: two stacked lines in the chosen order.
///
/// Kept out of `AppDelegate` so the width-stability invariant can be measured in
/// the test suite: this is the one piece of the UI where a formatting mistake is
/// immediately visible as the whole menu bar twitching on every sample.
public enum MenuBarTitle {

    /// The menu bar is 22 pt tall, so the stacked pair must fit inside that.
    ///
    /// Measured two-line heights at natural leading: 8.0 pt → 20.0, 8.5 pt →
    /// 20.0, 9.0 pt → 22.0, 9.5 pt → 24.0. 8.5 pt is the largest size that
    /// leaves any margin. 9 pt measures as *exactly* 22 pt and the top line's
    /// ascenders were visibly clipped once the button's own insets applied.
    static let fontSize: CGFloat = 8.5

    /// Height budget for the status item, for the fit test.
    public static let menuBarHeight: CGFloat = 22

    /// Fully monospaced, deliberately not `monospacedDigitSystemFont`.
    ///
    /// The monospaced-*digit* variant fixes the width of digits only — letters
    /// and spaces keep their proportional advances, so "128 KB/s" and "0 B/s"
    /// render at different widths no matter how carefully the string is padded.
    /// A fully monospaced font makes equal character counts mean equal pixel
    /// widths, which is what the padding in `ByteFormat.menuBarRate` relies on.
    public static let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)

    /// Download line colour by default, `#51FF70`. Settings can change both
    /// (#45); see `MenuBarColors`.
    public static let downTint = NSColor(srgbRed: 0x51 / 255, green: 0xFF / 255,
                                         blue: 0x70 / 255, alpha: 1)
    /// Upload line colour by default, `#E5E5E5`.
    ///
    /// Fixed sRGB values as specified, so they do not adapt to appearance. Both
    /// are light and read well on a dark menu bar; on a light menu bar the upload
    /// line is close to the background, which is one reason to change it.
    public static let upTint = NSColor(srgbRed: 0xE5 / 255, green: 0xE5 / 255,
                                       blue: 0xE5 / 255, alpha: 1)

    public static func downLine(_ bytesPerSecond: Double, unit: SpeedUnit = .bytes) -> String {
        "↓ \(ByteFormat.menuBarRate(bytesPerSecond, unit: unit))"
    }

    public static func upLine(_ bytesPerSecond: Double, unit: SpeedUnit = .bytes) -> String {
        "↑ \(ByteFormat.menuBarRate(bytesPerSecond, unit: unit))"
    }

    /// Tints while a speed test has the menu bar, so its figures — a capacity
    /// rather than what is moving, in the same unit as the live rates — are
    /// never mistaken for them. Same family as the download green, shifted to cyan.
    /// The first of `MenuBarTints.testChoices`, used unless the live colours
    /// come too close to it.
    public static let testDownTint = NSColor(srgbRed: 0x64 / 255, green: 0xD2 / 255,
                                             blue: 0xFF / 255, alpha: 1)
    public static let testUpTint = NSColor(srgbRed: 0xB4 / 255, green: 0xE9 / 255,
                                           blue: 0xFF / 255, alpha: 1)

    /// The two lines joined, download first. Rates are always passed in bytes
    /// per second; `unit` is only how they are written.
    public static func string(down: Double, up: Double, unit: SpeedUnit = .bytes) -> String {
        "\(downLine(down, unit: unit))\n\(upLine(up, unit: unit))"
    }

    /// The two lines, each tinted separately.
    public static func attributed(down: Double, up: Double, unit: SpeedUnit = .bytes,
                                  tints: MenuBarTints = .live) -> NSAttributedString {
        attributed(downLine(down, unit: unit), tints.down, upLine(up, unit: unit), tints.up)
    }

    /// A speed test's two lines, in the chosen unit, at the live title's exact
    /// width.
    public static func speedTestAttributed(downBits: Double, upBits: Double, unit: SpeedUnit = .bits,
                                           tints: MenuBarTints = MenuBarTints.testChoices[0])
        -> NSAttributedString {
        attributed("↓ \(ByteFormat.menuBarSpeed(downBits, unit: unit))", tints.down,
                   "↑ \(ByteFormat.menuBarSpeed(upBits, unit: unit))", tints.up)
    }

    /// Draws each direction's text and colour together, whichever row it's in.
    public static func attributed(_ readout: SpeedReadout) -> NSAttributedString {
        if readout.uploadFirst {
            return attributed(readout.up, readout.tints.up, readout.down, readout.tints.down)
        }
        return attributed(readout.down, readout.tints.down, readout.up, readout.tints.up)
    }

    private static func attributed(_ top: String, _ topTint: NSColor,
                                   _ bottom: String, _ bottomTint: NSColor) -> NSAttributedString {
        let paragraph = MenuBarTitle.paragraphStyle()
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(
            string: top + "\n",
            attributes: [.font: font, .paragraphStyle: paragraph,
                         .foregroundColor: topTint]))
        result.append(NSAttributedString(
            string: bottom,
            attributes: [.font: font, .paragraphStyle: paragraph,
                         .foregroundColor: bottomTint]))
        return result
    }

    private static func paragraphStyle() -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        // Left, not right. Right alignment makes CoreText discard trailing
        // whitespace when it aligns, which defeats the unit-field padding: a
        // "0 B/s " row (one trailing space) rendered a full character further
        // right than a "128 KB/s" row. The status item sizes itself to the
        // title, so alignment buys nothing and only introduces that shift.
        paragraph.alignment = .left
        // Natural leading, deliberately not a forced min/maximumLineHeight.
        // Clamping the line height to less than the font's ascent+descent
        // compressed the box and clipped the top line's ascenders.
        paragraph.lineSpacing = 0
        return paragraph
    }

    /// The title drawn into an image, which is what the status item displays.
    ///
    /// `NSButton` lays a multi-line attributed title out using single-line
    /// baseline assumptions and drew the block above its own bounds, clipping the
    /// top line's ascenders — at every font size tried, including ones whose
    /// measured height fit inside 22 pt. Drawing into a correctly sized image
    /// and letting the button centre that image removes the guesswork entirely.
    ///
    /// `isTemplate = false` is what preserves the green; a template image would
    /// be recoloured to the monochrome menu bar tint.
    public static func image(down: Double, up: Double, unit: SpeedUnit = .bytes,
                             tints: MenuBarTints = .live) -> NSImage {
        image(SpeedReadout(down: downLine(down, unit: unit), up: upLine(up, unit: unit), tints: tints))
    }

    /// The speed test's title, drawn exactly as the live one is.
    public static func speedTestImage(downBits: Double, upBits: Double, unit: SpeedUnit,
                                      tints: MenuBarTints = MenuBarTints.testChoices[0]) -> NSImage {
        image(SpeedReadout(down: "↓ \(ByteFormat.menuBarSpeed(downBits, unit: unit))",
                           up: "↑ \(ByteFormat.menuBarSpeed(upBits, unit: unit))", tints: tints))
    }

    /// A readout, live or a speed test's, drawn as the status item shows it.
    ///
    /// Drawn when it's shown, in the colours for the bar behind it (#672): the
    /// menu bar is see-through, so a light wallpaper makes it light, and AppKit
    /// draws each status item in its bar's appearance. On a light bar the
    /// colours are darkened to read (`MenuBarTints.onBar`); when the wallpaper
    /// changes, the next draw follows it.
    public static func image(_ readout: SpeedReadout) -> NSImage {
        let measured = attributed(readout).size()
        let size = NSSize(width: ceil(measured.width), height: menuBarHeight)
        let image = NSImage(size: size, flipped: false) { rect in
            // In the bar's own colour (#956): drawn black, and macOS colours
            // the template as it does its own icons.
            let tints = readout.followsBar ? MenuBarTints(down: .black, up: .black)
                : readout.tints.onBar(dark: isDark(NSAppearance.currentDrawing()))
            let text = attributed(SpeedReadout(down: readout.down, up: readout.up, tints: tints,
                                               uploadFirst: readout.uploadFirst))
            // Flipped-text-in-unflipped-context: the rect's origin is
            // bottom-left and the string fills it downward from the top, so
            // centring the rect vertically centres the glyphs.
            let inset = (rect.height - measured.height) / 2
            text.draw(in: NSRect(x: 0, y: inset, width: rect.width, height: measured.height))
            return true
        }
        // Never kept as a bitmap, so each draw is in the bar's appearance then.
        image.cacheMode = .never
        image.isTemplate = readout.followsBar
        return image
    }

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Rendered width in points, for the width-stability test.
    public static func renderedWidth(down: Double, up: Double, unit: SpeedUnit = .bytes) -> Double {
        Double(attributed(down: down, up: up, unit: unit).size().width)
    }

    /// Rendered height in points, for the menu-bar-fit test.
    public static func renderedHeight(down: Double, up: Double) -> Double {
        Double(attributed(down: down, up: up).size().height)
    }
}

/// Says when the bar behind the readout has turned light or dark, so a new
/// picture is due (#719).
///
/// AppKit announces the button's `effectiveAppearance` far more often than it
/// changes: each time a new picture is set, it redraws the button's copy on
/// every menu bar and announces it again. Answering every announcement with a
/// new picture kept the app redrawing forever, a core busy all the time. The
/// picture is drawn when shown, in each bar's own appearance, so a new one is
/// only needed when the bar itself turns light or dark.
///
/// At most one a second, too: with two displays, one bar light and the other
/// dark, the announcements could take turns between them, and each would
/// pass. Spaced out, the worst is a picture a second, what a moving rate
/// costs anyway.
public struct BarShadeGate {
    public enum Decision: Equatable {
        /// Make a new picture now.
        case draw
        /// The bar is as it was for the last picture.
        case same
        /// It changed, but a picture was made less than a second ago: ask
        /// again after this many seconds.
        case wait(TimeInterval)
    }

    public static let minimumGap: TimeInterval = 1

    private var lastDark: Bool?
    private var lastDrawn: Date?

    public init() {}

    /// `.draw` the first time, then only when `appearance` is light where
    /// the last picture's was dark, or dark where it was light, and a second
    /// after the last.
    public mutating func decide(_ appearance: NSAppearance, now: Date = Date()) -> Decision {
        let dark = MenuBarTitle.isDark(appearance)
        guard dark != lastDark else { return .same }
        if let lastDrawn {
            let since = now.timeIntervalSince(lastDrawn)
            if since >= 0, since < Self.minimumGap { return .wait(Self.minimumGap - since) }
        }
        lastDark = dark
        lastDrawn = now
        return .draw
    }
}
