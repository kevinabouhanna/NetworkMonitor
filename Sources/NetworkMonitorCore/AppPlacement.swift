import AppKit
import Combine

/// Where NetworkMonitor shows (#69): **Settings › General › Show NetworkMonitor
/// in**. Never neither, as Kevin asked: with no status item and no Dock icon
/// there'd be no way back to the app.
public enum AppPlacement: String, CaseIterable, Identifiable {
    /// The readout in the menu bar, and a Dock icon only while a window is
    /// open. The default, and how the app always was.
    case menuBar
    /// Nothing in the menu bar: a Dock icon all the time, showing the live
    /// speeds or the app's icon, as `DockIcon` says (#523).
    case dock
    /// The readout in the menu bar, and a Dock icon all the time, showing the
    /// app's icon or the live speeds (#523).
    case both

    public var id: String { rawValue }

    /// The status item, with its readout, popover and right-click menu.
    public var showsMenuBar: Bool { self != .dock }
    /// A Dock icon all the time, not only while a window is open.
    public var showsDock: Bool { self != .menuBar }
    /// The live speeds on the Dock icon: when there's a Dock icon all the
    /// time and it's to show them (#523).
    public func drawsSpeedsOnDock(_ icon: DockIcon) -> Bool { showsDock && icon == .speeds }

    /// What the Dock icon shows until it's chosen: the speeds in Dock mode,
    /// where they're nowhere else, and the app's icon in Both, as it was
    /// before there was a choice (#523).
    public var defaultDockIcon: DockIcon { self == .dock ? .speeds : .appIcon }

    public var label: String {
        switch self {
        case .menuBar: return L("Menu bar")
        case .dock:    return L("Dock")
        case .both:    return L("Both")
        }
    }
}

/// What the Dock icon shows in Dock and Both modes (#523): **Settings ›
/// General › Dock icon**, a choice that's there only while one of them is
/// chosen. Each mode keeps its own.
public enum DockIcon: String, CaseIterable, Identifiable {
    /// The whole icon is what matters most to you (#938, #956): the live
    /// speeds, as it always was, or Data used, ad blocking's state, or the
    /// network you're on (`DockShows`). Dock mode's default. Its stored name
    /// is still "speeds", what it was called before.
    case speeds
    /// The app's own icon, with no speeds. Both mode's default.
    case appIcon

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .speeds:  return L("What matters most")
        case .appIcon: return L("App icon")
        }
    }
}

/// What the Dock icon shows when it shows what matters most (#956): one
/// thing, as the Dock has room for one. Connections isn't one: a count of
/// them is nothing anyone acts on (Kevin, 22 Dec 2026).
public enum DockShows: String, CaseIterable, Identifiable {
    case live, data, ads, network

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .live:    return L("Live speed")
        case .data:    return L("Data used")
        case .ads:     return L("Ad blocking")
        case .network: return L("Network")
        }
    }

    /// The menu bar part whose figure it draws, where there's one.
    public var part: MenuBarPart? {
        switch self {
        case .live:    return .live
        case .data:    return .data
        case .ads:     return .ads
        case .network: return nil
        }
    }
}

/// The Dock icon's one choice, as Settings offers it (#956): what matters
/// most to you, or the app's own icon.
public enum DockChoice: Hashable, CaseIterable, Identifiable {
    case shows(DockShows)
    case appIcon

    public static var allCases: [DockChoice] { DockShows.allCases.map(DockChoice.shows) + [.appIcon] }

    public var id: String {
        switch self {
        case .shows(let shows): return shows.rawValue
        case .appIcon:          return "appIcon"
        }
    }

    public var label: String {
        switch self {
        case .shows(let shows): return shows.title
        case .appIcon:          return L("App icon")
        }
    }
}

extension AppPlacementSetting {
    /// The Dock icon's choice, for the mode the app is in.
    public var dockChoice: DockChoice {
        get { dockIcon == .appIcon ? .appIcon : .shows(dockShown) }
        set {
            switch newValue {
            case .appIcon:
                dockIcon = .appIcon
            case .shows(let shows):
                dockShows = shows
                dockIcon = .speeds
            }
        }
    }

