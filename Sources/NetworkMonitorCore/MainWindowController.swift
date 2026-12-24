import AppKit
import Combine
import SwiftUI

/// The main window's sections (#436), in the popover's order: Live (#812),
/// the speeds now, the apps moving data and the speed test; Usage History
/// (Data), Connections, Ads and Trackers (Ads blocked) and Network, which
/// holds the connection and hotspots.
/// Then Settings, pinned to the bottom of the sidebar: what applies to the
/// whole app, and a way to each section's own settings.
public enum MainSection: String, CaseIterable, Identifiable {
    case live, history, connections, ads, devices, network, settings

    /// The six that show what happens, with settings of their own.
    public static var features: [MainSection] { [.live, .history, .connections, .ads, .devices, .network] }
    /// What setup offers: not Devices, which does nothing until it's
    /// connected to a server at home (#1062).
    static var inSetup: [MainSection] { features.filter { $0 != .devices } }

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .live:        return L("Live")
        case .history:     return L("Usage History")
        case .connections: return L("Connections")
        case .ads:         return L("Ads and Trackers")
        case .devices:     return L("Devices")
        case .network:     return L("Network")
        case .settings:    return L("Settings")
        }
    }

    /// The section's colour, as its figure in the popover (#436). Live's is
    /// the download colour chosen in Settings › Speed colors, which the
    /// sidebar passes in; this is the default's.
    var color: Color {
        switch self {
        case .live:        return LiveTints.down(MenuBarTints.live)
        case .history:     return AppPalette.data
        case .connections: return AppPalette.connections
        case .ads:         return AppPalette.blocked
        case .devices:     return AppPalette.devices
        case .network:     return .primary
        case .settings:    return .secondary
        }
    }

    public var symbol: String {
        switch self {
        case .live:        return "waveform.path.ecg"
        case .history:     return "chart.bar.xaxis"
        case .connections: return "globe"
        case .ads:         return "shield.lefthalf.filled"
        case .devices:     return "house"
        case .network:     return "wifi"
        case .settings:    return "gearshape"
        }
    }
}

/// Which section is shown, and whether its settings are, for the sidebar.
final class MainNavigation: ObservableObject {
    @Published var section: MainSection = .history
    @Published var showsSettings = false
}

/// The main window (#436): one window with a sidebar, in place of the
/// Connections, Ads and Trackers and Usage History windows, so you can go
/// through them one by one. Each section brings its own toolbar. Its gear
/// shows that section's settings in place, with a back button, as System
/// Settings goes deeper, rather than a second window on top. Settings, for
/// ⌘, and the popover's gear, is the last item of the sidebar.
public final class MainWindowController: NSObject, NSToolbarDelegate {

    /// The sidebar's button and the line that keeps the toolbar's items over
    /// the content, first in every section's toolbar.
    public static let sidebarItems: [NSToolbarItem.Identifier] = [.toggleSidebar, .sidebarTrackingSeparator]
    private static let backItem = NSToolbarItem.Identifier("back")
    /// Settings' Appearance and General (#946): in the toolbar, centered, as
    /// every section's own switch is. Over the page, under the toolbar, a
    /// click on it did nothing.
    private static let pageItem = NSToolbarItem.Identifier("settingsPage")
    private let pageControl = ToolbarSwitch()
    private var pageObservation: AnyCancellable?

    public let window: NSWindow
    let navigation = MainNavigation()
    public let history: HistoryWindowController
    public let connections: ConnectionsWindowController
    public let ads: AdsWindowController
    private let network: NSViewController
    private let networkToolbar = NSToolbar(identifier: "Main.network")
    /// Every device at home (#1062), read only while it's on screen.
    private let devices: NSViewController
    private let devicesToolbar = NSToolbar(identifier: "Main.devices")
    private let home: HomeServerController
    /// Live (#812): the speeds now, the apps and the speed test.
    private let live: NSViewController
    private let liveToolbar = NSToolbar(identifier: "Main.live")
    /// Live's graph and apps redraw only while someone can see them.
    private let onLiveShown: (Bool) -> Void
    /// Network's total for today, the same (#1018).
    private let onNetworkShown: (Bool) -> Void
    /// Settings › Appearance's popover is the app's own, kept current only
    /// while it's on screen (#946): the window open, uncovered, on
    /// Appearance, with a menu bar for it to open from.
    private let onPopoverPreviewShown: (Bool) -> Void
    private var popoverPreviewShown = false
    private var previewObservations: [AnyCancellable] = []
    private let generalToolbar = NSToolbar(identifier: "Main.general")
    private var general: NSViewController!
    /// Settings' page, and what's chosen in Appearance's picture (#936).
    public let appearance = AppearanceState()
    /// Where a section's settings go back to: the section, or Settings when
    /// they were opened from its rows.
    private var backTarget: MainSection?
    private let settingsToolbar = NSToolbar(identifier: "Main.settings")
    /// A section whose feature is switched off (#1045): a page that says so,
    /// with Turn On, and only the gear above it.
    private let offToolbar = NSToolbar(identifier: "Main.off")
    private var offPages: [Feature: NSViewController] = [:]
    private let makeOffPage: (Feature) -> NSViewController
    private let features: FeatureSwitches
    private var featuresObservation: AnyCancellable?
    private let container = MainContainerController()
    private let split = NSSplitViewController()
    private var settingsPages: [MainSection: NSViewController] = [:]
    private let makeSettingsPage: (MainSection) -> NSViewController
    private let historyModel: HistoryViewModel
    private let adsModel: AdsViewModel
    private let glance: TodayGlance
    private var openSection: MainSection?
    /// Sections shown since the window opened: shown again, each keeps its
    /// search, filters and period (#436); reopened, the window starts afresh.
    private var shownSinceOpening: Set<MainSection> = []
    private let connectionsModel: ConnectionsViewModel
    private var occlusion: AnyCancellable?
    /// Uninstall…, from Settings (#436): it was on the old About pane.
    public var onUninstall: () -> Void = {}
    private var languageObservation: AnyCancellable?

