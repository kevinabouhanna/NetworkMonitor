import AppKit
import BrowserBridge
import Combine
import FilterProtocol
import FirewallPolicy
import HomeServer
import ServerDirectory
import Foundation
import SwiftUI
import os

/// Drives the menu bar title and the popover.
///
/// Runs two independent sampling loops on purpose:
///
/// - **Interface counters, every 0.5–2 s** depending on `PowerProfile`, and
///   every 5–15 s while nobody can see the menu bar. Feeds the live menu bar rate
///   and the authoritative day total. One `sysctl` call, negligible cost, and fast
///   enough to feel real-time.
/// - **nettop, every 1–10 s** depending on `PowerProfile`. Feeds per-app
///   attribution, and the LAN/internet split that keeps a mirrored screen out of
///   the totals. Runs continuously, for the whole life of the app: a fraction of a
///   core once its stdin stopped spinning (`NettopStream.spawn()`; measured per
///   profile in `PowerProfile`), so there is nothing left worth switching off. The gating that used to exist is what made per-app
///   totals disagree with the header.
///
/// Accumulation continues whether or not the popover is open; only the list
/// *rendering* is gated on visibility.
public final class MonitorViewModel: ObservableObject {

    /// Live rates for the menu bar, and the signal that they changed.
    ///
    /// Deliberately **not** `@Published`, and that is the whole point.
    /// `MenuBarPopoverView` observes this object and never draws a rate, but
    /// `@ObservedObject` invalidates on *any* `objectWillChange` — so publishing
    /// these re-measured the popover's view tree twice a second, while it was
    /// closed, for two numbers it does not display. `sizingOptions` keeps the
    /// hosting controller measured from launch, so being closed is no defence.
    ///
    /// The rendered-title guard below already spared an idle machine, because
    /// every tick formats to "0 B/s". It did nothing on an active connection —
    /// which is every connection this app is interesting on.
    ///
    /// Sending the subject *after* both assignments also settles a subtlety the
    /// `@Published` version had: those fire in `willSet`, so a synchronous
    /// subscriber read the previous rate and only saw the right one by way of a
    /// `RunLoop.main` hop it then could not remove.
    public private(set) var downBytesPerSecond: Double = 0
    public private(set) var upBytesPerSecond: Double = 0
    public let menuBarRateDidChange = PassthroughSubject<Void, Never>()

    // Published state
    @Published public private(set) var rows: [UsageRow] = []
    @Published public private(set) var systemRows: [UsageRow] = []
    @Published public private(set) var systemTotal: Int64 = 0
    @Published public private(set) var totalBytesIn: Int64 = 0
    @Published public private(set) var totalBytesOut: Int64 = 0
    @Published public private(set) var isExpensiveNetwork = false
    /// Which connection is in use, in words (#355).
    @Published public private(set) var connection = ConnectionStatus.make(
        network: .offline, verdict: .unmetered, name: nil)
    /// The network the Mac is on, by its identity (#200): for rules that
    /// apply to one network. Empty offline.
    @Published public private(set) var networkID = ""

    /// The network the Mac is on, named as Usage History names it, for
    /// "Block on …" (#200). Nil offline.
    public var currentNetwork: FirewallRules.CurrentNetwork? {
        let network = store.currentNetwork
        guard network.id != NetworkFingerprint.offline.id else { return nil }
        return FirewallRules.CurrentNetwork(id: network.id,
                                            name: store.displayLabel(for: network.id, defaultLabel: network.defaultLabel))
    }

    /// Ad blocking is off on the network the Mac is on (#253): its name.
    public var adsPausedHere: String? {
        guard !networkID.isEmpty else { return nil }
        return firewall.listsPausedNetworks[networkID]
    }

    /// Combined day total. The popover shows one number rather than a
    /// per-direction split; live rates are already in the menu bar.
    public var totalBytes: Int64 { totalBytesIn + totalBytesOut }
    @Published public private(set) var dayStart: Date = Date()
    /// Start of the window `totalBytes` covers. Not the same as `dayStart` since
    /// the counter also restarts when the machine joins a different network.
    @Published public private(set) var countingSince: Date = Date()
    @Published public var systemExpanded = false
    /// Ids of app rows whose child breakdown is open. Empty on every popover
    /// open: the breakdown is an answer to "what is inside this app", which is a
    /// question the user asks, not one the list should pre-empt.
    @Published public var expandedApps: Set<String> = []

    /// Which features are on (#1045). `setFeature` switches them.
    public let features: FeatureSwitches
    private var featuresApplied: AnyCancellable?
    private var filterNeed: AnyCancellable?

    public let store: UsageStore
    /// Hotspot metering. Owned here because it has to react to exactly the same
    /// network changes the totals do, and this is where those arrive.
    public let metering: MeteringController
    /// The on-demand speed test. Owned here for the same reason as `metering`:
    /// it has to hear about network changes, and it borrows the nettop samples to
    /// notice other apps competing with it.
    public let speedTest: SpeedTestController
    /// The content filter (#128): off until turned on in the welcome window or
    /// Connections' settings (#134).
    public let filter = FilterController()
    private var filterNames: AnyCancellable?
    /// What the filter blocks or always allows (#114), made in Connections.
    public let firewall = FirewallRules()
    /// The home's own blocker, for Devices (#1062).
    public let homeServer = HomeServerController(look: HelperService.lookAround)
    /// The monthly refresh of the country and owner data (#121).
    public let geoData = GeoDataUpdater()
    /// The ad, tracker and malware lists (#176), and what they blocked today.
    public let blocklists = BlocklistUpdater()
    public let listBlocks = ListBlockCount()
    /// The Data Today widget's figures (#108), kept while a widget is out.
    public private(set) lazy var dataToday = DataTodayFeed(
        // Not while Usage History is off (#1045): nothing new to say.
        history: { [weak self] in self?.features.isOn(.history) == true ? self?.store.history : nil },
        blocked: { [weak self] in
            guard let self, self.features.isOn(.ads), !self.firewall.lists.isEmpty else { return nil }
            self.listBlocks.add(0)
            return Int64(self.listBlocks.today)
        },
        icon: { [weak self] row in self?.icon(for: row) ?? NSImage() })
    /// Lists downloaded on this Mac (#254).
    public let listLibrary = ListLibrary()
    /// Encrypted lookups (#291).
    public let lookups = EncryptedLookups()
    /// Enhanced ad blocking's proxy (#702), configured while its switch is on.
    public let enhancedProxy = EnhancedBlockingProxy()
    /// Enhanced ad blocking's switch and the approval of its root (#685).
    public private(set) lazy var enhanced = EnhancedBlockingController(
        firewall: firewall, configureProxy: { [weak self] in
            self?.enhancedProxy.apply(isOn: true, isPaused: self?.features.isOn(.ads) == false)
        })
    /// Each decision the filter reported, for the Ads window's log (#252).
    public let adsLog = AdsLog()
    /// NetworkMonitor's browser extension (#298): your rules and the pause
    /// sent to it, and what it blocked, for the log and the counts.
    public private(set) lazy var browserExtension = BrowserExtensionBridge(firewall: firewall, isPaused: { [weak self] in
        guard let self else { return false }
        return !self.features.isOn(.ads) || self.firewall.listsState(on: self.currentNetwork) != .blocking
    })
    private var browserExtensionNetwork: AnyCancellable?
    #if DEBUG
    /// For DesignShots' pictures (#437): the connection the popover names,
    /// without a network watcher. Debug builds only.
    public func showConnectionForPictures(_ status: ConnectionStatus) { connection = status }
    #endif

