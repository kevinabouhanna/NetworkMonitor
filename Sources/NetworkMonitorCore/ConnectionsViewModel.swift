import AppKit
import Combine
import CoreLocation
import FirewallPolicy
import ServerDirectory

/// Drives the Connections window: which period and part of it, what the list
/// is narrowed to, and the companies that makes.
///
/// Every change of period, timeline span or network kind asks `UsageHistory`
/// for the servers again, off the main thread. Grouping, narrowing and search
/// only regroup what's loaded, so they answer at once. While the window shows
/// a period that includes the present, it reloads every 30 s, as History does.
public final class ConnectionsViewModel: ObservableObject {

    /// One bar of the timeline.
    public struct Bin: Identifiable, Equatable {
        public let interval: DateInterval
        public var bytesIn: Int64 = 0
        public var bytesOut: Int64 = 0
        public var bytes: Int64 { bytesIn + bytesOut }
        public func value(_ direction: DataDirection) -> Int64 { direction.of(in: bytesIn, out: bytesOut) }
        public var id: Date { interval.start }
    }

    /// Who made an app, and the companies it talks to besides its maker.
    public struct AppDetail: Equatable {
        public let maker: String?
        public let others: [String]
    }

    /// What the window shows: the list, the map, or both side by side.
    /// The toolbar's View (#524), as Usage History's and Ads and Trackers'.
    public enum Layout: String, SectionLayout, Identifiable {
        case list, both, map
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .list: return L("List")
            case .both: return L("Both")
            case .map:  return L("Map")
            }
        }
        public var symbol: String {
            switch self {
            case .list: return "list.bullet"
            case .both: return "rectangle.split.2x1"
            case .map:  return "map"
            }
        }
    }

    @Published public private(set) var period: HistoryPeriod {
        didSet { refreshLive() }
    }
    /// Traffic, or the connections the filter blocked (#114). The map's
    /// pulses are traffic as it happens, so they stop while Blocked is shown.
    @Published public var measure: ServerMeasure = .bytes {
        didSet {
            guard measure != oldValue else { return }
            refreshLive()
            reload()
        }
    }
    /// Download, upload or both, chosen here or in Usage History (#955).
    @Published public private(set) var chosenDirection: DataDirection = .both {
        didSet { if chosenDirection != oldValue { rebuild() } }
    }
    /// What the window shows by: Blocked counts times, which have no direction.
    public var direction: DataDirection {
        get { measure == .bytes ? chosenDirection : .both }
        set { monitor.direction.value = newValue }
    }
    private var directionSubscription: AnyCancellable?
    /// Anyone, this Mac or others, chosen here (#955).
    @Published public private(set) var chosenStartedBy: StartedBy = .anyone {
        didSet { if chosenStartedBy != oldValue { refreshLive(); choose() } }
    }
    /// Who started what the window shows. The filter blocks only what this
    /// Mac opens, so Blocked has no choice of it.
    public var startedBy: StartedBy {
        get { measure == .bytes ? chosenStartedBy : .anyone }
        set {
            chosenStartedBy = newValue
            // Seen: the line that said so has nothing more to say.
            if newValue == .others { monitor.incoming.dismiss() }
        }
    }
    /// Devices that reached this Mac in the period, for the switch.
    @Published public private(set) var deviceCount = 0
    /// Since when it's been recorded who started a connection.
    @Published public private(set) var incomingSince: Date?
    /// Devices new to this Mac: the line above the list, and the setting.
    public var incoming: IncomingWatch { monitor.incoming }
    @Published public var search = "" {
        didSet { if search != oldValue { rebuild() } }
    }
    @Published public private(set) var kind: NetworkFingerprint.Kind?
    /// What the list is narrowed to, one item per dimension, as chips.
    @Published public private(set) var selected: [ConnectionsDimension: ConnectionsItem] = [:]
    /// The bins picked on the timeline, or nil for the whole period.
    @Published public private(set) var span: ClosedRange<Int>?
    /// The bins under a drag across the timeline, before it's let go.
    @Published public var dragging: ClosedRange<Int>?
    @Published public private(set) var bins: [Bin] = []
    @Published public private(set) var groups: [ConnectionsGroup] = []
    @Published public private(set) var summary = ConnectionsSummary()
    @Published public private(set) var appDetails: [String: AppDetail] = [:]
    @Published public private(set) var recordingSince: Date?
    @Published public private(set) var hasLoaded = false
    @Published public private(set) var expanded: Set<String> = []
    /// Rows opened by search, to close again once it changes (#593).
    private var openedBySearch = OpenedByItself()
    /// The search `openedBySearch` opened rows for.
    private var openedFor = ""
    /// Sections showing every item rather than the first few.
    @Published public var showingAll: Set<String> = []

    /// Both by default, and whatever was chosen last after that.
    @Published public var layout: Layout {
        didSet { defaults.set(layout.rawValue, forKey: Self.layoutKey) }
    }

    /// What Both and Map show beside the list (#798): the map, or the
    /// traffic over the period as a chart. List shows neither.
    public enum Pane: String, CaseIterable, Identifiable {
        case map, chart
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .map:   return L("Map")
            case .chart: return L("Chart")
            }
        }
    }

    /// The map by default, and whatever was chosen last after that.
    @Published public var pane: Pane {
        didSet { defaults.set(pane.rawValue, forKey: Self.paneKey) }
    }
    /// What the map draws, for the same narrowing as the list.
    @Published public private(set) var geography = ConnectionsGeography()
    /// Countries a server answered from in the last `liveWindow`, while the
    /// map is live.
    public let live = LiveCountries()
    /// Whether the map pulses to the countries answering right now (#182):
    /// whenever it's on screen showing traffic for a period that includes
    /// now. There's no switch, and nothing runs while nobody can see it.
    @Published public private(set) var isLive = false {
        didSet { if isLive != oldValue { updateLive() } }
    }
    /// Maps on screen, counted: a change of layout can show the new map
    /// before the old one goes.
    private var mapsShown = 0 {
        didSet { refreshLive() }
    }
    /// Whether any of the window can be seen: open, and not minimised,
    /// covered or on another Space.
    public var windowIsVisible = false {
        didSet { refreshLive() }
    }
    /// Where the map's lines start, and where that came from (#231).
    @Published public private(set) var home: HomeCountry?
    private let homeSources: HomeCountryFinder.Sources?
    private lazy var homeFinder = HomeCountryFinder(sources: homeSources ?? liveHomeSources())
    private var homeSubscription: AnyCancellable?
    /// The offer of website names above the list, until it's taken or closed
    /// (#134). Closed, it stays closed: Connections' settings still has it.
    @Published public var offersWebsiteNames: Bool {
        didSet { defaults.set(!offersWebsiteNames, forKey: Self.websiteNamesOfferClosedKey) }
    }
    public var filter: FilterController { monitor.filter }
    public var firewall: FirewallRules { monitor.firewall }

    /// Rules in place of Traffic and Blocked (#592): every rule, with what
    /// each did in the period. Read from `rulesActivity`.
    @Published public var showsRules = false
    public let rulesActivity = RulesActivity()
    /// Ads and Trackers' own Rules, from the line under these (#592).
    public var onShowAdRules: () -> Void = {}
    /// How many rules Ads and Trackers has, for that line.
    public var adRuleCount: Int { firewall.adRules.count + firewall.listsPausedNetworks.count }

    /// A figure as the window shows it: bytes, or a count of blocked
    /// connections.
    public func format(_ value: Int64) -> String {
        Self.format(value, measure)
    }

    /// A figure of what's shown: with its arrow while it's one direction (#955).
    public func formatShown(_ value: Int64) -> String {
        measure == .bytes ? direction.format(value) : format(value)
    }

    /// The same in words, for VoiceOver.
    public func spokenShown(_ value: Int64) -> String {
        measure == .bytes ? direction.spoken(value) : format(value)
    }

    public static func format(_ value: Int64, _ measure: ServerMeasure) -> String {
        switch measure {
        case .bytes:   return ByteFormat.bytes(value)
        case .blocked: return value == 1 ? L("1 time") : L("%@ times", value.formatted())
        }
    }

    /// From a row's menu (#114). Rules are kept whether or not the filter is
    /// on; if it isn't, this is the moment to turn it on, so the offer above
    /// the list comes back to walk through it.
    public func setRule(_ action: RuleAction, for item: ConnectionsItem, onThisNetwork: Bool = false) {
        firewall.set(action, for: item, network: onThisNetwork ? monitor.currentNetwork : nil)
        turnOnFilterForRules()
    }

    /// The network the Mac is on, for "Block on …" (#200). Nil offline.
    public var currentNetwork: FirewallRules.CurrentNetwork? { monitor.currentNetwork }

    /// The lists switched on (#176). Like a rule, they need the content
    /// filter: switching them on while it's off starts turning it on.
    public func setLists(_ lists: Set<BlocklistTopic>) {
        firewall.lists = lists
        if !lists.isEmpty { turnOnFilterForRules() }
    }

    /// Block ads and trackers, in Ads and Trackers' settings. On, it switches
    /// the feature on with it when that's off (#1057): macOS would be asked to
    /// allow a filter that then blocks nothing. The lists chosen are kept.
    public func setBlocksAds(_ on: Bool) {
        guard on else { setLists([]); return }
        let lists = firewall.lists.isEmpty ? Set(BlocklistTopic.allCases) : firewall.lists
        firewall.lists = lists
        monitor.setFeature(.ads, true, asks: false)
        setLists(lists)
    }

    /// The list holding a named server, for its tag (#176).
    public func listed(_ item: ConnectionsItem) -> BlocklistTopic? {
        guard let name = FirewallRules.serverName(of: item) else { return nil }
        return monitor.blocklists.lists?.topics(listing: name).sorted().first
    }

    /// A rule for a site by name, from a server row that has one (#197).
    public func setSiteRule(_ action: RuleAction, domain: String, forName name: String, onThisNetwork: Bool = false) {
        firewall.setSite(action, domain: domain, forName: name, network: onThisNetwork ? monitor.currentNetwork : nil)
        turnOnFilterForRules()
    }

    /// Rules need the content filter: choosing one while it's off starts
    /// turning it on.
    private func turnOnFilterForRules() {
        if filter.state.canTurnOn {
            offersWebsiteNames = true
            filter.turnOn()
        }
    }

    /// How many items a section shows before "Show all".
    public static let sectionPreview = 8
    public static let layoutKey = "connectionsLayout"
    public static let paneKey = "connectionsPane"
    public static let websiteNamesOfferClosedKey = "websiteNamesOfferClosed"
    /// How long a country stays lit on the map after its last packet.
    public static let liveWindow: TimeInterval = 30

    private let monitor: MonitorViewModel
    private let calendar: Calendar
    private let defaults: UserDefaults
    private let follower: PeriodFollower
    private var now: Date { follower.now() }
    private var liveSubscription: AnyCancellable?
    /// A new month of data (#121): named afresh from it.
    private var geoSubscription: AnyCancellable?
    private var livePrune: Timer?
    /// What's shown, by who started it: chosen from the two under it.
    private var connections: [Connection] = []
    private var outbound: [Connection] = []
    private var inbound: [Connection] = []
    /// The period's hours: all the servers', what came in, and of that what
    /// the servers' hold too.
    private var hours: (all: [ServerHour], incoming: [ServerHour], counted: [ServerHour]) = ([], [], [])
    private var icons: [String: NSImage] = [:]
    private var generation = 0
    private var refreshTimer: Timer?
    private let naming = DispatchQueue(label: "com.kevinabouhanna.NetworkMonitor.connections", // untranslated: a queue's identifier
                                       qos: .userInitiated)
    /// Opened on first use, off the main thread: mapping the files is quick,
    /// but there's no reason to do it before the window is ever opened.
    private var directory: ServerDirectory?
    private var directoryOpened = false

    /// `homeSources`: where the Mac's country comes from, for tests; the
    /// app's own otherwise. `now`: the clock, for tests that cross midnight.
    public init(monitor: MonitorViewModel, calendar: Calendar = .current,
                defaults: UserDefaults = .standard, homeSources: HomeCountryFinder.Sources? = nil,
                now: @escaping () -> Date = Date.init) {
        self.monitor = monitor
        self.calendar = calendar
        self.defaults = defaults
        follower = PeriodFollower(calendar: calendar, now: now)
        self.homeSources = homeSources
        layout = defaults.string(forKey: Self.layoutKey).flatMap(Layout.init) ?? .both
        pane = defaults.string(forKey: Self.paneKey).flatMap(Pane.init) ?? .map
        offersWebsiteNames = !defaults.bool(forKey: Self.websiteNamesOfferClosedKey)
        period = HistoryPeriod(scale: .day, containing: now(), calendar: calendar)
        geoSubscription = monitor.geoData.$month.dropFirst().removeDuplicates().sink { [weak self] _ in
            guard let self else { return }
            self.naming.async { self.directoryOpened = false }
            self.reload()
        }
        directionSubscription = monitor.direction.$value.removeDuplicates()
            .sink { [weak self] in self?.chosenDirection = $0 }
        homeSubscription = homeFinder.$home.sink { [weak self] in self?.home = $0 }
    }

    var history: UsageHistory? { monitor.store.history }

    // MARK: Window lifecycle

    /// Each opening starts on the present, unfiltered, or on Hotspot while the
    /// Mac is on one, as History does.
    /// `reset` false: the section shown again in the open window (#436),
    /// read again with its period, filters and search as they were.
    public func windowDidOpen(reset: Bool = true) {
        if reset {
            selected = [:]
            span = nil
            dragging = nil
            search = ""
            expanded.removeAll()
            openedBySearch.reset()
            showingAll.removeAll()
            kind = HistoryFilter.opening(on: monitor.store.currentNetwork.kind).kind
            period = HistoryPeriod(scale: period.scale, containing: now, calendar: calendar)
            follower.shown(period, changed: true)
            // Traffic, unless only what's allowed may connect: then what was
            // blocked is where someone looks to allow it.
            measure = firewall.mode == .onlyAllowed ? .blocked : .bytes
            showsRules = false
            chosenStartedBy = .anyone
            reload()
        } else {
            followCalendar(reopening: true)
        }
        // Today moves on to the new day at midnight, as Usage History does (#776).
        follower.observeDayChanges { [weak self] in self?.followCalendar() }
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.followCalendar()
            self?.refreshLive()
        }
        windowIsVisible = true
    }

    public func windowDidClose() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        follower.stopObserving()
        windowIsVisible = false
    }

    private func followCalendar(reopening: Bool = false) {
        switch follower.check(period, reopening: reopening) {
        case .moveOn(let next): show(next, clearing: true)
        case .reload: reload()
        case .retitle: objectWillChange.send()
        case .none: break
        }
    }

    // MARK: Period

    public var scale: HistoryScale {
        get { period.scale }
        set {
            guard newValue != period.scale else { return }
            let present = now
            let anchor = period.contains(present) ? present : period.start
            show(HistoryPeriod(scale: newValue, containing: anchor, calendar: calendar))
        }
    }

    public var title: String { period.title(now: now, calendar: calendar) }

    /// The period of `scale` that holds now, as the popover's period chose
    /// (#449), so Open … shows the window on the numbers the popover showed.
    public func showPresent(_ scale: HistoryScale) {
        show(HistoryPeriod(scale: scale, containing: now, calendar: calendar))
    }
    public var isCurrent: Bool { period.contains(now) }
    public var canStepForward: Bool { period.end <= now }

    /// Back as far as the first hour a server was recorded, and no further.
    public var canStepBack: Bool {
        guard let since = recordingSince else { return false }
        return period.start > since
    }

    public func step(_ count: Int) {
        show(period.shifted(by: count, calendar: calendar))
    }

    public func goToPresent() {
        show(HistoryPeriod(scale: period.scale, containing: now, calendar: calendar))
    }

    /// A period someone chose keeps the last servers on screen until its own
    /// arrive; one the calendar moved on to is `clearing`, as in Usage History.
    private func show(_ period: HistoryPeriod, clearing: Bool = false) {
        follower.shown(period, changed: period != self.period)
        if clearing && period != self.period {
            connections = []
            outbound = []
            inbound = []
            hours = ([], [], [])
            deviceCount = 0
            appDetails = [:]
            bins = Self.timeline(for: period, hours: [], calendar: calendar)
            hasLoaded = false
            rulesActivity.clear()
            rebuild()
        }
        self.period = period
        span = nil
        reload()
    }

    /// All, Wi-Fi or Hotspot, as in History.
    public func setKind(_ kind: NetworkFingerprint.Kind?) {
        guard kind != self.kind else { return }
        self.kind = kind
        reload()
    }

    // MARK: Timeline

    /// Narrows to the bins picked on the timeline. Picking the one bin already
    /// picked shows the whole period again.
    public func pick(_ bins: ClosedRange<Int>) {
        // Before the bars load there's nothing to pick (#833 review).
        guard bins.upperBound < self.bins.count else { return }
        span = (span == bins && bins.count == 1) ? nil : bins
        reload()
    }

    public func clearSpan() {
        span = nil
        reload()
    }

    /// The part of the period the list covers.
    public var spanInterval: DateInterval {
        guard let span, span.upperBound < bins.count else { return period.interval }
        return DateInterval(start: bins[span.lowerBound].interval.start,
                            end: bins[span.upperBound].interval.end)
    }

    /// "9 – 10 AM", or "9 AM – 1 PM" for several.
    public var spanTitle: String? {
        guard let span, span.upperBound < bins.count else { return nil }
        let first = HistoryFormat.binTitle(bins[span.lowerBound].interval, scale: period.scale)
        guard span.count > 1 else { return first }
        let last = HistoryFormat.binTitle(bins[span.upperBound].interval, scale: period.scale)
        return "\(first) – \(last)"
    }

    // MARK: Narrowing

    /// A row's Filter button: narrows to it, and to whatever else is chosen
    /// already. An app or a country inside a company shows it everywhere, not
    /// only there: it's how to see all of one (#978). On the one filtered to,
    /// it lets it go (#593).
    public func narrow(to item: ConnectionsItem) {
        if isChosen(item) { return clear(item.dimension) }
        selected[item.dimension] = item
        showingAll.removeAll()
        rebuild()
    }

    /// A group's Filter button (#593): shows only it; on the one filtered
    /// to, lets it go, as in Usage History and Ads and Trackers. What's open
    /// stays as the person left it.
    public func toggleFilter(_ group: ConnectionsItem) {
        narrow(to: group)
    }

    /// Whether the window is narrowed to it: its row is marked.
    public func isChosen(_ item: ConnectionsItem) -> Bool {
        selected[item.dimension]?.key == item.key
    }

    public func clear(_ dimension: ConnectionsDimension) {
        selected[dimension] = nil
        rebuild()
    }

    /// Escape (#593): lets go of who started it first, then of the direction,
    /// then of the bar picked on the timeline, then the narrowest chip, as
    /// they read from the right.
    public func goBack() {
        if startedBy != .anyone { return startedBy = .anyone }
        if direction != .both { return direction = .both }
        if span != nil { return clearSpan() }
        if let last = chips.last { clear(last.dimension) }
    }

    /// Whether there's a choice for Escape to let go of. Only then does it
    /// take Escape, so Escape still closes search the rest of the time.
    public var canGoBack: Bool { startedBy != .anyone || direction != .both || span != nil || !selected.isEmpty }

    /// Show everything (#798): lets go of the direction, the search, the span and every
    /// item narrowed to, at once.
    public func showEverything() {
        startedBy = .anyone
        direction = .both
        let hadSpan = span != nil, hadSearch = !search.isEmpty
        span = nil
        selected.removeAll()
        showingAll.removeAll()
        // Clearing the search rebuilds by itself; a span needs the record read again.
        search = ""
        if hadSpan { reload() } else if !hadSearch { rebuild() }
    }

    /// Whether anything narrows the list: what the band under the switches
    /// shows (#798).
    public var isNarrowed: Bool {
        startedBy != .anyone || direction != .both || span != nil || !selected.isEmpty || !search.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// A click on the row, its ▸, or → and ←: the person's from then on.
    public func setExpanded(_ groupID: String, _ open: Bool) {
        openedBySearch.handOver(groupID)
        if open { expanded.insert(groupID) } else { expanded.remove(groupID) }
    }

    public func toggle(_ groupID: String) { setExpanded(groupID, !expanded.contains(groupID)) }

    /// The chips, in the order the dimensions read.
    public var chips: [ConnectionsItem] {
        ConnectionsDimension.allCases.compactMap { selected[$0] }
    }

    // MARK: Apps

    public func icon(for item: ConnectionsItem) -> NSImage? {
        guard let path = item.bundlePath else { return nil }
        if let icon = icons[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icons[path] = icon
        return icon
    }

    /// "By Microsoft Corporation · also Google and Meta".
    public func subtitle(forApp item: ConnectionsItem) -> String? {
        let detail = appDetails[item.key]
        var parts: [String] = []
        if let parent = item.subtitle { parts.append(parent) }
        if let maker = detail?.maker { parts.append(L("By %@", maker)) }
        if let others = detail?.others, !others.isEmpty {
            let shown = others.prefix(3).joined(separator: L(", "))
            parts.append(others.count > 3 ? L("also %@ and %@ more", shown, String(others.count - 3))
                                          : L("also %@", shown))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Loading

    /// Asks for the servers again, and drops an answer that something newer
    /// was asked for while it was computing.
    public func reload() {
        generation += 1
        let request = generation
        guard let history else {
            hasLoaded = true
            return
        }
        let period = self.period
        let span = spanInterval
        history.loadServers(in: span, hoursOf: period.interval,
                            filter: HistoryFilter(kind: kind), measure: measure) { [weak self] report in
            guard let self, request == self.generation else { return }
            self.naming.async { [weak self] in
                guard let self else { return }
                self.openDirectoryIfNeeded()
                let named = StartedBy.split(report.servers, incoming: report.incoming)
                    .map { Connection($0, directory: self.directory) }
                let inbound = report.incoming.map { Connection($0, directory: self.directory) }
                let details = Self.appDetails(for: named)
                DispatchQueue.main.async {
                    guard request == self.generation else { return }
                    self.outbound = named
                    self.inbound = inbound
                    self.hours = (report.hours, report.incomingHours, report.countedIncomingHours)
                    self.incomingSince = report.incomingSince
                    self.appDetails = details
                    self.recordingSince = report.recordingSince
                    self.hasLoaded = true
                    self.choose(period)
                }
            }
        }
    }

    /// Puts together what's shown, from what each side started (#955). The
    /// chart is of the data the totals count, so what stayed on the Mac's own
    /// network is on it only when it's what was asked for.
    private func choose(_ period: HistoryPeriod? = nil) {
        switch startedBy {
        case .anyone:  connections = outbound + inbound
        case .thisMac: connections = outbound
        case .others:  connections = inbound
        }
        deviceCount = Set(inbound.compactMap { $0.incoming.map(ConnectionsReport.deviceKey) }).count
        if hasHours {
            let period = period ?? self.period
            var bins = Self.timeline(for: period, hours: startedBy == .others ? hours.incoming : hours.all, calendar: calendar)
            if startedBy == .thisMac {
                let less = Self.timeline(for: period, hours: hours.counted, calendar: calendar)
                for index in bins.indices {
                    bins[index].bytesIn = max(bins[index].bytesIn - less[index].bytesIn, 0)
                    bins[index].bytesOut = max(bins[index].bytesOut - less[index].bytesOut, 0)
                }
            }
            self.bins = bins
        }
        rebuild()
    }
    /// False for connections given directly, which come without a record.
    private var hasHours = true

    /// From the line saying a device is new, or its notification: today, on
    /// what others started.
    public func showIncoming() {
        showEverything()
        showsRules = false
        measure = .bytes
        // On every network, and read again: the list is up to half a minute old,
        // and the device is newer.
        kind = nil
        if !isCurrent { goToPresent() }
        startedBy = .others
        reload()
    }

    /// Said under the total where who started a connection wasn't recorded
    /// for all of the period; nil where it was, or doesn't matter.
    public var startedByNote: String? {
        guard hasLoaded, startedBy != .anyone, let since = incomingSince, since > period.start else { return nil }
        // Today, on the day it began, says nothing worth saying.
        guard !calendar.isDate(since, inSameDayAs: period.start) || period.scale != .day else { return nil }
        let day = since.formatted(.dateTime.day().month(.wide).year().locale(Localization.shared.locale))
        return startedBy == .others ? L("What other devices started is recorded from %@ on.", day)
                                    : L("Who started a connection is recorded from %@ on. Before that, what came in is counted here too.", day)
    }

    /// Whether nothing of what others started could be recorded.
    public var isBeforeIncoming: Bool { incomingSince.map { $0 >= period.end } ?? false }

    private func rebuild() {
        let filter = ConnectionsFilter(keys: selected.mapValues(\.key))
        groups = ConnectionsReport.groups(connections, filter: filter, search: search,
                                           direction: direction)
        summary = ConnectionsReport.summary(connections, filter: filter, search: search, direction: direction,
                                              startedBy: startedBy)
        geography = ConnectionsReport.geography(connections, filter: filter, search: search,
                                                 direction: direction)
        // Filtering opens and closes nothing (#593): what's open stays as the
        // person left it. A company shown only for a server inside it opens to
        // show it, as one shown for an app its row has no room to name does (#978).
        let query = search.trimmingCharacters(in: .whitespaces)
        if query != openedFor {
            openedBySearch.close(in: &expanded)
            openedFor = query
        }
        for group in groups where !query.isEmpty && !Self.matches(group.item, query) {
            openedBySearch.openOnce(group.id, in: &expanded)
        }
    }

    /// Whether search finds a company by what its row says, the apps and
    /// countries under its name included, rather than by something inside it.
    private static func matches(_ item: ConnectionsItem, _ query: String) -> Bool {
        item.title.localizedCaseInsensitiveContains(query) || item.key.localizedCaseInsensitiveContains(query)
            || (item.subtitle?.localizedCaseInsensitiveContains(query) ?? false)
    }

    /// The servers to read, in place of the record: for the tests and the
    /// pictures, which have no history to read them from.
    public func showConnections(_ connections: [Connection]) {
        outbound = connections.filter { $0.incoming == nil }
        inbound = connections.filter { $0.incoming != nil }
        hasHours = false
        hasLoaded = true
        choose()
    }

    // MARK: Map

    /// The country's row, or the Mac's own network's, for narrowing to it from
    /// the map. Nil for a country nothing went to.
    public func countryItem(_ code: String) -> ConnectionsItem? {
        connections.first { ConnectionsReport.key(of: $0, .country) == code }.map { ConnectionsReport.item(for: $0, .country) }
    }

    /// The companies with servers in `code`, for the map's card.
    public func companies(inCountry code: String) -> [(item: ConnectionsItem, bytes: Int64)] {
        ConnectionsReport.companies(inCountry: code, connections,
                                    filter: ConnectionsFilter(keys: selected.mapValues(\.key)), search: search,
                                    direction: direction)
    }

    public func mapDidAppear() {
        mapsShown += 1
        homeFinder.refresh()
    }

    /// Location, through Wi-Fi names' permission; the Mac's own address; the
    /// Region setting.
    private func liveHomeSources() -> HomeCountryFinder.Sources {
        HomeCountryFinder.Sources(
            location: { [wifiNames = monitor.wifiNames] answer in
                wifiNames.locate { location in
                    // The coordinates go no further than this.
                    answer(location.flatMap {
                        WorldShapes.shared?.map.country(longitude: $0.coordinate.longitude,
                                                        latitude: $0.coordinate.latitude)
                    })
                }
            },
            internetAddress: { [weak self] answer in
                guard let self else { return answer(nil) }
                self.internetAddressCountry(answer)
            },
            region: { Locale.current.region?.identifier })
    }

    /// The country DB-IP places the Mac's own internet address in, when it
    /// holds one the internet sees (#231). Answers on the main thread.
    private func internetAddressCountry(_ answer: @escaping (String?) -> Void) {
        naming.async { [weak self] in
            guard let self else { return }
            self.openDirectoryIfNeeded()
            let country = MacAddresses.publicAddresses().lazy
                .compactMap { self.directory?.lookup($0).country }.first
            DispatchQueue.main.async { answer(country) }
        }
    }

    public func mapDidDisappear() { mapsShown = max(0, mapsShown - 1) }

    private func refreshLive() {
        isLive = windowIsVisible && mapsShown > 0 && measure == .bytes && chosenStartedBy != .others && period.contains(now)
    }

    /// Follows the servers each sample reaches while the map is live, and
    /// nothing otherwise. Anycast networks are left out, as they are from the
    /// shading.
    private func updateLive() {
        liveSubscription = nil
        livePrune?.invalidate()
        livePrune = nil
        live.countries = [:]
        guard isLive else { return }
        liveSubscription = monitor.serverActivity
            .receive(on: naming)
            .map { [weak self] addresses -> Set<String> in
                guard let self else { return [] }
                self.openDirectoryIfNeeded()
                return Set(addresses.compactMap { address -> String? in
                    guard let info = self.directory?.lookup(address),
                          info.owner?.company.answersEverywhere != true else { return nil }
                    return info.country
                })
            }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] countries in
                let now = Date()
                for country in countries { self?.live.countries[country] = now }
            }
        livePrune = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }
            let cutoff = Date() - Self.liveWindow
            self.live.countries = self.live.countries.filter { $0.value > cutoff }
        }
    }

    /// On `naming` only.
    private func openDirectoryIfNeeded() {
        guard !directoryOpened else { return }
        directory = ServerDirectory.newest(downloaded: GeoDataUpdater.downloadedDirectory)?.directory
        directoryOpened = true
    }

    /// The period's bars, each with the bytes of the hours inside it.
    public static func timeline(for period: HistoryPeriod, hours: [ServerHour],
                                calendar: Calendar) -> [Bin] {
        var bins = period.bins(calendar: calendar).map { Bin(interval: $0) }
        let starts = bins.map(\.interval.start)
        for hour in hours {
            guard let index = UsageHistory.binIndex(of: hour.hour, in: starts) else { continue }
            bins[index].bytesIn += hour.bytesIn
            bins[index].bytesOut += hour.bytesOut
        }
        return bins
    }

    /// Each app's maker, and the companies other than it that it talks to.
    /// Hosts don't count: an app on Amazon's network isn't talking to Amazon.
    static func appDetails(for connections: [Connection]) -> [String: AppDetail] {
        var paths: [String: String?] = [:]
        for connection in connections where paths[connection.usage.appKey] == nil {
            paths[connection.usage.appKey] = connection.usage.bundlePath
        }
        var details: [String: AppDetail] = [:]
        for (key, path) in paths {
            let maker = path.flatMap { AppMaker.name(ofBundleAt: $0) }
            let makerCompany = maker.map { Company.owning(asn: 0, registeredName: $0).name }
            let others = ConnectionsReport.companies(ofApp: key, in: connections)
                .filter { $0 != makerCompany }
                .sorted()
            details[key] = AppDetail(maker: maker, others: others)
        }
        return details
    }
}

/// The countries answering right now, with when each last did, for the map's
/// pulses. Their own object, so a sample redraws the pulses and not the list
/// or the countries (#182).
public final class LiveCountries: ObservableObject {
    @Published public fileprivate(set) var countries: [String: Date] = [:]
}
