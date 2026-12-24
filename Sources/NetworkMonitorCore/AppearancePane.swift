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
    @Published public var pick: AppearancePick = .part(.live)
    @Published public var wallpaper: NSImage?
    /// The page's tour (#974).
    public let tour: AppearanceTour
    /// Wide enough for the settings to sit in the picture (#974).
    @Published public var isWide = true

    public init(tour: AppearanceTour = AppearanceTour()) {
        self.tour = tour
    }

    /// One of the popover's views, chosen: the picture's popover shows it
    /// and the panel its options (#950). The one way they're chosen
    /// together; the panel follows the popover, never the other way.
    public func pickPopover(_ section: PopoverSection, in model: MonitorViewModel) {
        if model.popoverLayout.isShown(section) { model.showPopoverSection(section) }
        pick = .popover(section)
    }

    /// What's chosen in the picture, as a click there chooses it: a view of
    /// the popover shows in it too.
    public func choose(_ pick: AppearancePick, in model: MonitorViewModel) {
        if case .popover(let section) = pick { pickPopover(section, in: model) } else { self.pick = pick }
    }

    /// What's chosen belongs to a feature switched off since (#1045): Live
    /// speed's options instead, which are always there.
    func leaveWhatsOff(parts: [MenuBarPart], views: [PopoverSection]) {
        switch pick {
        case .part(let part) where !parts.contains(part):       pick = .part(.live)
        case .popover(let section) where !views.contains(section): pick = .part(.live)
        default: break
        }
    }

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

/// Where the picture's popover goes when one of its buttons opens a window
/// or Settings, as the menu bar's does (#946).
public struct PopoverActions {
    public var settings: () -> Void = {}
    public var history: () -> Void = {}
    public var connections: () -> Void = {}
    public var ads: () -> Void = {}
    public var network: () -> Void = {}
    public var live: () -> Void = {}
    public var incoming: () -> Void = {}
    /// A section's own settings, from a popover view's panel.
    public var openSettings: (MainSection) -> Void = { _ in }

    public init() {}
}

/// Settings: Appearance or General, chosen in the window's toolbar (#946).
struct SettingsPages: View {
    @ObservedObject var appearance: AppearanceState
    let model: MonitorViewModel
    let pane: SettingsPaneState
    var actions = PopoverActions()
    let general: AnyView

    var body: some View {
        switch appearance.page {
        case .appearance: AppearancePane(model: model, state: appearance, pane: pane, actions: actions)
        case .general:    general
        }
    }
}

/// The picture, and under it the options of what's chosen in it.
struct AppearancePane: View {
    let model: MonitorViewModel
    @ObservedObject var state: AppearanceState
    let pane: SettingsPaneState
    var actions: PopoverActions
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var colors: MenuBarColors
    @ObservedObject var tour: AppearanceTour
    /// The window's own appearance, for the settings drawn on the picture.
    @Environment(\.colorScheme) private var scheme

    init(model: MonitorViewModel, state: AppearanceState, pane: SettingsPaneState, actions: PopoverActions = PopoverActions()) {
        self.model = model
        self.state = state
        self.pane = pane
        self.actions = actions
        self.placement = .shared
        self.layout = model.popoverLayout
        self.colors = model.menuBarColors
        self.tour = state.tour
    }

