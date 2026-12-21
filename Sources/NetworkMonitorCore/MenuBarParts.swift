import AppKit
import ServerDirectory

// The menu bar, in parts (#923): Live speed, Data used, Ads blocked and
// Connections, each its own menu bar item, any of them on or off. Live speed is
// the item the app always had; the others are a figure with what it counts
// under it. Settings › Menu bar and each part's right-click menu set them, in
// `AppPlacementSetting`.

/// One part of the menu bar.
public enum MenuBarPart: String, CaseIterable, Identifiable {
    case live, data, ads, connections

    /// What the menu bar shows after the update, as before it: the speeds.
    public static let defaults: Set<MenuBarPart> = [.live]

    /// **What matters most** to begin with (#936): the speeds first, as the
    /// menu bar and the Dock always had them, then what you've used, who
    /// your apps talk to, and ad blocking.
    public static let defaultPriority: [MenuBarPart] = [.live, .data, .connections, .ads]

    /// An order with every part once: duplicates dropped, missing parts
    /// added in their default place, so a stored order from another version
    /// still reads.
    public static func normalized(_ order: [MenuBarPart]) -> [MenuBarPart] {
        var seen = Set<MenuBarPart>()
        let kept = order.filter { seen.insert($0).inserted }
        return kept + defaultPriority.filter { !seen.contains($0) }
    }

    public var id: String { rawValue }

    /// Its name, in Settings and for VoiceOver.
    public var title: String {
        switch self {
        case .live:        return L("Live speed")
        case .data:        return L("Data used")
        case .ads:         return L("Ads blocked")
        case .connections: return L("Connections")
        }
    }

    /// Its right-click menu's Hide.
    public var hideTitle: String {
        switch self {
        case .live:        return L("Hide Live Speed from the Menu Bar")
        case .data:        return L("Hide Data Used from the Menu Bar")
        case .ads:         return L("Hide Ads Blocked from the Menu Bar")
        case .connections: return L("Hide Connections from the Menu Bar")
        }
    }

    /// The popover's view a click opens it on.
    public var section: PopoverSection {
        switch self {
        case .live:        return .live
        case .data:        return .today
        case .ads:         return .blocked
        case .connections: return .companies
        }
    }

    /// The sign beside its figure: the sidebar's, in the bar's own color.
    /// Live speed has none: it's the speeds, or the app's icon.
    public var symbol: String? {
        switch self {
        case .live:        return nil
        case .data:        return MainSection.history.symbol
        case .ads:         return MainSection.ads.symbol
        case .connections: return MainSection.connections.symbol
        }
    }

    /// Its width in characters of the readout's fixed-width font, so nothing
    /// beside it shifts as its figure grows (#26): "1023.9 MB", "12,345".
    public var characters: Int {
        switch self {
        case .live:        return 12
        case .data:        return 9
        case .ads, .connections: return 8
        }
    }

    /// The name macOS keeps its place in the menu bar under, after a ⌘-drag.
    /// Live speed's item is the one the app always had, so it keeps the name
    /// AppKit gave it, the app's first item's: said here, as the items are
    /// made again in a new order (#936) and the name AppKit gives a new one
    /// depends on what's there.
    public var autosaveName: String {
        self == .live ? "Item-0" : "NetworkMonitor.\(rawValue)"  // untranslated: defaults keys
    }
}

/// What Data used counts.
public enum MenuBarDataCount: String, CaseIterable, Identifiable {
    /// Since midnight, as the popover's Today and the Data Today widget.
    case today
    /// This visit to this network, as Usage History › Sessions' newest row:
    /// it starts over on another network or after 30 minutes with no
    /// traffic, not at midnight.
    case connection
    /// Since the 1st, as the popover's Month.
    case month
    /// This network, as far back as Usage History keeps it.
    case allTime

    public var id: String { rawValue }

    /// On Settings' switch.
    public var label: String {
        switch self {
        case .today:      return L("Today")
        case .connection: return L("This connection")
        case .month:      return L("This month")
        case .allTime:    return L("All time")
        }
    }