    public init(model: MonitorViewModel, history historyModel: HistoryViewModel,
                connections connectionsModel: ConnectionsViewModel, ads adsModel: AdsViewModel) {
        self.historyModel = historyModel
        self.adsModel = adsModel
        self.connectionsModel = connectionsModel
        glance = model.todayGlance
        features = model.features
        makeOffPage = { [weak model] feature in
            let page = FeatureOffPage(feature: feature) { model?.setFeature(feature, true) }
            let host = NSHostingController(rootView: page.localizedRoot())
            host.sizingOptions = []
            return host
        }
        history = HistoryWindowController(model: historyModel, standalone: false)
        connections = ConnectionsWindowController(model: connectionsModel, standalone: false)
        ads = AdsWindowController(model: adsModel, standalone: false)
        let state = SettingsPaneState()
        let networkHost = NSHostingController(rootView: NetworkView(model: model, metering: model.metering,
                                                                    speedTest: model.speedTest, state: state,
                                                                    filter: model.filter).localizedRoot())
        networkHost.sizingOptions = []
        network = networkHost
        home = model.homeServer
        let devicesHost = NSHostingController(rootView: DevicesView(home: model.homeServer).localizedRoot())
        devicesHost.sizingOptions = []
        devices = devicesHost
        let liveHost = NSHostingController(rootView: LivePageView(live: model.live, colors: model.menuBarColors,
                                                                  speedTest: model.speedTest,
                                                                  icon: model.icon(forApp:name:bundlePath:))
            .localizedRoot())
        liveHost.sizingOptions = []
        live = liveHost
        onLiveShown = { [weak model] in model?.setLiveShownInWindow($0) }
        onNetworkShown = { [weak model] in model?.setNetworkShownInWindow($0) }
        onPopoverPreviewShown = { [weak model] in model?.setPopoverPreviewShown($0) }
        let mainWindow = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 1300, height: 800),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        window = mainWindow
        // Each section's settings, behind its gear and Settings' rows.
        var go: (MainSection) -> Void = { _ in }
        makeSettingsPage = { section in
            let view: AnyView
            switch section {
            case .history:
                view = AnyView(HistorySettingsPane(model: historyModel, onOpen: { go(.history) }))
            case .connections:
                view = AnyView(ConnectionsSettingsPane(model: connectionsModel, filter: model.filter,
                                                       firewall: model.firewall, geoData: model.geoData,
                                                       lookups: model.lookups, glance: model.todayGlance,
                                                       onOpen: { go(.connections) },
                                                       onShowRules: { go(.connections); connectionsModel.show = .rules }))
            case .ads:
                view = AnyView(AdsSettingsPane(ads: adsModel, connections: connectionsModel, filter: model.filter,
                                               firewall: model.firewall, enhanced: model.enhanced,
                                               blocklists: model.blocklists,
                                               listBlocks: model.listBlocks,
                                               browserExtension: model.browserExtension, onOpenAds: { go(.ads) },
                                               onShowRules: { go(.ads); adsModel.tab = .rules }))
            case .devices:
                view = AnyView(DevicesSettingsPane(home: model.homeServer, onOpen: { go(.devices) }))
            case .live:
                // How the popover shows the speed test, which runs in Live
                // (#812).
                view = AnyView(SpeedTestStylePane(speedTest: model.speedTest, addresses: model.addresses,
                                                  layout: model.popoverLayout, part: .speedTest))
            case .network, .settings:
                // Hotspots are on the Network page itself (#436): what's
                // left to set is whether the internet address is looked up.
                view = AnyView(SpeedTestStylePane(speedTest: model.speedTest, addresses: model.addresses,
                                                  layout: model.popoverLayout, part: .address))
            }
            let page = VStack(alignment: .leading, spacing: 0) {
                if let feature = section.feature {
                    FeatureOffNotice(features: model.features, feature: feature) { model.setFeature(feature, true) }
                }
                view
            }
            let host = NSHostingController(rootView: MainSettingsPage(content: AnyView(page)).localizedRoot())
            host.sizingOptions = []
            return host
        }
        super.init()
        go = { [weak self] section in self?.show(section) }
        // Each window's Rules points at the other's (#592).
        connectionsModel.onShowAdRules = { go(.ads); adsModel.tab = .rules }
        adsModel.onShowConnectionRules = { go(.connections); connectionsModel.show = .rules }
        // Settings: General, then a row to each section's settings.
        let generalPane = GeneralSettingsPane(model: model, state: state, onOpenSection: { [weak self] section in
            self?.showSettings(for: section, from: .settings)
        }, onUninstall: { [weak self] in self?.onUninstall() })
        let generalHost = NSHostingController(rootView: MainSettingsPage(
            content: AnyView(SettingsPages(appearance: appearance, model: model, pane: state,
                                           actions: popoverActions(), general: AnyView(generalPane)))).localizedRoot())
        generalHost.sizingOptions = []
        general = generalHost

