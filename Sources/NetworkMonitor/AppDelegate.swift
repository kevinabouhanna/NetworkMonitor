import AppKit
import Combine
import DataTodayWidget
import NetworkMonitorCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {

    /// Live speed's item (#923): the speeds, or the app's icon, which is
    /// also what stays while every part is off. The item the app always had.
    private var statusItem: NSStatusItem!
    /// The menu bar's other parts, each an item of its own (#923): Data used,
    /// Ads blocked and Connections, while they're switched on.
    private var partItems: [MenuBarPart: NSStatusItem] = [:]
    /// The figure each part's item shows, so a new picture is set only for
    /// another.
    private var partsShown: [MenuBarPart: MenuBarFigure] = [:]
    /// The parts switched on when the items were last set, so a part newly
    /// switched on can be told from one only shown again by a change of
    /// placement, whose ⌘-dragged place is kept.
    private var partsApplied: Set<MenuBarPart> = []
    /// Which parts are on and what they count, from Settings or a part's menu.
    private var partsObserver: AnyCancellable?
    private var partAppearanceObservers: [MenuBarPart: NSKeyValueObservation] = [:]
    /// Data used's color, followed (#1009).
    private var partColorObserver: AnyCancellable?
    /// Follows What matters most (#936).
    private var dockShowsObserver: AnyCancellable?
    /// What the figures count moving: the network, the lists' count, a pause.
    private var figureObservers: [AnyCancellable] = []
    /// The item the popover hangs from while it's open.
    private var popoverItem: NSStatusItem?
    private var setting: AppPlacementSetting { .shared }
    private var popover: NSPopover!
    private let model = MonitorViewModel()
    private var titleObserver: AnyCancellable?
    /// Builds the menu bar again in the new language (#433).
    private var languageObserver: AnyCancellable?
    private var popoverMonitor: Any?
    /// Its other half, for clicks in the app's own windows (#728).
    private var popoverLocalMonitor: Any?
    /// Pointer watchers that exist only while a revealed menu bar holds focus
    /// the popover had. See `restoreFocusWhenMenuBarHides()`.
    private var menuBarMonitors: [Any] = []
    /// One model for the Connections section and Connections' settings, so
    /// the layout chosen in one is the layout shown in the other.
    private lazy var connectionsModel = ConnectionsViewModel(monitor: model)
    /// One model for the Ads and Trackers section and Ads and Trackers' settings, where
    /// its lists and rules are (#436).
    private lazy var adsModel = AdsViewModel(monitor: model)
    /// The Usage History section's model, and Usage History's settings's.
    private lazy var historyModel = HistoryViewModel(monitor: model)
    /// The main window (#436): Usage History, Connections, Ads and Trackers
    /// and Network, with a sidebar. Created on first use.
    private var mainController: MainWindowController?
    private var main: MainWindowController {
        if let mainController { return mainController }
        let controller = MainWindowController(model: model, history: historyModel,
                                              connections: connectionsModel, ads: adsModel)
        controller.window.delegate = self
        controller.onUninstall = { [weak self] in self?.uninstall() }
        mainController = controller
        return controller
    }
    /// Ask Me's questions (#129), in a panel of their own.
    private var askController: AskController?
    /// Notification Center's one listener, for the life of the app.
    private var notifications: SystemIncomingNotifier?
    /// The welcome window (#134), on first launch. Created when shown.
    private var welcomeController: WelcomeWindowController?
    private var welcomeCheck: AnyCancellable?
    /// Settings, Connections and the welcome window, whichever exist, without
    /// creating any to find out.
    private var ourWindows: [NSWindow] {
        [mainController?.window, welcomeController?.window].compactMap { $0 }
    }
    /// Those that are open, front to back.
    private var openWindows: [NSWindow] {
        let ours = ourWindows.filter(\.isVisible)
        return NSApp.orderedWindows.filter { window in ours.contains { $0 === window } }
    }
    /// Invisible stand-in for the status item that the popover anchors to on
    /// another screen, for the website's pictures. See `anchorView(under:)`.
    private var anchorWindow: NSWindow?
    /// A Retina screen to open the popover on, from `-open popover
    /// -popoverScreen retina`, for the website's pictures (#360): the popover
    /// opens on the main screen's menu bar, and on a 1x screen a capture comes
    /// out at half the resolution. Only for that run.
    private var popoverScreen: NSScreen?
    /// The app the popover opened over while Settings was open behind it, to
    /// hand focus back to when the popover is dismissed; see `closePopover`.
    private var appUnderPopover: NSRunningApplication?
    /// The popover's request to activate the app, from `activateForPopover`
    /// until macOS answers it, so `appDidBecomeActive` can tell the answer
    /// apart from ⌘-Tab or the Dock (#233, #924).
    private var popoverActivation: ActivationRequest?
    private struct ActivationRequest {
        let asked = Date()
        /// When the popover closed, if it did before the answer came.
        var closed: Date?
        /// The windows it took off screen, each with the window that was in
        /// front of it.
        let windows: [(window: NSWindow, inFront: Int)]
        /// The app it was asked over, for focus to go back to if the popover
        /// closes before the answer comes.
        let over: NSRunningApplication?
    }
    /// Set while `closePopover` closes it, so `popoverShouldClose` can tell
    /// that apart from Esc.
    private var closingPopover = false
    /// Menu bar, Dock or both (#69), as last applied; see `apply(_:)`.
    private var placement = AppPlacementSetting.shared.placement
    /// What the Dock icon shows in Dock and Both modes (#523), as last applied.
    private var dockIcon = AppPlacementSetting.shared.dockIcon
    private var placementObserver: AnyCancellable?
    /// What the menu bar item shows, the speeds or the icon (#904), as last
    /// applied.
    private var menuBarShows = AppPlacementSetting.shared.menuBarShows
    private var menuBarShowsObserver: AnyCancellable?
    /// The icon the menu bar item shows, so a new picture is set only for
    /// another (#904); nil while it shows the speeds.
    private var iconShown: MenuBarIcon?
    /// The Dock icon that is the live speeds, with Dock icon: Speeds only.
    private var dockSpeedView: DockSpeedView?
    /// Redraws it when the Mac switches between light and dark.
    private var appearanceObserver: NSKeyValueObservation?
    /// Redraws it when **Appearance** changes (#807).
    private var dockAppearanceObserver: AnyCancellable?
    /// Redraws the menu bar readout when the bar behind it turns light or
    /// dark, as the wallpaper changes (#672).
    private var barAppearanceObserver: NSKeyValueObservation?
    /// Whether the bar was light or dark for the last picture (#719).
    private var barShade = BarShadeGate()
    /// A look again at the bar's appearance is waiting (#719).
    private var barShadeRecheck = false
    /// When the Dock icon was last redrawn, and whether a redraw is waiting
    /// its turn; see `drawDockReadout()`.
    private var dockDrawnAt: TimeInterval = 0
    private var dockDrawPending = false
    /// While Sparkle shows an update (#132), which keeps the Dock icon.
    private var showingUpdate = false
    /// Windows and popovers closing, for an update waiting to install by
    /// itself (#710).
    private var quietCheck: AnyCancellable?
    private var menuWatch: AnyCancellable?
    private var hideWatch: AnyCancellable?
    private var menuIsOpen = false
    private var hidWithWindows = false
    /// From Uninstall's OK until it's done or given up.
    private var uninstalling = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Settings' tour starts by itself the first time, in the app only
        // (#974): never in tests or pictures.
        AppearanceTour.startsByItself = true
        setUpStatusItem()
        setUpPopover()
        // Before anything can open a window, so the first one finds the app
        // already as it should be.
        apply(placement, dockIcon)
        observePlacement()
        // Installs predating SMAppService still have a LaunchAgent plist; it
        // has to go before the first-launch check, or both would start a copy.
        LoginItem.migrateLegacyAgentIfNeeded()
        // A first launch asks in setup instead, before macOS says it was added
        // (#1038).
        if !setsUpLoginItemInWelcome { enableLoginItemOnFirstLaunch() }
        // Before the model starts asking the helper anything: a daemon that
        // can't start is found and repaired off the main thread, and until
        // then the model's verbs fail fast instead of waiting on it (#243).
        offerHelperUpdateIfNeeded()
        // The browser extension's toolbar menu: Open Ads and Trackers (#298).
        model.browserExtension.onOpen = { [weak self] what in
            if what == "ads" { self?.showAds() } else { NSApp.activate(ignoringOtherApps: true) }
        }
        let notifier = SystemIncomingNotifier(onOpen: { [weak self] in self?.showIncoming() },
                                              onOpenLimit: { [weak self] in self?.showNetwork() })
        model.incoming.notifier = notifier
        model.limits.notifier = notifier.limits
        notifications = notifier
        model.start()
        askController = AskController(filter: model.filter, firewall: model.firewall)
        showUpdatesGently()
        observeTitle()
        observeLanguage()
        showWelcomeIfNeeded()
        openWindowFromLaunchArgument()
        // Back where it was before restarting into an update (#710).
        if let section = model.updates.takeSectionToReopen().flatMap(MainSection.init(rawValue:)) { show(section: section) }
    }

    /// Once, on the first launch (#940). Waits for the filter to say whether
    /// it was left on, which its permissions step needs.
    private func showWelcomeIfNeeded() {
        welcomeCheck = model.filter.$hasResolved.first { $0 }.sink { [weak self] _ in
            guard let self else { return }
            // The helper as it is now, not as it was before its first read:
            // the welcome's permissions step offers it.
            self.model.metering.refreshHelper()
            // Once, on the first launch: it sets the app up (#940).
            guard Welcome.isDue() else { return }
            // Marked as seen once it's closed (#870), not now: a quit while
            // it's open brings it back.
            self.showWelcome()
        }
    }

    private func showWelcome() {
        if popover.isShown { closePopover() }
        // What it opens with picked (#1045), the first time only.
        if Welcome.isDue() { model.prepareForSetup() }
        let controller = welcomeController ?? WelcomeWindowController(filter: model.filter,
                                                                       wifiNames: model.wifiNames,
                                                                       updates: model.updates,
                                                                       metering: model.metering,
                                                                       model: model,
                                                                       login: LoginItemSwitch(asksFirst: setsUpLoginItemInWelcome))
        // "Show me around Settings" (#974): Appearance, and its tour.
        controller.onShowAround = { [weak self] in
            guard let self else { return }
            self.main.appearance.page = .appearance
            self.show(section: .settings)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.main.appearance.tour.start()
            }
        }
        controller.window.delegate = self
        welcomeController = controller
        present(controller.window, reposition: !controller.window.isVisible)
    }

    /// `open NetworkMonitor.app --args -open connections` (with `-tab rules`
    /// for its Rules), `-open welcome`, `-open popover`, `-open ads` with
    /// `-tab rules` (any tab, or `lists` for its settings), `-open history`,
    /// `-open network`, `-open about`, or `-open settings` with `-pane history`
    /// (a section's settings), for a screenshot or a
    /// check of a development build without clicking the menu bar. Only the
    /// launch arguments are read, so it never outlives the run.
    private func openWindowFromLaunchArgument() {
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        switch arguments["open"] as? String {
        case "connections":
            showConnections()
            if arguments["tab"] as? String == "rules" { connectionsModel.showsRules = true }
        case "ads":
            // The lists are in Ads and Trackers' settings (#436); your rules
            // are in the window, beside Overview and the Log (#592).
            if arguments["tab"] as? String == "lists" {
                showSectionSettings(.ads, from: nil)
            } else {
                if let tab = (arguments["tab"] as? String).flatMap(AdsViewModel.Tab.init) { main.ads.select(tab) }
                showAds()
            }
        case "live":        showLive()
        case "history":     showHistory()
        case "devices":     show(section: .devices)
        case "network":     showNetwork()
        case "about":       showAbout()
        case "welcome":     showWelcome()
        // A moment later, once the status item has a place in the menu bar to
        // anchor to.
        case "popover":
            if arguments["popoverScreen"] as? String == "retina" {
                popoverScreen = NSScreen.screens.first { $0.backingScaleFactor >= 2 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.togglePopover() }
        // `-pane history` (or connections, ads, network): that section's
        // settings in the main window (#436); `hotspot`, the Network page,
        // where hotspots are; otherwise Settings.
        case "settings":
            let pane = arguments["pane"] as? String
            if pane == "hotspot" {
                showNetwork()
            } else if pane == "speedTest" || pane == "speed-test" {
                // How the popover shows the test: Live's settings (#812).
                showSectionSettings(.live, from: nil)
            } else if let section = MainSection(rawValue: pane ?? ""), section != .settings {
                showSectionSettings(section, from: nil)
            } else {
                showSettings()
            }
        default:            break
        }
    }

    /// The first launch of a new version whose helper is newer than the one
    /// installed asks, once, to update it — the same administrator dialog as
    /// switching the feature on. Only while the feature is on, never twice for
    /// the same build, and a few seconds in so the menu bar item is there to
    /// say whose dialog it is. Declined, Settings keeps an Allow button.
    private func offerHelperUpdateIfNeeded() {
        model.metering.repairHelperIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.model.metering.ensureHelper(userAsked: false)
        }
    }

    /// Setup is still to come, and the login item with it (#1038).
    private var setsUpLoginItemInWelcome: Bool {
        Welcome.isDue()
            && LoginItem.shouldSetUpAtLaunch(alreadySetUp: UserDefaults.standard.bool(forKey: LoginItem.setUpKey),
                                             inApplications: LoginItem.isInApplications)
    }

    /// "Start at login" ships on. Applied exactly once, tracked by a flag, so
    /// switching it off in Settings sticks and is never silently re-enabled.
    private func enableLoginItemOnFirstLaunch() {
        let key = LoginItem.setUpKey
        // Only from /Applications (#871): a first launch from Downloads or the
        // disk image would register that copy. Left for the first launch from
        // there, which is checked each time until then.
        guard LoginItem.shouldSetUpAtLaunch(alreadySetUp: UserDefaults.standard.bool(forKey: key),
                                            inApplications: LoginItem.isInApplications) else { return }
        UserDefaults.standard.set(true, forKey: key)
        // The installer may already have set it up; rewriting is pointless.
        guard !LoginItem.isEnabled else { return }
        try? LoginItem.enable()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    // MARK: Status item

    private func setUpStatusItem() {
        model.menuBarFigures.didChange = { [weak self] in
            self?.drawParts()
            self?.drawDockFigure()
        }
        // Data used's color picked (#1009): the same figure, drawn again.
        partColorObserver = model.menuBarColors.$data.dropFirst()
            .map { $0.map(MenuBarColors.hex) }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.drawParts(force: true) }
        // Where each sits is macOS's: a ⌘-drag is kept (#956).
        buildItems()
    }

    /// Live speed's item: the one the app always had.
    private func makeLiveItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = MenuBarPart.live.autosaveName
        guard let button = statusItem.button else { return }
        configure(button)
        // The readout picks its colours as it's drawn, for the bar's
        // appearance; a new appearance needs a new draw.
        barAppearanceObserver = button.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.barAppearanceChanged() }
        }
    }

    /// A figure part's item, under its own name.
    private func makePartItem(_ part: MenuBarPart) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = part.autosaveName
        // A part switched on in Settings shows, whatever a ⌘-drag
        // out of the bar left saved for its name.
        item.isVisible = true
        if let button = item.button {
            configure(button)
            button.setAccessibilityLabel(part.title)
            // With Live speed hidden, its button may hear of no
            // change of the bar's shade: each part listens too.
            partAppearanceObservers[part] = button.observe(\.effectiveAppearance) { [weak self] _, _ in
                DispatchQueue.main.async { self?.barAppearanceChanged() }
            }
        }
        return item
    }

    /// Every item made again. Where each sits is macOS's, under its own
    /// name: a ⌘-drag is kept (#956).
    private func buildItems() {
        if popover != nil, popover.isShown { closePopover() }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        for item in partItems.values { NSStatusBar.system.removeStatusItem(item) }
        partItems = [:]
        partsShown = [:]
        partAppearanceObservers = [:]
        partsApplied = setting.partsShown
        let shown = itemsShown
        for part in MenuBarPart.allCases {
            if part == .live {
                makeLiveItem()
                statusItem.isVisible = shown.contains(.live)
            } else if shown.contains(part) {
                partItems[part] = makePartItem(part)
            }
        }
        model.menuBarFigures.update(figureParts)
        iconShown = nil
        drawParts(force: true)
        applyTitle()
    }

    /// The parts whose figures are read: those in the menu bar, and the Dock
    /// icon's when it shows one (#938).
    private var figureParts: [MenuBarPart] {
        itemsShown + (placement.drawsSpeedsOnDock(dockIcon) ? [setting.dockShown.part].compactMap { $0 } : [])
    }

    /// Clicks and right-clicks on one of the app's items come here.
    private func configure(_ button: NSStatusBarButton) {
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.imagePosition = .imageOnly
    }

    /// Every item the app has in the menu bar now: Live speed's, if shown,
    /// and the other parts'.
    private var allItems: [NSStatusItem] {
        ([statusItem].compactMap { $0 }.filter(\.isVisible)) + MenuBarPart.allCases.compactMap { partItems[$0] }
    }

    /// The part an item is, by its button.
    private func part(of button: NSStatusBarButton) -> MenuBarPart {
        partItems.first { $0.value.button === button }?.key ?? .live
    }

    private func item(for part: MenuBarPart) -> NSStatusItem? {
        part == .live ? statusItem : partItems[part]
    }

    /// Each part switched on gets its item, and each switched off loses it
    /// (#923). Live speed's item is hidden rather than removed; every item
    /// keeps its place under its own name.
    private func applyParts() {
        let shown = itemsShown
        // A part to show with no item: every item is made again, each
        // keeping the place macOS has for it.
        if shown.contains(where: { $0 != .live && partItems[$0] == nil }) {
            buildItems()
            return
        }
        partsApplied = setting.partsShown
        statusItem.isVisible = shown.contains(.live)
        for part in MenuBarPart.allCases where part != .live {
            if !shown.contains(part), let item = partItems[part] {
                if popoverItem === item, popover.isShown { closePopover() }
                NSStatusBar.system.removeStatusItem(item)
                partItems[part] = nil
                partsShown[part] = nil
                partAppearanceObservers[part] = nil
            }
        }
        // A popover hanging from an item now hidden closes with it.
        if let popoverItem, popover.isShown, !popoverItem.isVisible { closePopover() }
        model.menuBarFigures.update(figureParts)
        applyTitle()
    }

    /// The items in the menu bar, for the placement this app is in now: set
    /// before `applyParts()`, unlike the setting while it's being switched.
    private var itemsShown: [MenuBarPart] {
        AppPlacementSetting.itemsShown(placement, parts: setting.partsShown)
    }

    /// The figure parts' pictures, each set only when its figure changed.
    private func drawParts(force: Bool = false) {
        let figures = model.menuBarFigures
        for (part, item) in partItems {
            guard let button = item.button, let figure = figures.figure(part) else { continue }
            if !force, partsShown[part] == figure { continue }
            partsShown[part] = figure
            button.image = MenuBarPartImage.image(figure, part: part, color: model.menuBarColors.color(of: part))
            if button.toolTip != figure.tooltip { button.toolTip = figure.tooltip }
            button.setAccessibilityLabel(part.title)
            button.setAccessibilityValue(figure.spoken)
        }
    }

    /// What the figures count, followed: they're read again when it changes.
    private func observeFigures() {
        let figures = model.menuBarFigures
        figureObservers = [
            // Another network, or the same one turned hotspot.
            model.$networkID.removeDuplicates().dropFirst()
                .merge(with: model.$connection.map { _ in "" }.dropFirst())
                .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
                .sink { _ in figures.refresh() },
            // The filter allowed, or stopped (#1038), or not responding (#1096).
            model.filter.$state.removeDuplicates().map { _ in () }
                .merge(with: model.filter.$hasResolved.removeDuplicates().map { _ in () },
                       model.filter.$isSilent.removeDuplicates().map { _ in () })
                .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
                .sink { _ in figures.refresh() },
            // Paused, resumed, turned on or off.
            model.firewall.objectWillChange
                .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
                .sink { _ in figures.refresh() },
        ]
        let setting = setting
        partsObserver = setting.$parts.map { _ in () }
            .merge(with: setting.$dataCount.map { _ in () }, setting.$dataNetworks.map { _ in () },
                   setting.$dockShows.map { _ in () },
                   // A feature off takes its part with it (#1045).
                   model.features.$off.map { _ in () })
            .dropFirst(5)
            // `@Published` sends before the property changes.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.applyParts() }
        // What the Dock icon shows (#956): its figure drawn again.
        dockShowsObserver = setting.$dockShows.removeDuplicates().map { _ in () }
            .merge(with: model.features.$off.map { _ in () })
            .dropFirst(2)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.dockDrawnAt = 0
                self.drawDockReadout()
            }
    }

    /// A new picture, not only a redraw, so the colours change while the
    /// rates hold still too; but only when the bar turns light or dark, and
    /// at most once a second (#719). AppKit announces the appearance again
    /// each time a new picture is set, so answering every announcement redrew
    /// the readout in a loop, a core busy for good.
    private func barAppearanceChanged() {
        // In the Dock there's no readout in the bar; `apply(_:)` draws it on
        // the way back.
        // Whichever item is shown: Live speed's may be hidden (#923).
        guard placement.showsMenuBar, let button = allItems.first?.button ?? statusItem.button else { return }
        switch barShade.decide(button.effectiveAppearance) {
        case .same:
            return
        case .draw:
            // A tinted icon is a new picture too (#904), and so are the
            // parts' (#923).
            iconShown = nil
            applyTitle()
            drawParts(force: true)
        case .wait(let delay):
            // One look again when the second is up, however many came.
            guard !barShadeRecheck else { return }
            barShadeRecheck = true
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.barShadeRecheck = false
                self?.barAppearanceChanged()
            }
        }
    }

    /// Title construction lives in `MenuBarTitle` so its width-stability and
    /// menu-bar-fit invariants are covered by the test suite.
    private func applyTitle() {
        drawDockReadout()
        // Hidden in Dock mode, so nothing to draw; `apply(_:)` draws it on the
        // way back.
        guard placement.showsMenuBar, statusItem.isVisible, let button = statusItem.button else { return }
        // The app's icon while every part is off (#923), or chosen.
        // From what was sent, not the setting, which changes after.
        let shows: MenuBarShows = AppPlacementSetting.liveShowsIcon(menuBarShows, parts: setting.partsShown)
            ? .icon : menuBarShows
        switch shows {
        case .speeds:
            iconShown = nil
            button.image = model.menuBarImage
            if button.toolTip != nil { button.toolTip = nil }
        case .download, .upload:
            // One speed, on one line (#923).
            iconShown = nil
            button.image = MenuBarPartImage.oneSpeed(model.readout, upload: shows == .upload)
            if button.toolTip != nil { button.toolTip = nil }
        case .icon:
            // A picture only when the icon changes (#904): a speed test or
            // Block Everything coloring it. The figures go to its tooltip.
            let icon = model.menuBarIcon
            if icon != iconShown {
                iconShown = icon
                button.image = icon.image
            }
            let tip = MenuBarIcon.tooltip(model.readout)
            if button.toolTip != tip { button.toolTip = tip }
        }
        // The readout is a picture, so VoiceOver had nothing to read but
        // "image" (#424): the app's name, and the rates in words. It's also
        // what `make site-check` compares for the menu bar's picture. Beside
        // other parts, it's Live speed (#923).
        button.setAccessibilityLabel(itemsShown.count > 1 ? MenuBarPart.live.title : "NetworkMonitor")
        button.setAccessibilityValue(model.menuBarSpoken(shows))
    }

    private func observeTitle() {
        // One signal for the pair, raised only when the rendered title changes and
        // already on the main queue when it arrives. That removes the
        // `combineLatest` that re-paired two publishers which never moved
        // independently, and the `receive(on:)` hop that was load-bearing only
        // because `@Published` fires in `willSet`. See
        // `MonitorViewModel.downBytesPerSecond`.
        titleObserver = model.menuBarRateDidChange
            .sink { [weak self] _ in self?.applyTitle() }
    }

    // MARK: Popover

    private func setUpPopover() {
        popover = NSPopover()
        // Semi-transient, not transient, so that losing focus alone never closes
        // it: `appDidResignActive` makes that call instead, because an auto-hidden
        // menu bar takes focus just by appearing. Esc still closes it, and the
        // outside-click monitor in `togglePopover` handles clicks elsewhere.
        popover.behavior = .semitransient
        popover.animates = false
        popover.delegate = self
        let root = MenuBarPopoverView(
            model: model,
            onSettings: { [weak self] in self?.showSettings() },
            // On the popover's period (#449).
            onHistory: { [weak self] in
                guard let self else { return }
                self.historyModel.showPresent(self.model.glance.period.scale)
                self.showHistory()
            },
            onConnections: { [weak self] in
                guard let self else { return }
                self.connectionsModel.showPresent(self.model.glance.period.scale)
                self.showConnections()
            },
            onAds: { [weak self] in
                guard let self else { return }
                self.adsModel.showPresent(self.model.glance.period.scale)
                self.showAds()
            },
            onHotspotSettings: { [weak self] in self?.showNetwork() },
            onLive: { [weak self] in self?.showLive() },
            onIncoming: { [weak self] in self?.showIncoming() })
        let host = NSHostingController(rootView: root.localizedRoot())
        // Keeps `preferredContentSize` in step with what SwiftUI lays out.
        //
        // Without it the controller reports (0, 0) until after the first show, and
        // `NSPopover` falls back to its own 320×320 default to place the window —
        // then shrinks to the real content height keeping the *bottom* edge put, so
        // the popover lands roughly one default-height below the menu bar. The same
        // gap also froze the height at whatever the content measured on the first
        // frame: opening on the empty state and having the app rows arrive a moment
        // later left the list clipped to the empty state's height.
        host.sizingOptions = [.preferredContentSize]
        // Assigning the controller is itself what measures it, and that is worth
        // knowing rather than assuming: the setter loads the view, so with
        // `sizingOptions` set first, `preferredContentSize` is already populated on
        // the line after this one. Probed directly on a six-row stand-in —
        // `isViewLoaded` true and (284, 160) reported before any layout was
        // requested, unchanged by a following `layoutSubtreeIfNeeded()`.
        //
        // The ordering therefore matters and the absence of a forced layout does
        // not. It also means the first show does not depend on anything having
        // invalidated this view tree beforehand — which it no longer does, now that
        // the rates are not `@Published` (see `MonitorViewModel.downBytesPerSecond`).
        popover.contentViewController = host

        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidResignActive),
            name: NSApplication.didResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(appDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let part = part(of: sender)
        if event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true {
            showMenu(for: part)
        } else {
            togglePopover(from: part)
        }
    }

    /// Opens the popover under a part's item, on that part's view (#923), or
    /// closes it. A click on another part while it's open moves it there.
    private func togglePopover(from part: MenuBarPart = .live) {
        if popover.isShown {
            let same = popoverItem == nil || popoverItem === item(for: part)
            closePopover(returningFocus: same)
            if same { return }
        }
        // In Dock mode there's no status item to open it from (#69). Live
        // speed's item may be hidden while another part is shown: the first
        // one shown then.
        guard placement.showsMenuBar else { return }
        let from = [item(for: part), statusItem].compactMap { $0 }.first(where: \.isVisible)
            ?? allItems.first
        guard let from, let button = from.button else { return }
        popoverItem = from
        model.setPopoverOpen(true)
        // On the part's view, unless a speed test is asking or running, which
        // has the popover where it runs.
        let testing = model.speedTest.isPresented && model.speedTest.phase != .idle
        if part != .live, !testing, model.popoverLayout.isShown(part.section) {
            model.popoverSection = part.section
        }
        if !NSApp.isActive, !openWindows.isEmpty {
            appUnderPopover = NSWorkspace.shared.frontmostApplication
        }
        // From the item itself, so that an auto-hidden menu bar stays shown
        // while it's open (#795); see `PopoverAnchor`.
        if let anchor = anchorView(under: button) {
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        // An LSUIElement app is not active by default, so without this the
        // popover renders unfocused and swallows the first click.
        activateForPopover()
        clearInitialFocus()

        // Clicks in other apps, the menu bar included. A click on the status item
        // itself is left to `statusItemClicked`, which toggles: with an auto-hidden
        // menu bar that click reaches this monitor too, and closing here as well
        // had the same click reopen the popover a moment later.
        popoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.popover.isShown, !self.pointerIsOnStatusItem else { return }
            DispatchQueue.main.async { self.closePopover() }
        }
        // And clicks in the app's own windows, which the global monitor never
        // hears (#728). The click goes on to the window. Closed here rather
        // than a turn later, so the window can be key by the time the click
        // reaches it, and the control under it acts on it.
        popoverLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if let self, self.popover.isShown,
               PopoverClicks.closes(clickIn: event.window,
                                    popover: self.popover.contentViewController?.view.window) {
                // One of the open windows comes forward with the click. Any
                // other (a question, About) leaves them where they are (#71),
                // and a panel that doesn't activate the app, such as a
                // question, leaves the focus with the app underneath.
                self.closePopover(
                    returningFocus: event.window?.styleMask.contains(.nonactivatingPanel) == true,
                    parking: !PopoverClicks.isIn(event.window, anyOf: self.openWindows))
            }
            return event
        }
    }

    private var pointerIsOnStatusItem: Bool {
        // Any of the app's items (#923): a click on another part moves the
        // popover, which `statusItemClicked` does.
        allItems.contains { item in
            guard let frame = item.button?.window?.frame else { return false }
            // `NSMouseInRect`, not `contains`: the top row of the item reports
            // y == maxY, which `contains` excludes.
            return NSMouseInRect(NSEvent.mouseLocation, frame, false)
        }
    }

    /// Opens the popover with nothing focused.
    ///
    /// The popover's switches and buttons are focusable, so on becoming key the
    /// window hands it first responder and it opens wearing a focus ring the
    /// user never asked for. Dropping first responder is deliberately not the
    /// same as making the button unfocusable: the key view loop still reaches
    /// it, so Tab focuses it — ring and all — for anyone navigating by keyboard.
    ///
    /// Deferred a turn because SwiftUI assigns focus after the window is shown;
    /// clearing it inline would be undone immediately.
    private func clearInitialFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.popover.contentViewController?.view.window else { return }
            window.makeFirstResponder(nil)
        }
    }

    /// An invisible window on another screen's menu bar, for the popover to
    /// anchor to there, only for the website's pictures (`-popoverScreen
    /// retina`, #360). Nil otherwise: the popover hangs from the status item
    /// itself, which keeps an auto-hidden menu bar shown while it's open
    /// (#795). See `PopoverAnchor`.
    private func anchorView(under button: NSStatusBarButton) -> NSView? {
        guard let itemWindow = button.window else { return nil }
        let item = itemWindow.convertToScreen(button.convert(button.bounds, to: nil))
        guard case .standIn(let rect) = PopoverAnchor.choose(
            item: item, home: itemWindow.screen?.frame, requested: popoverScreen?.frame,
            screens: NSScreen.screens.map(\.frame)) else { return nil }

        let window = anchorWindow ?? {
            let w = NSWindow(contentRect: rect, styleMask: [.borderless],
                             backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            // Above normal windows so the popover's arrow is not clipped, and
            // excluded from window lists so it cannot be cycled to.
            w.level = .statusBar
            w.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary]
            anchorWindow = w
            return w
        }()

        window.setFrame(rect, display: false)
        window.contentView = NSView(frame: NSRect(origin: .zero, size: rect.size))
        window.orderFrontRegardless()
        return window.contentView
    }

    /// Activates the app for the popover, leaving its windows where they were.
    ///
    /// The activation lands a moment after it's asked for, not during the call
    /// (#233): measured on macOS 27.2, Settings came forward over Chrome 23 ms
    /// after the popover opened, though it had already been put back below
    /// Chrome. So the windows stay off screen until `appDidBecomeActive` says
    /// it has happened, and come back then.
    ///
    /// The answer can take longer than the second they stay off screen for:
    /// 1.1 seconds on macOS 27.2.1 (#924). Taken then for ⌘-Tab, it closed the
    /// popover and brought the main window forward. So the request stays out
    /// past that second, and `PopoverActivation` says what a late answer means.
    private func activateForPopover() {
        guard !NSApp.isActive else { return }
        let request = ActivationRequest(windows: parkWindows(),
                                        over: NSWorkspace.shared.frontmostApplication)
        popoverActivation = request
        NSApp.activate(ignoringOtherApps: true)
        // macOS can be slow to answer, or turn the activation down, and then
        // nothing else would put the windows back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.popoverActivation?.asked == request.asked else { return }
            self.unparkWindows()
        }
    }

    /// Settings and Connections, off screen while the app activates, each with
    /// the window that was in front of it, to go back below.
    private var parkedWindows: [(window: NSWindow, inFront: Int)] = []

    /// Runs `change` without letting it bring Settings or Connections forward
    /// from behind another app's window (#71). The popover closing while the
    /// app is active makes Settings key, which brings it forward.
    private func keepingWindowsInPlace(_ change: () -> Void) {
        parkWindows()
        change()
        unparkWindows()
    }

    /// Takes the open windows that something covers off screen.
    ///
    /// Activating the app brings its main window forward, and Settings is made
    /// main for it whatever it says: AppKit ignored `canBecomeMain` returning
    /// false. Off screen at that moment, a window is left alone.
    @discardableResult
    private func parkWindows() -> [(window: NSWindow, inFront: Int)] {
        let placed = openWindows.compactMap { window -> (window: NSWindow, inFront: Int)? in
            WindowStack.window(inFrontOf: window.windowNumber).map { (window, $0) }
        }
        placed.forEach { $0.window.orderOut(nil) }
        parkedWindows += placed
        return placed
    }

    /// Puts each parked window back below the window that was in front of it.
    private func unparkWindows() {
        let placed = parkedWindows
        parkedWindows = []
        place(placed)
    }

    /// Each window below the window that was in front of it.
    private func place(_ placed: [(window: NSWindow, inFront: Int)]) {
        // A window that was behind the other of ours goes back after it, so
        // there's something to go below.
        let ours = Set(placed.map { $0.window.windowNumber })
        for (window, inFront) in placed.filter({ !ours.contains($0.inFront) })
            + placed.filter({ ours.contains($0.inFront) }) {
            window.order(.below, relativeTo: inFront)
        }
    }

    /// `returningFocus` is for the popover being dismissed: Esc, or the status
    /// item clicked again. If it opened over another app with Settings open
    /// behind, focus goes back to that app. Left here, it would make Settings
    /// key from behind that app's window, and the keyboard would go to a
    /// window nobody can see.
    /// `parking`: keeps the open windows where they are as it closes (#71).
    /// Off when the popover closes because one of them is coming forward:
    /// parked, it vanished and came back before it came forward (#399).
    private func closePopover(returningFocus: Bool = false, parking: Bool = true) {
        // One of the app's windows is coming forward: an answer still to come
        // is for it now.
        if !parking { popoverActivation = nil }
        let returnTo = returningFocus && NSApp.isActive ? appUnderPopover : nil
        appUnderPopover = nil
        closingPopover = true
        // `performClose` does nothing while an ⓘ opened from the popover shows
        // (#728); `close` closes both.
        let hasChild = popover.contentViewController?.view.window?.childWindows?.isEmpty == false
        let close = { [popover] in
            if hasChild { popover.close() } else { popover.performClose(nil) }
        }
        if NSApp.isActive && parking {
            keepingWindowsInPlace(close)
        } else {
            close()
        }
        closingPopover = false
        returnTo?.activate(options: [])
    }

    /// Esc, which closes the popover without going through `closePopover`. It
    /// is sent back through it, a turn later rather than from inside AppKit's
    /// own close.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        guard !closingPopover else { return true }
        DispatchQueue.main.async { [weak self] in self?.closePopover(returningFocus: true) }
        return false
    }

    /// Every way the popover closes ends here — the status item, an outside
    /// click, Esc, a switch to another app — so none of them can skip the
    /// bookkeeping. Esc and ⌘-Tab used to: `.transient` closed it on its own,
    /// leaving the model rebuilding rows for a list nobody could see until the
    /// next time the popover opened.
    ///
    /// Sent synchronously from within `performClose`, so this is done before any
    /// click that follows could reopen the popover.
    func popoverWillClose(_ notification: Notification) {
        model.setPopoverOpen(false)
        if let monitor = popoverMonitor {
            NSEvent.removeMonitor(monitor)
            popoverMonitor = nil
        }
        if let monitor = popoverLocalMonitor {
            NSEvent.removeMonitor(monitor)
            popoverLocalMonitor = nil
        }
        stopWatchingMenuBar()
        anchorWindow?.orderOut(nil)
        popoverItem = nil
        // Closed before macOS answered its activation (#924): the windows come
        // back now, and the answer, if it comes, isn't taken for someone
        // choosing the app. Active, `keepingWindowsInPlace` puts them back.
        if popoverActivation != nil {
            popoverActivation?.closed = Date()
            if !NSApp.isActive { unparkWindows() }
        }
    }

    // MARK: Auto-hidden menu bar

    /// Decides whether losing focus closes the popover — which `.transient`
    /// decided by always closing it, and with "Automatically hide and show the
    /// menu bar" on that was wrong.
    ///
    /// An accessory app has no menu bar of its own, so when the pointer reveals
    /// the hidden one, macOS activates an app that has one: whichever was
    /// frontmost before the popover opened. Moving down to read the popover and
    /// back up to the menu bar closed it with no click at all. Measured with a
    /// stand-in app and synthesised pointer moves on macOS 27: each reveal posted
    /// `didActivateApplication` for the terminal, then `didResignActive`, then the
    /// transient close (`_NSPopoverProcessResignKey`).
    ///
    /// So losing focus with the pointer up in the menu bar is the bar appearing,
    /// and the popover rides it out. Losing it anywhere else — ⌘-Tab, Spotlight,
    /// a notification — is a real switch and closes it as before. Clicks, menu
    /// bar clicks included, still close it through the outside-click monitor.
    @objc private func appDidResignActive() {
        guard popover.isShown else { return }
        if pointerIsInMenuBar {
            restoreFocusWhenMenuBarHides()
        } else {
            closePopover()
        }
    }

    /// Hands focus back to the popover once the pointer leaves the menu bar.
    ///
    /// Without it the popover stays up but inactive after every reveal, and its
    /// next click only activates the app — the swallowed click `togglePopover`
    /// activates to avoid. Unless the user has switched to another app in the
    /// meantime: then the popover closes, rather than taking focus back from it.
    private func restoreFocusWhenMenuBarHides() {
        guard menuBarMonitors.isEmpty else { return }
        // The app the reveal activated, already frontmost by the time
        // `didResignActive` arrives. If it reads as this app, nothing is known,
        // and focus comes back regardless.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let revealedFor = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let pointerMoved = { [weak self] in
            guard let self, !self.pointerIsInMenuBar else { return }
            self.stopWatchingMenuBar()
            guard self.popover.isShown else { return }
            let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let switchedAway = revealedFor.map { $0 != ownPID && frontmost != $0 } ?? false
            if switchedAway {
                self.closePopover()
            } else {
                self.activateForPopover()
            }
        }
        // Both are needed. Leaving over another app's window reaches only the
        // global monitor, and leaving straight down into the popover only the
        // local one; each happened in testing.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { _ in pointerMoved() }) {
            menuBarMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { event in
            pointerMoved()
            return event
        }) {
            menuBarMonitors.append(local)
        }
    }

    /// Back to the app by ⌘-Tab, the Dock or a click on Settings while it's
    /// open: Settings alone (#71).
    ///
    /// The popover can still be up. ⌘-Tab away with the pointer in the menu
    /// bar reads as the menu bar appearing, so the popover rides it out, and
    /// coming back showed it over Settings. Settings is also made key here,
    /// since keeping it in place when the popover opened left it neither key
    /// nor main.
    @objc private func appDidBecomeActive() {
        if let request = popoverActivation {
            popoverActivation = nil
            let now = Date()
            let meaning = PopoverActivation.meaning(asked: now.timeIntervalSince(request.asked),
                                                    closed: request.closed.map { now.timeIntervalSince($0) })
            if meaning != .chosen {
                // Still off screen, or put back after a second, and then the
                // answer brought them forward (#924).
                if parkedWindows.isEmpty {
                    place(request.windows.filter { $0.window.isVisible })
                } else {
                    unparkWindows()
                }
                if meaning == .forClosedPopover { request.over?.activate(options: []) }
                return
            }
            unparkWindows()
        }
        // Uninstall's alert activates the app too, and keeps the keyboard.
        guard let window = openWindows.first, NSApp.modalWindow == nil else { return }
        if popover.isShown { closePopover() }
        window.makeKeyAndOrderFront(nil)
    }

    /// The Dock icon. In Menu bar mode it's there only while a window is
    /// open, and can be clicked with the app already active, behind the
    /// popover, and then nothing else brings the window forward. With no window
    /// open it opens the main window, on the section it was last on: from the
    /// Dock (#69), and from Applications or Spotlight in Menu bar mode too,
    /// where nothing showing looked like nothing happening (#1038).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Setup first, never with Settings and its tour over it (#1038).
        // It's open until it's been seen, even with the app hidden.
        if let welcome = welcomeController?.window,
           welcome.isVisible || Welcome.isDue() {
            if popover.isShown { closePopover() }
            present(welcome, reposition: false)
        } else if let mainController, openWindows.first === mainController.window {
            present(mainController.window, reposition: false)
        } else if showingUpdate || NSApp.windows.contains(where: {
            ($0.isVisible || $0.isMiniaturized) && $0.styleMask.contains(.titled) }) {
            // An update's window, or About: macOS brings it forward.
            return true
        } else {
            if popover.isShown { closePopover() }
            show(section: main.section)
        }
        return false
    }

    private func stopWatchingMenuBar() {
        menuBarMonitors.forEach(NSEvent.removeMonitor)
        menuBarMonitors.removeAll()
    }

    /// Whether the pointer is up in the menu bar, whether or not it is showing.
    private var pointerIsInMenuBar: Bool {
        MenuBarStrip.contains(NSEvent.mouseLocation,
                              screens: NSScreen.screens.map { ($0.frame, menuBarHeight(on: $0)) })
    }

    /// See `MenuBarStrip.height` for why it takes all three readings.
    private func menuBarHeight(on screen: NSScreen) -> CGFloat {
        MenuBarStrip.height(statusItemThickness: NSStatusBar.system.thickness,
                            statusItemWindowHeight: statusItem.button?.window?.frame.height,
                            safeAreaTop: screen.safeAreaInsets.top)
    }

    // MARK: Right-click menu

    private func showMenu(for part: MenuBarPart = .live) {
        // The outside-click monitor leaves status item clicks alone, so this one
        // would otherwise open the menu over the popover. `toggleSpeedTest` also
        // decides whether to open the popover by whether it is shut.
        if popover.isShown { closePopover(returningFocus: true) }

        guard let item = item(for: part) else { return }
        // Live speed's item while every part is off is the app's icon: the
        // app's menu, with nothing of a part's (#923).
        let own = part == .live && !setting.partsShown.contains(.live) ? nil : part
        item.menu = makeAppMenu(forDock: false, part: own)
        item.button?.performClick(nil)
        // Detach immediately so the next left-click opens the popover, not the menu.
        item.menu = nil
    }

    /// The Dock icon's menu: what the status item's right-click menu has
    /// (#69). The Dock adds Quit itself, so it isn't here twice. When the
    /// icon shows the speeds (#523) it opens on the readout in words, which is
    /// also how VoiceOver reads them there: the Dock doesn't read what's drawn
    /// on an icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        makeAppMenu(forDock: true)
    }

    /// The right-click menu, or the Dock icon's. A part's menu (#923) starts
    /// with its own section: what it shows, its options, its window and Hide.
    /// What belongs to the part moves up there, so nothing is listed twice.
    private func makeAppMenu(forDock: Bool, part: MenuBarPart? = nil) -> NSMenu {
        let menu = NSMenu()
        // Shortcuts belong to the menu bar's menus; the Dock's shows none.
        func key(_ equivalent: String) -> String { forDock ? "" : equivalent }

        if forDock, placement.drawsSpeedsOnDock(dockIcon) {
            // What the icon shows, in words (#938).
            let shows = setting.dockShown
            let figures = model.menuBarFigures
            let line = shows == .live ? model.menuBarSpoken
                : DockFigure.spoken(shows, figure: shows.part.flatMap(figures.figure), ads: figures.adsState,
                                    place: figures.place)
            let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            menu.addItem(.separator())
        }

        if let part {
            let speedTest = model.speedTest
            MenuBarPartMenu.items(for: part, setting: setting, colors: model.menuBarColors,
                                  unit: speedTest.unit, setUnit: { speedTest.unit = $0 },
                                  figure: model.menuBarFigures.figure(part),
                                  liveSpoken: model.menuBarSpoken(menuBarShows)).forEach(menu.addItem)
            menu.addItem(.separator())
            switch part {
            case .live:        addSpeedTest(to: menu, separated: false)
            case .data:        menu.addItem(withTitle: L("Usage History…"), action: #selector(showHistory), keyEquivalent: "y")
            case .ads:
                addAdBlocking(to: menu)
                menu.addItem(withTitle: L("Ads and Trackers…"), action: #selector(showAds), keyEquivalent: "b")
            }
            menu.addItem(MenuBarPartMenu.hide(part, setting: setting))
            menu.addItem(.separator())
        }

        // Nothing of a feature that's off (#1045): Settings has them all.
        let features = model.features
        let blocksAds = features.isOn(.ads) && !model.firewall.lists.isEmpty
        if part != .live { addSpeedTest(to: menu) }
        if features.isOn(.connections) { addBlockEverything(to: menu, separated: part == .ads || !blocksAds) }
        if part != .ads, blocksAds {
            addAdBlocking(to: menu)
            menu.addItem(.separator())
        }

        // In the sidebar's order (#436).
        if part != .data, features.isOn(.history) {
            menu.addItem(withTitle: L("Usage History…"),
                         action: #selector(showHistory), keyEquivalent: key("y"))
        }
        if features.isOn(.connections) {
            menu.addItem(withTitle: L("Connections…"),
                         action: #selector(showConnections), keyEquivalent: key("k"))
        }
        if part != .ads, features.isOn(.ads) {
            menu.addItem(withTitle: L("Ads and Trackers…"),
                         action: #selector(showAds), keyEquivalent: key("b"))
        }
        if features.isOn(.network) {
            menu.addItem(withTitle: L("Network…"),
                         action: #selector(showNetwork), keyEquivalent: "")
        }
        menu.addItem(withTitle: L("Settings…"),
                     action: #selector(showSettings), keyEquivalent: key(","))
        menu.addItem(withTitle: L("About NetworkMonitor"),
                     action: #selector(showAbout), keyEquivalent: "")
        if model.updates.isAvailable {
            menu.addItem(withTitle: L("Check for Updates…"),
                         action: #selector(checkForUpdates), keyEquivalent: "")
        }

        menu.addItem(.separator())
        menu.addItem(withTitle: L("Uninstall NetworkMonitor…"),
                     action: #selector(uninstall), keyEquivalent: "")
        for item in menu.items where item.action != nil && item.target == nil { item.target = self }
        if !forDock {
            // Wired to NSApp rather than to us.
            menu.addItem(withTitle: L("Quit"),
                         action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        }
        return menu
    }

    /// Test Internet Speed, and the last result on this connection.
    private func addSpeedTest(to menu: NSMenu, separated: Bool = true) {
        if SpeedTestRunner.isAvailable {
            let running = model.speedTest.phase.isRunning
            menu.addItem(withTitle: running ? L("Stop Speed Test") : L("Test Internet Speed"),
                         action: #selector(toggleSpeedTest), keyEquivalent: "")
            // The last result on this connection, as a line to read rather than
            // an item to choose. Gone after a network change; see
            // `SpeedTestController.lastResult`.
            if let result = model.speedTest.lastResult, !running {
                let time = result.finishedAt.formatted(date: .omitted, time: .shortened)
                let unit = model.speedTest.unit
                let summary = L("↓ %@   ↑ %@   at %@",
                                ByteFormat.speed(result.downloadBitsPerSecond, unit: unit),
                                ByteFormat.speed(result.uploadBitsPerSecond, unit: unit), time)
                let item = NSMenuItem(title: summary, action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            if separated { menu.addItem(.separator()) }
        }
    }

    /// Block Everything, and the line under it while its filter isn't running.
    private func addBlockEverything(to menu: NSMenu, separated: Bool) {
        // A way out (#198): every app's new connections stop until it's
        // turned off again. Only where the content filter can enforce it.
        if model.filter.state != .unavailable {
            let item = menu.addItem(withTitle: L("Block Everything"),
                                    action: #selector(toggleBlockEverything), keyEquivalent: "")
            item.state = model.firewall.blocksEverything ? .on : .off
            item.toolTip = L("Stops every app's new connections, apart from what's needed to turn this off")
            // Ticked, but the filter isn't running (#868): said under it,
            // and choosing it does what fixes it, where there's anything to do.
            if model.firewall.blocksEverything,
               let notice = PermissionNotice.filter(model.filter, for: .blockEverything) {
                let line = menu.addItem(withTitle: notice.title,
                                        action: notice.action == nil ? nil : #selector(fixBlockEverything),
                                        keyEquivalent: "")
                line.indentationLevel = 1
                line.toolTip = notice.detail
                line.isEnabled = notice.action != nil
            }
            if separated { menu.addItem(.separator()) }
        }
    }

    /// Pause from the menu bar (#600), as in the popover's Ads blocked and
    /// the window: the same choices, the same setting. Only while it's on.
    private func addAdBlocking(to menu: NSMenu) {
        if !model.firewall.lists.isEmpty {
            let network = model.currentNetwork
            switch model.firewall.listsState(on: network) {
            case .paused(let until):
                let item = menu.addItem(withTitle: L("Resume Ad Blocking"),
                                        action: #selector(resumeAdBlocking), keyEquivalent: "")
                item.toolTip = L("Paused until %@", until.formatted(date: .omitted, time: .shortened))
            case .offHere(let name):
                let item = menu.addItem(withTitle: L("Resume Ad Blocking"),
                                        action: #selector(resumeAdBlocking), keyEquivalent: "")
                item.toolTip = L("Off on %@", name)
            case .blocking:
                let pause = NSMenu()
                pause.addItem(withTitle: L("For 1 Hour"), action: #selector(pauseAdBlockingForAnHour),
                              keyEquivalent: "").target = self
                pause.addItem(withTitle: L("Until Tomorrow"), action: #selector(pauseAdBlockingUntilTomorrow),
                              keyEquivalent: "").target = self
                if let network {
                    pause.addItem(.separator())
                    pause.addItem(withTitle: L("Whenever on %@", network.name),
                                  action: #selector(pauseAdBlockingOnThisNetwork), keyEquivalent: "").target = self
                }
                let item = menu.addItem(withTitle: L("Pause Ad Blocking"), action: nil, keyEquivalent: "")
                item.submenu = pause
                item.toolTip = L("Let ads through for a while, in every app")
            }
        }
    }

    /// From the right-click menu. The popover stays shut unless the test needs
    /// an answer first — a metered connection asks before spending the data, and
    /// that question lives in the popover.
    /// While Sparkle shows an update (#132), a regular app with a Dock icon, so
    /// its window can't be lost behind another app's; badged when it found the
    /// update on its own; back in the menu bar once it's done, unless one of
    /// NetworkMonitor's own windows is still open.
    private func showUpdatesGently() {
        // While the main window is open, a new version found by the daily
        // check waits on a card in its sidebar instead (#520).
        model.updates.cardCanBeSeen = { [weak self] in
            guard let window = self?.mainController?.window else { return false }
            return window.isVisible && !window.isMiniaturized
        }
        // Installing by itself (#710): never under an open window, panel,
        // question or popover, nor during a speed test or just after one.
        model.updates.canRestartQuietly = { [weak self] in
            guard let self else { return false }
            return !self.somethingIsOpen && !self.uninstalling && !self.model.filter.isBusy
                && !self.model.speedTest.restartWouldLoseTest()
        }
        model.updates.sectionToReopen = { [weak self] in
            guard let main = self?.mainController, main.window.isVisible || main.window.isMiniaturized else { return nil }
            return main.section.rawValue
        }
        model.updates.onShowReady = { [weak self] in self?.showSettings() }
        let center = NotificationCenter.default
        quietCheck = center.publisher(for: NSWindow.willCloseNotification)
            .merge(with: center.publisher(for: NSPopover.didCloseNotification),
                   center.publisher(for: NSMenu.didEndTrackingNotification)).map { _ in }
            // Once the window has gone, and not between two that follow on.
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.model.updates.installReadyIfQuiet() }
        menuWatch = center.publisher(for: NSMenu.didBeginTrackingNotification).map { _ in true }
            .merge(with: center.publisher(for: NSMenu.didEndTrackingNotification).map { _ in false })
            .sink { [weak self] in self?.menuIsOpen = $0 }
        // Hidden with ⌘H, its windows don't count as visible, but they're open.
        hideWatch = center.publisher(for: NSApplication.willHideNotification)
            .sink { [weak self] _ in self?.hidWithWindows = self?.windowsAreOpen ?? false }
        model.updates.onWillShowUpdate = { [weak self] userInitiated in
            guard let self else { return }
            self.showingUpdate = true
            NSApp.mainMenu = self.mainMenu
            NSApp.setActivationPolicy(.regular)
            if !userInitiated { NSApp.dockTile.badgeLabel = "1" }
        }
        model.updates.onUpdateAttended = { NSApp.dockTile.badgeLabel = nil }
        model.updates.onUpdateSessionEnded = { [weak self] in
            NSApp.dockTile.badgeLabel = nil
            self?.showingUpdate = false
            self?.settleActivationPolicy()
        }
    }

    /// Whether a menu, or a window of any kind, is open, minimized or hidden
    /// included: the main one, the welcome, About, a question of Ask Me's,
    /// Sparkle's own.
    private var somethingIsOpen: Bool {
        popover.isShown || menuIsOpen || NSApp.modalWindow != nil || windowsAreOpen || (NSApp.isHidden && hidWithWindows)
    }

    private var windowsAreOpen: Bool {
        NSApp.windows.contains { $0.styleMask.contains(.titled) && ($0.isVisible || $0.isMiniaturized) }
    }

    /// Sparkle's own window (#132), which says what's new and asks.
    @objc private func checkForUpdates() {
        if popover.isShown { closePopover() }
        NSApp.activate(ignoringOtherApps: true)
        model.updates.checkForUpdates()
    }

    @objc private func toggleBlockEverything() {
        model.setBlocksEverything(!model.firewall.blocksEverything)
    }

    /// The line under a ticked Block Everything whose filter isn't running
    /// (#868): turns the filter on, or opens System Settings while it waits.
    @objc private func fixBlockEverything() {
        let notice = PermissionNotice.filter(model.filter, for: .blockEverything)
        PermissionNotice.perform(notice?.action, filter: model.filter)
    }

    @objc private func pauseAdBlockingForAnHour() { model.firewall.pauseListsForAnHour() }

    @objc private func pauseAdBlockingUntilTomorrow() { model.firewall.pauseListsUntilTomorrow() }

    @objc private func pauseAdBlockingOnThisNetwork() {
        guard let network = model.currentNetwork else { return }
        model.firewall.pauseLists(on: network, true)
    }

    @objc private func resumeAdBlocking() { model.firewall.resumeLists(on: model.currentNetwork) }

    @objc private func toggleSpeedTest() {
        let speedTest = model.speedTest
        if speedTest.phase.isRunning {
            speedTest.dismiss()
            return
        }
        speedTest.run()
        guard case .confirming = speedTest.phase, !popover.isShown else { return }
        // In Dock mode the question is asked where the test also is, on
        // Live's page (#69, #812).
        if placement.showsMenuBar { togglePopover() } else { showLive() }
    }

    // MARK: Uninstall

    /// The whole of `Scripts/uninstall.sh`, from the menu. Dragging the app to
    /// the Trash cannot put back the settings that needed no password — their
    /// record is the app's own journal, gone with it — so this is the clean way
    /// out, and it should not take Terminal to find it.
    @objc private func uninstall() {
        if popover.isShown { closePopover() }
        NSApp.activate(ignoringOtherApps: true)

        let confirm = NSAlert()
        confirm.alertStyle = .warning
        confirm.messageText = L("Uninstall NetworkMonitor?")
        confirm.informativeText = L("Every setting it changed is put back, its helper is removed, your usage history is deleted, and the app is moved to the Trash.")
        if model.homeServer.isInstalledHere {
            confirm.informativeText += "\n\n" + L("The home server on this Mac goes too. Set your router back first, or websites stop opening on the devices that use it.")
        }
        confirm.addButton(withTitle: L("Uninstall"))
        confirm.addButton(withTitle: L("Cancel"))
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        // The content filter goes first: its extension is removed by the app
        // that installed it, which is about to be in the Trash.
        uninstalling = true
        model.filter.remove { [weak self] in self?.finishUninstall() }
    }

    private func finishUninstall() {
        let outcome = model.uninstall()
        uninstalling = false
        switch outcome {
        case .done:
            NSApp.terminate(nil)
        case .cancelled, .waitingForApproval:
            // Nothing has changed: the helper step comes first for this reason.
            // (Uninstalling never registers anything, so never waits.)
            return
        case .failed(let message):
            let failure = NSAlert()
            failure.alertStyle = .critical
            failure.messageText = L("NetworkMonitor couldn't finish uninstalling")
            failure.informativeText = model.homeServerIsGone
                ? L("%@\n\nThe home server on this Mac was removed, and nothing else was. Devices that used it need your router set back. Try again later.", message)
                : L("%@\n\nNothing was removed, so every setting it changed can still be put back. Try again later.", message)
            failure.runModal()
        }
    }

    // MARK: The main window

    /// Settings, at the bottom of the main window's sidebar (#436): from ⌘,,
    /// Settings… in both menus, and the popover's gear.
    @objc private func showSettings() { show(section: .settings) }

    /// Usage History, in the main window (#436): from Open Usage History in
    /// the popover, Usage History… in the right-click menu, its row in
    /// Settings, and ⌘Y while a window is open.
    @objc private func showHistory() { show(section: .history) }

    /// A click on the Data Today widget (#108) opens a `networkmonitor:` link.
    /// Anything else with that scheme is left alone.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch WidgetLink(url) {
            case .today(let app):
                historyModel.showFromWidget(day: Date(), app: app)
                showHistory()
            case .day(let day):
                historyModel.showFromWidget(day: day, app: nil)
                showHistory()
            case .ads:
                adsModel.showPresent(.day)
                showAds()
            case nil:
                continue
            }
        }
    }

    /// Live, in the main window (#812): from ⊞ on the popover's Live, and ⌘L
    /// while a window is open.
    @objc private func showLive() { show(section: .live) }

    /// Connections, in the main window: from Open Connections in the popover,
    /// Connections… in the right-click menu, and ⌘K while a window is open.
    /// From the line or the notification saying a device is new (#955).
    private func showIncoming() {
        if popover.isShown { closePopover() }
        showConnections()
        connectionsModel.showIncoming()
    }

    @objc private func showConnections() { show(section: .connections) }

    /// Ads and Trackers, in the main window (#251): from Open Ads and Trackers
    /// in the popover, Ads and Trackers… in the right-click menu, its row in
    /// Settings, and ⌘B while a window is open.
    @objc private func showAds() { show(section: .ads) }

    /// Network, in the main window (#436): from Open Network in the popover.
    @objc private func showNetwork() { show(section: .network) }

    /// A section's settings, in place in the main window (#436), going back
    /// to `origin` (the section itself when nil).
    private func showSectionSettings(_ section: MainSection, from origin: MainSection?) {
        show(section: section)
        main.showSettings(for: section, from: origin)
    }

    /// The standard About window (#436), its credits named for VoiceOver (#494).
    @objc private func showAbout() {
        if popover.isShown { closePopover() }
        NSApp.activate(ignoringOtherApps: true)
        AboutPanel.show()
    }

    private func show(section: MainSection) {
        let wasVisible = main.isVisible
        main.show(section)
        // Forward first, then the popover closes, leaving it where it is:
        // closed first, the window left the screen and came back before it
        // came forward, a flash each time (#399).
        present(main.window, reposition: !wasVisible)
        main.fitToScreen()
        if popover.isShown { closePopover(parking: false) }
        main.windowDidShow()
        // Opens with nothing focused, for the reason the popover does: the
        // window would otherwise hand first responder to its first control,
        // which then wears a focus ring nobody asked for. Tab still reaches it.
        // Deferred, since SwiftUI assigns focus after the window is shown.
        if !wasVisible {
            DispatchQueue.main.async { [weak self] in self?.main.window.makeFirstResponder(nil) }
        }
    }


    /// Brings one of the app's windows forward.
    ///
    /// An ordinary app for as long as one is open — in the Dock and the app
    /// switcher, with a menu bar of its own — and an accessory app again once
    /// the last one closes; see `windowWillClose`.
    ///
    /// As an accessory app it had none of those, and with an auto-hidden menu
    /// bar that lost the window outright. Revealing the bar activates an app
    /// that owns one, and that app's windows came forward over Settings, with
    /// no Dock icon or ⌘-Tab entry left to bring it back. Measured on macOS 27
    /// with a stand-in window: covered by the terminal on the first reveal as
    /// an accessory app, frontmost and key through the same reveal as a
    /// regular one.
    private func present(_ window: NSWindow, reposition: Bool = true) {
        NSApp.mainMenu = mainMenu
        NSApp.setActivationPolicy(.regular)

        // `-background YES` (#475): a check that only reads the window's
        // accessibility tree opens it behind every other window and never
        // activates the app. It still turns regular, as an accessory app's
        // window has a zoom button where this one has full screen, and the
        // tree would differ from the one recorded with the picture.
        if UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["background"] != nil {
            if reposition { position(window) }
            window.orderBack(nil)
            return
        }

        // Re-position on every open: the window may have been moved, or opened on
        // a different screen since last time.
        if reposition { position(window) }

        // An LSUIElement app is not active by default, so without this the
        // window opens behind whatever the user was using.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Back to a menu bar app when the last window closes. macOS hands focus
    /// back to whichever app had it before, unprompted — measured, also on
    /// macOS 27.
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === mainController?.window {
            mainController?.windowWillClose()
            // Its update card, unanswered, until the next daily check (#520):
            // closed, the window can't show it, and Sparkle's would then.
            model.updates.dismissPendingUpdate()
        }
        settleActivationPolicy(closing: closing)
    }

    /// A regular app, with a Dock icon and a menu bar of its own, while one of
    /// its windows or Sparkle's is open, or all the time in Dock and Both
    /// modes (#69); otherwise back to living in the menu bar. `closing` is a
    /// window about to close, still visible.
    private func settleActivationPolicy(closing: NSWindow? = nil) {
        let windowOpen = ourWindows.contains { $0 !== closing && $0.isVisible }
        if placement.showsDock || windowOpen || showingUpdate {
            NSApp.mainMenu = mainMenu
            NSApp.setActivationPolicy(.regular)
        } else {
            NSApp.setActivationPolicy(.accessory)
            NSApp.mainMenu = nil
        }
    }

    // MARK: Menu bar, Dock or both (#69)

    /// Switching in Settings, the mode or what the Dock icon shows (#523),
    /// takes effect at once, without a relaunch.
    private func observePlacement() {
        // `@Published` sends before the property changes, so the new values
        // are taken from what's sent.
        let setting = AppPlacementSetting.shared
        placementObserver = setting.$placement.combineLatest(setting.$dockIconInDock, setting.$dockIconInBoth)
            .map { placement, inDock, inBoth in
                (placement, AppPlacementSetting.dockIcon(for: placement, inDock: inDock, inBoth: inBoth))
            }
            .dropFirst()
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] placement, dockIcon in self?.apply(placement, dockIcon) }
        // The parts, and what each counts (#923), at once.
        observeFigures()
        // The speeds or the icon in the menu bar (#904), at once.
        menuBarShowsObserver = setting.$menuBarShows
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] shows in
                self?.menuBarShows = shows
                self?.applyTitle()
            }
        // The Dock icon's square follows light and dark.
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.redrawDockIcon() }
        }
        // Or is kept light or dark (#807): drawn again at once, with the
        // figures it has, even when they haven't changed (both speeds zero).
        dockAppearanceObserver = setting.$dockAppearance
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] appearance in
                self?.dockSpeedView?.dockAppearance = appearance
                self?.redrawDockIcon()
            }
    }

    /// The status item shows or hides, rather than being removed, so it comes
    /// back where it was in the menu bar.
    private func apply(_ placement: AppPlacement, _ dockIcon: DockIcon) {
        self.placement = placement
        self.dockIcon = dockIcon
        if !placement.showsMenuBar, popover.isShown { closePopover() }
        // Each part's item, or none in the Dock (#923).
        applyParts()
        settleActivationPolicy()

        let tile = NSApp.dockTile
        if placement.drawsSpeedsOnDock(dockIcon) {
            if dockSpeedView == nil {
                let view = DockSpeedView(frame: NSRect(origin: .zero, size: tile.size))
                view.dockAppearance = AppPlacementSetting.shared.dockAppearance
                tile.contentView = view
                dockSpeedView = view
            }
            dockDrawnAt = 0
            drawDockReadout()
        } else if dockSpeedView != nil {
            tile.contentView = nil
            dockSpeedView = nil
            tile.display()
        }
    }

    /// The Dock icon drawn again with the figures it has, for a switch
    /// between light and dark, the Mac's or **Appearance**'s (#807).
    private func redrawDockIcon() {
        guard let view = dockSpeedView else { return }
        view.needsDisplay = true
        NSApp.dockTile.display()
    }

    /// The fewest seconds between two Dock icon redraws: once a second with
    /// Auto, and none with a number of seconds, so the Dock icon changes with
    /// the menu bar (`SpeedRefresh.dockRedrawInterval`, #808).
    private var dockRedrawInterval: TimeInterval { model.speedRefresh.refresh.dockRedrawInterval }

    /// The live speeds on the Dock icon, with Dock icon: Speeds: on the menu bar
    /// readout's own signal, so never more often than it, and only when the
    /// figures changed. While nobody can see the screen there's no signal, so
    /// nothing is drawn (`MonitorViewModel.setAttention`).
    private func drawDockReadout() {
        guard let view = dockSpeedView else { return }
        // Another part first (#938): its figure, drawn as it's read.
        guard setting.dockShown == .live else { return drawDockFigure() }
        if view.figure != nil {
            view.figure = nil
            view.readout = nil
        }
        // In the order Speed on top sets, as the menu bar (#772); a change to
        // it arrives as the menu bar's redraw, which draws this.
        let readout = model.readout
        guard readout != view.readout else { return }
        let wait = dockDrawnAt + dockRedrawInterval - ProcessInfo.processInfo.systemUptime
        guard wait <= 0 else {
            // The latest figures, a moment later.
            guard !dockDrawPending else { return }
            dockDrawPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.dockDrawPending = false
                self?.drawDockReadout()
            }
            return
        }
        dockDrawnAt = ProcessInfo.processInfo.systemUptime
        view.readout = readout
        NSApp.dockTile.display()
    }

    /// The first of What matters most on the Dock icon when it isn't Live
    /// speed (#938): Data used or Connections as read every 15 seconds, or
    /// ad blocking's state. Drawn only when it changed.
    private func drawDockFigure() {
        guard let view = dockSpeedView else { return }
        let shows = setting.dockShown
        guard shows != .live else { return }
        let figures = model.menuBarFigures
        let figure = DockFigure.make(shows, figure: shows.part.flatMap(figures.figure), ads: figures.adsState,
                                     place: figures.place)
        guard figure != view.figure || view.readout != nil else { return }
        view.readout = nil
        view.figure = figure
        NSApp.dockTile.display()
    }

    /// The menu bar NetworkMonitor shows while one of its windows is open, and
    /// only then.
    ///
    /// A regular app owns the menu bar, so it needs one; this is also what gives
    /// the window ⌘W, which did nothing without a menu to carry it (checked with
    /// a stand-in window: open after ⌘W without the menu, closed with it). Kept
    /// out of the popover's way: ⌘Q there quitting the app would be a new
    /// behaviour nobody asked for.
    private var mainMenu: NSMenu {
        if let builtMainMenu { return builtMainMenu }
        let menu = makeMainMenu()
        builtMainMenu = menu
        return menu
    }
    /// Built on first use, and again after the language changes.
    private var builtMainMenu: NSMenu?

    /// A language chosen while a window is open renames its menu bar at once;
    /// otherwise the next window to open builds it in the new language.
    private func observeLanguage() {
        languageObserver = NotificationCenter.default.publisher(for: Localization.didChange)
            .sink { [weak self] _ in
                guard let self else { return }
                let old = self.builtMainMenu
                self.builtMainMenu = nil
                if let old, NSApp.mainMenu === old { NSApp.mainMenu = self.mainMenu }
            }
    }

    /// ⌘F: the main window's section opens its search.
    @objc private func beginSearch() {
        guard mainController?.window.isKeyWindow == true else { return }
        main.beginSearch()
    }

    @objc private func toggleSidebar() { mainController?.toggleSidebar() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(beginSearch):
            return mainController?.window.isKeyWindow == true && mainController?.canSearch == true
        case #selector(toggleSidebar):
            guard let mainController, mainController.window.isKeyWindow else { return false }
            item.title = mainController.sidebarIsCollapsed ? L("Show Sidebar") : L("Hide Sidebar")
            return true
        default:
            return true
        }
    }

    private func makeMainMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("About NetworkMonitor"),
                        action: #selector(showAbout), keyEquivalent: "").target = self
        if model.updates.isAvailable {
            appMenu.addItem(withTitle: L("Check for Updates…"),
                            action: #selector(checkForUpdates), keyEquivalent: "").target = self
        }
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Settings…"),
                        action: #selector(showSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Hide NetworkMonitor"),
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: L("Hide Others"),
                        action: #selector(NSApplication.hideOtherApplications(_:)),
                        keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: L("Show All"),
                        action: #selector(NSApplication.unhideAllApplications(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Quit NetworkMonitor"),
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // Edit: the text fields' own commands, and Find (⌘F), which opens the
        // section's search in the toolbar (#436).
        let editMenu = NSMenu(title: L("Edit"))
        editMenu.addItem(withTitle: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("Find…"), action: #selector(beginSearch), keyEquivalent: "f").target = self

        // View: the sidebar, as every Mac window with one has it.
        let viewMenu = NSMenu(title: L("View"))
        let sidebar = viewMenu.addItem(withTitle: L("Hide Sidebar"), action: #selector(toggleSidebar),
                                       keyEquivalent: "s")
        sidebar.keyEquivalentModifierMask = [.command, .control]
        sidebar.target = self

        let windowMenu = NSMenu(title: L("Window"))
        windowMenu.addItem(withTitle: L("Close"),
                           action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: L("Minimize"),
                           action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: L("Live"),
                           action: #selector(showLive), keyEquivalent: "l").target = self
        windowMenu.addItem(withTitle: L("Usage History"),
                           action: #selector(showHistory), keyEquivalent: "y").target = self
        windowMenu.addItem(withTitle: L("Connections"),
                           action: #selector(showConnections), keyEquivalent: "k").target = self
        windowMenu.addItem(withTitle: L("Ads and Trackers"),
                           action: #selector(showAds), keyEquivalent: "b").target = self
        windowMenu.addItem(withTitle: L("Network"),
                           action: #selector(showNetwork), keyEquivalent: "").target = self

        let menuBar = NSMenu()
        for submenu in [appMenu, editMenu, viewMenu, windowMenu] {
            let item = NSMenuItem()
            item.submenu = submenu
            menuBar.addItem(item)
        }
        return menuBar
    }

    /// Centres a window, keeping its title bar clear of the menu bar.
    ///
    /// With "Automatically hide and show the menu bar" enabled, the menu bar draws
    /// *over* whatever is beneath it rather than shrinking the usable area, so a
    /// window whose title bar sits in the top 30 pt has its close button covered
    /// whenever the menu bar appears. The top edge is therefore clamped to exactly
    /// one menu bar height below the top of the screen.
    private func position(_ window: NSWindow) {
        // Sizing is the window's own job (the main window's `fitToScreen`),
        // done before this runs, so the frame centred here is already its own.
        guard let screen = window.screen ?? NSScreen.main else { return }

        var frame = window.frame
        frame.origin.x = screen.frame.midX - frame.width / 2

        // 30 pt on macOS 27, not the status item's 22 pt that this used to take,
        // which left the top 8 pt of the title bar under a revealed menu bar.
        let highestAllowedTop = screen.frame.maxY - menuBarHeight(on: screen)
        let centredTop = screen.frame.midY + frame.height / 2
        frame.origin.y = min(centredTop, highestAllowedTop) - frame.height
        // Never push the window off the bottom of the screen to satisfy the clamp.
        frame.origin.y = max(frame.origin.y, screen.visibleFrame.minY)

        window.setFrame(frame, display: false)
    }
}