    /// Which of the popover's views is shown (#436, #802). Not `@State`;
    /// see `SettingsPaneState`.
    @Published public var popoverSection: PopoverSection = .live
    /// Which of the popover's views show, and the buttons' order, from
    /// Settings (#802).
    public private(set) lazy var popoverLayout = PopoverLayout(defaults: .standard, features: features)
    /// The popover's Live line and view (#802): the menu bar's rates kept for
    /// 15 minutes, and the apps moving data now.
    public private(set) lazy var live = LiveSpeed(defaults: .standard)
    /// This Mac's address and, once allowed, the internet address, for the
    /// popover's Network view (#803). Never asked for on a hotspot, a metered
    /// connection or in Low Data Mode, as the country data isn't fetched there.
    private var addressVerdict: AnyCancellable?
    public private(set) lazy var addresses = InternetAddress(
        sources: .live(mayAsk: { [weak self] in
            guard let self else { return false }
            let network = self.store.currentNetwork
            return self.features.isOn(.network)
                && network.id != NetworkFingerprint.offline.id && !network.isConstrained
                && !self.metering.verdict.isMetered
        }),
        defaults: .standard)
    /// The popover's numbers, for the period and groupings last chosen
    /// there (#436, #449).
    public private(set) lazy var glance = TodayGlance(history: { [weak self] in self?.store.history },
                                                      defaults: .standard)
    /// Today at a glance, for the line heading Connections' settings.
    public private(set) lazy var todayGlance = TodayGlance(history: { [weak self] in self?.store.history })
    /// Updating NetworkMonitor itself (#132).
    public let updates = UpdateController()
    private var firewallPolicy: AnyCancellable?
    /// The menu bar drawn again when Block Everything turns on or off.
    private var blockEverythingRedraw: AnyCancellable?
    private var filterDownloads: AnyCancellable?
    private var pendingFilterDownloads: [FilterDownload] = []
    private var enhancedProxyState: AnyCancellable?
    /// The menu bar's row order and colours, and the speed test's colours (#45).
    public let menuBarColors: MenuBarColors
    /// Wi-Fi names, and the Location permission they need (#85).
    public let wifiNames: WiFiNames

    private let identityResolver = AppIdentityResolver()
    private let nettop: NettopStream
    /// Traffic of your own network that nettop can't place (#753). On its own
    /// queue, in order: the helper is asked over XPC.
    private let udpUsageQueue = DispatchQueue(label: "com.networkmonitor.udp-usage")  // untranslated: queue label
    private var udpCredit = UDPUsageCredit()
    /// On the main thread, in `recordNettopSample` (#855).
    private var unlistedTraffic = UnlistedTraffic()
    /// What the helper wasn't there for, in this total (#848). On
    /// `udpUsageQueue`, with the total it's added to.
    private var uncounted = UncountedOwnNetwork()
    private var uncountedTotal: UncountedOwnNetwork.Total
    private var noticeShown: HelperOffer?
    /// The helper's status as the notice last read it (#899). On
    /// `udpUsageQueue`.
    private var noticeStatus = HelperNoticeStatus()
    /// The helper's state in the app, which reads the notice's status again
    /// when it changes (#899).
    private var helperStateChanges: AnyCancellable?
    /// On the main thread: the notice shown as previewed, whatever the
    /// samples say.
    private var noticePreviewed = false
    /// The total the header shows, as last told to `udpUsageQueue`.
    private var headerTotal: UncountedOwnNetwork.Total
    private let sampleNetwork = SampleNetwork()
    /// Traffic through a proxy or a VPN, credited to the apps behind it (#356).
    private let tunnelCredit: TunnelCreditor
    private let pathWatcher = NetworkIdentityWatcher()

    private var deltaTracker = InterfaceDeltaTracker()
    /// The virtual machines' `vmenet` interfaces, for their row (#856).
    private var virtualMachineTracker = InterfaceDeltaTracker()
    /// The live speeds from each reading, on `sampleQueue`: smoothed with
    /// Auto, the average since the reading before with a number of seconds
    /// (#808).
    private var rates = LiveRates()

    private var sampleTimer: DispatchSourceTimer?
    private var lastSampleTime = MonotonicClock.now()
    private let sampleQueue = DispatchQueue(label: "com.networkmonitor.sampler")  // untranslated: queue label

    /// Interval for the interface sampler, from the profile, whether anyone can
    /// see the menu bar, and **Refresh speeds every** (#808).
    private var sampleInterval: TimeInterval = 0.5

    /// **Refresh speeds every** (#808), as last applied, on the main queue.
    public let speedRefresh: SpeedRefreshSetting
    private var refresh: SpeedRefresh = .auto
    private var refreshObserver: AnyCancellable?

    /// The reasons nobody can see the menu bar, each set and cleared by its own
    /// pair of notifications.
    private var displayAsleep = false
    private var screenLocked = false
    private var sessionInactive = false
    /// Nobody can see the menu bar, so the readout is not drawn and the counters
    /// are read only as often as the totals need. See `setAttention(_:)`.
    private var unattended: Bool { displayAsleep || screenLocked || sessionInactive }

    /// Popover visibility. Gates list rebuilds so a closed popover costs nothing
    /// beyond accumulation.
    private var popoverIsOpen: Bool { popoverShown || popoverPreviewShown }
    private var popoverShown = false
    /// The menu bar's popover is open, not only the picture's in Settings.
    public var isPopoverShownFromMenuBar: Bool { popoverShown }
    /// The popover in Settings › Appearance's picture (#946): the app's own,
    /// live, so its figures are kept current as the real one's are.
    private var popoverPreviewShown = false

    /// pids seen in the latest nettop sample, for pid-reuse cache eviction.
    private var lastSeenPIDs: Set<Int32> = []

    /// Per-app rate tracking for the "active now" indicator.
    private var lastActivity: [String: Date] = [:]

    private var saveCounter = 0

    /// Set by `uninstall()`, so quitting does not write the usage file back into
    /// the folder that was just deleted.
    private var uninstalled = false

    /// Last menu bar title actually published, used to suppress no-op updates.
    private var renderedTitle = ""

    /// Why per-app figures have stopped, when `nettop` can't be started; nil while
    /// it runs. The total never depends on it, so the popover says the list is
    /// paused rather than letting it go quiet (#27). Cleared by the next sample.
    @Published public private(set) var perAppFailure: String?
    /// The proxy or VPN whose traffic is being credited to the apps behind it,
    /// by name, for Network to say so (#356); nil when there's none.
    @Published public private(set) var tunnelCarrierName: String?
    /// The popover's notice that the total may include your own network
    /// (#848): `.allow` or `.waitingForApproval` while enough UDP traffic with
    /// no known peer went uncounted for want of the helper; nil otherwise.
    /// Published only when it changes.
    @Published public private(set) var helperNotice: HelperOffer?
    /// The addresses of the servers moving data in each nettop sample, for the
    /// Connections map's Live view. Sent whether or not anyone listens, which
    /// costs nothing when nobody does.
    public let serverActivity = PassthroughSubject<Set<String>, Never>()

    /// Sampling rates, chosen from the power source and Low Power Mode. Published so
    /// Settings can say which one is in force; there is nothing for the user to set.
    @Published public private(set) var profile: PowerProfile = .performance
    private var powerToken: Any?

    /// Download, upload or both: one choice for Usage History and Connections (#955).
    public let direction = DirectionChoice()
    /// Devices that reached this Mac for the first time (#955).
    public let incoming: IncomingWatch
    /// The data limit of the network in use (#1012).
    public let limits: DataLimitWatch
    private let ownNetwork = OwnNetwork()

