import AppKit
import Combine
import UniformTypeIdentifiers

/// Drives the Usage History window: which period is shown, what it is filtered
/// to, and the report for that combination.
///
/// Every change of period or filter asks `UsageHistory` for one new report,
/// computed off the main thread. While the window shows a period that includes
/// the present, the report is refreshed every 30 s, so the current hour fills
/// in without the window being reopened. A period that was current follows
/// the calendar across its boundary.
public final class HistoryViewModel: ObservableObject {

    public enum Tab: String, CaseIterable, Identifiable {
        case apps, networks, sessions
        public var id: String { rawValue }
        public var label: String {
            switch self {
            case .apps:     return L("Apps")
            case .networks: return L("Networks")
            case .sessions: return L("Sessions")
            }
        }
    }

    @Published public private(set) var period: HistoryPeriod
    @Published public private(set) var filter = HistoryFilter()
    @Published public private(set) var report: HistoryReport
    /// Whether a report has been read, so "No history yet" is never said
    /// before anyone looked (#1041).
    @Published public private(set) var hasRead = false
    @Published public var tab: Tab = .apps
    /// Download, upload or both, chosen here or in Connections (#955).
    @Published public private(set) var chosenDirection: DataDirection = .both
    public var direction: DataDirection {
        get { chosenDirection }
        set { monitor.direction.value = newValue }
    }
    private var directionSubscription: AnyCancellable?
    /// The bar under the pointer, by its start.
    @Published public var hoveredBin: Date?
    /// Apps whose parts show, and System (its id, `systemID`), which is a
    /// heading over macOS's own processes rather than an app (#593).
    @Published public private(set) var expandedApps: Set<String> = []
    public var systemExpanded: Bool { expandedApps.contains(Self.systemID) }
    /// The toolbar's search (#436): narrows the list, not the chart or the
    /// totals, by an app's or a network's name. An app shown only for one of
    /// its parts opens to show it (#593).
    @Published public var search = "" {
        didSet { if search != oldValue { openForSearch() } }
    }
    /// The row everything System does sits under, among `expandedApps`.
    public static let systemID = "\u{1}system"
    /// Rows opened by search, to close again once it's cleared (#593).
    private var openedBySearch = OpenedByItself()
    @Published public private(set) var retention: HistoryRetention
    /// Today's total, for the line heading Usage History's settings (#436).
    @Published public private(set) var todayTotal: Int64 = 0

    /// The toolbar's View (#524): Both by default, and whatever was chosen
    /// last after that, as Connections remembers its own.
    @Published public var layout: ChartLayout {
        didSet { defaults.set(layout.rawValue, forKey: Self.layoutKey) }
    }

    public static let retentionKey = "historyRetention"
    public static let layoutKey = "historyLayout"
    /// The Wi-Fi names notice closed with its × (#868).
    public static let wifiNoticeClosedKey = "historyWiFiNamesNoticeClosed"

    /// Location, for the Wi-Fi names notice to follow.
    public var wifiNames: WiFiNames { monitor.wifiNames }

    /// Above the list while a Wi-Fi network in this period is shown by its
    /// code because Location isn't allowed (#868); nil once it's closed. An
    /// offer, not a feature that's on, so it closes for good.
    public var wifiNamesNotice: PermissionNotice? {
        guard !defaults.bool(forKey: Self.wifiNoticeClosedKey), monitor.wifiNames.hasResolved else { return nil }
        let store = monitor.store
        guard report.networks.contains(where: {
            $0.kind == .wifi && store.customLabel(for: $0.id) == nil && store.wifiLabel(for: $0.id) == nil
        }) else { return nil }
        return PermissionNotice.wifiNames(monitor.wifiNames.access)
    }

    public func closeWiFiNamesNotice() {
        defaults.set(true, forKey: Self.wifiNoticeClosedKey)
        objectWillChange.send()
    }

    private let monitor: MonitorViewModel
    private let calendar: Calendar
    private let defaults: UserDefaults
    private let follower: PeriodFollower
    private var now: Date { follower.now() }
    private var generation = 0
    private var refreshTimer: Timer?

    public init(monitor: MonitorViewModel, calendar: Calendar = .current, defaults: UserDefaults = .standard,
                now: @escaping () -> Date = Date.init) {
        self.monitor = monitor
        self.calendar = calendar
        self.defaults = defaults
        follower = PeriodFollower(calendar: calendar, now: now)
        let present = now()
        layout = defaults.string(forKey: Self.layoutKey).flatMap(ChartLayout.init) ?? .both
        let period = HistoryPeriod(scale: .day, containing: present, calendar: calendar)
        self.period = period
        self.report = .empty(period, HistoryFilter(), calendar: calendar)
        self.retention = monitor.store.history?.retention ?? .forever
        directionSubscription = monitor.direction.$value.removeDuplicates()
            .sink { [weak self] in self?.chosenDirection = $0 }
    }