    /// What's offered for the Dock icon, and the menu bar: not a feature
    /// that's off (#1045).
    var dockChoices: [DockChoice] {
        DockChoice.allCases.filter { choice in
            if case .shows(let shows) = choice { return features.isOn(shows.feature) }
            return true
        }
    }
    var partChoices: [MenuBarPart] { MenuBarPart.allCases.filter { features.isOn($0.feature) } }
}

/// What the menu bar item shows, in Menu bar and Both modes (#904):
/// **Settings › General › Menu bar**, there only while one of them is chosen.
/// One choice for both modes, since it's the same item.
///
/// Since #923 it's what **Live speed**, the menu bar's first part, shows:
/// both speeds, one of them, or the icon.
public enum MenuBarShows: String, CaseIterable, Identifiable {
    /// The live speeds, two lines. The default, and how the item always was.
    case speeds
    /// The download speed alone, on one line, a little larger (#923).
    case download
    /// The upload speed alone, likewise.
    case upload
    /// NetworkMonitor's icon alone: its two arrows, in one color that follows
    /// the bar like the icons beside it. A speed test and Block Everything
    /// still color it (`MenuBarIcon`), and the speeds are its tooltip and
    /// what VoiceOver reads.
    case icon

    public var id: String { rawValue }

    /// On Settings' switch, under Live speed.
    public var label: String {
        switch self {
        case .speeds:   return L("Both speeds")
        case .download: return L("Download")
        case .upload:   return L("Upload")
        case .icon:     return L("Icon")
        }
    }

    /// In Live speed's right-click menu.
    public var menuTitle: String {
        switch self {
        case .speeds:   return L("Download and Upload")
        case .download: return L("Download Only")
        case .upload:   return L("Upload Only")
        case .icon:     return L("App Icon")
        }
    }

    /// Under Live speed's name in Settings.
    public var phrase: String {
        switch self {
        case .speeds:   return L("Download and upload")
        case .download: return L("Download only")
        case .upload:   return L("Upload only")
        case .icon:     return L("The app's icon, with the speeds on hover")
        }
    }

    /// Whether the menu bar draws a speed: both, or one.
    public var drawsSpeeds: Bool { self != .icon }
}

/// How the Dock icon looks while it shows the speeds (#807): **Settings ›
/// General › Appearance**, there only while **Dock icon** is **Speeds**. One
/// choice for Dock and Both: it's how the icon looks, not what it shows.
public enum DockAppearance: String, CaseIterable, Identifiable {
    /// Follows the Mac's appearance, and changes when it does. The default,
    /// and how the icon always was.
    case system
    /// Light whatever the Mac is set to.
    case light
    /// Dark whatever the Mac is set to.
    case dark

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: return L("System")
        case .light:  return L("Light")
        case .dark:   return L("Dark")
        }
    }

    /// The appearance the icon's view is given: none with System, which
    /// `DockSpeedView` resolves from the app's own appearance, since the
    /// Dock tile's view has no window to inherit the Mac's through (#860).
    public var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }
}

/// The choice, kept in the app's defaults. A launch argument
/// (`-showIn dock`) overrides it for one run, without saving anything, for a
/// check of a development build.
public final class AppPlacementSetting: ObservableObject {
    public static let key = "showIn"
    public static let shared = AppPlacementSetting()

    private let defaults: UserDefaults
    /// Which features are on (#1045): a part or a Dock figure whose feature
    /// is off isn't shown, and is still chosen when it's back.
    let features: FeatureSwitches
    private var featuresObserver: AnyCancellable?

    /// Takes effect at once: `AppDelegate` follows it.
    @Published public var placement: AppPlacement {
        didSet {
            guard placement != oldValue else { return }
            // Saved only while it differs from the default, as the colours
            // are, so a future default reaches everyone who never chose.
            if placement == .menuBar {
                defaults.removeObject(forKey: Self.key)
            } else {
                defaults.set(placement.rawValue, forKey: Self.key)
            }
        }
    }