        let sidebar = NSHostingController(rootView: MainSidebar(navigation: navigation, updates: model.updates,
                                                                colors: model.menuBarColors,
                                                                features: model.features,
                                                                onSelect: { [weak self] in self?.show($0) })
            .localizedRoot())
        // The update card mustn't make the window taller (#710).
        sidebar.sizingOptions = []
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = MainMetrics.sidebarWidth
        sidebarItem.maximumThickness = 260
        // Hides away entirely, as every Mac sidebar does (#436).
        sidebarItem.canCollapse = true
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(NSSplitViewItem(viewController: container))
        mainWindow.onToggleSidebar = { [weak self] in self?.toggleSidebar() }
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1300, height: 800))
        window.isReleasedWhenClosed = false
        // Tab reaches what each section brings in, not just the first one's
        // (#455).
        window.autorecalculatesKeyViewLoop = true
        window.toolbarStyle = .unified
        window.setFrameAutosaveName("Main")

        for toolbar in [liveToolbar, networkToolbar, devicesToolbar, offToolbar, settingsToolbar, generalToolbar] {
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
        }
        generalToolbar.centeredItemIdentifiers = [Self.pageItem]
        pageControl.trackingMode = .selectOne
        pageControl.segmentDistribution = .fillEqually
        pageControl.segmentCount = SettingsPage.allCases.count
        pageControl.target = self
        pageControl.action = #selector(pageChosen)
        namePages()
        pageObservation = appearance.$page.sink { [weak self] page in
            self?.pageControl.selectedSegment = SettingsPage.allCases.firstIndex(of: page) ?? 0
        }
        history.onSettings = { [weak self] in self?.showSettings() }
        connections.onSettings = { [weak self] in self?.showSettings() }
        ads.onSettings = { [weak self] in self?.showSettings() }

        languageObservation = NotificationCenter.default
            .publisher(for: Localization.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.nameWindow() }
        occlusion = NotificationCenter.default
            .publisher(for: NSWindow.didChangeOcclusionStateNotification, object: window)
            .sink { [weak self] _ in self?.updateVisibility() }
        // Switched off or on with its section on screen (#1045): the page
        // changes under it. After the change: `@Published` sends before it.
        featuresObservation = features.$off.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.featuresDidChange() }
        previewObservations = [
            appearance.$page.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.updateVisibility() } },
            AppPlacementSetting.shared.$placement.dropFirst()
                .sink { [weak self] _ in DispatchQueue.main.async { self?.updateVisibility() } },
        ]
        fitToScreen()
        place(navigation.section)
    }

    /// Connections' map pulses only while someone can see it (#182), and
    /// Live redraws only while its page is on screen (#812): not behind its
    /// settings, minimized, hidden or covered.
    private func updateVisibility() {
        let visible = window.occlusionState.contains(.visible)
        if openSection == .connections { connectionsModel.windowIsVisible = visible }
        onLiveShown(openSection == .live && !navigation.showsSettings && visible)
        onNetworkShown(openSection == .network && !navigation.showsSettings && visible)
        home.setShown(openSection == .devices && !navigation.showsSettings && visible)
        let preview = openSection == .settings && !navigation.showsSettings && visible
            && appearance.page == .appearance && AppPlacementSetting.shared.placement.showsMenuBar
        if preview != popoverPreviewShown {
            popoverPreviewShown = preview
            onPopoverPreviewShown(preview)
        }
    }

    /// No bigger than the screen it's on, and on it (#436): the first size is
    /// 1300×800, which a small display can't hold.
    public func fitToScreen() {
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        if frame != window.frame { window.setFrame(frame, display: window.isVisible) }
    }

    /// Whether ⌘F has a search to open: the sections with lists.
    public var canSearch: Bool {
        !navigation.showsSettings && [.history, .connections, .ads].contains(navigation.section)
            && isOn(navigation.section)
    }

    private func isOn(_ section: MainSection) -> Bool { features.isOn(section.feature) }

    private func featuresDidChange() {
        let section = navigation.section
        guard section.feature != nil, !navigation.showsSettings else { return }
        place(section)
        if window.isVisible { open(section) }
        updateVisibility()
    }

    public var isVisible: Bool { window.isVisible }

    /// The section on screen, or last on screen: where the Dock icon reopens
    /// the window (#69).
    public var section: MainSection { navigation.section }

    private func use(_ toolbar: NSToolbar) {
        // The same toolbar set again would be laid out again, a flicker (#399).
        if window.toolbar !== toolbar { window.toolbar = toolbar }
        nameAppKitItems()
        // Once the toolbar is laid out: the search's glass is made then.
        DispatchQueue.main.async { [weak self] in self?.nameAppKitItems() }
    }

    /// The sidebar's button and the search's glass, in the language shown (#621).
    private func nameAppKitItems() {
        AppKitToolbarNames.name(window.toolbar)
    }

    /// Hides or shows the sidebar, sliding as AppKit slides it: the
    /// toolbar's button, and View › Hide Sidebar (#436). The window may be
    /// narrower without it.
    public func toggleSidebar() {
        split.toggleSidebar(nil)
        DispatchQueue.main.async { [weak self] in self?.fitMinimum() }
    }

    public var sidebarIsCollapsed: Bool { split.splitViewItems[0].isCollapsed }

    /// ⌘F: the section's search, opened, with the cursor in it.
    public func beginSearch() {
        guard canSearch else { return }
        switch navigation.section {
        case .history:     history.search.begin()
        case .connections: connections.search.begin()
        case .ads:         ads.search.begin()
        case .live, .devices, .network, .settings: break
        }
    }

    // MARK: Showing

    /// Brings a section forward, out of its settings if they were showing.
    public func show(_ section: MainSection) {
        navigation.showsSettings = false
        backTarget = nil
        place(section)
        if window.isVisible { open(section) }
        updateVisibility()
    }

    /// The window was shown: the section on screen starts reading.
    public func windowDidShow() { open(navigation.section) }

    /// The window is closing: the section on screen stops.
    public func windowWillClose() {
        close(openSection)
        openSection = nil
        shownSinceOpening = []
        updateVisibility()
    }

    /// The section's settings, in place of its content, with a back button.
    public func showSettings() {
        let section = navigation.section
        guard section != .settings else { return }
        if backTarget == nil { backTarget = section }
        if settingsPages[section] == nil { settingsPages[section] = makeSettingsPage(section) }
        guard let page = settingsPages[section] else { return }
        navigation.showsSettings = true
        updateVisibility()
        container.show(page)
        use(settingsToolbar)
        nameWindow()
        refreshSettings(for: section)
    }

    /// Back from the settings to where they were opened from: the section,
    /// or Settings.
    public func closeSettings() {
        let target = backTarget ?? navigation.section
        backTarget = nil
        navigation.showsSettings = false
        place(target)
        if window.isVisible { open(target) }
        updateVisibility()
    }

    /// Opens straight on a section's settings, going back to `origin`: the
    /// section itself, or Settings when they were opened from its rows.
    public func showSettings(for section: MainSection, from origin: MainSection? = nil) {
        show(section)
        backTarget = origin ?? section
        showSettings()
    }

    private func place(_ section: MainSection) {
        navigation.section = section
        if let feature = section.feature, !features.isOn(feature) {
            let page = offPages[feature] ?? makeOffPage(feature)
            offPages[feature] = page
            container.show(page)
            use(offToolbar)
            fitMinimum()
            nameWindow()
            return
        }
        switch section {
        case .live:
            container.show(live)
            use(liveToolbar)
        case .history:
            container.show(history.content)
            use(history.toolbar)
        case .connections:
            container.show(connections.content)
            use(connections.toolbar)
        case .ads:
            container.show(ads.content)
            use(ads.toolbar)
        case .devices:
            container.show(devices)
            use(devicesToolbar)
        case .network:
            container.show(network)
            use(networkToolbar)
        case .settings:
            container.show(general)
            use(generalToolbar)
        }
        fitMinimum()
        nameWindow()
    }

    /// The narrowest the window may be for the section shown: what its
    /// toolbar needs (#315), less the sidebar while it's hidden, and never
    /// wider than the screen. Widened to it when narrower, kept on screen.
    private func fitMinimum() {
        let section = navigation.section
        var least = MainMetrics.minWidth(section, sidebar: !sidebarIsCollapsed)
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            least = min(least, visible.width - (window.frame.width - window.contentLayoutRect.width))
        }
        window.contentMinSize = NSSize(width: least, height: MainMetrics.minHeight)
        let frameWidth = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: least, height: 100)).width
        if window.frame.width < frameWidth {
            var frame = window.frame
            frame.size.width = frameWidth
            window.setFrame(frame, display: true)
            fitToScreen()
        }
    }

    /// One section reads at a time, while it's shown.
    private func open(_ section: MainSection) {
        // Off, there's nothing to read.
        guard isOn(section) else {
            close(openSection)
            openSection = nil
            return
        }
        guard openSection != section else { return }
        close(openSection)
        openSection = section
        // Opened afresh, it shows both directions, as it drops the other filters (#955).
        if shownSinceOpening.isEmpty { historyModel.direction = .both }
        let fresh = shownSinceOpening.insert(section).inserted
        switch section {
        case .history:     history.windowDidShow(fresh: fresh)
        case .connections: connections.windowDidShow(fresh: fresh); updateVisibility()
        case .ads:         ads.windowDidShow(fresh: fresh)
        case .live, .devices: updateVisibility()
        case .network, .settings: break
        }
    }

    private func close(_ section: MainSection?) {
        switch section {
        case .history:     history.windowWillClose()
        case .connections: connections.windowWillClose()
        case .ads:         ads.windowWillClose()
        case .live:        onLiveShown(false)
        case .network:     onNetworkShown(false)
        case .devices:     home.setShown(false)
        case .settings, .none: break
        }
    }

    private func refreshSettings(for section: MainSection) {
        switch section {
        case .history:     historyModel.refreshToday()
        case .ads:         adsModel.reloadToday(); glance.refresh()
        case .connections: glance.refresh()
        case .live, .devices, .network, .settings: break
        }
    }

    private func nameWindow() {
        let section = navigation.section
        window.title = navigation.showsSettings ? L("%@ Settings", section.title) : section.title
        let target = (backTarget ?? section).title
        for item in offToolbar.items where item.itemIdentifier == SettingsGear.identifier {
            item.toolTip = L("%@ Settings", section.title)
        }
        for item in settingsToolbar.items where item.itemIdentifier == Self.backItem {
            item.label = target
            item.toolTip = L("Back to %@", target)
        }
        nameAppKitItems()
        namePages()
    }

    @objc private func goBack() { closeSettings() }

    /// The picture's popover (#946) goes where the menu bar's does: each
    /// window's section here, Settings staying where it is.
    private func popoverActions() -> PopoverActions {
        var actions = PopoverActions()
        actions.history = { [weak self] in self?.show(.history) }
        actions.connections = { [weak self] in self?.show(.connections) }
        actions.ads = { [weak self] in self?.show(.ads) }
        actions.network = { [weak self] in self?.show(.network) }
        actions.live = { [weak self] in self?.show(.live) }
        actions.incoming = { [weak self] in
            self?.show(.connections)
            self?.connectionsModel.showIncoming()
        }
        actions.openSettings = { [weak self] section in self?.showSettings(for: section, from: .settings) }
        return actions
    }

    @objc private func pageChosen() {
        let pages = SettingsPage.allCases
        guard pages.indices.contains(pageControl.selectedSegment) else { return }
        appearance.page = pages[pageControl.selectedSegment]
    }

    /// The page switch's words, in the language shown.
    private func namePages() {
        for (index, page) in SettingsPage.allCases.enumerated() {
            pageControl.setLabel(page.label, forSegment: index)
        }
        pageControl.setAccessibilityLabel(L("Settings page"))
        pageControl.toolTip = L("Appearance or General")
        for item in generalToolbar.items where item.itemIdentifier == Self.pageItem {
            item.label = L("Settings page")
            item.toolTip = L("Appearance or General")
        }
    }
    @objc private func openSettings() { showSettings() }

    // MARK: NSToolbarDelegate (Live, Network and the settings pages)

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        if toolbar === settingsToolbar { return Self.sidebarItems + [Self.backItem, .flexibleSpace] }
        if toolbar === generalToolbar { return Self.sidebarItems + [.flexibleSpace, Self.pageItem, .flexibleSpace] }
        return Self.sidebarItems + [.flexibleSpace, SettingsGear.identifier]
    }

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    public func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                        willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case Self.backItem:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.image = NSImage(systemSymbolName: "chevron.backward", accessibilityDescription: L("Back"))
            item.label = navigation.section.title
            item.toolTip = L("Back to %@", navigation.section.title)
            item.isBordered = true
            item.target = self
            item.action = #selector(goBack)
            // Before the title, where a Mac window's back button goes.
            if #available(macOS 14, *) { item.isNavigational = true }
            return item
        case Self.pageItem:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.view = pageControl
            item.label = L("Settings page")
            item.toolTip = L("Appearance or General")
            return item
        case SettingsGear.identifier:
            return SettingsGear.item(target: self, action: #selector(openSettings),
                                     help: toolbar === liveToolbar ? L("Settings for the speed test")
                                                                   : L("%@ Settings", navigation.section.title))
        default:
            return nil
        }
    }
}

