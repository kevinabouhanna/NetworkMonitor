import AppKit
import SwiftUI

// Settings › Appearance (#936): the menu bar, the popover and the Dock as a
// picture of them, on the Mac's own wallpaper. Click a part of it, and the
// panel beside it has its options. Kevin, 21 Dec 2026: "the settings is
// crowded now and not very UX friendly. And it should be more visual." The
// rest of Settings is General, a click away.

/// Settings' two pages.
public enum SettingsPage: String, CaseIterable, Identifiable {
    case appearance, general

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .appearance: return L("Appearance")
        case .general:    return L("General")
        }
    }
}

/// What's chosen in the picture: the panel shows its options.
public enum AppearancePick: Hashable {
    /// What matters most: the order of the parts.
    case priority
    /// A part in the menu bar, or one switched off (its dotted +).
    case part(MenuBarPart)
    /// A view of the popover: Live, or one of its four buttons.
    case popover(PopoverSection)
    /// The Dock, and where the app shows.
    case dock
}

/// The page shown, what's chosen in the picture, and the wallpaper behind
/// it. Not `@State`; see `SettingsPaneState`.
public final class AppearanceState: ObservableObject {
    @Published public var page: SettingsPage = .appearance
    @Published public var pick: AppearancePick = .priority
    @Published public var wallpaper: NSImage?

    public init() {}

    /// The wallpaper of the screen the window is on, read off the main
    /// thread: a picture can be large.
    public func loadWallpaper(for screen: NSScreen?) {
        let url = screen.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let image = url.flatMap { Wallpaper.image(at: $0) }
            DispatchQueue.main.async { self?.wallpaper = image }
        }
    }
}

/// The Mac's wallpaper as a picture to draw behind the menu bar's (#936):
/// Kevin wanted it "to personalize it more to the user and be more
/// accurate". Nil when there's no still to show: a folder of pictures that
/// take turns, a moving wallpaper, a file that's gone. A quiet gradient
/// stands in then (`AppearanceScene.fallback`).
public enum Wallpaper {
    /// The largest side it's read at: enough for the picture, without
    /// holding a 6K wallpaper in memory.
    static let maxPixels = 1600

    public static func image(at url: URL) -> NSImage? {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

// MARK: - The page

/// Settings: Appearance or General, a switch at the top.
struct SettingsPages: View {
    @ObservedObject var appearance: AppearanceState
    let model: MonitorViewModel
    let pane: SettingsPaneState
    let general: AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsSwitch(L("Settings"), selection: $appearance.page, options: SettingsPage.allCases) { $0.label }
                .fixedSize()
                .frame(maxWidth: .infinity)
            switch appearance.page {
            case .appearance: AppearancePane(model: model, state: appearance, pane: pane)
            case .general:    general
            }
        }
    }
}

/// The picture and its panel: side by side, or the panel under the picture
/// in a narrow window.
struct AppearancePane: View {
    let model: MonitorViewModel
    @ObservedObject var state: AppearanceState
    let pane: SettingsPaneState
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var colors: MenuBarColors

    init(model: MonitorViewModel, state: AppearanceState, pane: SettingsPaneState) {
        self.model = model
        self.state = state
        self.pane = pane
        self.placement = .shared
        self.layout = model.popoverLayout
        self.colors = model.menuBarColors
    }

    /// The picture on top and its panel under it, scrolling as one: the
    /// panel's rows are Settings' own, as wide as they were in General. Side
    /// by side, the speed colors and the switches didn't fit beside it.
    var body: some View {
        AppearanceInspector(model: model, state: state, placement: placement, layout: layout, colors: colors,
                            speedTest: model.speedTest, pane: pane,
                            scene: AnyView(AppearanceScene(model: model, state: state, placement: placement,
                                                           layout: layout, colors: colors)))
            .onAppear { state.loadWallpaper(for: NSApp.keyWindow?.screen ?? NSScreen.main) }
    }
}

enum AppearanceMetrics {
    static let sceneHeight: CGFloat = 400
    static let barHeight: CGFloat = 30
}

