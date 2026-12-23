import AppKit
import Combine

/// The two colours the menu bar readout is drawn in, download over upload.
public struct MenuBarTints: Equatable {
    public let down: NSColor
    public let up: NSColor
    /// Down and up on a light bar, when they're chosen for it rather than
    /// darkened from these: a speed test's, kept clear of the live colours
    /// as they're drawn there (#672).
    public let onLight: [NSColor]?

    public init(down: NSColor, up: NSColor, onLight: [NSColor]? = nil) {
        self.down = down
        self.up = up
        self.onLight = onLight
    }

    /// The live rates' colours until someone changes them.
    public static let live = MenuBarTints(down: MenuBarTitle.downTint, up: MenuBarTitle.upTint)

    /// While Block Everything is on (#198): red, so it's never left on by
    /// mistake, whatever colours were chosen.
    public static let blockingEverything = MenuBarTints(
        down: NSColor(srgbRed: 1.0, green: 0.36, blue: 0.33, alpha: 1),
        up: NSColor(srgbRed: 1.0, green: 0.62, blue: 0.6, alpha: 1))

    /// What a speed test can use instead, in order of preference. Cyan first,
    /// the test's colour before the live colours could be changed, so nobody
    /// who keeps the defaults sees anything new. Each pair is a strong colour
    /// over a pale one of the same hue, as the live pair is.
    public static let testChoices = [
        MenuBarTints(down: MenuBarTitle.testDownTint, up: MenuBarTitle.testUpTint),
        MenuBarTints(down: MenuBarColors.color(hex: "#FF6FD8")!, up: MenuBarColors.color(hex: "#FFC2EF")!),
        MenuBarTints(down: MenuBarColors.color(hex: "#FFB340")!, up: MenuBarColors.color(hex: "#FFE0A8")!),
        MenuBarTints(down: MenuBarColors.color(hex: "#A78BFA")!, up: MenuBarColors.color(hex: "#DCD0FF")!),
    ]

    /// How far, in OKLab, each of a test's colours must be from both live ones.
    ///
    /// The download line is what the eye goes to, so its colour has to change
    /// plainly. The pale upload colours sit close together by design (the
    /// default light grey and pale cyan are 0.064 apart), so they only need to
    /// differ. With the defaults the test's cyan is 0.159 from the light grey.
    public static let clearDown = 0.15
    public static let clearUp = 0.05

    /// The tints a speed test uses while the live rates are drawn in `live`:
    /// the first choice that stays clear of both live colours (#45).
    ///
    /// Two live colours can't block every choice except in a narrow band of
    /// combinations, a few hundred of 133,225 tried. Then it's the choice that
    /// comes nearest, which still falls short by less than 0.005.
    public static func test(clearOf live: MenuBarTints) -> MenuBarTints {
        let dark = choice(clearOf: live, among: testChoices)
        // On a light bar every colour comes down to one lightness, which
        // brings them closer: the test's there are chosen again, clear of the
        // live colours as they're drawn there (#672).
        let light = choice(clearOf: live.onBar(dark: false), among: testChoices.map { $0.onBar(dark: false) })
        return MenuBarTints(down: dark.down, up: dark.up, onLight: [light.down, light.up])
    }

    static func choice(clearOf live: MenuBarTints, among choices: [MenuBarTints]) -> MenuBarTints {
        func margin(_ test: MenuBarTints) -> Double {
            let liveColors = [live.down, live.up]
            let down = liveColors.map { MenuBarColors.distance(test.down, $0) - clearDown }.min()!
            let up = liveColors.map { MenuBarColors.distance(test.up, $0) - clearUp }.min()!
            return min(down, up)
        }
        return choices.first { margin($0) >= 0 } ?? choices.max { margin($0) < margin($1) }!
    }