    /// In the right-click menu.
    public var menuTitle: String {
        switch self {
        case .today:      return L("Today")
        case .connection: return L("This Connection")
        case .month:      return L("This Month")
        case .allTime:    return L("All Time on This Network")
        }
    }
}

/// Which networks Data used counts.
public enum MenuBarNetworks: String, CaseIterable, Identifiable {
    case all, hotspots

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .all:      return L("All")
        case .hotspots: return L("Hotspots only")
        }
    }

    public var menuTitle: String {
        switch self {
        case .all:      return L("All Networks")
        case .hotspots: return L("Hotspots Only")
        }
    }
}

/// The time Ads blocked and Connections count over.
public enum MenuBarSpan: String, CaseIterable, Identifiable {
    case today, connection

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .today:      return L("Today")
        case .connection: return L("This connection")
        }
    }

    public var menuTitle: String {
        switch self {
        case .today:      return L("Today")
        case .connection: return L("This Connection")
        }
    }
}

/// What Connections counts: as the popover's Connections view groups them.
public enum MenuBarConnectionsCount: String, CaseIterable, Identifiable {
    case connections, companies, countries

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .connections: return L("Connections")
        case .companies:   return L("Companies")
        case .countries:   return L("Countries")
        }
    }
}

// MARK: - A part's figure

/// What a figure part shows: the figure, the line under it, and the same in
/// words for VoiceOver and its tooltip.
public struct MenuBarFigure: Equatable {
    public var figure: String
    public var label: String
    /// The line under it in the app's hotspot orange.
    public var onHotspot = false
    /// Grey: kept from the last network while offline, or Ads blocked off.
    public var dimmed = false
    /// For VoiceOver, after the part's name.
    public var spoken: String
    /// On hover.
    public var tooltip: String

    public init(figure: String, label: String, onHotspot: Bool = false, dimmed: Bool = false,
                spoken: String, tooltip: String) {
        self.figure = figure
        self.label = label
        self.onHotspot = onHotspot
        self.dimmed = dimmed
        self.spoken = spoken
        self.tooltip = tooltip
    }
}

/// The words of each figure part, from what was read: kept apart from the
/// reading, so each can be checked with made-up figures.
public enum MenuBarFigureText {

    /// Where the Mac is, for the line under a figure that counts this
    /// connection.
    public struct Place: Equatable {
        public var kind: NetworkFingerprint.Kind
        public var isHotspot: Bool
        public init(kind: NetworkFingerprint.Kind, isHotspot: Bool) {
            self.kind = kind
            self.isHotspot = isHotspot
        }
        public var isOffline: Bool { kind == .offline }

        /// "Wi-Fi", "Ethernet", "Hotspot", "Network" or "Offline".
        public var word: String {
            if isHotspot { return L("Hotspot") }
            switch kind {
            case .wifi:     return "Wi-Fi"  // untranslated: the name of the technology
            case .ethernet: return L("Ethernet")
            case .hotspot:  return L("Hotspot")
            case .other:    return L("Network")
            case .offline:  return L("Offline")
            }
        }
    }

    /// Data used's figures, as Usage History read them.
    public struct DataAmounts: Equatable {
        public var today: Int64
        public var connection: Int64?
        public var month: Int64
        public var allTime: Int64?
        public init(today: Int64, connection: Int64?, month: Int64, allTime: Int64?) {
            self.today = today
            self.connection = connection
            self.month = month
            self.allTime = allTime
        }
    }

    /// The month's short name: "Dec", "12月".
    static func monthWord(_ now: Date, locale: Locale) -> String {
        let format = DateFormatter()
        format.locale = locale
        format.setLocalizedDateFormatFromTemplate("MMM")
        return format.string(from: now)
    }