/// The main window, which answers the sidebar button itself (#436). The
/// button sends `toggleSidebar:` up the responder chain, which reaches the
/// split view only from a view inside it; while nothing is focused, as when
/// the window opens, it went from the window to the app, found no one, and
/// the button did nothing. The built-in button can't be given a target.
final class MainWindow: NSWindow {
    var onToggleSidebar: () -> Void = {}

    @objc func toggleSidebar(_ sender: Any?) { onToggleSidebar() }
}

/// The content area: shows one section's view, or its settings.
final class MainContainerController: NSViewController {
    private var current: NSViewController?

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
    }

    /// One section, or its settings, in place of another: crossfaded, the
    /// new one over the old (#436), once the window is on screen.
    func show(_ controller: NSViewController) {
        guard controller !== current else { return }
        let old = current
        // Still fading out from a moment ago: taken out, to come back in.
        if controller.view.superview === view {
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        addChild(controller)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controller.view)
        NSLayoutConstraint.activate([
            controller.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            controller.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            controller.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        current = controller
        guard let old else { return }
        guard view.window?.isVisible == true else {
            old.view.removeFromSuperview()
            old.removeFromParent()
            return
        }
        controller.view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration
            context.timingFunction = Motion.timing
            controller.view.animator().alphaValue = 1
            old.view.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            old.view.alphaValue = 1
            guard old !== self?.current else { return }
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
    }
}

/// The sidebar: the four sections, as the popover's four buttons, and
/// Settings pinned to the bottom (#436). The chosen one is raised on glass,
/// as every choice in the app is, and the glass slides to the next. Above
/// Settings, a new version while one waits (#520).
struct MainSidebar: View {
    @ObservedObject var navigation: MainNavigation
    @ObservedObject var updates: UpdateController
    /// Live's icon is in the download colour chosen (#812).
    @ObservedObject var colors: MenuBarColors
    /// A feature switched off is in gray, marked Off (#1045).
    @ObservedObject var features: FeatureSwitches
    let onSelect: (MainSection) -> Void

    /// Not `@State`; see `SettingsPaneState`. A property wrapper, not a macro.
    @Namespace private var selection

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    // The list is the one stop, ↑ and ↓ moving in it (#455).
                    ForEach(MainSection.features) { row($0).focusable(false) }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                // What VoiceOver says as Tab reaches it (#455).
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("Sections"))
                .accessibilityValue(features.isOn(navigation.section.feature) ? navigation.section.title
                                        : L("%@, %@", navigation.section.title, L("Off")))
                // ↑ and ↓ move through the sections, as in a sidebar list.
                .keyboardFocusable()
                .onMoveCommand { direction in
                    let all = MainSection.allCases
                    guard let index = all.firstIndex(of: navigation.section) else { return }
                    switch direction {
                    case .up where index > 0:
                        withAnimation(Motion.choice) { onSelect(all[index - 1]) }
                    case .down where index < all.count - 1:
                        withAnimation(Motion.choice) { onSelect(all[index + 1]) }
                    default: break
                    }
                }
            }
            if let card {
                card
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .transition(Motion.swap)
            }
            Divider()
            row(.settings)
                .help(L("Settings (⌘,)"))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
        .animation(Motion.content, value: updates.notice)
    }

    /// One card at a time: a version offered, one waiting to install, or one
    /// that installed by itself (#520, #710).
    private var card: UpdateCard? {
        switch updates.notice {
        case .available(let version):
            return UpdateCard(title: L("Update available"),
                              text: L("Version %@ is available. You have %@.", version, updates.currentVersion),
                              action: (L("Install & Restart"), updates.installPendingUpdate),
                              onWhatsNew: updates.showPendingUpdate,
                              dismiss: (L("Remind Me Later"), L("Remind me tomorrow"), updates.dismissPendingUpdate))
        case .ready(let version):
            return UpdateCard(title: L("Update ready"), text: updates.readyText(version),
                              action: (L("Restart Now"), updates.restartNow),
                              onWhatsNew: { NSWorkspace.shared.open(UpdateController.releaseURL(version: version)) },
                              dismiss: (L("Hide"), L("Hide until it installs"), updates.hideReadyCard))
        case .updated(let version):
            return UpdateCard(title: L("Updated"), text: L("Version %@ installed by itself.", version), action: nil,
                              onWhatsNew: {
                                  NSWorkspace.shared.open(UpdateController.releaseURL(version: version))
                                  updates.dismissUpdated()
                              },
                              dismiss: (L("Hide this"), L("Hide this"), updates.dismissUpdated))
        case nil:
            return nil
        }
    }

    private func row(_ section: MainSection) -> some View {
        let chosen = navigation.section == section
        let isOn = features.isOn(section.feature)
        return Button {
            withAnimation(Motion.choice) { onSelect(section) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: section.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(!isOn ? .secondary : section == .live ? LiveTints.down(colors) : section.color)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(section.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(isOn ? .primary : .secondary)
                        .lineLimit(1)
                    // Under the name: beside it, the longer names were cut.
                    if !isOn {
                        Text(L("Off"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: isOn ? MainMetrics.sidebarRowHeight : MainMetrics.sidebarOffRowHeight)
            .background {
                if chosen {
                    SidebarSelection().matchedGeometryEffect(id: "selection", in: selection)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: MainMetrics.sidebarRowRadius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(section.title)
        .accessibilityValue(isOn ? "" : L("Off"))
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
}

/// A new version, found by the daily check while the window was open
/// (#520), waiting to install, or installed by itself (#710): a card as the
/// app's other offers are, with a ✕ that puts it away. The buttons stack, as
/// two side by side don't fit the sidebar's width.
struct UpdateCard: View {
    let title: String
    let text: String
    let action: (title: String, run: () -> Void)?
    let onWhatsNew: () -> Void
    let dismiss: (name: String, help: String, run: () -> Void)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "gift")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: dismiss.run) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dismiss.name)
                .help(dismiss.help)
            }
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                if let action {
                    Button(action: action.run) {
                        Text(action.title).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button(action: onWhatsNew) {
                    Text(L("What's New")).frame(maxWidth: .infinity)
                }
            }
            .controlSize(.regular)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// The chosen row's background: Liquid Glass where macOS has it, the
/// raised grey of the app's other choices before.
private struct SidebarSelection: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MainMetrics.sidebarRowRadius, style: .continuous)
        if #available(macOS 26, *) {
            shape.fill(Color.primary.opacity(0.06))
                .glassEffect(.regular.interactive(), in: shape)
        } else {
            shape.fill(Color(nsColor: .controlColor))
                .shadow(color: .black.opacity(0.22), radius: 1, y: 0.5)
        }
    }
}

/// A section's settings in the main window (#436), across the window's whole
/// width as the other pages are (#825), scrolling when it's taller.
struct MainSettingsPage: View {
    let content: AnyView

    var body: some View {
        ScrollView(.vertical) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
        }
    }
}