    /// The colours as drawn on a menu bar that's dark or light (#672). Every
    /// colour the readout takes is made for a dark bar, as it is by default:
    /// on a light one (a light wallpaper behind the see-through bar) each is
    /// darkened until it reads, keeping its hue. On a dark bar, unchanged.
    public func onBar(dark: Bool) -> MenuBarTints {
        guard !dark else { return self }
        if let onLight, onLight.count == 2 { return MenuBarTints(down: onLight[0], up: onLight[1]) }
        return MenuBarTints(down: MenuBarColors.readable(down, onDark: false, lightest: MenuBarColors.lightestOnLightBar),
                            up: MenuBarColors.readable(up, onDark: false, lightest: MenuBarColors.lightestOnLightBar))
    }
}

/// The menu bar's speed colours and row order, chosen in Settings,
/// and the tints a speed test uses in place of the live colours (#45).
///
/// A test takes the menu bar over at the same width, so colour is the only thing
/// that says the figures are a test's: a capacity, not what is moving now. Its
/// tints follow the live colours so the two never look alike; see
/// `MenuBarTints.test(clearOf:)`.
///
/// A colour is saved only while it differs from the default, so a future
/// default reaches everyone who never picked one.
public final class MenuBarColors: ObservableObject {

    @Published public var download: NSColor {
        didSet { colorsDidChange(download, key: Keys.download, default: MenuBarTints.live.down) }
    }
    @Published public var upload: NSColor {
        didSet { colorsDidChange(upload, key: Keys.upload, default: MenuBarTints.live.up) }
    }
    /// Whether the upload rate is drawn above the download rate in the menu bar.
    @Published public var uploadFirst: Bool {
        didSet {
            guard uploadFirst != oldValue else { return }
            if uploadFirst {
                defaults.set(true, forKey: Keys.uploadFirst)
            } else {
                defaults.removeObject(forKey: Keys.uploadFirst)
            }
            didChange?()
        }
    }
    /// The menu bar's speeds in its own colour, as macOS draws its icons
    /// (#956): readable on any bar, light or dark, whatever the wallpaper.
    /// The default; the colours below are then for the Dock icon and Live.
    /// Off for anyone who picked colours of their own before it came.
    @Published public var followsBar: Bool {
        didSet {
            guard followsBar != oldValue else { return }
            // Saved either way: its default depends on colours picked before.
            defaults.set(followsBar, forKey: Keys.followsBar)
            // With a colour picked, the colour's change redraws, once.
            if !pickingColor { didChange?() }
        }
    }

    /// What a speed test is drawn in for the current live colours.
    @Published public private(set) var test: MenuBarTints

    /// Data used's color in the menu bar (#1009), or nil for the menu bar's
    /// own, as macOS draws its icons (#956): the default. Kevin, 23 Dec
    /// 2026: "I should be able to change the color of data too, just like
    /// live speed". Saved only while one is picked.
    @Published public var data: NSColor? {
        didSet {
            guard data.map(Self.hex) != oldValue.map(Self.hex) else { return }
            if let data { defaults.set(Self.hex(data), forKey: Keys.data) } else { defaults.removeObject(forKey: Keys.data) }
        }
    }

    /// The colors Data used can take besides the menu bar's own: each
    /// pair's first color, under its name.
    public static var dataPresets: [(id: String, name: String, color: NSColor)] {
        presets.map { ($0.id, $0.name, $0.tints.down) }
    }

    /// A figure part's color in the menu bar, or nil for the bar's own.
    public func color(of part: MenuBarPart) -> NSColor? {
        part == .data ? data : nil
    }

    /// The ready-made color Data used is in, or nil for the menu bar's own
    /// or a color of one's own.
    public var dataPreset: String? {
        guard let data else { return nil }
        return Self.dataPresets.first { Self.hex($0.color) == Self.hex(data) }?.id
    }

    /// Called whenever the menu bar should be redrawn.
    public var didChange: (() -> Void)?

    public var live: MenuBarTints { MenuBarTints(down: download, up: upload) }

    public var isDefault: Bool { live.hex == MenuBarTints.live.hex }

    private let defaults: UserDefaults