    public init(store: UsageStore = UsageStore(history: UsageHistory()),
                metering: MeteringController? = nil,
                speedTest: SpeedTestController = SpeedTestController(),
                menuBarColors: MenuBarColors = MenuBarColors(),
                wifiNames: WiFiNames = WiFiNames(),
                nettop: NettopStream? = nil,
                tunnelCredit: TunnelCreditor? = nil,
                speedRefresh: SpeedRefreshSetting = .shared,
                features: FeatureSwitches = .shared) {
        self.store = store
        self.features = features
        self.incoming = IncomingWatch(history: store.history)
        self.limits = DataLimitWatch(store: store)
        self.metering = metering ?? MeteringController(store: store)
        self.speedTest = speedTest
        self.menuBarColors = menuBarColors
        self.wifiNames = wifiNames
        self.dayStart = store.dayStart
        self.countingSince = store.countingSince
        let total = UncountedOwnNetwork.Total(network: store.currentNetwork.id, countingSince: store.countingSince)
        self.uncountedTotal = total
        self.headerTotal = total
        let profile = PowerProfile.current()
        self.profile = profile
        self.speedRefresh = speedRefresh
        self.refresh = speedRefresh.refresh
        self.rates = LiveRates(averaging: speedRefresh.refresh.seconds != nil)
        self.sampleInterval = profile.interfaceInterval(unattended: false, refresh: speedRefresh.refresh)
        self.nettop = nettop ?? NettopStream(sampleInterval: profile.nettopSampleInterval)
        self.tunnelCredit = tunnelCredit
            ?? TunnelCreditor(stream: NettopStream(sampleInterval: profile.nettopSampleInterval, interfaces: .all))
        applyFeatures(off: features.off)
        featuresApplied = features.$off.dropFirst().sink { [weak self] off in self?.applyFeatures(off: off) }
    }

    // MARK: Features (#1045)

    /// Switches a feature on or off. Off stops what it does and keeps what it
    /// has; on brings it back as it was.
    ///
    /// - Parameter asks: whether macOS may be asked now to allow what it
    ///   needs. Setup asks on a step of its own.
    public func setFeature(_ feature: Feature, _ on: Bool, asks: Bool = true) {
        guard features.isOn(feature) != on else { return }
        if feature == .ads, on {
            // Left out by setup, never by the person: switching the feature
            // on is asking for it. Otherwise its blocking is as they left it.
            if features.adsAwaitChoice, firewall.lists.isEmpty { firewall.setAdBlocking(true, network: currentNetwork) }
            features.adsAwaitChoice = false
        }
        features.set(feature, on)
        FilterController.log.notice("feature \(feature.rawValue, privacy: .public) \(on ? "on" : "off", privacy: .public)")
        if asks, on, feature == .ads, !firewall.lists.isEmpty, filter.state.canTurnOn { filter.turnOn() }
    }

    /// Before setup opens for the first time: everything picked but Ads and
    /// Trackers, unless it's blocking already (#1045).
    public func prepareForSetup() {
        guard !features.wasChosen, firewall.lists.isEmpty else { return }
        features.adsAwaitChoice = true
        features.set(.ads, false)
    }

    /// Whether ad blocking's lists are kept current: only while it blocks.
    var wantsLists: Bool { features.isOn(.ads) && !firewall.lists.isEmpty }

    /// Block Everything, while Connections, whose rule it is, is on.
    public var isBlockingEverything: Bool { features.isOn(.connections) && firewall.blocksEverything }