    /// Where each mode's Dock icon choice is kept.
    public static func dockIconKey(_ placement: AppPlacement) -> String {
        placement == .both ? "dockIconInBoth" : "dockIcon"
    }

    /// What the Dock icon shows in Dock mode, and in Both (#523). Each mode
    /// keeps its own, so choosing in one never changes the other. Saved only
    /// while it differs from that mode's default.
    @Published public var dockIconInDock: DockIcon {
        didSet { save(dockIconInDock, for: .dock) }
    }
    @Published public var dockIconInBoth: DockIcon {
        didSet { save(dockIconInBoth, for: .both) }
    }

    /// What the Dock icon shows in the chosen mode: the choice Settings
    /// shows and changes. In Menu bar mode, the app's icon.
    public var dockIcon: DockIcon {
        get { Self.dockIcon(for: placement, inDock: dockIconInDock, inBoth: dockIconInBoth) }
        set {
            switch placement {
            case .dock:    dockIconInDock = newValue
            case .both:    dockIconInBoth = newValue
            case .menuBar: break
            }
        }
    }

    public static func dockIcon(for placement: AppPlacement, inDock: DockIcon, inBoth: DockIcon) -> DockIcon {
        switch placement {
        case .dock:    return inDock
        case .both:    return inBoth
        case .menuBar: return .appIcon
        }
    }

    public static let menuBarShowsKey = "menuBarShows"

    /// What the menu bar item shows (#904), in Menu bar and Both alike.
    /// Saved only while it differs from Speeds, the default.
    @Published public var menuBarShows: MenuBarShows {
        didSet {
            guard menuBarShows != oldValue else { return }
            if menuBarShows == .speeds {
                defaults.removeObject(forKey: Self.menuBarShowsKey)
            } else {
                defaults.set(menuBarShows.rawValue, forKey: Self.menuBarShowsKey)
            }
        }
    }

    // MARK: What the Dock icon shows (#956)

    public static let dockShowsKey = "dockShows"
    /// Where What matters most kept its order before #956: its first is
    /// what the Dock icon showed, and is kept.
    static let oldPriorityKey = "menuBarPriority"

    /// What the Dock icon shows with Dock icon: What matters most, one thing,
    /// as the Dock has room for one (#956). Live speed until it's chosen.
    @Published public var dockShows: DockShows {
        didSet {
            guard dockShows != oldValue else { return }
            // The old order's first is read once, as the start: a choice
            // made since wins, Live speed included.
            defaults.removeObject(forKey: Self.oldPriorityKey)
            if dockShows == .live {
                defaults.removeObject(forKey: Self.dockShowsKey)
            } else {
                defaults.set(dockShows.rawValue, forKey: Self.dockShowsKey)
            }
        }
    }

    /// A figure on the Dock icon: there's a Dock icon all the time and it's
    /// to show what matters most (#523, #938, #956).
    public var drawsOnDock: Bool { placement.drawsSpeedsOnDock(dockIcon) }

    /// The speeds in the menu bar: there's a menu bar item, Live speed is one
    /// of its parts (#923), and it's to show them (#904), both or one.
    public var drawsSpeedsInMenuBar: Bool {
        placement.showsMenuBar && partsShown.contains(.live) && menuBarShows.drawsSpeeds
    }

    /// Both speeds somewhere, in the menu bar or on the Dock icon: where
    /// **Speed on top** has something to put on top (#772, #904).
    public var showsSpeeds: Bool {
        (drawsSpeedsInMenuBar && menuBarShows == .speeds) || drawsSpeedsOnDock
    }

    // MARK: The menu bar's parts (#923)

    public static let partsKey = "menuBarParts"
    public static let dataCountKey = "menuBarDataCount"
    public static let dataNetworksKey = "menuBarDataNetworks"