enum MainMetrics {
    static let sidebarWidth: CGFloat = 190
    static let sidebarRowHeight: CGFloat = 32
    /// With Off under the name (#1045).
    static let sidebarOffRowHeight: CGFloat = 40
    static let sidebarRowRadius: CGFloat = 10
    /// History's 560, and the toolbar above it: with the content under the
    /// toolbar, 560 alone clipped History's top and bottom.
    static let minHeight: CGFloat = 620
    /// The narrowest the window can be on a section: the sidebar and what the
    /// section's toolbar needs (#315), measured with `make design-shots`
    /// and `--measure`.
    static func minWidth(_ section: MainSection, sidebar shown: Bool = true) -> CGFloat {
        let sidebar = shown ? sidebarWidth : 0
        switch section {
        case .live:        return sidebar + LivePageMetrics.minWidth
        case .connections: return sidebar + ConnectionsMetrics.minWidth
        case .ads:         return sidebar + AdsMetrics.minWidth
        case .history:     return sidebar + HistoryMetrics.windowMinWidth
        case .devices:     return sidebar + DevicesMetrics.minWidth
        case .network:     return sidebar + 560
        case .settings:    return sidebar + SettingsMetrics.paneWidth
        }
    }
}

// MARK: - Network

/// Network (#436): the connection the Mac is on, the switch to save data on
/// it and its data limit (#1012), and what's paused while data is saved. The
/// speed test moved to Live (#812). Hotspots are here rather than behind the
/// gear: they're what this page is about. Across the window's whole width,
/// as Settings is (#825).
struct NetworkView: View {
    @ObservedObject var model: MonitorViewModel
    @ObservedObject var metering: MeteringController
    @ObservedObject var speedTest: SpeedTestController
    @ObservedObject var state: SettingsPaneState
    @ObservedObject var filter: FilterController

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                header
                Form {
                    Section {
                        if model.connection.kind != .offline {
                            ExplainedRow(L("Save data on this network"), savingExplanation, docs: .hotspots) {
                                Toggle(L("Save data on this network"),
                                       isOn: Binding(get: { metering.isSaving }, set: metering.setSaving))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                            }
                        }
                        // The verdict, always shown: the commonest confusion is not
                        // knowing whether it decided the connection counts.
                        if let standby = metering.standbyHotspot {
                            // A hotspot's connected, so "doesn't look like one"
                            // would read as the app having missed it (#355).
                            ExplainedRow(L("Right now"), standby.explanation(inUse: metering.connection), docs: .hotspots) {
                                Label(standby.rightNow(inUse: metering.connection),
                                      systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                            }
                        } else {
                            LabeledContent(L("Right now")) {
                                Label(metering.explanation,
                                      systemImage: metering.isHotspot
                                          ? "antenna.radiowaves.left.and.right" : "wifi")
                                    .foregroundStyle(metering.verdict.isMetered
                                                     ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                            }
                        }
                        // A proxy or VPN carrying every app's traffic (#356):
                        // said, so its row being small isn't a mystery.
                        if let carrier = model.tunnelCarrierName {
                            ExplainedRow(L("Traffic through %@", carrier), tunnelExplanation(carrier), docs: .proxiesAndVPNs) {
                                Text(L("Counted for each app")).foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text(L("This network"))
                    } footer: {
                        SettingsFootnote(savingFootnote)
                    }
                    if model.connection.kind != .offline {
                        DataLimitSection(limits: model.limits, countsData: model.features.isOn(.history),
                                         onTurnOnHistory: { model.setFeature(.history, true) })
                    }
                }
                .settingsForm()
                HotspotSettingsPane(metering: metering, state: state, filter: filter)
                // With Hotspot mode off, the helper is still worth having for
                // the total (#848); with it on, its own section offers it.
                if let offer = metering.helperOffer {
                    BackgroundHelperPane(metering: metering, offer: offer)
                }
            }
            .padding(.vertical, 20)
            // The window's whole width, as Settings (#825).
            .frame(maxWidth: .infinity, alignment: .leading)        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(metering.verdict.isMetered ? Color.white : Color.primary)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 11)
                    .fill(metering.verdict.isMetered ? PopoverPalette.hotspot : Color.primary.opacity(0.08)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.connection.name ?? model.connection.medium ?? L("No connection"))
                    .font(.system(size: 20, weight: .semibold))
                Text(model.features.isOn(.history)
                        ? L("%@ · %@ today", PopoverConnection.word(model.connection, metering: metering),
                            ByteFormat.bytes(model.totalBytes))
                        : PopoverConnection.word(model.connection, metering: metering))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 20)
    }