    private enum Keys {
        static let download = "menuBarDownloadColor"
        static let upload = "menuBarUploadColor"
        static let uploadFirst = "menuBarUploadFirst"
        static let followsBar = "menuBarFollowsBar"
        static let data = "menuBarDataColor"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let download = defaults.string(forKey: Keys.download).flatMap(Self.color(hex:))
            ?? MenuBarTints.live.down
        let upload = defaults.string(forKey: Keys.upload).flatMap(Self.color(hex:))
            ?? MenuBarTints.live.up
        self.download = download
        self.upload = upload
        uploadFirst = defaults.bool(forKey: Keys.uploadFirst)
        // Colours of one's own, picked before #956, keep showing in the bar.
        let picked = defaults.string(forKey: Keys.download) != nil || defaults.string(forKey: Keys.upload) != nil
        followsBar = defaults.object(forKey: Keys.followsBar) as? Bool ?? !picked
        test = MenuBarTints.test(clearOf: MenuBarTints(down: download, up: upload))
        data = defaults.string(forKey: Keys.data).flatMap(Self.color(hex:))
    }

    public func reset() {
        download = MenuBarTints.live.down
        upload = MenuBarTints.live.up
    }

    // MARK: Ready-made pairs (#688)

    /// A pair of speed colors ready to pick: each reads on a dark menu bar as
    /// it is, and on a light one darkened as every color is there (#672).
    public struct Preset: Identifiable, Equatable {
        public let id: String
        public let name: String
        public let tints: MenuBarTints
    }

    /// Green first, the default; then the others around the wheel. None
    /// near Block Everything's red, which must always stand out (#198).
    /// The names are looked up each time, as the app's language can change.
    public static var presets: [Preset] {
        let names = [L("Green"), L("Teal"), L("Blue"), L("Gold"), L("Pink"), L("Violet")]
        return zip(presetTints, names).map { Preset(id: $0.0.id, name: $0.1, tints: $0.0.tints) }
    }

    private static let presetTints: [(id: String, tints: MenuBarTints)] = {
        func pair(_ down: String, _ up: String) -> MenuBarTints {
            MenuBarTints(down: color(hex: down)!, up: color(hex: up)!)
        }
        return [("green", .live), ("teal", pair("#3FE6C8", "#C9F4EC")), ("blue", pair("#6FB1FF", "#D4E6FF")),
                ("gold", pair("#FFD84D", "#FFF0BF")), ("pink", pair("#FF7AD1", "#FFD6F1")),
                ("violet", pair("#A78BFA", "#DCD0FF"))]
    }()

    /// The pair the colors are now, or nil for colors of one's own.
    public var preset: Preset? {
        guard let index = Self.presetTints.firstIndex(where: { $0.tints.hex == live.hex }) else { return nil }
        return Self.presets[index]
    }

    /// `menuBarToo` while Settings offers Menu bar beside the pairs (#968):
    /// then a pair picked is the menu bar's colour too.
    public func choose(_ preset: Preset, menuBarToo: Bool = false) {
        if menuBarToo { stopFollowingBar() }
        settingBoth = true
        download = preset.tints.down
        upload = preset.tints.up
        settingBoth = false
        save(download, key: Keys.download, default: MenuBarTints.live.down)
        save(upload, key: Keys.upload, default: MenuBarTints.live.up)
        let test = MenuBarTints.test(clearOf: live)
        if test != self.test { self.test = test }
        didChange?()
    }

    private func colorsDidChange(_ color: NSColor, key: String, default: NSColor) {
        // Choosing a pair sets both, then tells once (#688).
        guard !settingBoth else { return }
        save(color, key: key, default: `default`)
        let test = MenuBarTints.test(clearOf: live)
        if test != self.test { self.test = test }
        didChange?()
    }

    private var settingBoth = false
    private var pickingColor = false

    /// A colour picked in Settings is the menu bar's too (#968), redrawn
    /// with the colour, once.
    public func stopFollowingBar() {
        pickingColor = true
        followsBar = false
        pickingColor = false
    }