    public static func data(_ amounts: DataAmounts, count: MenuBarDataCount, networks: MenuBarNetworks,
                            place: Place, now: Date = Date(),
                            locale: Locale = Localization.shared.locale) -> MenuBarFigure {
        let hotspots = networks == .hotspots
        let figure: Int64
        var label: String
        switch count {
        case .today:
            figure = amounts.today
            label = L("Today")
        case .connection:
            figure = amounts.connection ?? 0
            label = place.word
        case .month:
            figure = amounts.month
            label = monthWord(now, locale: locale)
        case .allTime:
            figure = amounts.allTime ?? 0
            label = place.word
        }
        // Only what went over hotspots: said under it, in their orange.
        if hotspots { label = L("Hotspot") }
        let onHotspot = hotspots || ((count == .connection || count == .allTime) && place.isHotspot)
        let amount = ByteFormat.bytes(figure)
        let what: String
        switch count {
        case .today:      what = L("Today")
        case .connection: what = L("This connection")
        case .month:      what = L("This month")
        case .allTime:    what = L("All time on this network")
        }
        let spoken = [what, amount, hotspots ? L("on hotspots only") : L("on every network")]
            .joined(separator: L(", "))
        var tip = [L("Today: %@", ByteFormat.bytes(amounts.today))]
        if let connection = amounts.connection { tip.append(L("This connection: %@", ByteFormat.bytes(connection))) }
        tip.append(L("This month: %@", ByteFormat.bytes(amounts.month)))
        if count == .allTime, let all = amounts.allTime {
            tip.append(L("All time on this network: %@", ByteFormat.bytes(all)))
        }
        let tooltip = (hotspots ? L("Hotspots only") + L(": ") : "") + tip.joined(separator: " · ")
        let offline = place.isOffline && (count == .connection || count == .allTime)
        return MenuBarFigure(figure: amount, label: offline ? L("Offline") : label,
                             onHotspot: onHotspot && !offline, dimmed: offline,
                             spoken: offline ? [spoken, L("Offline")].joined(separator: L(", ")) : spoken,
                             tooltip: tooltip)
    }

    /// Ad blocking's state, as the popover says it.
    public enum AdsState: Equatable {
        case off
        case paused(until: Date)
        case offHere
        case blocking
    }

    public static func ads(today: Int64, connection: Int64?, span: MenuBarSpan, state: AdsState,
                           place: Place, locale: Locale = Localization.shared.locale) -> MenuBarFigure {
        switch state {
        case .off:
            return MenuBarFigure(figure: L("Off"), label: "", dimmed: true,
                                 spoken: L("Off"), tooltip: L("Ad blocking is off. Click to turn it on."))
        case .paused(let until):
            let time = until.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
            return MenuBarFigure(figure: L("Paused"), label: L("to %@", time),
                                 spoken: L("Paused until %@", time), tooltip: L("Paused until %@", time))
        case .offHere:
            return MenuBarFigure(figure: L("Paused"), label: place.word,
                                 spoken: L("Paused on this network"), tooltip: L("Paused on this network"))
        case .blocking:
            break
        }
        let figure = span == .today ? today : (connection ?? 0)
        let number = figure.formatted(.number.locale(locale))
        let offline = span == .connection && place.isOffline
        let label = span == .today ? L("Today") : (offline ? L("Offline") : place.word)
        var tip = [L("Today: %@ blocked", today.formatted(.number.locale(locale)))]
        if let connection { tip.append(L("This connection: %@", connection.formatted(.number.locale(locale)))) }
        let what = span == .today ? L("Today") : L("This connection")
        return MenuBarFigure(figure: number, label: label,
                             onHotspot: span == .connection && place.isHotspot && !offline,
                             dimmed: offline, spoken: [what, number].joined(separator: L(", ")),
                             tooltip: tip.joined(separator: " · "))
    }

    /// Connections' figures for one span.
    public struct ConnectionCounts: Equatable {
        public var connections: Int
        public var companies: Int
        public var countries: Int
        public init(connections: Int, companies: Int, countries: Int) {
            self.connections = connections
            self.companies = companies
            self.countries = countries
        }
    }