    private var symbol: String {
        if metering.isHotspot { return "personalhotspot" }
        switch model.connection.kind {
        case .ethernet: return "cable.connector"
        case .offline:  return "wifi.slash"
        default:        return "wifi"
        }
    }

    private var savingExplanation: String {
        L("App updates wait while you're on this network, and Low Data Mode makes iCloud and other background downloads wait too. Turn it on once, and it turns itself on for the hotspots NetworkMonitor recognises. Some phones look like ordinary Wi-Fi, or like Ethernet over USB: turn it on for those, or for a home line with a limited plan. It's remembered for this network. If you turn it off on a hotspot, nothing waits there, and apps blocked on hotspots aren't blocked there.")
    }

    private func tunnelExplanation(_ carrier: String) -> String {
        L("%@ carries every app's traffic, through its tunnel (TUN mode) or as the system's proxy, so macOS counts it all as %@'s. NetworkMonitor sees which app sent each connection into it and counts those bytes for that app. %@ keeps only what it adds itself. Works with proxies such as Clash (Mihomo) and sing-box, and with VPNs.",
          carrier, carrier, carrier)
    }

    private var savingFootnote: String {
        if metering.isSaving {
            return metering.holdsLowDataMode
                ? L("App updates, iCloud and other background downloads wait until you leave this network.")
                : L("App updates wait until you leave this network.")
        }
        return metering.isEnabled
            ? L("Everything downloads as usual here. It turns itself on for the hotspots NetworkMonitor recognises.")
            : L("Everything downloads as usual. Turn it on once, and it also turns itself on for the hotspots NetworkMonitor recognises.")
    }
}