    private func save(_ color: NSColor, key: String, default: NSColor) {
        if Self.hex(color) == Self.hex(`default`) {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(Self.hex(color), forKey: key)
        }
    }

    // MARK: Colour values

    /// `#RRGGBB` in sRGB, which is how a colour is saved. A colour from the
    /// colour panel can be in any colour space; it is converted, and clamped.
    public static func hex(_ color: NSColor) -> String {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(srgb.redComponent),
                      byte(srgb.greenComponent), byte(srgb.blueComponent))
    }

    public static func color(hex: String) -> NSColor? {
        guard hex.count == 7, hex.hasPrefix("#"),
              let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                       green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// A colour as it is saved and drawn: sRGB, eight bits a channel, opaque.
    public static func normalized(_ color: NSColor) -> NSColor {
        Self.color(hex: hex(color))!
    }

    /// How different two colours look: the straight-line distance in OKLab,
    /// where equal distances look about equally different. 0.02 is about the
    /// smallest difference anyone notices; black to white is 1.
    public static func distance(_ a: NSColor, _ b: NSColor) -> Double {
        let (l1, a1, b1) = oklab(a), (l2, a2, b2) = oklab(b)
        return ((l1 - l2) * (l1 - l2) + (a1 - a2) * (a1 - a2) + (b1 - b2) * (b1 - b2)).squareRoot()
    }

    /// The darkest a colour is drawn on dark, and the lightest on light, in
    /// OKLab lightness.
    static let darkestOnDark = 0.72
    public static let lightestOnLight = 0.5
    /// Darker on a light menu bar than on the Dock (#672): the bar is
    /// see-through, so over a mid-grey wallpaper macOS can make it a light
    /// bar that's only mid-grey, and 0.4 still reads there at 3 : 1.
    public static let lightestOnLightBar = 0.4

    /// `color` made to read on a dark or a light background, keeping its hue:
    /// the Dock icon follows light and dark (#523), while the speed colors
    /// are made for the menu bar, usually dark. Only its lightness changes,
    /// and only as far as it must, so the default green and grey are drawn
    /// as chosen on dark, and as a deep green and a dark grey on light. Its
    /// colourfulness gives way where the lightness has no room for it.
    public static func readable(_ color: NSColor, onDark: Bool, lightest: Double = lightestOnLight) -> NSColor {
        let (l, a, b) = oklab(color)
        let lightness = onDark ? max(l, darkestOnDark) : min(l, lightest)
        guard lightness != l else { return color }
        var chroma = 1.0
        while chroma > 0 {
            if let rgb = srgb(lightness, a * chroma, b * chroma) {
                return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
            }
            chroma -= 0.02
        }
        let grey = srgb(lightness, 0, 0) ?? (lightness, lightness, lightness)
        return NSColor(srgbRed: grey.0, green: grey.1, blue: grey.2, alpha: 1)
    }

    /// OKLab back to sRGB, or nil if it's outside what sRGB can show.
    private static func srgb(_ l: Double, _ a: Double, _ b: Double) -> (CGFloat, CGFloat, CGFloat)? {
        let l3 = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m3 = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s3 = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        let linear = [4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
                      -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
                      -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3]
        guard linear.allSatisfy({ $0 >= -0.0001 && $0 <= 1.0001 }) else { return nil }
        let encoded = linear.map { value -> CGFloat in
            let c = min(max(value, 0), 1)
            return CGFloat(c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055)
        }
        return (encoded[0], encoded[1], encoded[2])
    }

    /// Björn Ottosson's sRGB to OKLab conversion.
    public static func oklab(_ color: NSColor) -> (Double, Double, Double) {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        func linear(_ c: CGFloat) -> Double {
            let c = Double(min(max(c, 0), 1))
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear(srgb.redComponent), g = linear(srgb.greenComponent), b = linear(srgb.blueComponent)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }
}

private extension MenuBarTints {
    var hex: [String] { [MenuBarColors.hex(down), MenuBarColors.hex(up)] }
}