// MARK: - The picture

/// A desktop: the wallpaper, the menu bar with the app's parts in the order
/// of What matters most and a dotted + for each part off, the popover open
/// under it, the Dock with the app's icon, and What matters most as a card.
/// Every part of it is a button that shows its options in the panel.
struct AppearanceScene: View {
    let model: MonitorViewModel
    @ObservedObject var state: AppearanceState
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var colors: MenuBarColors

    /// A quiet gradient for when the wallpaper can't be read: the app's
    /// blues, dark enough for the bar's white.
    static let fallback = LinearGradient(colors: [Color(red: 0.17, green: 0.23, blue: 0.36),
                                                  Color(red: 0.29, green: 0.25, blue: 0.40)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)

    var body: some View {
        // The figures move: drawn again every second while it's open.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            ZStack(alignment: .top) {
                background
                VStack(spacing: 0) {
                    menuBar
                    HStack(alignment: .top, spacing: 12) {
                        priorityCard
                        Spacer(minLength: 0)
                        if placement.placement.showsMenuBar { popover }
                    }
                    .padding(12)
                    Spacer(minLength: 0)
                    dock.padding(.bottom, 10)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: AppearanceMetrics.sceneHeight)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .environment(\.colorScheme, .dark)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Your menu bar, popover and Dock"))
    }

    @ViewBuilder
    private var background: some View {
        if let wallpaper = state.wallpaper {
            // Filling the picture's own size, never setting it: a wallpaper
            // drawn to fill sizes its view to itself, pushing the bar out.
            Color.clear
                .overlay {
                    Image(nsImage: wallpaper)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
                .overlay(Color.black.opacity(0.18))
                .clipped()
                .accessibilityHidden(true)
        } else {
            Self.fallback.accessibilityHidden(true)
        }
    }

    // MARK: The menu bar

    private var menuBar: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            if placement.placement.showsMenuBar {
                ForEach(placement.priority.reversed().filter { !placement.parts.contains($0) }) { part in
                    ghost(part)
                }
                // macOS puts the first nearest the clock: the list reversed.
                ForEach(placement.itemsShown.reversed()) { part in
                    partButton(part)
                }
            } else {
                Text(L("Nothing in the menu bar"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Text(Date.now, format: .dateTime.weekday(.abbreviated).hour().minute())
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.leading, 8)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .frame(height: AppearanceMetrics.barHeight)
        .background(Color.black.opacity(0.55))
    }

    private func ghost(_ part: MenuBarPart) -> some View {
        Button { placement.setPart(part, shown: true); state.pick = .part(part) } label: {
            Text(L("+ %@", part.title))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .foregroundStyle(.white.opacity(0.55)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Add %@ to the menu bar", part.title))
        .help(L("Add %@ to the menu bar", part.title))
    }

    private func partButton(_ part: MenuBarPart) -> some View {
        let picked = state.pick == .part(part)
        return Button { state.pick = .part(part) } label: {
            Image(nsImage: image(part))
                .padding(.horizontal, 4)
                .frame(height: AppearanceMetrics.barHeight - 4)
                .background(RoundedRectangle(cornerRadius: 5).fill(picked ? Color.accentColor.opacity(0.3) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(picked ? Color.accentColor : .clear, lineWidth: 1.5))
                .overlay(alignment: .topLeading) { rankBadge(placement.rank(part)).offset(x: -4, y: -3) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(part.title)
        .accessibilityValue(spoken(part))
        .accessibilityHint(L("Number %@ in What matters most", String(placement.rank(part))))
        .help(part.title)
    }

    private func rankBadge(_ rank: Int) -> some View {
        Text(verbatim: "\(rank)")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 12, height: 12)
            .background(Circle().fill(rank == 1 ? Color.accentColor : Color.gray))
            .accessibilityHidden(true)
    }

    /// The part as the menu bar draws it now, on the picture's dark bar:
    /// the app's own pictures, which take their colors from the appearance
    /// they're drawn in, and drew a light bar's dim ones here.
    private func image(_ part: MenuBarPart) -> NSImage {
        let drawn = barImage(part)
        let onDark = NSImage(size: drawn.size, flipped: false) { rect in
            NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { drawn.draw(in: rect) }
            return true
        }
        onDark.cacheMode = .never
        return onDark
    }

    private func barImage(_ part: MenuBarPart) -> NSImage {
        guard part != .live else {
            let shows: MenuBarShows = placement.liveShowsIcon ? .icon : placement.menuBarShows
            switch shows {
            case .speeds:            return model.menuBarImage
            case .download, .upload: return MenuBarPartImage.oneSpeed(model.readout, upload: shows == .upload)
            case .icon:              return model.menuBarIcon.image
            }
        }
        let figure = model.menuBarFigures.figure(part)
            ?? MenuBarFigure(figure: "…", label: "", spoken: "", tooltip: "")
        return MenuBarPartImage.image(figure, part: part)
    }

    private func spoken(_ part: MenuBarPart) -> String {
        guard part != .live else {
            return model.menuBarSpoken(placement.liveShowsIcon ? .icon : placement.menuBarShows)
        }
        return model.menuBarFigures.figure(part)?.spoken ?? ""
    }

    // MARK: What matters most

    /// Its title chooses the order; each row chooses that part, so every
    /// part's options are a click away even with nothing in the menu bar.
    private var priorityCard: some View {
        let picked = state.pick == .priority
        return VStack(alignment: .leading, spacing: 4) {
            Button { state.pick = .priority } label: {
                HStack {
                    Text(L("What matters most")).font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 10)).accessibilityHidden(true)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(picked ? Color.accentColor.opacity(0.3) : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("What matters most"))
            .accessibilityValue(placement.priority.map { "\(placement.rank($0)), \($0.title)" }.joined(separator: L(", ")))
            .help(L("Change the order"))
            ForEach(placement.priority) { part in
                let rowPicked = state.pick == .part(part)
                Button { state.pick = .part(part) } label: {
                    HStack(spacing: 6) {
                        rankBadge(placement.rank(part)).scaleEffect(1.2)
                        Text(part.title).font(.system(size: 11))
                        Spacer(minLength: 6)
                        Text(PriorityText.place(part, in: placement))
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 6).fill(rowPicked ? Color.accentColor.opacity(0.3) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(part.title)
                .accessibilityValue(L("Number %@, %@", String(placement.rank(part)), PriorityText.place(part, in: placement)))
            }
        }
        .foregroundStyle(.white)
        .padding(8)
        .frame(width: 214, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(picked ? Color.accentColor : Color.white.opacity(0.18), lineWidth: picked ? 2 : 1))
        .accessibilityElement(children: .contain)
    }

    // MARK: The popover

    private var popover: some View {
        VStack(alignment: .leading, spacing: 8) {
            if layout.showsLive || state.pick == .popover(.live) {
                popoverButton(.live) {
                    HStack(spacing: 10) {
                        Text(model.readout.down).foregroundStyle(Color(nsColor: colors.download))
                        Text(model.readout.up).foregroundStyle(Color(nsColor: colors.upload))
                    }
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                popoverButton(.live) {
                    Text(L("Live is hidden")).font(.system(size: 11)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(spacing: 5) {
                ForEach(layout.order) { section in
                    popoverButton(section) {
                        VStack(spacing: 3) {
                            Image(systemName: Self.symbol(section)).font(.system(size: 13))
                                .foregroundStyle(Self.tint(section))
                            Text(section.title).font(.system(size: 9)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<3, id: \.self) { row in
                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.12))
                        .frame(width: [150, 120, 90][row], height: 6)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(10)
        .frame(width: 250)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.16).opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        .foregroundStyle(.white)
    }

    private func popoverButton<Label: View>(_ section: PopoverSection, @ViewBuilder label: () -> Label) -> some View {
        let picked = state.pick == .popover(section)
        let shown = layout.isShown(section)
        return Button { state.pick = .popover(section) } label: {
            label()
                .padding(6)
                .opacity(shown ? 1 : 0.4)
                .background(RoundedRectangle(cornerRadius: 7).fill(picked ? Color.accentColor.opacity(0.25) : Color.white.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(picked ? Color.accentColor : Color.white.opacity(shown ? 0.1 : 0.35),
                                  style: StrokeStyle(lineWidth: picked ? 1.5 : 1, dash: shown ? [] : [3, 2])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Popover: %@", section.title))
        .accessibilityValue(shown ? "" : L("Hidden"))
    }

    static func symbol(_ section: PopoverSection) -> String {
        switch section {
        case .live:       return "speedometer"
        case .today:      return MainSection.history.symbol
        case .companies:  return MainSection.connections.symbol
        case .blocked:    return MainSection.ads.symbol
        case .connection: return "wifi"
        }
    }

    static func tint(_ section: PopoverSection) -> Color {
        switch section {
        case .today:      return AppPalette.data
        case .companies:  return AppPalette.connections
        case .blocked:    return AppPalette.blocked
        default:          return .white
        }
    }

    // MARK: The Dock

    private var dock: some View {
        let picked = state.pick == .dock
        return HStack(spacing: 8) {
            ForEach([Color(white: 0.45), Color(red: 0.48, green: 0.43, blue: 0.54)], id: \.self) { tile in
                RoundedRectangle(cornerRadius: 9).fill(tile).frame(width: 40, height: 40).accessibilityHidden(true)
            }
            Button { state.pick = .dock } label: {
                Image(nsImage: dockImage)
                    .resizable()
                    .frame(width: 52, height: 52)
                    .opacity(placement.placement.showsDock ? 1 : 0.45)
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(picked ? Color.accentColor : .clear, lineWidth: 2))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Dock icon"))
            .accessibilityValue(dockSpoken)
            RoundedRectangle(cornerRadius: 9).fill(Color(red: 0.37, green: 0.5, blue: 0.47))
                .frame(width: 40, height: 40).accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.16)))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.white.opacity(0.2)))
    }

    /// The Dock icon as it is, or would be: its first part, or the app's.
    private var dockImage: NSImage {
        guard placement.drawsOnDock else { return NSApp.applicationIconImage }
        let first = placement.firstPart
        let figures = model.menuBarFigures
        let figure = DockFigure.make(first, figure: figures.figure(first), ads: figures.adsState,
                                     connectionsCount: placement.connectionsCount)
        return DockSpeedView.image(first == .live ? model.readout : nil, figure: figure, side: 64, dark: true)
    }

    private var dockSpoken: String {
        guard placement.placement.showsDock else { return L("Only while a window is open") }
        guard placement.drawsOnDock else { return L("App icon") }
        let first = placement.firstPart
        return first == .live ? model.menuBarSpoken
            : DockFigure.spoken(first, figure: model.menuBarFigures.figure(first), ads: model.menuBarFigures.adsState)
    }
}

// MARK: - The panel

/// The options of what's chosen in the picture, in Settings' grouped form.
struct AppearanceInspector: View {
    let model: MonitorViewModel
    @ObservedObject var state: AppearanceState
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var colors: MenuBarColors
    @ObservedObject var speedTest: SpeedTestController
    /// Custom… for the speed colors: General's own state, which it had.
    @ObservedObject var pane: SettingsPaneState
    /// The picture, above the options.
    let scene: AnyView

    var body: some View {
        Form {
            Section {} header: { scene.padding(.bottom, 6) }
            switch state.pick {
            case .priority:              priority
            case .part(let part):        partSections(part)
            case .popover(let section):  popoverSection(section)
            case .dock:                  dockSection
            }
        }
        .settingsForm()
    }

    // MARK: What matters most

    private var priority: some View {
        MenuBarPartsSection(placement: placement, showsOptions: false)
    }

    // MARK: A part

    @ViewBuilder
    private func partSections(_ part: MenuBarPart) -> some View {
        Section {
            if placement.placement.showsMenuBar {
                LabeledContent(L("In the menu bar")) {
                    Toggle(L("%@ in the menu bar", part.title),
                           isOn: Binding(get: { placement.parts.contains(part) },
                                         set: { placement.setPart(part, shown: $0) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            LabeledContent(L("Priority")) {
                PriorityStepper(part: part, placement: placement)
            }
            if placement.placement.showsMenuBar, placement.parts.contains(part) {
                MenuBarPartOptions(part: part, placement: placement, indented: false)
            }
        } header: {
            Text(part.title)
        } footer: {
            SettingsFootnote(MenuBarPartsSection.explanation(part))
        }
        if part == .live {
            LiveSpeedSections(speedTest: speedTest, speedRefresh: model.speedRefresh, colors: colors,
                              placement: placement, state: pane)
        }
    }

    // MARK: The popover

    private func popoverSection(_ section: PopoverSection) -> some View {
        PopoverViewsSection(layout: layout)
    }

    // MARK: The Dock

    private var dockSection: some View {
        Section {
            // Where the app shows (#69): one control with three choices,
            // never neither. Takes effect at once.
            ExplainedRow(L("Show NetworkMonitor in"),
                         L("Menu bar: the live speeds or the app's icon in the menu bar, and a Dock icon only while a window is open. Dock: nothing in the menu bar; the Dock icon shows the speeds or the app's icon, and its menu has what the menu bar item's menu has. Both: the menu bar item, and a Dock icon all the time, showing the app's icon or the speeds."), docs: .dock) {
                SettingsSwitch(L("Show NetworkMonitor in"), selection: $placement.placement, options: AppPlacement.allCases) { $0.label }
            }
            // What the Dock icon shows (#523, #938): only there while there's
            // a Dock icon all the time, in Dock or Both, each with its own.
            if placement.placement.showsDock {
                ExplainedRow(L("Dock icon"),
                             L("First priority: the whole Dock icon shows the first of What matters most: the live speeds in the speed colors, the data you've used, your connections, or a shield that says whether ad blocking is on. App icon: NetworkMonitor's own icon. Dock and Both each keep their own choice: First priority to begin with in Dock, App icon in Both."), docs: .dock) {
                    SettingsSwitch(L("Dock icon"), selection: $placement.dockIcon, options: DockIcon.allCases) { $0.label }
                }
            }
            // How that icon looks (#807): only while it draws, one choice
            // for Dock and Both.
            if placement.drawsOnDock {
                ExplainedRow(L("Appearance"),
                             L("System: the Dock icon follows your Mac's appearance, and changes when it does. Light or Dark: it stays that way whatever the Mac is set to. One choice for Dock and Both."), docs: .dock) {
                    SettingsSwitch(L("Appearance"), selection: $placement.dockAppearance, options: DockAppearance.allCases) { $0.label }
                }
            }
        } header: {
            Text(L("Dock"))
        } footer: {
            SettingsFootnote(dockFootnote)
        }
    }

    private var dockFootnote: String {
        switch placement.placement {
        case .menuBar:
            return L("Menu bar: the Dock icon shows only while a window is open. Dock or Both keep it there, showing the first of What matters most or the app's icon.")
        case .dock, .both:
            return placement.drawsOnDock
                ? L("The Dock icon shows the first of What matters most: %@.", placement.firstPart.title)
                : L("The Dock icon is the app's own.")
        }
    }
}

/// ↑ ↓ and Make it first, for one part.
struct PriorityStepper: View {
    let part: MenuBarPart
    @ObservedObject var placement: AppPlacementSetting

    var body: some View {
        let rank = placement.rank(part)
        HStack(spacing: 8) {
            Button { placement.move(part, by: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(rank == 1)
                .accessibilityLabel(L("Move %@ up", part.title))
            Text(L("%@ of %@", String(rank), String(placement.priority.count)))
                .monospacedDigit()
            Button { placement.move(part, by: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(rank == placement.priority.count)
                .accessibilityLabel(L("Move %@ down", part.title))
            Button(rank == 1 ? L("First") : L("Make It First")) { placement.makeFirst(part) }
                .disabled(rank == 1)
        }
    }
}
