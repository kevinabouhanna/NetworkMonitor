import AppKit

/// What the Dock icon shows when the first of **What matters most** isn't
/// Live speed (#938): Data used or Connections as a figure, big, with what it
/// counts under it; or, for Ads blocked, whether ad blocking is working, not
/// a count ("no one wants to see the number of ads they blocked", Kevin).
/// The Dock has room for one thing, so it's the first.
public enum DockFigure: Equatable {
    /// A figure: "1.8" over "GB · TODAY", "568" over "CONNECTIONS".
    case amount(figure: String, caption: String, tint: Tint, dimmed: Bool, onHotspot: Bool)
    /// Ad blocking's state, as a shield: on, paused, or off.
    case adBlocking(AdBlocking)

    public enum Tint: Equatable {
        case data, connections
    }

    public enum AdBlocking: Equatable {
        case on, paused, off

        /// Under the shield, and for VoiceOver in the Dock's menu.
        public var word: String {
            switch self {
            case .on:     return L("On")
            case .paused: return L("Paused")
            case .off:    return L("Off")
            }
        }

        public init(_ state: MenuBarFigureText.AdsState) {
            switch state {
            case .blocking:           self = .on
            case .paused, .offHere:   self = .paused
            case .off:                self = .off
            }
        }
    }

    /// The Dock's figure for a part, from the menu bar's figure of it; nil
    /// for Live speed, which draws the speeds, or before the first reading.
    public static func make(_ part: MenuBarPart, figure: MenuBarFigure?, ads: MenuBarFigureText.AdsState,
                            connectionsCount: MenuBarConnectionsCount) -> DockFigure? {
        switch part {
        case .live:
            return nil
        case .ads:
            return .adBlocking(AdBlocking(ads))
        case .data:
            guard let figure else { return nil }
            // "1.8 GB": the number big, its unit with what it counts.
            let (number, unit) = short(split(figure.figure))
            let caption = [unit, figure.label].filter { !$0.isEmpty }.joined(separator: " · ")
            return .amount(figure: number, caption: caption, tint: .data, dimmed: figure.dimmed,
                           onHotspot: figure.onHotspot)
        case .connections:
            guard let figure else { return nil }
            return .amount(figure: figure.figure, caption: connectionsCount.label, tint: .connections,
                           dimmed: figure.dimmed, onHotspot: figure.onHotspot)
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
        guard var value = Double(digits), var index = units.firstIndex(of: amount.unit) else { return amount }
        if value >= 999.5, index + 1 < units.count {
            value /= 1024
            index += 1
        }
        return (DockSpeedView.figure(value), units[index])
    }

    /// In words, for the Dock icon's menu: "Data used, Today, 1.8 GB".
    public static func spoken(_ part: MenuBarPart, figure: MenuBarFigure?, ads: MenuBarFigureText.AdsState) -> String {
        switch part {
        case .live:
            return part.title
        case .ads:
            return [L("Ad blocking"), AdBlocking(ads).word].joined(separator: L(", "))
        case .data, .connections:
            return ([part.title] + (figure.map { [$0.spoken] } ?? [])).joined(separator: L(", "))
        }
    }

    // MARK: Drawing

    /// The figure's colour: the app's, for Data and Connections, a shade
    /// darker on light; grey while kept from the last network.
    static func color(_ tint: Tint, dimmed: Bool, dark: Bool) -> NSColor {
        if dimmed { return captionColor(dark: dark) }
        switch tint {
        case .data:        return hex(dark ? 0x5AA9FF : 0x1A6BD8)
        case .connections: return hex(dark ? 0x45D3E8 : 0x0A8597)
        }
    }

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
        }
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

    /// A shield, the ad blocker's sign: red with a check while on, grey with
    /// a pause while paused, an outline crossed out while off. Its state in
    /// a word under it.
    static func drawShield(_ state: AdBlocking, in box: NSRect, dark: Bool, context: CGContext) {
        let word = NSAttributedString(string: state.word.uppercased(), attributes: [
            .font: DockSpeedView.font(ofSize: box.height * 0.13, weight: .semibold), .kern: 0.4,
            .foregroundColor: state == .paused ? hotspotColor(dark: dark) : captionColor(dark: dark),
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
            context.setFillColor(blockedColor(dark: dark).cgColor)
            context.fillPath()
        case .paused:
            context.setFillColor(grey.withAlphaComponent(0.75).cgColor)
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
