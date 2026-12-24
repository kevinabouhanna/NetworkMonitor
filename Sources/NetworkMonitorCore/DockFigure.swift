import AppKit

/// What the Dock icon shows when what matters most isn't Live speed (#938,
/// #956): Data used as a figure, big, with what it counts under it; whether
/// ad blocking is working, not a count ("no one wants to see the number of
/// ads they blocked", Kevin); or the network you're on.
public enum DockFigure: Equatable {
    /// A figure: "1.8" over "GB · TODAY", "568" over "CONNECTIONS".
    case amount(figure: String, caption: String, tint: Tint, dimmed: Bool, onHotspot: Bool)
    /// Ad blocking's state, as a shield: on, paused, or off.
    case adBlocking(AdBlocking)
    /// The network: its sign, and Wi-Fi, Ethernet, Hotspot or Offline.
    case network(word: String, symbol: String, onHotspot: Bool)

    public enum Tint: Equatable {
        case data
    }

    public enum AdBlocking: Equatable {
        case on, paused, off
        /// Chosen, but nothing blocks yet (#1038).
        case notOn

        /// Under the shield, and for VoiceOver in the Dock's menu.
        public var word: String {
            switch self {
            case .on:     return L("On")
            case .paused: return L("Paused")
            case .off:    return L("Off")
            case .notOn:  return L("Not on")
            }
        }

        public init(_ state: MenuBarFigureText.AdsState) {
            switch state {
            case .blocking:           self = .on
            case .paused, .offHere:   self = .paused
            case .off:                self = .off
            case .notOn:              self = .notOn
            }
        }
    }

    /// The Dock's figure for what it shows, from the menu bar's figure of
    /// it; nil for Live speed, which draws the speeds, or before the first
    /// reading.
    public static func make(_ shows: DockShows, figure: MenuBarFigure?, ads: MenuBarFigureText.AdsState,
                            place: MenuBarFigureText.Place) -> DockFigure? {
        switch shows {
        case .live:
            return nil
        case .ads:
            return .adBlocking(AdBlocking(ads))
        case .network:
            return .network(word: place.word, symbol: networkSymbol(place), onHotspot: place.isHotspot)
        case .data:
            guard let figure else { return nil }
            // "1.8 GB": the number big, its unit with what it counts.
            let (number, unit) = short(split(figure.figure))
            let caption = [unit, figure.label].filter { !$0.isEmpty }.joined(separator: " · ")
            return .amount(figure: number, caption: caption, tint: .data, dimmed: figure.dimmed,
                           onHotspot: figure.onHotspot)
        }
    }

    /// The network's sign, as macOS draws it.
    static func networkSymbol(_ place: MenuBarFigureText.Place) -> String {
        if place.isHotspot { return "personalhotspot" }
        switch place.kind {
        case .wifi:     return "wifi"
        case .ethernet: return "cable.connector.horizontal"
        case .hotspot:  return "personalhotspot"
        case .other:    return "network"
        case .offline:  return "wifi.slash"
        }
    }

    /// A figure and its unit, at the last space: "1.8 GB" is "1.8" and "GB".
    static func split(_ text: String) -> (number: String, unit: String) {
        guard let space = text.lastIndex(where: { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }) else {
            return (text, "")
        }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }

    /// Three significant figures at most, as the speeds on the Dock icon:
    /// "1023.9 MB" is "1.00 GB", which the Dock has room to show large.
    static func short(_ amount: (number: String, unit: String)) -> (number: String, unit: String) {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        let digits = amount.number.filter { $0.isNumber || $0 == "." }
        guard var value = Double(digits), var index = units.firstIndex(of: amount.unit),
              value >= 999.5, index + 1 < units.count else { return amount }
        value /= 1024
        index += 1
        return (DockSpeedView.figure(value), units[index])
    }

    /// In words, for the Dock icon's menu: "Data used, Today, 1.8 GB".
    public static func spoken(_ shows: DockShows, figure: MenuBarFigure?, ads: MenuBarFigureText.AdsState,
                              place: MenuBarFigureText.Place) -> String {
        switch shows {
        case .live:
            return shows.title
        case .ads:
            return [L("Ad blocking"), AdBlocking(ads).word].joined(separator: L(", "))
        case .network:
            return [L("Network"), place.word].joined(separator: L(", "))
        case .data:
            return ([shows.title] + (figure.map { [$0.spoken] } ?? [])).joined(separator: L(", "))
        }
    }

