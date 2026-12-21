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

    init(model: MonitorViewModel, state: AppearanceState, pane: SettingsPaneState, actions: PopoverActions = PopoverActions()) {
        self.model = model
        self.state = state
        self.pane = pane
        self.actions = actions
        self.placement = .shared
        self.layout = model.popoverLayout
        self.colors = model.menuBarColors
    }

    /// The picture on top and its panel under it, scrolling as one: the
    /// panel's rows are Settings' own, as wide as they were in General. Side
    /// by side, the speed colors and the switches didn't fit beside it.
    var body: some View {
        AppearanceInspector(model: model, state: state, placement: placement, layout: layout, colors: colors,
                            speedTest: model.speedTest, pane: pane, actions: actions,
                            scene: AnyView(AppearanceScene(model: model, state: state, placement: placement,
                                                           layout: layout, colors: colors, actions: actions)))
            .onAppear { state.loadWallpaper(for: NSApp.keyWindow?.screen ?? NSScreen.main) }
    }
}

enum AppearanceMetrics {
    /// The least the picture is: the popover, as tall as it is, sets more.
    static let sceneMinHeight: CGFloat = 400
    static let barHeight: CGFloat = 30
}

// MARK: - The picture

/// A desktop: the wallpaper, the menu bar with the app's parts in the order
/// of What matters most and a dotted + for each part off, the app's own
/// popover open under it, live (#946), the Dock with the app's icon, and
/// What matters most as a card. Every part of it is a button that shows its
/// options in the panel; the popover works as it does from the menu bar,
/// and the panel follows the view it shows.
struct AppearanceScene: View {
    let model: MonitorViewModel
    @ObservedObject var state: AppearanceState
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var colors: MenuBarColors
    var actions = PopoverActions()

    /// A quiet gradient for when the wallpaper can't be read: the app's
    /// blues, dark enough for the bar's white.
    static let fallback = LinearGradient(colors: [Color(red: 0.17, green: 0.23, blue: 0.36),
                                                  Color(red: 0.29, green: 0.25, blue: 0.40)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)

    var body: some View {
        VStack(spacing: 0) {
            // The figures move: drawn again every second while it's open.
            TimelineView(.periodic(from: .now, by: 1)) { _ in menuBar }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    priorityCard
                    Spacer(minLength: 12)
                    TimelineView(.periodic(from: .now, by: 1)) { _ in dock }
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
                    ghost(L("+ %@", part.title), name: L("Add %@ to the menu bar", part.title)) {
                        withAnimation(Motion.content) { placement.setPart(part, shown: true) }
                        state.pick = .part(part)
                    }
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

    /// The app's own popover, as it opens from the menu bar: its buttons
    /// move between its views and open its windows. Under it, a dotted + for
    /// each view hidden in Settings, as the menu bar has for its parts.
    private var popoverColumn: some View {
        let picked: Bool = { if case .popover = state.pick { return true } else { return false } }()
        return VStack(alignment: .trailing, spacing: 8) {
            MenuBarPopoverView(model: model, onSettings: actions.settings, onHistory: actions.history,
                               onConnections: actions.connections, onAds: actions.ads,
                               onHotspotSettings: actions.network, onLive: actions.live)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.regularMaterial))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(picked ? Color.accentColor : Color.white.opacity(0.16), lineWidth: picked ? 2 : 1))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                .fixedSize()
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("Popover"))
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
    var actions = PopoverActions()
    /// The picture, above the options.
    let scene: AnyView

    var body: some View {
        Form {
            Section {} header: { scene.padding(.bottom, 6) }
            switch state.pick {
            case .priority:              MenuBarPartsSection(placement: placement)
            case .part(let part):        partSections(part)
            case .popover(let section):  PopoverViewSections(section: section, model: model, layout: layout,
                                                             openSettings: actions.openSettings)
            case .dock:                  dockSection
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
            LabeledContent(L("Priority")) {
                PartPlaceSwitch(part: part, placement: placement)
            }
            if placement.placement.showsMenuBar, placement.parts.contains(part) {
                MenuBarPartOptions(part: part, placement: placement, indented: false)
            }
        } header: {
            Text(part.title)
        } footer: {
            SettingsFootnote(MenuBarPartsSection.explanation(part))
        }
        // With no menu bar there's no popover to click for its Data: its
        // totals are Data used's then.
        if part == .data, !placement.placement.showsMenuBar {
            PopoverTotalsSection(model: model)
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

// MARK: - Places

/// A place in an order, from 1, as one switch (#946): the place is what's
/// chosen, and you see it. It was ↑, "2 of 4", ↓ and Make It First: three
/// controls for one choice.
struct PlaceSwitch: View {
    let name: String
    let count: Int
    let place: Int
    let choose: (Int) -> Void

    var body: some View {
        SettingsSwitch(name, selection: Binding(get: { place },
                                                set: { new in withAnimation(Motion.content) { choose(new) } }),
                       options: Array(1...max(count, 1))) { String($0) }
            .fixedSize()
    }
}

/// A part's place in What matters most.
struct PartPlaceSwitch: View {
    let part: MenuBarPart
    @ObservedObject var placement: AppPlacementSetting

    var body: some View {
        PlaceSwitch(name: L("Priority of %@", part.title), count: placement.priority.count,
                    place: placement.rank(part)) { placement.move(part, to: $0) }
            .help(L("1 is nearest the clock, and what the Dock icon shows"))
    }
}

// MARK: - The popover's views

/// The options of one of the popover's views (#946): whether it shows, its
/// place among the buttons, and what's its own; for the rest, its
/// section's settings a click away.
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
            // Among the buttons shown, as the popover has them: a hidden one
            // has no place there until it's shown.
            if section != .live, let place = layout.buttons.firstIndex(of: section) {
                LabeledContent(L("Place among the buttons")) {
                    PlaceSwitch(name: L("Place of %@ among the buttons", section.title), count: layout.buttons.count,
                                place: place + 1) { chosen in
                        let buttons = layout.buttons
                        guard buttons.indices.contains(chosen - 1),
                              let index = layout.order.firstIndex(of: buttons[chosen - 1]) else { return }
                        layout.move(section, to: index)
                    }
                }
            }
            LabeledContent(L("Every view")) {
                Button(L("Show All, in the Original Order")) {
                    withAnimation(Motion.content) { layout.restore() }
                }
                .disabled(layout.isDefault)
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
                .buttonStyle(.plain)
                .help(L("Open the settings for %@", target.title))
            }
        }
    }

    private var footnote: String {
        if section == .live {
            return L("Live is always on top. The popover opens on Live, or on the first view shown while Live is hidden.")
        }
        return section == layout.opening
            ? L("The popover opens here, since Live is hidden. A hidden view keeps its window and its settings.")
            : L("The buttons go left to right in this order. A hidden view keeps its window and its settings.")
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