    /// Every part by name above the picture (#974). On a wide window the
    /// settings of what's chosen sit in the picture, beside the popover,
    /// where the wallpaper was empty: Kevin, 23 Dec 2026, "on a big screen I
    /// have a lot of empty space in the middle". On a narrower one they're
    /// under it, scrolling with it.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AppearanceNames(model: model, state: state, placement: placement, layout: layout, tour: tour)
                .padding(.horizontal, 20)
                .padding(.top, 8)
            // Chosen by the page's width, measured: the layout changes only
            // when the width crosses it, so a change of setting never builds
            // the panel again and takes the keyboard's place away.
            if state.isWide {
                scene(inspector: AnyView(card))
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    scene(inspector: nil)
                        .padding(.horizontal, 20)
                    inspector.tourStop(.settings)
                }
            }
        }
        .background(GeometryReader { proxy in
            Color.clear.preference(key: PageWidth.self, value: proxy.size.width)
        })
        .onPreferenceChange(PageWidth.self) { width in
            let wide = width >= AppearanceMetrics.wideMinWidth
            if wide != state.isWide { state.isWide = wide }
        }
        .overlayPreferenceValue(TourStops.self) { anchors in
            AppearanceTourOverlay(tour: tour, anchors: anchors)
        }
        .onReceive(model.features.$off.receive(on: DispatchQueue.main)) { _ in
            state.leaveWhatsOff(parts: placement.partChoices, views: layout.rows)
        }
        .onAppear {
            state.loadWallpaper(for: NSApp.keyWindow?.screen ?? NSScreen.main)
            // Once laid out, so the tour has its parts to point at.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [tour] in
                withAnimation(Motion.content) { tour.startIfFirstTime() }
            }
        }
    }

    private func scene(inspector: AnyView?) -> some View {
        AppearanceScene(model: model, state: state, placement: placement, layout: layout, colors: colors,
                        actions: actions, inspector: inspector)
    }

    private var inspector: AppearanceInspector {
        AppearanceInspector(model: model, state: state, placement: placement, layout: layout, colors: colors,
                            speedTest: model.speedTest, pane: pane, actions: actions)
    }

    /// The settings on the picture: in the window's own appearance, on a
    /// card, as a window over the wallpaper.
    private var card: some View {
        inspector
            // Opaque, as a window is: a material went grey over a dark
            // wallpaper in Light Mode.
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
            .environment(\.colorScheme, scheme)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Settings"))
    }
}

/// The Appearance page's width, for where its settings go.
struct PageWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

enum AppearanceMetrics {
    /// The least the picture is: the popover, as tall as it is, sets more.
    static let sceneMinHeight: CGFloat = 400
    static let barHeight: CGFloat = 30
    /// The page's width from which the settings sit in the picture (#974):
    /// room for them (about 440) beside the popover.
    static let wideMinWidth: CGFloat = 900
}

// MARK: - The picture

/// A desktop: the wallpaper, the menu bar with the app's parts and a dotted
/// + for each part off, the app's own popover open under it, live (#946),
/// and the Dock with the app's icon. Every part of it is a button that shows
/// its options in the panel; the popover works as it does from the menu
/// bar, and the panel follows the view it shows.
struct AppearanceScene: View {
    let model: MonitorViewModel
    @ObservedObject var state: AppearanceState
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var colors: MenuBarColors
    var actions = PopoverActions()
    /// The settings of what's chosen, drawn in the picture beside the
    /// popover on a wide window (#974); nil when they're under it.
    var inspector: AnyView? = nil