    /// The parts the menu bar shows, each its own item (#923). Live speed
    /// alone to begin with, so nobody's menu bar changes with the update.
    /// With none, the app's icon stays: there's always a way to the app.
    /// Saved only while it differs from that.
    @Published public var parts: Set<MenuBarPart> {
        didSet {
            guard parts != oldValue else { return }
            if parts == MenuBarPart.defaults {
                defaults.removeObject(forKey: Self.partsKey)
            } else {
                defaults.set(MenuBarPart.allCases.filter(parts.contains).map(\.rawValue), forKey: Self.partsKey)
            }
        }
    }

    /// The parts chosen whose features are on (#1045).
    public var partsShown: Set<MenuBarPart> { parts.filter { features.isOn($0.feature) } }

    /// What the Dock icon shows: what's chosen, or Live speed while its
    /// feature is off (#1045).
    public var dockShown: DockShows { features.isOn(dockShows.feature) ? dockShows : .live }

    /// Shows or hides one part, from Settings or its own menu's Hide.
    public func setPart(_ part: MenuBarPart, shown: Bool) {
        if shown { parts.insert(part) } else { parts.remove(part) }
    }

    /// What Data used counts, and on which networks.
    @Published public var dataCount: MenuBarDataCount {
        didSet { save(dataCount, .today, Self.dataCountKey) }
    }
    @Published public var dataNetworks: MenuBarNetworks {
        didSet { save(dataNetworks, .all, Self.dataNetworksKey) }
    }
    /// The parts with an item of their own in the menu bar. None while the
    /// app shows only in the Dock; Live speed's item, as the app's icon,
    /// while every part is off. Where each sits is macOS's: ⌘-drag (#956).
    public var itemsShown: [MenuBarPart] { Self.itemsShown(placement, parts: partsShown) }

    /// The same for a placement being switched to: `@Published` sends before
    /// the property changes, so an observer passes the new one.
    public static func itemsShown(_ placement: AppPlacement, parts: Set<MenuBarPart>) -> [MenuBarPart] {
        guard placement.showsMenuBar else { return [] }
        let shown = MenuBarPart.allCases.filter(parts.contains)
        return shown.isEmpty ? [.live] : shown
    }

    /// Live speed's item shows the app's icon: chosen, or every part is off.
    public var liveShowsIcon: Bool { Self.liveShowsIcon(menuBarShows, parts: partsShown) }

    public static func liveShowsIcon(_ shows: MenuBarShows, parts: Set<MenuBarPart>) -> Bool {
        shows == .icon || !parts.contains(.live)
    }

    private func save<Value: RawRepresentable & Equatable>(_ value: Value, _ standard: Value, _ key: String)
        where Value.RawValue == String {
        if value == standard {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(value.rawValue, forKey: key)
        }
    }

    public static let dockAppearanceKey = "dockAppearance"

    /// How the Dock icon looks while it shows the speeds (#807), in Dock and
    /// Both alike. Saved only while it differs from System, the default.
    @Published public var dockAppearance: DockAppearance {
        didSet {
            guard dockAppearance != oldValue else { return }
            if dockAppearance == .system {
                defaults.removeObject(forKey: Self.dockAppearanceKey)
            } else {
                defaults.set(dockAppearance.rawValue, forKey: Self.dockAppearanceKey)
            }
        }
    }

    /// The speeds on the Dock icon, as the choices make it: a figure there,
    /// and it's Live speed (#938, #956).
    public var drawsSpeedsOnDock: Bool { drawsOnDock && dockShown == .live }