    private var history: UsageHistory? { monitor.store.history }

    // MARK: Window lifecycle

    /// Each opening starts at the present, at the scale last used, unfiltered
    /// or on Hotspot while the Mac is on one: see `HistoryFilter.opening(on:)`.
    /// `reset` false: the section shown again in the open window (#436),
    /// read again with its period, filters and search as they were.
    public func windowDidOpen(reset: Bool = true) {
        retention = history?.retention ?? .forever
        if reset {
            hoveredBin = nil
            expandedApps.removeAll()
            openedBySearch.reset()
            show(HistoryPeriod(scale: period.scale, containing: now, calendar: calendar),
                 filter: .opening(on: monitor.store.currentNetwork.kind))
        } else {
            refreshVisiblePeriod(reopening: true)
        }
        follower.observeDayChanges { [weak self] in
            self?.refreshVisiblePeriod()
            self?.refreshToday()
        }
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.refreshVisiblePeriod()
        }
    }

    public func windowDidClose() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        follower.stopObserving()
    }

    private func refreshVisiblePeriod(reopening: Bool = false) {
        switch follower.check(period, reopening: reopening) {
        case .moveOn(let next): show(next, filter: filter, clearing: true)
        case .reload: reload()
        case .retitle: objectWillChange.send()
        case .none: break
        }
    }

    /// Today's total and how long history is kept, for Usage History's settings,
    /// whether or not the window is open.
    public func refreshToday() {
        retention = history?.retention ?? .forever
        history?.loadReport(for: HistoryPeriod(scale: .day, containing: now, calendar: calendar),
                            filter: HistoryFilter()) { [weak self] report in
            self?.todayTotal = report.total
        }
    }

    // MARK: Navigation

    public var scale: HistoryScale {
        get { period.scale }
        set {
            guard newValue != period.scale else { return }
            // Stay on the moment being looked at: the present if the current
            // period includes it, otherwise the start of the one on screen.
            let present = now
            let anchor = period.contains(present) ? present : period.start
            show(HistoryPeriod(scale: newValue, containing: anchor, calendar: calendar),
                 filter: filter)
        }
    }

    public var title: String { period.title(now: now, calendar: calendar) }

    /// The period of `scale` that holds now, as the popover's period chose
    /// (#449), so Open … shows the window on the numbers the popover showed.
    public func showPresent(_ scale: HistoryScale) {
        show(HistoryPeriod(scale: scale, containing: now, calendar: calendar), filter: filter)
    }

    /// A click on the Data Today widget (#108): a day, or today narrowed to one
    /// of its apps. Every network, as the widget counts them.
    public func showFromWidget(day: Date, app: String?) {
        direction = .both
        show(HistoryPeriod(scale: .day, containing: day, calendar: calendar), filter: HistoryFilter(appKey: app))
    }

    public var isCurrent: Bool { period.contains(now) }

    public var canStepForward: Bool { period.end <= now }

    /// Back as far as the first hour on record, and no further.
    public var canStepBack: Bool {
        guard let since = report.recordingSince else { return false }
        return period.start > since
    }

    public func step(_ count: Int) {
        show(period.shifted(by: count, calendar: calendar), filter: filter)
    }

    public func goToPresent() {
        showPresent(period.scale)
    }

    /// A click on a bar opens it: a week's day, a year's month.
    public func open(binStarting start: Date) {
        guard let finer = period.scale.drillDown else { return }
        hoveredBin = nil
        show(HistoryPeriod(scale: finer, containing: start, calendar: calendar), filter: filter)
    }

    // MARK: Filters

    /// An app's Filter button (#593): shows only it; on the one filtered to,
    /// lets it go. What's open stays as the person left it.
    public func toggleApp(_ key: String) {
        var next = filter
        next.appKey = next.appKey == key ? nil : key
        show(period, filter: next)
    }

    public func toggleNetwork(_ id: String) {
        var next = filter
        next.networkID = next.networkID == id ? nil : id
        next.sessionID = nil
        show(period, filter: next)
    }

    public func toggleSession(_ id: Int64) {
        var next = filter
        next.sessionID = next.sessionID == id ? nil : id
        next.networkID = nil
        show(period, filter: next)
    }

    /// The switch above the chart: all networks, Wi-Fi or Hotspot.
    public var kind: NetworkFingerprint.Kind? {
        get { filter.kind }
        set {
            var next = filter
            next.kind = newValue
            show(period, filter: next)
        }
    }

    public func clearApp() { var next = filter; next.appKey = nil; show(period, filter: next) }
    public func clearNetwork() { var next = filter; next.networkID = nil; show(period, filter: next) }
    public func clearSession() { var next = filter; next.sessionID = nil; show(period, filter: next) }

    /// Escape (#593): lets go of the narrowest choice first, the direction, a visit, then a
    /// network, then an app, as the chips read from the right.
    public func goBack() {
        if direction != .both { direction = .both }
        else if filter.sessionID != nil { clearSession() }
        else if filter.networkID != nil { clearNetwork() }
        else if filter.appKey != nil { clearApp() }
    }

    /// Whether there's a choice for Escape to let go of. Only then does it
    /// take Escape, so Escape still closes search the rest of the time.
    public var canGoBack: Bool {
        direction != .both || filter.sessionID != nil || filter.networkID != nil || filter.appKey != nil
    }

    /// Show everything (#798): the direction, the search, the app, the network and the
    /// visit, at once. Wi-Fi or Hotspot stays: it's a switch, not a filter.
    public func showEverything() {
        direction = .both
        search = ""
        var next = filter
        next.appKey = nil
        next.networkID = nil
        next.sessionID = nil
        show(period, filter: next)
    }

    /// The name a chip shows for the app filter. Looked up in the report, which
    /// holds the app whenever the filter does.
    public var filteredAppName: String? {
        guard let key = filter.appKey else { return nil }
        for row in report.apps + report.systemRows {
            if row.id == key { return row.displayName }
            if let child = row.children.first(where: { $0.id == key }) { return child.displayName }
        }
        return L("App")
    }

    public var filteredSession: HistorySession? {
        guard let id = filter.sessionID else { return nil }
        return report.sessions.first { $0.id == id }?.session
    }

    // MARK: Names

    /// The user's name for a network if they gave it one, else its Wi-Fi name,
    /// else the default.
    public func networkName(_ id: String, defaultLabel: String) -> String {
        monitor.store.displayLabel(for: id, defaultLabel: defaultLabel)
    }

    public var filteredNetworkName: String? {
        guard let id = filter.networkID else { return nil }
        let fallback = report.networks.first { $0.id == id }?.defaultLabel ?? L("Network")
        return networkName(id, defaultLabel: fallback)
    }

    /// Asks for a new name, in a sheet on the history window.
    public func rename(networkID id: String, defaultLabel: String, in window: NSWindow?) {
        // What an empty field goes back to: its Wi-Fi name, if it has one.
        let fallback = monitor.store.wifiLabel(for: id)
            ?? monitor.store.displayLabel(for: id, defaultLabel: defaultLabel)
        let alert = NSAlert()
        alert.messageText = L("Rename Network")
        alert.informativeText = L("The name is used in Usage History and its exports. Leave it empty to go back to “%@”.", fallback)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = monitor.store.customLabel(for: id) ?? ""
        field.placeholderString = fallback
        alert.accessoryView = field
        alert.addButton(withTitle: L("Rename"))
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        let apply: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.monitor.store.setLabel(field.stringValue, for: id)
            self.objectWillChange.send()
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: apply) }
        else { apply(alert.runModal()) }
    }

    // MARK: Lists

    /// Only on a change of bar. The pointer reports every point it crosses,
    /// and each assignment, equal or not, would redraw the whole window.
    public func hover(_ binStart: Date?) {
        if hoveredBin != binStart { hoveredBin = binStart }
    }

    /// A click on the row, its ▸, or → and ←, on an app or System: the
    /// person's from then on.
    public func setExpanded(_ id: String, _ open: Bool) {
        openedBySearch.handOver(id)
        if open { expandedApps.insert(id) } else { expandedApps.remove(id) }
    }

    public func toggleExpanded(_ id: String) { setExpanded(id, !expandedApps.contains(id)) }

    /// Opens the apps shown only for one of their parts, and System for one
    /// of its processes; closes what the last search opened.
    /// `fresh`: a new search, so what the last one opened closes first; a
    /// period read again only opens what it hasn't opened before.
    private func openForSearch(fresh: Bool = true) {
        if fresh { openedBySearch.close(in: &expandedApps) }
        for app in report.apps
        where OpenedByItself.matchesInside(app.displayName, parts: app.children.map(\.displayName), query: search) {
            openedBySearch.openOnce(app.id, in: &expandedApps)
        }
        if OpenedByItself.matchesInside(L("System (%@)", String(report.systemRows.count)),
                                        parts: report.systemRows.map(\.displayName), query: search) {
            openedBySearch.openOnce(Self.systemID, in: &expandedApps)
        }
    }

    // MARK: Direction (#955)

    /// What of a row the window shows, and the lists by it: biggest first,
    /// without what moved nothing that way.
    public func value(_ row: UsageRow) -> Int64 { direction.of(total: row.total, up: row.totalOut) }

    public func shown(_ rows: [UsageRow]) -> [UsageRow] {
        guard direction != .both else { return rows }
        return rows.filter { value($0) > 0 }.sorted {
            value($0) != value($1) ? value($0) > value($1) : $0.displayName < $1.displayName
        }
    }

    public var shownNetworks: [HistoryReport.NetworkTotal] {
        guard direction != .both else { return report.networks }
        func value(_ network: HistoryReport.NetworkTotal) -> Int64 {
            direction.of(total: network.bytes, up: network.bytesOut)
        }
        return report.networks.filter { value($0) > 0 }.sorted { value($0) > value($1) }
    }

    /// Newest first either way.
    public var shownSessions: [HistoryReport.SessionTotal] {
        guard direction != .both else { return report.sessions }
        return report.sessions.filter { direction.of(total: $0.bytes, up: $0.bytesOut) > 0 }
    }

    /// Each network type's bytes, for the legend.
    public func bytes(of kind: NetworkFingerprint.Kind) -> Int64 {
        let up = report.bins.reduce(0) { $0 + ($1.upByKind[kind] ?? 0) }
        return direction.of(total: report.byKind[kind] ?? 0, up: up)
    }

    public func icon(for row: UsageRow) -> NSImage { monitor.icon(for: row) }

    // MARK: Retention, clearing, export

    /// Shortening retention deletes history, so it asks first whenever there
    /// is history old enough to lose.
    public func requestRetention(_ next: HistoryRetention, in window: NSWindow?) {
        guard next != retention else { return }
        let commit = { [weak self] in
            guard let self else { return }
            self.retention = next
            UserDefaults.standard.set(next.rawValue, forKey: Self.retentionKey)
            self.history?.retention = next
            self.reload()
        }
        guard let cutoff = next.cutoff(now: now, calendar: calendar),
              let since = report.recordingSince, since < cutoff
        else { return commit() }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Delete history older than %@?", next.label.lowercased())
        alert.informativeText = L("Everything recorded before %@ is deleted now, and from then on history is kept for %@.",
                                  cutoff.formatted(date: .abbreviated, time: .omitted),
                                  next.label.lowercased())
        alert.addButton(withTitle: L("Delete"))
        alert.addButton(withTitle: L("Cancel"))
        let decide: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            if response == .alertFirstButtonReturn { commit() } else { self?.objectWillChange.send() }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: decide) }
        else { decide(alert.runModal()) }
    }

    public func confirmClear(in window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("Clear all usage history?")
        var detail = L("Every hour NetworkMonitor has recorded is deleted. The totals in the menu bar are not affected.")
        if let since = report.recordingSince {
            detail = L("Everything recorded since %@ is deleted. The totals in the menu bar are not affected.",
                       since.formatted(date: .abbreviated, time: .omitted))
        }
        alert.informativeText = detail
        alert.addButton(withTitle: L("Clear History"))
        alert.addButton(withTitle: L("Cancel"))
        let decide: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.history?.clear()
            self.monitor.incoming.forget()
            self.goToPresent()
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: decide) }
        else { decide(alert.runModal()) }
    }

    /// Saves the period on screen, with its filter, as CSV.
    public func export(in window: NSWindow?) {
        guard let history else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = L("NetworkMonitor Usage – %@.csv", title)
            .replacingOccurrences(of: "/", with: "-")
        let period = period, filter = filter
        let save: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let csv = history.exportCSV(for: period, filter: filter) { [weak self] id in
                guard let store = self?.monitor.store else { return nil }
                return store.customLabel(for: id) ?? store.wifiLabel(for: id)
            }
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: save) }
        else { save(panel.runModal()) }
    }

    // MARK: Loading

    /// A period someone chose keeps the last figures on screen until its own
    /// arrive, a few milliseconds later, so stepping through doesn't flash
    /// empty; one the calendar moved on to is `clearing`.
    private func show(_ period: HistoryPeriod, filter: HistoryFilter, clearing: Bool = false) {
        let periodChanged = self.period != period
        follower.shown(period, changed: periodChanged)
        if periodChanged {
            hoveredBin = nil
            self.period = period
            if clearing {
                // The new period's bins while its report loads. The recording
                // start stays, so the Back arrow still works during the read.
                report = .empty(period, filter, calendar: calendar, recordingSince: report.recordingSince)
            }
        }
        self.filter = filter
        reload()
    }

    /// Requests a report, and drops it if something newer was asked for while
    /// it was computing — a quick ‹ ‹ ‹ must land on the last period, not the
    /// slowest.
    public func reload() {
        generation += 1
        let request = generation
        guard let history else { hasRead = true; return }
        history.loadReport(for: period, filter: filter) { [weak self] report in
            guard let self, request == self.generation else { return }
            self.hasRead = true
            self.report = report
            // Another period's apps: open the ones the search finds inside.
            if !self.search.trimmingCharacters(in: .whitespaces).isEmpty { self.openForSearch(fresh: false) }
        }
    }
}