    // MARK: Drawing

    /// The figure's colour: the app's, for Data, a shade darker on light;
    /// grey while kept from the last network.
    static func color(_ tint: Tint, dimmed: Bool, dark: Bool) -> NSColor {
        if dimmed { return captionColor(dark: dark) }
        switch tint {
        case .data: return hex(dark ? 0x5AA9FF : 0x1A6BD8)
        }
    }

    /// The colour of something working (#956): green, as macOS shows a
    /// switch that's on and a connection that's up.
    static func onColor(dark: Bool) -> NSColor { hex(dark ? 0x30D158 : 0x1E8E3E) }
    static func labelColor(dark: Bool) -> NSColor { hex(dark ? 0xF2F2F7 : 0x1C1C1E) }

    static func captionColor(dark: Bool) -> NSColor { hex(dark ? 0xA1A1A6 : 0x55555A) }
    static func hotspotColor(dark: Bool) -> NSColor { hex(dark ? 0xFF9A3D : 0xD9570F) }
    static func blockedColor(dark: Bool) -> NSColor { hex(dark ? 0xFF6B66 : 0xD3302C) }

    static func hex(_ value: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// Draws it in `box`, the squircle less its padding.
    func draw(in box: NSRect, dark: Bool, context: CGContext) {
        switch self {
        case let .amount(figure, caption, tint, dimmed, onHotspot):
            Self.drawAmount(figure, caption: caption, color: Self.color(tint, dimmed: dimmed, dark: dark),
                            captionColor: onHotspot && !dimmed ? Self.hotspotColor(dark: dark) : Self.captionColor(dark: dark),
                            in: box)
        case .adBlocking(let state):
            Self.drawShield(state, in: box, dark: dark, context: context)
        case let .network(word, symbol, onHotspot):
            Self.drawNetwork(word, symbol: symbol, color: onHotspot ? Self.hotspotColor(dark: dark) : Self.labelColor(dark: dark),
                             in: box)
        }
    }

    /// The network's sign, large, and its name under it.
    static func drawNetwork(_ word: String, symbol: String, color: NSColor, in box: NSRect) {
        let text = NSAttributedString(string: word.uppercased(), attributes: [
            .font: DockSpeedView.font(ofSize: box.height * 0.15, weight: .semibold), .kern: 0.4,
            .foregroundColor: color,
        ])
        let textSize = text.size()
        let gap = box.height * 0.06
        let room = NSRect(x: box.minX, y: box.minY + textSize.height + gap, width: box.width,
                          height: box.height - textSize.height - gap)
        if let sign = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: room.height * 0.62, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))) {
            let size = sign.size
            let scale = min(room.width / size.width, room.height / size.height, 1)
            let drawn = NSSize(width: size.width * scale, height: size.height * scale)
            sign.draw(in: NSRect(x: room.midX - drawn.width / 2, y: room.midY - drawn.height / 2,
                                 width: drawn.width, height: drawn.height))
        }
        text.draw(at: NSPoint(x: box.midX - textSize.width / 2, y: box.minY))
    }

    /// The figure as large as fits, three fifths of the height at most, and
    /// its caption under it, small capitals' size, centred as a block.
    static func drawAmount(_ figure: String, caption: String, color: NSColor, captionColor: NSColor, in box: NSRect) {
        let reference: CGFloat = 20
        let measured = DockSpeedView.font(ofSize: reference, weight: .bold)
        let width = NSAttributedString(string: figure, attributes: [.font: measured]).size().width
        let across = box.width / max(width, 1)
        let down = box.height * 0.5 / measured.capHeight
        let size = floor(reference * min(across, down) * 4) / 4
        let font = DockSpeedView.font(ofSize: size, weight: .bold)
        let captionText = caption.uppercased()
        var captionFont = DockSpeedView.font(ofSize: max(size * 0.26, 6), weight: .semibold)
        let captionWidth = NSAttributedString(string: captionText, attributes: [.font: captionFont, .kern: 0.4]).size().width
        if captionWidth > box.width {
            captionFont = DockSpeedView.font(ofSize: captionFont.pointSize * box.width / captionWidth, weight: .semibold)
        }
        let gap = font.capHeight * 0.32
        let block = font.capHeight + (captionText.isEmpty ? 0 : gap + captionFont.capHeight)
        let top = box.midY + block / 2
        let figureString = NSAttributedString(string: figure, attributes: [.font: font, .foregroundColor: color])
        let figureWidth = figureString.size().width
        figureString.draw(at: NSPoint(x: box.midX - figureWidth / 2, y: top - font.capHeight + font.descender))
        guard !captionText.isEmpty else { return }
        let captionString = NSAttributedString(string: captionText, attributes: [.font: captionFont, .kern: 0.4,
                                                                                .foregroundColor: captionColor])
        let captionBaseline = top - font.capHeight - gap - captionFont.capHeight
        captionString.draw(at: NSPoint(x: box.midX - captionString.size().width / 2,
                                       y: captionBaseline + captionFont.descender))
    }

    /// A shield, the ad blocker's sign (#956): green with a check while on,
    /// orange with a pause while paused and an exclamation mark while it
    /// can't block yet (#1038), a grey outline crossed out while
    /// off. The shape says it as well as the colour, for anyone who can't
    /// tell them apart, and its state is in a word under it.
    static func drawShield(_ state: AdBlocking, in box: NSRect, dark: Bool, context: CGContext) {
        let word = NSAttributedString(string: state.word.uppercased(), attributes: [
            .font: DockSpeedView.font(ofSize: box.height * 0.13, weight: .semibold), .kern: 0.4,
            .foregroundColor: state == .paused || state == .notOn ? hotspotColor(dark: dark) : captionColor(dark: dark),
        ])
        let wordSize = word.size()
        let gap = box.height * 0.05
        let shieldHeight = box.height - wordSize.height - gap
        // The shield's own grid: 16 wide, 17 high.
        let unit = min(shieldHeight / 17, box.width / 16)
        let shield = NSRect(x: box.midX - 8 * unit, y: box.maxY - 17 * unit, width: 16 * unit, height: 17 * unit)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: shield.minX + x * unit, y: shield.maxY - y * unit) }
        let path = CGMutablePath()
        path.move(to: point(8, 1))
        path.addLine(to: point(14, 3.2))
        path.addLine(to: point(14, 7.5))
        path.addCurve(to: point(8, 15), control1: point(14, 11.3), control2: point(11.4, 13.8))
        path.addCurve(to: point(2, 7.5), control1: point(4.6, 13.8), control2: point(2, 11.3))
        path.addLine(to: point(2, 3.2))
        path.closeSubpath()

        let grey = captionColor(dark: dark)
        context.saveGState()
        context.addPath(path)
        switch state {
        case .on:
            context.setFillColor(onColor(dark: dark).cgColor)
            context.fillPath()
        case .paused, .notOn:
            context.setFillColor(hotspotColor(dark: dark).cgColor)
            context.fillPath()
        case .off:
            context.setStrokeColor(grey.cgColor)
            context.setLineWidth(unit * 1.1)
            context.strokePath()
        }
        let mark = CGMutablePath()
        switch state {
        case .on:
            mark.move(to: point(5, 8.4))
            mark.addLine(to: point(7.1, 10.5))
            mark.addLine(to: point(11.2, 6))
        case .paused:
            mark.move(to: point(6.5, 5.5))
            mark.addLine(to: point(6.5, 10.5))
            mark.move(to: point(9.5, 5.5))
            mark.addLine(to: point(9.5, 10.5))
        case .notOn:
            mark.move(to: point(8, 4.8))
            mark.addLine(to: point(8, 8.4))
            mark.move(to: point(8, 11.4))
            mark.addLine(to: point(8, 11.5))
        case .off:
            mark.move(to: point(1, 1.5))
            mark.addLine(to: point(15, 15.5))
        }
        context.addPath(mark)
        context.setStrokeColor(state == .off ? grey.cgColor : NSColor.white.cgColor)
        context.setLineWidth(unit * 1.7)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.strokePath()
        context.restoreGState()

        word.draw(at: NSPoint(x: box.midX - wordSize.width / 2, y: box.minY))
    }
}