    public init(defaults: UserDefaults = .standard, features: FeatureSwitches = .shared) {
        self.defaults = defaults
        self.features = features
        placement = defaults.string(forKey: Self.key).flatMap(AppPlacement.init) ?? .menuBar
        func stored(_ mode: AppPlacement) -> DockIcon {
            defaults.string(forKey: Self.dockIconKey(mode)).flatMap(DockIcon.init) ?? mode.defaultDockIcon
        }
        dockIconInDock = stored(.dock)
        dockIconInBoth = stored(.both)
        dockAppearance = defaults.string(forKey: Self.dockAppearanceKey).flatMap(DockAppearance.init) ?? .system
        menuBarShows = defaults.string(forKey: Self.menuBarShowsKey).flatMap(MenuBarShows.init) ?? .speeds
        parts = (defaults.stringArray(forKey: Self.partsKey)).map { Set($0.compactMap(MenuBarPart.init)) }
            ?? MenuBarPart.defaults
        dataCount = defaults.string(forKey: Self.dataCountKey).flatMap(MenuBarDataCount.init) ?? .today
        dataNetworks = defaults.string(forKey: Self.dataNetworksKey).flatMap(MenuBarNetworks.init) ?? .all
        dockShows = defaults.string(forKey: Self.dockShowsKey).flatMap(DockShows.init)
            ?? defaults.stringArray(forKey: Self.oldPriorityKey)?.first.flatMap(DockShows.init) ?? .live
        featuresObserver = features.$off.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }
    }

    private func save(_ icon: DockIcon, for mode: AppPlacement) {
        if icon == mode.defaultDockIcon {
            defaults.removeObject(forKey: Self.dockIconKey(mode))
        } else {
            defaults.set(icon.rawValue, forKey: Self.dockIconKey(mode))
        }
    }
}

/// The readout's two lines and their colours: what the menu bar draws, and the
/// Dock icon when it shows the speeds (#69, #523).
public struct SpeedReadout: Equatable {
    public let down: String
    public let up: String
    public let tints: MenuBarTints
    /// Upload on the upper line: **Speed on top** (#772), in the menu bar
    /// and on the Dock icon.
    public let uploadFirst: Bool
    /// Drawn in the menu bar's own colour, as macOS draws its icons, so it
    /// reads on any bar (#956); the tints are for the Dock and Live then.
    public let followsBar: Bool

    public init(down: String, up: String, tints: MenuBarTints, uploadFirst: Bool = false, followsBar: Bool = false) {
        self.down = down
        self.up = up
        self.tints = tints
        self.uploadFirst = uploadFirst
        self.followsBar = followsBar
    }
}


/// The Dock icon with **Dock icon: Speeds**, in Dock or Both mode (#523): the whole
/// icon is the readout, drawn like the app's own icon: its squircle and
/// lighting, near black in dark mode and near white in light, following the
/// Mac's appearance or kept light or dark by **Appearance** (#807). Each speed is an arrow like the icon's and its figure,
/// as large as fits, with its unit under it.
///
/// The Dock gets one 256 px picture of the tile (128 pt at 2x, however it's
/// given) and shrinks it to its own size, 116 px for a 58 pt Dock: measured
/// with `NSDockTile` and `applicationIconImage` alike, so nothing drawn here
/// can match the Dock's pixels. What keeps it sharp is size and weight: three
/// significant figures, which the Dock has room to show twice as tall as the
/// readout's five, in SF Pro Rounded bold, and every edge on a whole pixel of
/// the picture.
///
/// The Dock draws a tile's content view only when told to
/// (`NSDockTile.display()`), so this costs nothing between readings; see
/// `AppDelegate.drawDockReadout()` for how often that is.
public final class DockSpeedView: NSView {
    public var readout: SpeedReadout? {
        didSet { if readout != oldValue { needsDisplay = true } }
    }

    /// The first of What matters most when it isn't Live speed (#938): a
    /// figure, or ad blocking's state, drawn instead of the speeds.
    public var figure: DockFigure? {
        didSet { if figure != oldValue { needsDisplay = true } }
    }