    public static func connections(_ counts: ConnectionCounts, count: MenuBarConnectionsCount,
                                   span: MenuBarSpan, place: Place,
                                   locale: Locale = Localization.shared.locale) -> MenuBarFigure {
        func number(_ value: Int) -> String { value.formatted(.number.locale(locale)) }
        let figure: Int
        let noun: String
        switch count {
        case .connections:
            figure = counts.connections
            noun = L("Connections")
        case .companies:
            figure = counts.companies
            noun = L("Companies")
        case .countries:
            figure = counts.countries
            noun = L("Countries")
        }
        let offline = span == .connection && place.isOffline
        let label = span == .today ? L("Today") : (offline ? L("Offline") : place.word)
        let what = span == .today ? L("Today") : L("This connection")
        let tooltip = what + L(": ") + L("%@ connections, %@ companies, %@ countries",
                                         number(counts.connections), number(counts.companies),
                                         number(counts.countries))
        return MenuBarFigure(figure: number(figure), label: label,
                             onHotspot: span == .connection && place.isHotspot && !offline, dimmed: offline,
                             spoken: [noun, what, number(figure)].joined(separator: L(", ")), tooltip: tooltip)
    }
}

// MARK: - Drawing

/// A figure part as the menu bar shows it: its sign, then the figure over
/// what it counts, right-aligned in a fixed width, in the readout's font.
public enum MenuBarPartImage {

    /// The sign's size, and the gap between it and the figure.
    static let symbolSize: CGFloat = 13
    static let gap: CGFloat = 4

    /// The width of `characters` of the readout's font.
    static func textWidth(_ characters: Int) -> CGFloat {
        let advance = NSAttributedString(string: "0", attributes: [.font: MenuBarTitle.font]).size().width
        return ceil(advance * CGFloat(characters))
    }

    /// The text's width: the part's, or more for a figure that won't fit.
    static func textWidth(_ figure: MenuBarFigure, characters: Int) -> CGFloat {
        let measured = [figure.figure, figure.label].map {
            ceil(NSAttributedString(string: $0, attributes: [.font: MenuBarTitle.font]).size().width)
        }.max() ?? 0
        return max(textWidth(characters), measured)
    }

    /// The whole picture's width.
    public static func width(_ figure: MenuBarFigure, part: MenuBarPart) -> CGFloat {
        symbolSize + gap + textWidth(figure, characters: part.characters)
    }

    /// The colours for a dark or light bar: the bar's own for the figure and
    /// its sign, a grey for the line under it, and the hotspot orange.
    static func colors(dark: Bool) -> (figure: NSColor, label: NSColor, hotspot: NSColor) {
        dark ? (NSColor(white: 0.96, alpha: 1), NSColor(srgbRed: 0xA1 / 255, green: 0xA1 / 255, blue: 0xA6 / 255, alpha: 1),
                NSColor(srgbRed: 0xFF / 255, green: 0x9A / 255, blue: 0x3D / 255, alpha: 1))
             : (NSColor(white: 0.11, alpha: 1), NSColor(srgbRed: 0x55 / 255, green: 0x55 / 255, blue: 0x5A / 255, alpha: 1),
                NSColor(srgbRed: 0xA8 / 255, green: 0x43 / 255, blue: 0x09 / 255, alpha: 1))
    }