    /// A quiet gradient for when the wallpaper can't be read: the app's
    /// blues, dark enough for the bar's white.
    static let fallback = LinearGradient(colors: [Color(red: 0.17, green: 0.23, blue: 0.36),
                                                  Color(red: 0.29, green: 0.25, blue: 0.40)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)

    var body: some View {
        VStack(spacing: 0) {
            // The figures move: drawn again every second while it's open.
            TimelineView(.periodic(from: .now, by: 1)) { context in menuBar(context.date) }
                .tourStop(.menuBar)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    if let inspector {
                        inspector
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .tourStop(.settings)
                    }
                    Spacer(minLength: 12)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in dock }
                        .tourStop(.dock)
                        .frame(maxWidth: .infinity)
                }
                if placement.placement.showsMenuBar {
                    popoverColumn
                }
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, minHeight: AppearanceMetrics.sceneMinHeight, alignment: .top)
        .background { background }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Your menu bar, popover and Dock"))
        // The panel follows the popover's view, as you move through it;
        // never the menu bar's popover opening on its own view. One way
        // only: the popover's view is what's chosen, and the panel shows it
        // (two ways, each following the other, could chase each other).
        .onReceive(model.$popoverSection.dropFirst().removeDuplicates()) { section in
            guard !model.isPopoverShownFromMenuBar else { return }
            // One just hidden in its panel: the popover moves on, the panel stays.
            if case .popover(let picked) = state.pick, !layout.isShown(picked) { return }
            if state.pick != .popover(section) { state.pick = .popover(section) }
        }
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
                // Clipped, what's outside still takes clicks: a square
                // wallpaper took those of the names above (#1008).
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            Self.fallback.accessibilityHidden(true)
        }
    }

    // MARK: The menu bar

    private func menuBar(_ date: Date) -> some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            if placement.placement.showsMenuBar {
                ForEach(placement.partChoices.reversed().filter { !placement.parts.contains($0) }) { part in
                    ghost(L("+ %@", part.title), name: L("Add %@ to the menu bar", part.title)) {
                        withAnimation(Motion.content) { placement.setPart(part, shown: true) }
                        state.pick = .part(part)
                    }
                }
                // Live speed nearest the clock, where macOS puts the app's first.
                ForEach(placement.itemsShown.reversed()) { part in
                    partButton(part, date: date)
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

    /// A dotted capsule for something that's off: a click puts it back.
    private func ghost(_ title: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .foregroundStyle(.white.opacity(0.6)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .help(name)
    }

    private func partButton(_ part: MenuBarPart, date: Date) -> some View {
        let picked = state.pick == .part(part)
        return Button { state.pick = .part(part) } label: {
            MenuBarPartPicture(part: part, model: model, placement: placement, colors: colors, date: date)
                .padding(.horizontal, 4)
                .frame(height: AppearanceMetrics.barHeight - 4)
                .background(RoundedRectangle(cornerRadius: 5).fill(picked ? Color.accentColor.opacity(0.3) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(picked ? Color.accentColor : .clear, lineWidth: 1.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(part.title)
        .accessibilityValue(spoken(part))
        .help(part.title)
    }

    private func spoken(_ part: MenuBarPart) -> String {
        guard part != .live else {
            return model.menuBarSpoken(placement.liveShowsIcon ? .icon : placement.menuBarShows)
        }
        return model.menuBarFigures.figure(part)?.spoken ?? ""
    }

    // MARK: The popover

    /// The app's own popover, as it opens from the menu bar: its buttons
    /// move between its views and open its windows. Under it, a dotted + for
    /// each view hidden in Settings, as the menu bar has for its parts.
    private var popoverColumn: some View {
        let picked: Bool = { if case .popover = state.pick { return true } else { return false } }()
        return VStack(alignment: .trailing, spacing: 8) {
            MenuBarPopoverView(model: model, onSettings: actions.settings, onHistory: actions.history,
                               onConnections: actions.connections, onAds: actions.ads,
                               onHotspotSettings: actions.network, onLive: actions.live,
                               onIncoming: actions.incoming)
                // Its buttons and top are dragged into place here (#994).
                .environment(\.popoverArranges, true)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(picked ? Color.accentColor : Color.white.opacity(0.16), lineWidth: picked ? 2 : 1))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .fixedSize()
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("Popover"))
                .tourStop(.popover)
            let hidden = layout.rows.filter { !layout.isShown($0) }
            if !hidden.isEmpty {
                HStack(spacing: 4) {
                    ForEach(hidden) { section in
                        ghost(L("+ %@", section.title), name: L("Add %@ to the popover", section.title)) {
                            withAnimation(Motion.content) { layout.setShown(section, true) }
                            state.pickPopover(section, in: model)
                        }
                    }
                }
            }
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

    private var dockImage: NSImage { Self.dockImage(model: model, placement: placement) }

    /// The Dock icon as it is, or would be: what it shows, or the app's.
    static func dockImage(model: MonitorViewModel, placement: AppPlacementSetting) -> NSImage {
        guard placement.drawsOnDock else { return NSApp.applicationIconImage }
        let shows = placement.dockShown
        let figures = model.menuBarFigures
        let figure = DockFigure.make(shows, figure: shows.part.flatMap(figures.figure), ads: figures.adsState,
                                     place: figures.place)
        return DockSpeedView.image(shows == .live ? model.readout : nil, figure: figure, side: 64, dark: true)
    }

    private var dockSpoken: String {
        guard placement.placement.showsDock else { return L("Only while a window is open") }
        guard placement.drawsOnDock else { return L("App icon") }
        let shows = placement.dockShown
        let figures = model.menuBarFigures
        return shows == .live ? model.menuBarSpoken
            : DockFigure.spoken(shows, figure: shows.part.flatMap(figures.figure), ads: figures.adsState,
                                place: figures.place)
    }
}

/// A part of the menu bar as the menu bar draws it now, on a dark bar: the
/// picture in Settings › Appearance (#936) and setup's (#974).
struct MenuBarPartPicture: View {
    let part: MenuBarPart
    let model: MonitorViewModel
    @ObservedObject var placement: AppPlacementSetting
    /// Its colors, followed: a color picked shows here at once (#1009).
    @ObservedObject var colors: MenuBarColors
    /// When it's drawn: a new second draws it again, with the figures then
    /// (#1009). The figures aren't watched, so without it the picture kept
    /// its first ones.
    var date: Date

    /// A template, in the menu bar's own colour, is white on the picture's
    /// dark bar, as macOS draws it there (#956).
    var body: some View {
        let drawn = barImage
        if drawn.isTemplate {
            Image(nsImage: drawn).renderingMode(.template).foregroundStyle(.white)
        } else {
            Image(nsImage: image)
        }
    }

    /// The part as the menu bar draws it now, on the picture's dark bar:
    /// the app's own pictures, which take their colors from the appearance
    /// they're drawn in, and drew a light bar's dim ones here.
    private var image: NSImage {
        let drawn = barImage
        let onDark = NSImage(size: drawn.size, flipped: false) { rect in
            NSAppearance(named: .darkAqua)?.performAsCurrentDrawingAppearance { drawn.draw(in: rect) }
            return true
        }
        onDark.cacheMode = .never
        return onDark
    }

    private var barImage: NSImage {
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
        return MenuBarPartImage.image(figure, part: part, color: colors.color(of: part))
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
    var actions = PopoverActions()

    var body: some View {
        Form {
            switch state.pick {
            case .part(let part):        partSections(part)
            case .popover(let section):  PopoverViewSections(section: section, model: model, layout: layout,
                                                             openSettings: actions.openSettings)
            case .dock:
                dockSection
                dockShowsSections
            }
        }
        .settingsForm()
    }

    // MARK: A part

    @ViewBuilder
    private func partSections(_ part: MenuBarPart) -> some View {
        Section {
            if placement.placement.showsMenuBar {
                LabeledContent(L("In the menu bar")) {
                    Toggle(L("%@ in the menu bar", part.title),
                           isOn: Binding(get: { placement.parts.contains(part) },
                                         set: { shown in withAnimation(Motion.content) { placement.setPart(part, shown: shown) } }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            if placement.placement.showsMenuBar, placement.parts.contains(part) {
                MenuBarPartOptions(part: part, placement: placement, indented: false)
            }
        } header: {
            Text(part.title)
        } footer: {
            SettingsFootnote(part.explanation)
        }
        // With no menu bar there's no popover to click for its Data: its
        // totals are Data used's then.
        if part == .data, !placement.placement.showsMenuBar {
            PopoverTotalsSection(model: model)
        }
        // Its color, while it's in the menu bar (#1009).
        if part == .data, placement.placement.showsMenuBar, placement.parts.contains(.data) {
            DataColorSection(colors: colors, state: pane)
        }
        if part == .live {
            LiveSpeedSections(speedTest: speedTest, speedRefresh: model.speedRefresh, colors: colors,
                              placement: placement, state: pane)
        }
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
            // What the Dock icon shows (#523, #938, #956): one choice, only
            // there while there's a Dock icon all the time, in Dock or Both.
            if placement.placement.showsDock {
                ExplainedRow(L("Dock icon shows"),
                             L("The whole Dock icon shows what matters most to you: the live speeds, the data you've used, a shield that says whether ad blocking is on, or the network you're on (Wi-Fi, Ethernet or a hotspot). App icon: NetworkMonitor's own icon. Live speed to begin with in Dock, App icon in Both."), docs: .dock) {
                    SettingsSwitch(L("Dock icon shows"), selection: $placement.dockChoice, options: placement.dockChoices) { $0.label }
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

    /// The options of what the Dock icon shows (#956): with the Dock alone
    /// there's no menu bar part to click for them.
    @ViewBuilder
    private var dockShowsSections: some View {
        if placement.drawsOnDock {
            switch placement.dockShown {
            case .live:
                LiveSpeedSections(speedTest: speedTest, speedRefresh: model.speedRefresh, colors: colors,
                                  placement: placement, state: pane)
            case .data:
                Section {
                    MenuBarPartOptions(part: .data, placement: placement, indented: false)
                } header: {
                    Text(MenuBarPart.data.title)
                }
                if !placement.placement.showsMenuBar {
                    PopoverTotalsSection(model: model)
                }
            case .ads, .network:
                EmptyView()
            }
        }
    }

    private var dockFootnote: String {
        switch placement.placement {
        case .menuBar:
            return L("Menu bar: the Dock icon shows only while a window is open. Dock or Both keep it there, showing what matters most to you or the app's icon.")
        case .dock, .both:
            return placement.drawsOnDock
                ? L("The Dock icon shows %@.", placement.dockShown.title)
                : L("The Dock icon is the app's own.")
        }
    }
}

// MARK: - Places

/// A place in an order, from 1, as one switch (#946): the place is what's
/// chosen, and you see it. It was ↑, "2 of 4", ↓ and Make It First: three
/// controls for one choice.
// MARK: - The popover's views

/// The options of one of the popover's views (#946): whether it shows,
/// whether it's on top and its place among the buttons (#994), and what's
/// its own; for the rest, its section's settings a click away.
struct PopoverViewSections: View {
    let section: PopoverSection
    let model: MonitorViewModel
    @ObservedObject var layout: PopoverLayout
    let openSettings: (MainSection) -> Void

    var body: some View {
        Section {
            LabeledContent(L("In the popover")) {
                Toggle(L("Show %@ in the popover", section.title),
                       isOn: Binding(get: { layout.isShown(section) },
                                     set: { shown in withAnimation(Motion.content) { layout.setShown(section, shown) } }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    // The last view shown stays: the popover would open on nothing.
                    .disabled(layout.isShown(section) && !layout.canHide(section))
                    .help(layout.whyShown(section) ?? L("Show %@ in the popover", section.title))
            }
            // On top, and the buttons' order (#994): what dragging in the
            // preview does, for the keyboard and VoiceOver.
            LabeledContent(L("On top of the popover")) {
                if layout.top == section {
                    Label(L("On Top"), systemImage: "checkmark")
                        .foregroundStyle(.secondary)
                } else {
                    Button(L("Show on Top")) {
                        withAnimation(Motion.content) { layout.setTop(section) }
                    }
                    .help(L("Show %@ big, at the top of the popover", section.title))
                }
            }
            if layout.top != section {
                LabeledContent(L("Among the buttons")) {
                    HStack(spacing: 6) {
                        Button { withAnimation(Motion.content) { layout.move(section, by: -1) } } label: {
                            Image(systemName: "arrow.left")
                        }
                        .disabled(!layout.canMove(section, by: -1))
                        .help(L("Move Left"))
                        .accessibilityLabel(L("Move Left"))
                        Button { withAnimation(Motion.content) { layout.move(section, by: 1) } } label: {
                            Image(systemName: "arrow.right")
                        }
                        .disabled(!layout.canMove(section, by: 1))
                        .help(L("Move Right"))
                        .accessibilityLabel(L("Move Right"))
                    }
                }
            }
            LabeledContent(L("Every view")) {
                HStack(spacing: 6) {
                    Button(L("Show All")) {
                        withAnimation(Motion.content) { layout.restore() }
                    }
                    .disabled(layout.isDefault)
                    Button(L("Put Back as It Came")) {
                        withAnimation(Motion.content) { layout.restoreArrangement() }
                    }
                    .disabled(layout.isStandardArrangement)
                    .help(L("Live on top, and the buttons in their first order"))
                }
            }
        } header: {
            Text(L("Popover: %@", section.title))
        } footer: {
            SettingsFootnote(footnote)
        }
        if section == .today {
            PopoverTotalsSection(model: model)
        }
        if let target = Self.settingsSection(section) {
            Section {
                Button { openSettings(target) } label: {
                    HStack {
                        Label(L("Settings for %@", target.title), systemImage: target.symbol)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .wholeRow()
                .help(L("Open the settings for %@", target.title))
            }
        }
    }

    private var footnote: String {
        if section == layout.top {
            return L("On top, shown big. The popover opens here. Drag a button onto it in the preview to put another view on top.")
        }
        return section == layout.opening
            ? L("The popover opens here, since what's on top is hidden. A hidden view keeps its window and its settings.")
            : L("Drag its button in the preview to change the order, or onto the top to show it there. A hidden view keeps its window and its settings.")
    }

    /// The section whose window the view opens, for its own settings.
    static func settingsSection(_ section: PopoverSection) -> MainSection? {
        switch section {
        case .live:       return .live
        case .today:      return .history
        case .companies:  return .connections
        case .blocked:    return .ads
        case .connection: return .network
        }
    }
}