    /// The app icon's grid, on a 1,024 canvas: an 824 squircle with a 100
    /// margin all round (Scripts/make-icon.swift draws the icon on it).
    static let iconInset: CGFloat = 100 / 1024
    /// Space between the figures and the squircle's sides and top and
    /// bottom, as fractions of the tile.
    static let padding = NSSize(width: 0.065, height: 0.075)
    /// A unit's size, as a fraction of its figure's.
    static let unitScale: CGFloat = 0.5
    /// The widest figure there is, so the size and the right edge stay put
    /// whatever the figures: three significant figures and a point.
    static let template = "88.8"
    /// An arrow's width, and the gaps, as fractions of the figures' cap height.
    static let arrowWidth: CGFloat = 0.62
    static let arrowGap: CGFloat = 0.32
    static let unitGap: CGFloat = 0.28
    static let rowGap: CGFloat = 0.36

    public override init(frame: NSRect) {
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// The Mac's appearance, for System: the app's, read from the app
    /// itself. The Dock tile's view has no window, so what it inherits is
    /// light whatever the Mac is set to (#860).
    public var systemAppearance: () -> NSAppearance = { NSApplication.shared.effectiveAppearance }

    /// Whether to draw for dark: the view's own appearance, set by
    /// **Appearance** to Light or Dark (#807), or with System the app's,
    /// which follows the Mac's.
    public var isDark: Bool { drawnAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    /// The appearance it's drawn in, colours resolved by it too.
    private var drawnAppearance: NSAppearance {
        dockAppearance == .system ? systemAppearance() : effectiveAppearance
    }

    /// **Appearance** (#807): the icon kept light or dark, or following the
    /// Mac. Marked to be drawn again with the figures it has, even when
    /// they're unchanged (both speeds zero), so the Dock shows it at once.
    public var dockAppearance: DockAppearance = .system {
        didSet {
            appearance = dockAppearance.appearance
            needsDisplay = true
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        drawnAppearance.performAsCurrentDrawingAppearance { drawIcon() }
    }

    private func drawIcon() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let dark = isDark
        let body = Self.squareRect(in: bounds)
        let shape = Self.squircle(in: body)

        // The icon's lighting: a slight lift from bottom to top.
        context.saveGState()
        context.addPath(shape)
        context.clip()
        let (top, bottom) = Self.background(dark: dark)
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                     colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: body.maxY),
                                       end: CGPoint(x: 0, y: body.minY), options: [])
        }
        context.restoreGState()
        // On light, a hairline keeps its edge against a light Dock.
        if !dark {
            context.saveGState()
            context.addPath(shape)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.14).cgColor)
            context.setLineWidth(bounds.width / 256)
            context.strokePath()
            context.restoreGState()
        }

        if let figure {
            let box = Self.squareRect(in: bounds).insetBy(dx: bounds.width * Self.padding.width,
                                                          dy: bounds.height * Self.padding.height)
            figure.draw(in: box, dark: dark, context: context)
            return
        }
        guard let readout else { return }
        // Pixels per point in the picture being drawn, for whole-pixel edges.
        let scale = context.userSpaceToDeviceSpaceTransform.a
        let layout = Self.layout(for: readout, in: bounds, pixelsPerPoint: scale)
        // A speed test's colours chosen for light, when on light (#672).
        let given = dark ? readout.tints : MenuBarTints(down: readout.tints.onLight?.first ?? readout.tints.down,
                                                        up: readout.tints.onLight?.last ?? readout.tints.up)
        for line in layout.lines {
            let tint = MenuBarColors.readable(line.isDownload ? given.down : given.up, onDark: dark)
            context.setFillColor(tint.cgColor)
            context.addPath(Self.arrow(in: line.arrowFrame, pointingDown: line.isDownload))
            context.fillPath()
            NSAttributedString(string: line.figure, attributes: [.font: layout.figureFont, .foregroundColor: tint])
                .draw(at: NSPoint(x: line.figureFrame.minX, y: line.figureFrame.minY + layout.figureFont.descender))
            NSAttributedString(string: line.unit, attributes: [.font: layout.unitFont, .foregroundColor: tint])
                .draw(at: NSPoint(x: line.unitFrame.minX, y: line.unitFrame.minY + layout.unitFont.descender))
        }
    }

    /// The squircle's colours, top and bottom: the app icon's near black in
    /// dark, and near white in light.
    public static func background(dark: Bool) -> (top: NSColor, bottom: NSColor) {
        dark ? (NSColor(srgbRed: 0.19, green: 0.19, blue: 0.20, alpha: 1),
                NSColor(srgbRed: 0.09, green: 0.09, blue: 0.10, alpha: 1))
             : (NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                NSColor(srgbRed: 0.90, green: 0.90, blue: 0.91, alpha: 1))
    }

    /// Where the icon's squircle goes on a tile of `bounds`.
    public static func squareRect(in bounds: NSRect) -> NSRect {
        bounds.insetBy(dx: bounds.width * iconInset, dy: bounds.height * iconInset)
    }

    /// Apple's icon shape, as the app icon draws it: a superellipse that
    /// matches the 185 radius on an 824 body.
    static func squircle(in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        let exponent: CGFloat = 2 / 6.2
        for step in 0...360 {
            let t = CGFloat(step) / 360 * 2 * .pi
            let c = cos(t), s = sin(t)
            let point = CGPoint(x: rect.midX + rect.width / 2 * (c < 0 ? -1 : 1) * pow(abs(c), exponent),
                                y: rect.midY + rect.height / 2 * (s < 0 ? -1 : 1) * pow(abs(s), exponent))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    /// The app icon's blunt arrow: a stem on a full-width head.
    static func arrow(in rect: CGRect, pointingDown: Bool) -> CGPath {
        let head = rect.height * 0.5
        let stem = rect.width * 0.42
        let path = CGMutablePath()
        if pointingDown {
            path.addRect(CGRect(x: rect.midX - stem / 2, y: rect.minY + head * 0.98,
                                width: stem, height: rect.height - head * 0.98))
            path.addLines(between: [CGPoint(x: rect.minX, y: rect.minY + head),
                                    CGPoint(x: rect.maxX, y: rect.minY + head),
                                    CGPoint(x: rect.midX, y: rect.minY)])
        } else {
            path.addRect(CGRect(x: rect.midX - stem / 2, y: rect.minY,
                                width: stem, height: rect.height - head * 0.98))
            path.addLines(between: [CGPoint(x: rect.minX, y: rect.maxY - head),
                                    CGPoint(x: rect.maxX, y: rect.maxY - head),
                                    CGPoint(x: rect.midX, y: rect.maxY)])
        }
        path.closeSubpath()
        return path
    }

    /// One speed: its arrow, figure and unit, each in its own box.
    public struct Line {
        public let isDownload: Bool
        public let figure: String
        public let unit: String
        public let arrowFrame: NSRect
        /// From the baseline to the top of the figures' caps.
        public let figureFrame: NSRect
        /// From the baseline to the top of the unit's caps.
        public let unitFrame: NSRect
    }

    public struct Layout {
        public let figureFont: NSFont
        public let unitFont: NSFont
        public let lines: [Line]
    }

    /// A readout line, "↓ 12.34 MB/s", as its figure to three significant
    /// figures, "12.3", and its unit, "MB/s". Five figures are what the menu
    /// bar has room for; the Dock has room for three at twice the size.
    static func split(_ line: String) -> (figure: String, unit: String) {
        let words = line.split(separator: " ")
        guard words.count >= 3, let value = Double(words[1]) else {
            return (words.dropFirst().first.map(String.init) ?? "", words.last.map(String.init) ?? "")
        }
        return (figure(value), String(words[2]))
    }

    /// Three significant figures, or fewer: 0, 1.23, 12.3, 123. Never four, so
    /// a 999.7 the readout hasn't moved on to the next unit for is 999.
    static func figure(_ value: Double) -> String {
        switch value {
        case ..<0.005: return "0"
        case ..<9.995: return String(format: "%.2f", value)
        case ..<99.95: return String(format: "%.1f", value)
        default:       return String(format: "%.0f", min(value.rounded(), 999))
        }
    }

    /// SF Pro Rounded with figures of one width.
    static func font(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let descriptor = (base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor)
            .addingAttributes([.featureSettings: [[
                NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
            ]]])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    /// The figures as large as fit the squircle, across and down. The two
    /// rows are centred as a block, with every edge on a whole pixel.
    public static func layout(for readout: SpeedReadout, in bounds: NSRect,
                              pixelsPerPoint: CGFloat = 2) -> Layout {
        let box = squareRect(in: bounds).insetBy(dx: bounds.width * padding.width,
                                                 dy: bounds.height * padding.height)
        let download = (parts: split(readout.down), isDownload: true)
        let upload = (parts: split(readout.up), isDownload: false)
        let rows = readout.uploadFirst ? [upload, download] : [download, upload]
        func width(_ text: String, _ font: NSFont) -> CGFloat {
            NSAttributedString(string: text, attributes: [.font: font]).size().width
        }
        func snap(_ value: CGFloat) -> CGFloat { (value * pixelsPerPoint).rounded() / pixelsPerPoint }
        func rowWidth(_ font: NSFont) -> CGFloat {
            let figures = ([template] + rows.map { $0.parts.figure }).map { width($0, font) }.max() ?? 0
            return font.capHeight * (arrowWidth + arrowGap) + figures
        }
        func blockHeight(_ font: NSFont, _ unitFont: NSFont) -> CGFloat {
            2 * (font.capHeight * (1 + unitGap) + unitFont.capHeight) + font.capHeight * rowGap
        }

        let reference: CGFloat = 20
        let measuring = font(ofSize: reference, weight: .bold)
        let measuringUnit = font(ofSize: reference * unitScale, weight: .semibold)
        let across = box.width / rowWidth(measuring)
        let down = box.height / blockHeight(measuring, measuringUnit)
        let size = floor(reference * min(across, down) * 4) / 4
        let figureFont = font(ofSize: size, weight: .bold)
        let unitFont = font(ofSize: size * unitScale, weight: .semibold)

        let cap = figureFont.capHeight
        let unitCap = unitFont.capHeight
        let rowFull = rowWidth(figureFont)
        let left = snap(box.midX - rowFull / 2)
        let right = snap(left + rowFull)
        var top = box.midY + blockHeight(figureFont, unitFont) / 2
        let lines = rows.map { row -> Line in
            let part = row.parts
            let capTop = snap(top)
            let baseline = snap(top - cap)
            let arrowFrame = NSRect(x: left, y: baseline, width: snap(cap * arrowWidth), height: capTop - baseline)
            let figureWidth = width(part.figure, figureFont)
            let figureFrame = NSRect(x: snap(right - figureWidth), y: baseline,
                                     width: figureWidth, height: capTop - baseline)
            let unitBaseline = snap(top - cap * (1 + unitGap) - unitCap)
            let unitWidth = width(part.unit, unitFont)
            let unitFrame = NSRect(x: snap(right - unitWidth), y: unitBaseline, width: unitWidth, height: unitCap)
            top -= cap * (1 + unitGap) + unitCap + cap * rowGap
            return Line(isDownload: row.isDownload, figure: part.figure, unit: part.unit, arrowFrame: arrowFrame,
                        figureFrame: figureFrame, unitFrame: unitFrame)
        }
        return Layout(figureFont: figureFont, unitFont: unitFont, lines: lines)
    }

    /// The icon as a picture, at `side` points and `scale` times that in
    /// pixels, for the tests and for checking it by eye
    /// (`DesignShots --dock-icons`).
    public static func image(_ readout: SpeedReadout?, figure: DockFigure? = nil, side: CGFloat, dark: Bool,
                             scale: CGFloat = 2) -> NSImage {
        let view = DockSpeedView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        view.dockAppearance = dark ? .dark : .light
        view.readout = readout
        view.figure = figure
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side * scale), pixelsHigh: Int(side * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }
}