    /// The picture, drawn when shown, in the bar's appearance then, as the
    /// readout is (#672).
    public static func image(_ figure: MenuBarFigure, part: MenuBarPart) -> NSImage {
        let textWidth = textWidth(figure, characters: part.characters)
        let size = NSSize(width: symbolSize + gap + textWidth, height: MenuBarTitle.menuBarHeight)
        let symbol = part.symbol
        let image = NSImage(size: size, flipped: false) { rect in
            let palette = colors(dark: MenuBarTitle.isDark(NSAppearance.currentDrawing()))
            let figureColor = figure.dimmed ? palette.label : palette.figure
            if let symbol, let sign = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [figureColor]))) {
                let scale = min(symbolSize / sign.size.width, symbolSize / sign.size.height, 1)
                let drawn = NSSize(width: sign.size.width * scale, height: sign.size.height * scale)
                sign.draw(in: NSRect(x: (symbolSize - drawn.width) / 2, y: (rect.height - drawn.height) / 2,
                                     width: drawn.width, height: drawn.height))
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .right
            func line(_ text: String, _ color: NSColor) -> NSAttributedString {
                NSAttributedString(string: text, attributes: [.font: MenuBarTitle.font, .foregroundColor: color,
                                                              .paragraphStyle: paragraph])
            }
            let top = line(figure.figure, figureColor)
            let bottom = line(figure.label, figure.onHotspot ? palette.hotspot : palette.label)
            let lineHeight = ceil(top.size().height)
            let block = figure.label.isEmpty ? lineHeight : lineHeight * 2
            let x = symbolSize + gap
            var y = (rect.height - block) / 2
            if !figure.label.isEmpty {
                bottom.draw(in: NSRect(x: x, y: y, width: textWidth, height: lineHeight))
                y += lineHeight
            }
            top.draw(in: NSRect(x: x, y: y, width: textWidth, height: lineHeight))
            return true
        }
        image.cacheMode = .never
        image.isTemplate = false
        return image
    }

    /// One speed alone, on one line, a little larger (#923): Live speed's
    /// Download only or Upload only.
    public static let oneLineFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    public static func oneSpeed(_ readout: SpeedReadout, upload: Bool) -> NSImage {
        let text = upload ? readout.up : readout.down
        let measured = NSAttributedString(string: text, attributes: [.font: oneLineFont]).size()
        let size = NSSize(width: ceil(measured.width), height: MenuBarTitle.menuBarHeight)
        let image = NSImage(size: size, flipped: false) { rect in
            let tints = readout.tints.onBar(dark: MenuBarTitle.isDark(NSAppearance.currentDrawing()))
            let line = NSAttributedString(string: text, attributes: [.font: oneLineFont,
                                                                     .foregroundColor: upload ? tints.up : tints.down])
            line.draw(in: NSRect(x: 0, y: (rect.height - measured.height) / 2,
                                 width: rect.width, height: measured.height))
            return true
        }
        image.cacheMode = .never
        image.isTemplate = false
        return image
    }
}

// MARK: - Right-click menus

/// A menu item that runs a closure: a part's options, each changing the
/// setting Settings shows, so the two never disagree.
public final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    public init(_ title: String, checked: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func run() { handler() }

    /// What choosing it does, for the tests.
    public func perform() { handler() }
}

/// A part's own section of its right-click menu (#923): what it shows now, as
/// a line to read, then its options. The app's menu adds the part's window,
/// Hide, and its usual items under it.
public enum MenuBarPartMenu {