/// The background helper on the Network page with Hotspot mode off (#848).
///
/// Since #753 it also keeps your own network's UDP traffic out of the internet
/// total, which someone who has no use for Hotspot mode wants too. The same
/// registration and approval as the Hotspots section's **Allow…**; only where
/// the daemon can run (`MeteringController.helperOffer`).
struct BackgroundHelperPane: View {
    @ObservedObject var metering: MeteringController
    let offer: HelperOffer

    var body: some View {
        Form {
            Section {
                ExplainedRow(L("Leave your own network out of the total"), Self.explanation, docs: .ownNetwork) {
                    control
                }
                // Its own message, not the Hotspots section's (#848).
                if offer == .allow, let message = metering.helperFailure {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } header: {
                Text(L("Background helper"))
            } footer: {
                SettingsFootnote(offer == .waitingForApproval
                    ? SetupCopy.helperStep
                    : L("Remote desktops and many calls don't say where their traffic went, so it counts as internet. The helper tells what stayed on your own network and leaves it out."))
            }
        }
        .settingsForm()
    }

    @ViewBuilder
    private var control: some View {
        switch offer {
        case .allow:
            Button(L("Allow Helper…")) { allow() }
        case .waitingForApproval:
            Button(L("Open System Settings")) { HelperService.openSystemSettings() }
                .onAppear { metering.watchForApproval() }
        case .on:
            Text(L("On")).foregroundStyle(.secondary)
        }
    }

    static var explanation: String {
        L("Some apps, such as NoMachine and many calls, send UDP through a socket with no fixed address at the other end, so macOS's nettop can't say where it went and it counts as internet. The helper, a small background program macOS asks you to allow once in System Settings › General › Login Items & Extensions, counts only the packets between two addresses on your own network, and that much comes off. It's the same helper as Save data on this network.")
    }

    private func allow() {
        // A failure's reason shows below, from `metering.helperFailure`.
        if metering.allowHelper() == .waitingForApproval { HelperService.openSystemSettings() }
    }
}