    /// What each feature that's off stops. From what's sent, as `@Published`
    /// sends before the property changes.
    private func applyFeatures(off: Set<Feature>) {
        func isOn(_ feature: Feature) -> Bool { !off.contains(feature) }
        store.recordsUsage = isOn(.history)
        store.history?.records = UsageHistory.Records(usage: isOn(.history), servers: isOn(.connections),
                                                      ads: isOn(.ads))
        if metering.isFeatureOn != isOn(.network) { metering.isFeatureOn = isOn(.network) }
        limits.isAllowed = isOn(.network) && isOn(.history)
        homeServer.setOn(isOn(.devices))
        if !isOn(.connections) { incoming.dismiss() }
        // What's drawn or sent from the property, once it has changed.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.menuBarRateDidChange.send()
            if self.hasStarted {
                self.browserExtension.broadcast()
                self.addresses.networkDidChange(network: self.store.currentNetwork.id)
                self.addresses.verdictDidChange()
            }
        }
    }
    private var hasStarted = false

    // MARK: Lifecycle

    public func start() {
        hasStarted = true
        // Before the first network is adopted, so the first session written
        // already carries a verdict, and the retention is in force before the
        // first write prunes anything.
        store.history?.isMetered = { [weak self] in self?.metering.verdict.isMetered ?? false }
        store.history?.retention = UserDefaults.standard
            .string(forKey: HistoryViewModel.retentionKey)
            .flatMap(HistoryRetention.init(rawValue:)) ?? .forever

        pathWatcher.onChange = { [weak self] fingerprint in
            self?.handleNetworkChange(fingerprint)
        }
        // Read on the watcher's queue, so it takes the component, not `self`.
        pathWatcher.wifiName = { [wifiNames] interface in wifiNames.name(onInterface: interface) }
        pathWatcher.onStandbyChange = { [weak self] candidates in
            self?.metering.standbyCandidatesDidChange(candidates)
        }
        wifiNames.onChange = { [weak self] in self?.pathWatcher.refresh() }
        pathWatcher.start()
        wifiNames.start()
        // Adopt whatever the watcher already knows so the first tick has a bucket.
        store.setCurrentNetwork(pathWatcher.fingerprint)
        sampleNetwork.moved(to: pathWatcher.fingerprint)
        refreshHeader()

        // After the store has a current network, so the first evaluation judges
        // the connection actually in use rather than `.offline`. `start()`
        // replays any journal left by the previous run before deciding.
        metering.start()
        limits.networkDidChange()
        // After the verdict, which says whether this network may be asked.
        addresses.networkDidChange(network: store.currentNetwork.id)
        // Allow Helper, or the switch in System Settings while the app
        // watched for it, can clear the notice or change it (#899).
        helperStateChanges = metering.$helperState.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.rereadHelperNotice() }
        addressVerdict = metering.$verdict.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] verdict in
                self?.addresses.verdictDidChange()
                // A daily update check skipped on a hotspot goes ahead off it (#810).
                self?.updates.meteringDidChange(isMetered: verdict.isMetered)
            }

        // What the filter saw names the servers nettop only gives addresses for,
        // and what it blocked is counted beside them (#114).
        if let history = store.history {
            let now = Date()
            let midnight = Calendar.current.startOfDay(for: now)
            listBlocks.seed(Int(history.listBlockCount(from: midnight, to: now.addingTimeInterval(3600))), now: now)
        }
        filterNames = filter.flows.sink { [weak self] flows in
            guard let self else { return }
            // The log and the count are Ads and Trackers'; the history keeps
            // only what's on (`UsageHistory.records`).
            if self.features.isOn(.ads) {
                self.listBlocks.add(flows.filter { BlockReason.list(inReport: $0.blockedBy) != nil }.count)
                self.log(flows)
            }
            guard let history = self.store.history else { return }
            history.recordServerNames(flows.compactMap { flow in
                guard let name = flow.serverName, let identity = self.identity(of: flow) else { return nil }
                return UsageHistory.NameSighting(identity: identity, address: FirewallPolicy.serverAddress(flow.address),
                                                 name: name, blocked: flow.blockedBy != nil)
            })
            // What each list blocked, for the Ads window (#250).
            history.recordListBlocks(flows.compactMap { flow in
                guard let list = BlockReason.list(inReport: flow.blockedBy),
                      let name = flow.serverName, let key = flow.appKey else { return nil }
                return (AppIdentityResolver.identity(forKey: key), name, list)
            })
            history.recordBlocked(flows.compactMap { flow in
                guard flow.blockedBy != nil, let key = flow.appKey else { return nil }
                return (AppIdentityResolver.identity(forKey: key), FirewallPolicy.serverAddress(flow.address))
            })
        }
        filterDownloads = filter.downloads.sink { [weak self] batch in
            guard let self else { return }
            let online = self.store.currentNetwork.kind != .offline
            let remaining = 4_096 - self.pendingFilterDownloads.count
            if UserDefaults.standard.bool(forKey: "flowBytesProbe") {
                FilterController.log.notice("download-history queue count=\(batch.count, privacy: .public) online=\(online, privacy: .public) capacity=\(remaining, privacy: .public)")
            }
            guard online else { return }
            self.pendingFilterDownloads.append(contentsOf: batch.prefix(remaining))
        }
        // The filter only while something that's on needs it (#1045).
        filterNeed = Publishers.CombineLatest4(features.$off, metering.$isEnabled, lookups.$state, lookups.$hasResolved)
            .sink { [weak self] off, saves, state, resolved in
                let need = FeatureSwitches.filterNeed(off: off, savesData: saves,
                                                      encryptsLookups: resolved ? EncryptedLookups.isOn(state) : nil)
                self?.filter.setNeeded(need.needed, isKnown: need.isKnown, off: off)
            }
        filter.resume()
        lookups.resume()
        browserExtension.onBlocked = { [weak self] items, browser in self?.recordBrowserBlocks(items, browser: browser) }
        browserExtension.start()
        // Ad blocking may be off on the new network (#253).
        browserExtensionNetwork = $networkID.removeDuplicates().dropFirst()
            .sink { [weak self] _ in DispatchQueue.main.async { self?.browserExtension.broadcast() } }
        // Enhanced ad blocking's proxy, configured while its switch is on
        // (#685), and again after the filter is replaced by an update (#702).
        enhancedProxyState = firewall.$enhancedBlocking
            .map { $0.isOn || EnhancedBlockingProxy.isOnForTesting }
            .combineLatest(features.$off.map { $0.contains(.ads) })
            .removeDuplicates { $0 == $1 }
            .sink { [weak self] isOn, isPaused in self?.enhancedProxy.apply(isOn: isOn, isPaused: isPaused) }
        // Apps that refuse its certificate are kept, left alone for good.
        filter.onAppsLeftAlone = { [weak self] apps in
            guard let self, !apps.isSubset(of: self.firewall.enhancedBlocking.pinnedApps) else { return }
            self.firewall.enhancedBlocking.pinnedApps.formUnion(apps)
        }
        filter.onReplaced = { [weak self] in
            guard let self else { return }
            self.enhancedProxy.apply(isOn: self.firewall.enhancedBlocking.isOn || EnhancedBlockingProxy.isOnForTesting,
                                     isPaused: !self.features.isOn(.ads))
        }
        // The rules, whether this is a hotspot for the ones that say "on
        // hotspots", and whether Hotspot mode pauses updates here (#98). The
        // values come from the publishers: they fire before the properties
        // change.
        firewallPolicy = Publishers.CombineLatest4(
            Publishers.CombineLatest4(Publishers.CombineLatest4(firewall.$rules, firewall.$lists,
                                                                firewall.$blocksEverything,
                                                                firewall.$listsPausedUntil),
                                      Publishers.CombineLatest4(firewall.$mode, $networkID,
                                                                firewall.$adRules,
                                                                firewall.$listsPausedNetworks),
                                      $isExpensiveNetwork, metering.$isEnabled),
            listLibrary.$ready, lookups.$resolverID, firewall.$enhancedBlocking)
            .combineLatest(features.$off)
            .sink { [weak self] inputs, off in
                let (state, downloaded, resolver, enhanced) = inputs
                let (rulesAndLists, modeAndNetwork, onHotspot, pausing) = state
                let (mode, network, adRules, pausedNetworks) = modeAndNetwork
                let blocksAds = !off.contains(.ads)
                // None while ad blocking is paused (#251), and on a network
                // where it's off (#253).
                let lists = FirewallRules.activeLists(rulesAndLists.1, pausedUntil: rulesAndLists.3,
                                                      network: network, pausedNetworks: Set(pausedNetworks.keys))
                let policy = FirewallPolicy(mode: mode, rules: rulesAndLists.0, onHotspot: onHotspot,
                                                  pausesUpdates: pausing && onHotspot, lists: lists,
                                                  blocksEverything: rulesAndLists.2,
                                                  network: network.isEmpty ? nil : network, adRules: adRules,
                                                  // Only alongside a shipped list (#254).
                                                  downloadedLists: lists.isEmpty ? [] : downloaded,
                                                  threatLists: Set(downloaded.filter(ListCatalogue.isThreat)),
                                                  lookupResolver: resolver,
                                                  enhancedBlocking: FirewallRules.enhancedPolicy(
                                                    enhanced, adRules: adRules,
                                                    onForTesting: EnhancedBlockingProxy.isOnForTesting),
                                                  // By hand only, for #754 (#786).
                                                  measuresFlowBytes: UserDefaults.standard.bool(forKey: "flowBytesProbe"))
                self?.filter.apply(policy.without(off))
                // Switched on with stale lists: fetch newer ones soon.
                if blocksAds, !rulesAndLists.1.isEmpty {
                    self?.blocklists.checkSoon()
                    self?.listLibrary.checkIfDue()
                }
            }

        // Never on a hotspot, a metered connection or in Low Data Mode, as the
        // app judges them, and never offline (#121).
        let mayDownload = { [weak self] () -> Bool in
            guard let self else { return false }
            let network = self.store.currentNetwork
            return network.id != NetworkFingerprint.offline.id && !network.isConstrained
                && !self.metering.verdict.isMetered
        }
        // Named by Connections, and by Network for the internet address:
        // with both off, nothing is fetched for them (#1045).
        geoData.mayDownload = { [weak self] in
            guard let self, self.features.isOn(.connections) || self.features.isOn(.network) else { return false }
            return mayDownload()
        }
        geoData.onUpdate = { [weak self] directory, month in
            self?.filter.applyGeoData(at: directory, month: month)
            PlaceTables.shared.invalidate()
        }
        if let month = GeoData.month(in: GeoDataUpdater.downloadedDirectory), month == geoData.month {
            filter.applyGeoData(at: GeoDataUpdater.downloadedDirectory, month: month)
        }
        geoData.start()

        // The lists (#176): the newest copy to the filter now, and newer ones
        // as they come. Fetched only while they're switched on, and like the
        // country data, never on a hotspot.
        blocklists.isWanted = { [weak self] in self?.wantsLists ?? false }
        blocklists.mayDownload = mayDownload
        blocklists.onUpdate = { [weak self] directory, version in self?.filter.applyBlocklists(at: directory, version: version) }
        if let newest = BlocklistUpdater.newest() {
            filter.applyBlocklists(at: newest.directory, version: newest.lists.version)
        }
        blocklists.start()
        // Lists downloaded on the Mac (#254), on the same terms.
        listLibrary.isWanted = blocklists.isWanted
        listLibrary.mayDownload = mayDownload
        listLibrary.onChange = { [weak self] file, version in self?.filter.applyDownloadedLists(at: file, version: version) }
        if let bundle = listLibrary.currentBundle { filter.applyDownloadedLists(at: bundle, version: "kept") }
        listLibrary.start()
        updates.isMetered = { [weak self] in self?.metering.verdict.isMetered ?? false }
        updates.start()

        // Asked at the moment of each run, so a hotspot joined after launch is
        // caught. The menu bar hook routes through the same signal the live rate
        // uses, so `AppDelegate` has one thing to observe.
        speedTest.isMetered = { [weak self] in self?.metering.verdict.isMetered ?? false }
        // Off the main thread: it lists the temporary directory.
        DispatchQueue.global(qos: .utility).async { SpeedTestRunner.removeLeftoverFolders() }
        speedTest.menuBarDidChange = { [weak self] in self?.menuBarRateDidChange.send() }
        menuBarColors.didChange = { [weak self] in self?.menuBarRateDidChange.send() }
        // Red at once when Block Everything turns on (#198), and back when
        // it's off, not with the next figure: with everything blocked the
        // figures can stay at zero, and the icon has none (#904). After the
        // change: `@Published` sends before it.
        blockEverythingRedraw = firewall.$blocksEverything.dropFirst().removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.menuBarRateDidChange.send() }

        nettop.onSample = { [weak self] sample in
            self?.handleNettopSample(sample)
        }
        tunnelCredit.onActiveCarrierChange = { [weak self] pid in
            guard let self else { return }
            self.tunnelCarrierName = pid.map { self.identityResolver.identity(pid: $0, fallbackName: "").displayName }
        }
        nettop.onFailure = { [weak self] message in
            // After the samples before it, which clear what it says.
            self?.udpUsageQueue.async {
                self?.udpCredit.reset()
                DispatchQueue.main.async {
                    guard let self, self.perAppFailure != message else { return }
                    self.perAppFailure = message
                }
            }
        }
        nettop.start()
        powerToken = PowerSource.observe { [weak self] in
            self?.applyProfile()
        }

        // Takes effect at once (#808). `@Published` sends before the value
        // changes, so the new one is taken from what's sent.
        // A moment after the slider stops: dragging it passes a position at
        // a time, and restarting the timer for each kept pushing the next
        // reading back.
        refreshObserver = speedRefresh.$refresh.dropFirst()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .removeDuplicates()
            .sink { [weak self] refresh in self?.applyRefresh(refresh) }

        startSampleTimer()
        observeSystemNotifications()
    }

    /// A new **Refresh speeds every** (#808): the sampler moves to its interval,
    /// and the next figure is the average since the reading before, or smoothed
    /// again with Auto. Nothing is drawn until then, so the readout shows what
    /// it had for at most one interval.
    private func applyRefresh(_ next: SpeedRefresh) {
        guard next != refresh else { return }
        refresh = next
        // The old timer goes first: a tick of it after the switch would show
        // a fraction of a second's rate, unsmoothed.
        setSampleInterval(profile.interfaceInterval(unattended: unattended, refresh: next))
        let averages = next.seconds != nil
        sampleQueue.async { [weak self] in self?.rates.averaging = averages }
    }

    /// Re-reads the power source and Low Power Mode and applies the resulting
    /// sampling rates.
    ///
    /// Called on power transitions, when Low Power Mode changes, and when the menu
    /// bar stops or starts being seen. Idempotent: the timer is only rebuilt when
    /// its interval actually changes, and `nettop` is only restarted when its
    /// interval does.
    private func applyProfile() {
        let next = PowerProfile.current()
        if profile.nettopSampleInterval != next.nettopSampleInterval {
            // nettop starts again, and drops what it had counted.
            udpUsageQueue.async { [weak self] in self?.udpCredit.reset() }
        }
        if profile != next { profile = next }
        setSampleInterval(next.interfaceInterval(unattended: unattended, refresh: refresh))
        nettop.setSampleInterval(next.nettopSampleInterval)
        tunnelCredit.setSampleInterval(next.nettopSampleInterval)
    }

    /// Applies a change to whether anyone can see the menu bar.
    ///
    /// Going unattended relaxes the sampler, and `sampleInterfaces()` stops
    /// drawing the readout. Coming back catches the readout up at once: it still
    /// shows whatever it drew last, which may be hours old.
    private func setAttention(_ change: (MonitorViewModel) -> Void) {
        let wasUnattended = unattended
        change(self)
        guard unattended != wasUnattended else { return }
        applyProfile()
        if !unattended {
            renderedTitle = ""
            sampleQueue.async { [weak self] in self?.sampleInterfaces() }
        }
    }

    public func stop() {
        sampleTimer?.cancel()
        sampleTimer = nil
        powerToken = nil
        // Or moving the slider after an uninstall would start the sampler again.
        refreshObserver = nil
        nettop.stop()
        tunnelCredit.stop()
        speedTest.stop()
        limits.stop()
        pathWatcher.stop()
        // Suppression is deliberately *not* lifted on quit. Quitting the app is
        // not the same as saying "resume updating" — the user may be quitting to
        // save battery mid-hotspot — and the journal is what makes leaving it in
        // place safe: the next launch replays it, and `uninstall.sh` reverts it.
        // Low Data Mode is the exception, released inside `metering.stop()`;
        // see there for why.
        metering.stop()
        // After an uninstall the folder this writes into has just been deleted,
        // and saving would put it back.
        if !uninstalled { store.save() }
    }

    private func startSampleTimer() {
        sampleTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: sampleQueue)
        // Generous leeway lets the kernel coalesce our wakeups with others,
        // which matters for a process that ticks all day on battery.
        timer.schedule(deadline: .now() + sampleInterval,
                       repeating: sampleInterval,
                       leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.sampleInterfaces() }
        timer.resume()
        sampleTimer = timer
    }

    private func observeSystemNotifications() {
        let center = NSWorkspace.shared.notificationCenter

        // Timers do not fire during sleep and counters may have been reset by a
        // link cycle, so re-baseline and check for a missed midnight on wake.
        center.addObserver(forName: NSWorkspace.didWakeNotification,
                           object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.sampleQueue.async {
                self.deltaTracker.reset()
                self.virtualMachineTracker.reset()
                self.rates.reset()
                self.lastSampleTime = MonotonicClock.now()
            }
            self.store.rolloverIfNeeded()
            self.refreshHeader()
        }

        center.addObserver(forName: NSWorkspace.willSleepNotification,
                           object: nil, queue: .main) { [weak self] _ in
            self?.store.save()
        }

        // Nobody seeing the menu bar relaxes the interface sampler but never
        // `nettop`: see `PowerProfile.nettopSampleInterval` for why only the free
        // one moves.
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification,
                           object: nil, queue: .main) { [weak self] _ in
            self?.setAttention { $0.displayAsleep = true }
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                           object: nil, queue: .main) { [weak self] _ in
            self?.setAttention { $0.displayAsleep = false }
        }
        // A locked screen can stay lit, with no menu bar on it.
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"),
                                object: nil, queue: .main) { [weak self] _ in
            self?.setAttention { $0.screenLocked = true }
        }
        distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"),
                                object: nil, queue: .main) { [weak self] _ in
            self?.setAttention { $0.screenLocked = false }
        }
        // Fast user switching: another user's session is in front.
        center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
            self?.setAttention { $0.sessionInactive = true }
        }
        center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
            self?.setAttention { $0.sessionInactive = false }
        }

        // Low Power Mode picks the `saver` profile, plugged in or not. Posted on
        // whichever thread noticed, hence the main queue.
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.applyProfile()
        }
    }

    private func setSampleInterval(_ interval: TimeInterval) {
        guard sampleInterval != interval else { return }
        sampleInterval = interval
        startSampleTimer()
    }

    // MARK: Interface sampling

    private func sampleInterfaces() {
        let reading = InterfaceCounters.readAll()
        let snapshots = reading.counted
        let now = MonotonicClock.now()
        let elapsed = now - lastSampleTime
        lastSampleTime = now

        let delta = deltaTracker.accept(snapshots)
        // With no VM running there's no `vmenet`: forgotten, so the next VM's
        // interface, which may have the same name, starts from its own count.
        if reading.virtualMachines.isEmpty, !snapshots.isEmpty { virtualMachineTracker.reset() }
        let virtualMachines = VirtualMachines.internet(
            virtualMachines: virtualMachineTracker.accept(reading.virtualMachines), counted: delta)
        // Smoothed with Auto, as always. With a number of seconds (#808), the
        // average since the reading before: the sampler runs at that interval,
        // so it's the average over it, a burst between included.
        let (down, up) = rates.update(bytesIn: delta.bytesIn, bytesOut: delta.bytesOut, elapsed: elapsed)

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }

            // Notify only when the title actually changes. What this now saves is
            // the menu bar redraw itself — rendering the `NSImage` and handing the
            // new one to the status item, which costs an IPC round trip to
            // WindowServer per change. The popover no longer enters into it: see
            // `downBytesPerSecond` for why those are not `@Published`.
            //
            // The rendered title is the honest key. Two different rates that format
            // to the same two lines produce a byte-identical image, so comparing
            // strings rather than Doubles is what makes the guard bite at all.
            // The unit is part of the key: switching it in Settings must redraw
            // even when the rates themselves have not moved.
            //
            // Nothing is drawn while nobody can see the menu bar: that drawing is
            // most of what the app costs. `setAttention` redraws on the way back.
            let rendered = MenuBarTitle.string(down: down, up: up, unit: self.speedTest.unit)
            if !self.unattended, rendered != self.renderedTitle {
                self.renderedTitle = rendered
                self.downBytesPerSecond = down
                self.upBytesPerSecond = up
                self.menuBarRateDidChange.send()
            }

            self.store.recordInterface(bytesIn: delta.bytesIn, bytesOut: delta.bytesOut)
            self.store.recordVirtualMachines(virtualMachines)
            if virtualMachines.bytesIn > 0 || virtualMachines.bytesOut > 0 {
                self.lastActivity[VirtualMachines.key] = Date()
            }
            // Kept whether or not anyone is looking, so the graph is whole when
            // the popover opens; drawn only while it is (#802).
            self.live.record(down: down, up: up, at: now)

            // Accumulation never stops; only the *publishing* of it waits for
            // someone to be looking. `setPopoverOpen` calls `refreshHeader()`, so
            // the figures are current the instant the popover appears.
            if self.popoverIsOpen || self.networkIsShownInWindow { self.publishTotals() }

            // Persist roughly every 15 s of ticks rather than on every sample.
            self.saveCounter += 1
            if self.saveCounter >= Int(15 / max(self.sampleInterval, 0.1)) {
                self.saveCounter = 0
                if !self.uninstalled {
                    self.store.save()
                    self.dataToday.tick()
                }
            }
        }
    }

    /// The filter's decisions, for the Ads window's log (#252). Lookups name
    /// a resolver, not a site, so they're left out.
    private func log(_ flows: [FlowReport]) {
        let lists = blocklists.lists
        adsLog.append(flows.compactMap { flow in
            guard !FlowReport.lookupPorts.contains(flow.port) else { return nil }
            let identity = identity(of: flow)
            let name = flow.serverName
            let listed = (name.flatMap { lists?.topics(listing: $0) }?.sorted().map(\.rawValue) ?? [])
                + (name.map(self.listLibrary.listed) ?? [])
            return (flow.time, identity?.key, identity?.displayName ?? L("Process %@", String(flow.pid)), identity?.bundlePath,
                    FirewallPolicy.serverAddress(flow.address), flow.port, name, flow.blockedBy, listed)
        })
    }

    /// What the browser extension blocked inside pages (#298), as the filter's
    /// blocks are kept: in the log, in what each list blocked, and in today's
    /// count. Filed under the browser, by the site asked for.
    func recordBrowserBlocks(_ items: [BlockedItem], browser: BrowserInfo?) {
        guard !items.isEmpty else { return }
        let identity = browser.map { AppIdentityResolver.identity(forExecutablePath: $0.path, fallbackName: "") }
        let blocks = items.map { item -> (time: Date, list: String, name: String) in
            (Date(timeIntervalSince1970: item.time / 1000), Self.browserList(item.list), item.host)
        }
        guard features.isOn(.ads) else { return }
        listBlocks.add(blocks.count)
        adsLog.append(blocks.map { block in
            (block.time, identity?.key, identity?.displayName ?? L("Browser extension"), identity?.bundlePath,
             "", 443, block.name, BlockReason.listPrefix + block.list, [block.list])
        })
        if let identity, let history = store.history {
            history.recordListBlocks(blocks.map { (identity, $0.name, $0.list) })
        }
    }

    /// The extension's lists, as the Ads window names them; your own rules are yours.
    static func browserList(_ list: String) -> String {
        list == "own" ? BlockReason.ownList : AdsReport.browserListPrefix + list
    }

    /// The app a connection the filter reported belongs to, keyed as nettop's
    /// bytes are, so its name lands beside them (#247). A blocked one says;
    /// for the rest, the process, while it's still running.
    private func identity(of flow: FlowReport) -> AppIdentity? {
        if let key = flow.appKey { return AppIdentityResolver.identity(forKey: key) }
        guard flow.pid > 0, AppIdentityResolver.executablePath(pid: flow.pid) != nil else { return nil }
        return identityResolver.trafficIdentity(pid: flow.pid, fallbackName: "")
    }

    // MARK: nettop sampling

    private func handleNettopSample(_ raw: [NettopRow]) {
        let network = sampleNetwork.current
        let observedAt = Date()
        udpUsageQueue.async { [weak self] in
            guard let self else { return }
            self.recordNettopSample(self.udpCredit.apply(
                to: raw,
                interfaces: { Set(InterfaceCounters.read().map(\.name)) },
                snapshot: { HelperService.udpUsage() }), network: network, observedAt: observedAt)
            // A late sample of the network just left (#763) isn't this total's.
            if network == self.uncountedTotal.network {
                self.uncounted.add(self.udpCredit.unanswered, to: self.uncountedTotal)
            }
            self.publishHelperNotice()
        }
    }

    /// On `udpUsageQueue`. Reads the helper's status only past the notice's
    /// threshold, and then only once until `rereadHelperNotice()` (#899).
    private func publishHelperNotice() {
        let notice = noticeStatus.notice(uncounted: uncounted, read: { HelperService.status })
        guard notice != noticeShown else { return }
        noticeShown = notice
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.noticePreviewed else { return }
            self.helperNotice = notice
        }
    }

    /// The notice again, with the helper's status read again if it's needed:
    /// the popover opened, or the helper's state changed in the app (#899).
    private func rereadHelperNotice() {
        udpUsageQueue.async { [weak self] in
            guard let self else { return }
            self.noticeStatus.forget()
            self.publishHelperNotice()
        }
    }

    /// The notice shown as it is, for the accessibility and keyboard tests
    /// and the design pictures; nil goes back to the real one, at the next
    /// sample.
    public func previewHelperNotice(_ notice: HelperOffer?) {
        noticePreviewed = notice != nil
        helperNotice = notice
        if notice == nil { udpUsageQueue.async { [weak self] in self?.noticeShown = nil } }
    }

    private func recordNettopSample(_ raw: [NettopRow], network: String, observedAt: Date) {
        // Resolve identities on the main actor: AppIdentityResolver touches
        // NSWorkspace and its caches are not thread-safe.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.perAppFailure != nil { self.perAppFailure = nil }
            let now = Date()
            // A sample of the network just left still takes its own share of what
            // the tunnel's stream saw, so none of it is the new network's.
            let sample = self.tunnelCredit.credit(self.unlistedTraffic.apply(to: raw, now: now), now: now)
            guard let bucket = self.store.appSampleBucketID(from: network) else { return }
            // One taken on the network just left and recorded during the gap (#763)
            // goes to that network's totals only: nothing live is about it.
            let live = bucket == self.store.currentNetwork.id
            let summary = SampleSummary(sample, isOwnNetwork: self.ownNetwork.contains) {
                self.identityResolver.trafficIdentity(pid: $0.pid, fallbackName: $0.processName)
            }
            let entries = summary.apps
            if live { for entry in entries { self.lastActivity[entry.identity.key] = now } }
            if live {
                self.live.recordApps(entries.map { ($0.identity.key, $0.identity.displayName, $0.identity.bundlePath,
                                                    $0.bytesIn, $0.bytesOut) }, at: observedAt)
            } else {
                // Its bytes are the network just left's, but its time still
                // starts the next live sample's interval.
                self.live.skipAppSample(at: observedAt)
            }
            if live, self.metering.isSuppressing {
                for updater in summary.updaters {
                    self.metering.noteUpdaterTraffic(processName: updater.processName,
                                                     appName: updater.appName, bytes: updater.bytes)
                }
                for entry in entries {
                    for path in entry.identity.trafficPaths {
                        self.metering.noteAppTraffic(path: path, bytes: entry.bytesIn + entry.bytesOut, now: now)
                    }
                }
            }
            self.metering.tick(now: now)

            if live, self.speedTest.phase.isRunning {
                self.speedTest.recordBackground(entries.map {
                    ($0.identity.displayName, $0.identity.key, $0.bytesIn + $0.bytesOut)
                })
            }

            if live, !summary.servers.isEmpty {
                self.serverActivity.send(Set(summary.servers.values.flatMap(\.keys)))
            }
            self.lastSeenPIDs = summary.pids
            self.identityResolver.retainOnly(pids: summary.pids)
            if !summary.incoming.isEmpty, self.features.isOn(.connections) { self.incoming.saw(summary.incoming, on: bucket) }
            self.store.recordAppSample(entries, servers: summary.servers, incoming: summary.incoming,
                                       localBytesIn: summary.localIn, localBytesOut: summary.localOut,
                                       sampledOn: network,
                                       backgroundDownloads: .init(samples: summary.backgroundDownloads, time: observedAt),
                                       now: now)

            if live { self.reconcileFilterDownloads(nettopAt: observedAt, now: now) }

            // The rows are Data's: rebuilt only while Data is what's shown.
            if self.popoverIsOpen && self.popoverSection == .today {
                self.rebuildRows(now: now)
                self.glance.tick(now: now)
            }
        }
    }

    private func reconcileFilterDownloads(nettopAt: Date, now: Date) {
        guard !pendingFilterDownloads.isEmpty else { return }
        guard filter.state == .on, store.currentNetwork.kind != .offline else {
            if UserDefaults.standard.bool(forKey: "flowBytesProbe") {
                FilterController.log.notice("download-history reset count=\(self.pendingFilterDownloads.count, privacy: .public)")
            }
            pendingFilterDownloads.removeAll()
            return
        }
        // Wait for the following nettop interval before crediting its gap.
        let through = nettopAt.addingTimeInterval(-Double(profile.nettopSampleInterval))
        let ready = pendingFilterDownloads.filter { $0.through <= through }
        let before = pendingFilterDownloads.count
        pendingFilterDownloads.removeAll { $0.through <= through || $0.through > now }
        if UserDefaults.standard.bool(forKey: "flowBytesProbe"), before != pendingFilterDownloads.count {
            FilterController.log.notice("download-history reconcile ready=\(ready.count, privacy: .public) discarded=\(before - self.pendingFilterDownloads.count - ready.count, privacy: .public) available=\(self.store.history != nil, privacy: .public)")
        }
        store.history?.recordFilterDownloads(ready, now: now)
    }

    // MARK: Row building

    /// Called when the popover opens, and once per nettop sample while open.
    ///
    /// Whether the main window's Live page is on screen (#812): Live's graph
    /// and apps redraw then too.
    private var liveIsShownInWindow = false
    public func setLiveShownInWindow(_ shown: Bool) {
        liveIsShownInWindow = shown
        live.isWatched = popoverIsOpen || shown
    }

    /// Whether the main window's Network page is on screen (#1018): its total
    /// for today follows then too. As it goes, so does what's half typed.
    private var networkIsShownInWindow = false
    public func setNetworkShownInWindow(_ shown: Bool) {
        guard shown != networkIsShownInWindow else { return }
        networkIsShownInWindow = shown
        if shown { publishTotals() } else { limits.applyTyped(isShown: false) }
    }

    /// Internet, not interface: the kernel counted the mirrored screen too,
    /// and `internetBytes*` takes it back out.
    private func publishTotals() {
        let bucket = store.currentBucket
        if totalBytesIn != bucket.internetBytesIn { totalBytesIn = bucket.internetBytesIn }
        if totalBytesOut != bucket.internetBytesOut { totalBytesOut = bucket.internetBytesOut }
    }

    /// Visibility no longer starts or stops anything — tracking is continuous, so
    /// the rows are already complete when the popover appears rather than filling
    /// in a second later.
    public func setPopoverOpen(_ open: Bool) {
        popoverShown = open
        live.isWatched = popoverIsOpen || liveIsShownInWindow
        // A new lease can change this Mac's address without a new network.
        if open { addresses.read() }
        expandedApps.removeAll()
        if open {
            // Opens on Live, or the first view shown while it's hidden (#802),
            // or where the speed test is while one is asking or running, which
            // is where it runs. A finished one is put away: Live is where the
            // popover opens, and its card would stand in for the live speeds
            // at every open. Its result stays on the speed test's row.
            let layout = popoverLayout
            switch speedTest.phase {
            case .finished, .failed:
                if speedTest.isPresented { speedTest.hide() }
            default:
                break
            }
            let testing = speedTest.isPresented && speedTest.phase != .idle
            popoverSection = testing ? layout.speedTestSection : layout.opening
            glance.popoverWillOpen()
            limits.refresh()
            // Where the notice is seen: the helper may have been switched on
            // or off in System Settings since it was last read (#899).
            rereadHelperNotice()
            refreshHeader()
            rebuildRows(now: Date())
        } else {
            store.save()
        }
    }

    /// Moves the popover to a view, as its buttons do: crossfaded, and
    /// Connections and Ads blocked read again. Settings' picture of it
    /// (#946, #950) goes the same way.
    public func showPopoverSection(_ section: PopoverSection) {
        withAnimation(Motion.content) { popoverSection = section }
        if section == .companies || section == .blocked { glance.refresh() }
    }

    /// The picture's popover shown or put away (#946). It keeps the view
    /// it's on, which the picture's panel follows; one hidden goes to the
    /// view it opens on.
    public func setPopoverPreviewShown(_ shown: Bool) {
        let wasOpen = popoverIsOpen
        popoverPreviewShown = shown
        live.isWatched = popoverIsOpen || liveIsShownInWindow
        guard shown, !wasOpen else { return }
        if !popoverLayout.isShown(popoverSection) { popoverSection = popoverLayout.opening }
        addresses.read()
        glance.popoverWillOpen()
        limits.refresh()
        refreshHeader()
        rebuildRows(now: Date())
    }

    private func rebuildRows(now: Date) {
        let partitioned = UsageRow.partition(apps: store.currentBucket.appsWithVirtualMachines(),
                                             lastActivity: lastActivity,
                                             now: now,
                                             activityWindow: profile.activityWindow)
        rows = partitioned.apps
        systemRows = partitioned.system
        systemTotal = partitioned.systemTotal
    }

    // MARK: Network changes

    private func handleNetworkChange(_ fingerprint: NetworkFingerprint) {
        // Only the Wi-Fi name is new, read once Location was allowed, or gone
        // once it was taken away. The link is the same, so the store keeps the
        // name and nothing is re-baselined: a reset would drop a sample.
        if fingerprint.isSameLink(as: store.currentNetwork) {
            store.setCurrentNetwork(fingerprint)
            objectWillChange.send()
            refreshHeader()
            return
        }
        // What the helper saw on the link before this one isn't taken off this
        // one's traffic (#759), though a socket and its interface may outlast it.
        // The watcher waits 2 s before it says so, so `tcpdump` has passed on
        // everything it had from the old link.
        let previous = store.currentNetwork
        if fingerprint.id != previous.id || fingerprint.interfaceName != previous.interfaceName {
            if !pendingFilterDownloads.isEmpty && UserDefaults.standard.bool(forKey: "flowBytesProbe") {
                FilterController.log.notice("download-history network-changed count=\(self.pendingFilterDownloads.count, privacy: .public)")
            }
            pendingFilterDownloads.removeAll()
            udpUsageQueue.async { [weak self] in self?.udpCredit.reset() }
            unlistedTraffic.reset()
        }
        sampleNetwork.moved(to: fingerprint)
        // Joining a different network restarts its counter; an offline blip and
        // a rejoin resume the same one. The store decides which happened.
        if store.setCurrentNetwork(fingerprint) {
            // Describes the network just left. Kept, the popover would open
            // showing "active now" dots for apps whose bytes have been wiped.
            lastActivity.removeAll()
            expandedApps.removeAll()
            speedTest.networkDidChange()
        }
        // Interface counters are per-interface lifetime values; a link change
        // must re-baseline or the gap would land as one huge delta.
        sampleQueue.async { [weak self] in
            self?.deltaTracker.reset()
            self?.virtualMachineTracker.reset()
            self?.rates.reset()
            self?.lastSampleTime = MonotonicClock.now()
        }
        // After the store has adopted the new fingerprint, so the verdict is
        // computed against the network just joined.
        metering.networkDidChange()
        limits.networkDidChange()
        homeServer.networkDidChange()
        // After the verdict: the header and the firewall's "on a hotspot" follow
        // it, and read before it they'd describe the network just left until
        // the popover next opened.
        refreshHeader()
        if popoverIsOpen { rebuildRows(now: Date()) }
        // After the verdict too: a hotspot is never asked (#803).
        addresses.networkDidChange(network: store.currentNetwork.id)
    }

    public func refreshHeader() {
        let bucket = store.currentBucket
        // The badge follows the metering verdict, not `isExpensive` alone, so a
        // USB tether or an unrecognised phone reads as metered in the popover
        // for the same reason it does to the suppressors.
        isExpensiveNetwork = metering.verdict.isMetered
        let status = metering.connection
        if connection != status { connection = status }
        let id = store.currentNetwork.id
        if networkID != id { networkID = id }
        totalBytesIn = bucket.internetBytesIn
        totalBytesOut = bucket.internetBytesOut
        dayStart = store.dayStart
        if countingSince != store.countingSince { countingSince = store.countingSince }
        // Another network's total, or one that started again, and what went
        // uncounted with it (#848).
        let total = UncountedOwnNetwork.Total(network: id, countingSince: store.countingSince)
        if total != headerTotal {
            headerTotal = total
            udpUsageQueue.async { [weak self] in
                guard let self else { return }
                self.uncountedTotal = total
                self.uncounted.add(0, to: total)
                self.publishHelperNotice()
            }
        }
    }

    // MARK: Actions

    public func resetCurrentNetwork() {
        store.resetCurrentNetwork()
        lastActivity.removeAll()
        expandedApps.removeAll()
        refreshHeader()
        rebuildRows(now: Date())
    }

    /// Whether an uninstall that then failed had taken the home server away.
    public private(set) var homeServerIsGone = false

    /// Removes NetworkMonitor completely, from the app itself.
    ///
    /// What `Scripts/uninstall.sh` does, for people who never open Terminal —
    /// which, for an app installed from a disk image, is everyone. In order:
    ///
    /// 0. **The home server** on this Mac, if there's one (#1064): only the
    ///    helper can take it away.
    /// 1. **The helper**, first, because it is the one step that asks for a
    ///    password and so the one that can be cancelled. Cancelled, nothing has
    ///    changed yet. Done, the helper has put back the system update settings,
    ///    the managed policies, `/etc/hosts` and Low Data Mode, and removed itself.
    /// 2. **Every other setting metering changed** — Sparkle preferences, VS
    ///    Code's settings file — from the journal, while the journal still exists.
    /// 3. **The login item, the app's data and settings, and the app**, which
    ///    goes to the Trash rather than being deleted outright, so it can be
    ///    dragged back.
    ///
    /// The caller quits afterwards.
    public func uninstall() -> HelperInstaller.Outcome {
        // The home server while the helper is still here to take it away (#1064).
        if homeServer.isInstalledHere {
            guard homeServer.setup.tools.remove() else { return .failed(HomeCopy.setup(.notRemoved)) }
            homeServerIsGone = true
            if homeServer.isOwn { homeServer.disconnect() }
        }
        let helper = HelperInstaller.uninstall()
        guard helper == .done else { return helper }

        metering.revertAll()
        // Its password in the keychain with it.
        homeServer.disconnect()
        LoginItem.withdraw()

        uninstalled = true
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask)[0]
            .appendingPathComponent("NetworkMonitor", isDirectory: true)
        try? FileManager.default.removeItem(at: support)
        if let identifier = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: identifier)
        }
        NSWorkspace.shared.recycle([Bundle.main.bundleURL])
        return .done
    }

    /// Opens or closes one app's child breakdown.
    public func toggleExpanded(_ id: String) {
        if expandedApps.contains(id) {
            expandedApps.remove(id)
        } else {
            expandedApps.insert(id)
        }
    }

    /// An app's icon, by its key, for the popover's Companies and Ads
    /// blocked rows (#436).
    public func icon(forApp key: String, name: String, bundlePath: String?) -> NSImage {
        identityResolver.icon(for: AppIdentity(key: key, displayName: name, bundlePath: bundlePath, isSystem: false))
    }

    public func icon(for row: UsageRow) -> NSImage {
        identityResolver.icon(for: AppIdentity(key: row.id,
                                               displayName: row.displayName,
                                               bundlePath: row.bundlePath,
                                               isSystem: row.isSystem))
    }

    /// Two stacked lines, download above upload, at a constant rendered width,
    /// in the speed unit chosen in Settings.
    ///
    /// A running speed test takes the title over and keeps it for a few seconds
    /// after with the result. Same width, tints kept clear of the live colours;
    /// see `MenuBarTitle.speedTestImage` and `MenuBarColors`.
    public var menuBarImage: NSImage { MenuBarTitle.image(readout) }

    /// The readout's two lines and colours, for the menu bar and, in Dock
    /// mode, the Dock icon (#69).
    public var readout: SpeedReadout {
        let unit = speedTest.unit
        if let reading = speedTest.menuBarReading {
            return SpeedReadout(down: "↓ \(ByteFormat.menuBarSpeed(reading.down, unit: unit))",
                                up: "↑ \(ByteFormat.menuBarSpeed(reading.up, unit: unit))",
                                tints: menuBarColors.test, uploadFirst: menuBarColors.uploadFirst)
        }
        return SpeedReadout(down: MenuBarTitle.downLine(downBytesPerSecond, unit: unit),
                            up: MenuBarTitle.upLine(upBytesPerSecond, unit: unit),
                            tints: isBlockingEverything ? .blockingEverything : menuBarColors.live,
                            uploadFirst: menuBarColors.uploadFirst,
                            // Block Everything's red stays red: it must stand out (#198).
                            followsBar: menuBarColors.followsBar && !isBlockingEverything)
    }

    /// The menu bar item's icon with **Menu bar: Icon** (#904): in the
    /// speed test's colors while it has the menu bar, red while Block
    /// Everything is on, as the speeds would be, and otherwise in one color.
    public var menuBarIcon: MenuBarIcon {
        if speedTest.menuBarReading != nil { return .tinted(menuBarColors.test) }
        return isBlockingEverything ? .tinted(.blockingEverything) : .plain
    }

    /// The rates in words, in the order shown in the menu bar and on the
    /// Dock icon (#424, #772): for VoiceOver, and the Dock menu's first line.
    public var menuBarSpoken: String { spokenReadout(uploadFirst: menuBarColors.uploadFirst) }

    /// What Live speed shows in words (#923): both speeds, or the one it
    /// shows alone.
    public func menuBarSpoken(_ shows: MenuBarShows) -> String {
        guard shows == .download || shows == .upload else { return menuBarSpoken }
        let unit = speedTest.unit
        let upload = shows == .upload
        if let reading = speedTest.menuBarReading {
            let speed = ByteFormat.spokenSpeed(upload ? reading.up : reading.down, unit: unit)
            return upload ? L("Speed test: upload %@", speed) : L("Speed test: download %@", speed)
        }
        let speed = ByteFormat.spokenSpeed((upload ? upBytesPerSecond : downBytesPerSecond) * 8, unit: unit)
        return upload ? L("Upload %@", speed) : L("Download %@", speed)
    }

    /// The figures of the menu bar's other parts (#923): Data used, Ads
    /// blocked and Connections.
    public private(set) lazy var menuBarFigures = MenuBarFigures(model: self)

    private func spokenReadout(uploadFirst: Bool) -> String {
        let unit = speedTest.unit
        if let reading = speedTest.menuBarReading {
            let down = ByteFormat.spokenSpeed(reading.down, unit: unit)
            let up = ByteFormat.spokenSpeed(reading.up, unit: unit)
            return uploadFirst ? L("Speed test: upload %@, download %@", up, down)
                               : L("Speed test: download %@, upload %@", down, up)
        }
        let down = ByteFormat.spokenSpeed(downBytesPerSecond * 8, unit: unit)
        let up = ByteFormat.spokenSpeed(upBytesPerSecond * 8, unit: unit)
        return uploadFirst ? L("Upload %@, download %@", up, down) : L("Download %@, upload %@", down, up)
    }

    /// Block Everything (#198). Like any rule it needs the content filter:
    /// turning it on while that's off starts turning it on.
    public func setBlocksEverything(_ on: Bool) {
        firewall.blocksEverything = on
        guard on else { return }
        if filter.state.canTurnOn { filter.turnOn() }
    }
}