    /// A line to read rather than an item to choose.
    public static func line(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// The name over a group of choices.
    static func header(_ text: String) -> NSMenuItem {
        if #available(macOS 14, *) { return NSMenuItem.sectionHeader(title: text) }
        return line(text)
    }

    /// The choices of one setting, the one in use ticked.
    static func choices<Value: Equatable>(_ title: String, _ options: [Value], selected: Value,
                                          label: (Value) -> String,
                                          choose: @escaping (Value) -> Void) -> [NSMenuItem] {
        [header(title)] + options.map { option in
            ActionMenuItem(label(option), checked: option == selected) { choose(option) }
        }
    }

    /// The line it starts with, and its options.
    public static func items(for part: MenuBarPart, setting: AppPlacementSetting, colors: MenuBarColors,
                             unit: SpeedUnit, setUnit: @escaping (SpeedUnit) -> Void,
                             figure: MenuBarFigure?, liveSpoken: String) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        switch part {
        case .live:
            items.append(line(liveSpoken))
            items.append(.separator())
            items += choices(L("Show"), MenuBarShows.allCases, selected: setting.menuBarShows,
                             label: { $0.menuTitle }) { setting.menuBarShows = $0 }
            if setting.menuBarShows == .speeds {
                items.append(.separator())
                items += choices(L("Speed on Top"), [false, true], selected: colors.uploadFirst,
                                 label: { $0 ? L("Upload") : L("Download") }) { colors.uploadFirst = $0 }
            }
            items.append(.separator())
            items += choices(L("Speeds In"), SpeedUnit.allCases, selected: unit,
                             label: { $0.label }, choose: setUnit)
        case .data:
            if let figure { items += [line(figure.spoken), .separator()] }
            items += choices(L("Count"), MenuBarDataCount.allCases, selected: setting.dataCount,
                             label: { $0.menuTitle }) { setting.dataCount = $0 }
            let note = line(L("As far back as Usage History keeps"))
            note.indentationLevel = 1
            items.append(note)
            items.append(.separator())
            items += choices(L("Networks"), MenuBarNetworks.allCases, selected: setting.dataNetworks,
                             label: { $0.menuTitle }) { setting.dataNetworks = $0 }
        case .ads:
            if let figure { items += [line(figure.spoken), .separator()] }
            items += choices(L("Count"), MenuBarSpan.allCases, selected: setting.adsSpan,
                             label: { $0.menuTitle }) { setting.adsSpan = $0 }
        case .connections:
            if let figure { items += [line(figure.spoken), .separator()] }
            items += choices(L("Count"), MenuBarConnectionsCount.allCases, selected: setting.connectionsCount,
                             label: { $0.label }) { setting.connectionsCount = $0 }
            items.append(.separator())
            items += choices(L("Over"), MenuBarSpan.allCases, selected: setting.connectionsSpan,
                             label: { $0.menuTitle }) { setting.connectionsSpan = $0 }
        }
        return items
    }

    /// Hide, which switches the part off as Settings' switch does.
    public static func hide(_ part: MenuBarPart, setting: AppPlacementSetting) -> NSMenuItem {
        ActionMenuItem(part.hideTitle) { setting.setPart(part, shown: false) }
    }
}

/// Where ⌘-drags put the app's menu bar items: macOS keeps each under
/// "NSStatusItem Preferred Position <name>" in the app's defaults. Forgotten
/// when What matters most changes (#936), so the items go in its order.
public enum StatusItemPlaces {
    static let prefix = "NSStatusItem Preferred Position "  // untranslated: AppKit's defaults key

    public static func forget(in defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }
}

/// What What matters most says about each part (#936): where it shows, and
/// the footnote under the list. Kept apart from the views, for the tests.
public enum PriorityText {

    /// "Dock and menu bar", "Menu bar", "Dock" or "Not shown".
    public static func place(_ part: MenuBarPart, in setting: AppPlacementSetting) -> String {
        let onDock = setting.drawsOnDock && setting.firstPart == part
        let inBar = setting.placement.showsMenuBar && setting.parts.contains(part)
        switch (onDock, inBar) {
        case (true, true):   return L("Dock and menu bar")
        case (true, false):  return L("Dock")
        case (false, true):  return L("Menu bar")
        case (false, false): return L("Not shown")
        }
    }

    public static func footnote(_ setting: AppPlacementSetting) -> String {
        var lines: [String] = []
        if setting.placement.showsMenuBar {
            lines.append(L("The menu bar shows the parts switched on in this order, the first nearest the clock, where macOS keeps it longest when the bar is full. With every part off, the app's icon stays. Right-click a part for the same options."))
        }
        if setting.drawsOnDock {
            lines.append(L("The Dock icon has room for one: it shows the first."))
        } else if setting.placement.showsDock {
            lines.append(L("With Dock icon set to First priority, the Dock icon shows the first."))
        }
        return lines.joined(separator: " ")
    }
}
