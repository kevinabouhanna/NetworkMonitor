import Foundation
import ServerDirectory

/// The figures of the menu bar's parts (#923): Data used, Ads blocked and
/// Connections, read from Usage History as the popover reads them, so a part
/// and its view in the popover say the same.
///
/// Read only for the parts shown, off the main thread, every
/// `interval` (as often as Usage History writes) and when something they
/// count changes: a setting, the network, ad blocking paused. Nothing is read
/// while no figure part is shown.
public final class MenuBarFigures {
    /// How often the figures are read again: as often as Usage History writes.
    public static let interval: TimeInterval = 15

    public private(set) var data: MenuBarFigure?
    public private(set) var ads: MenuBarFigure?
    public private(set) var connections: MenuBarFigure?
    /// Called on the main thread when a figure changed.
    public var didChange: () -> Void = {}

    private unowned let model: MonitorViewModel
    private let setting: AppPlacementSetting
    private var timer: Timer?
    private var generation = 0
    /// The last figures read for each part, kept while offline.
    private var lastData: MenuBarFigureText.DataAmounts?
    private var lastAdsConnection: Int64?
    /// Kept with the span they count, so a switch of span never shows the
    /// other's.
    private var lastCounts: (span: MenuBarSpan, counts: MenuBarFigureText.ConnectionCounts)?
    /// The figure parts shown, as the app last said (`update(_:)`).
    private var shown: Set<MenuBarPart> = []
    /// Naming servers takes a while on a busy day: on a queue of its own,
    /// never History's, which the main thread writes to (as `TodayGlance`).
    private let naming = DispatchQueue(label: "com.networkmonitor.menubar-figures", qos: .utility)  // untranslated: queue label
    /// Opened once, on `naming`, and only used there.
    private var directory: ServerDirectory?
    private var directoryOpened = false

    init(model: MonitorViewModel, setting: AppPlacementSetting = .shared) {
        self.model = model
        self.setting = setting
    }

    /// The figure of a part, or nil for Live speed or one not read yet.
    public func figure(_ part: MenuBarPart) -> MenuBarFigure? {
        switch part {
        case .live:        return nil
        case .data:        return data
        case .ads:         return ads
        case .connections: return connections
        }
    }

    /// Starts or stops reading as parts are shown or hidden, and reads at
    /// once. `parts` are the items in the menu bar now, from the app, which
    /// knows the placement being switched to, and the Dock icon's part when
    /// it shows one (#938).
    public func update(_ parts: [MenuBarPart]) {
        shown = Set(parts.filter { $0 != .live })
        // A part hidden forgets its figure, so it's drawn again when it's back.
        for part in MenuBarPart.allCases where !shown.contains(part) { clear(part) }
        if shown.isEmpty {
            timer?.invalidate()
            timer = nil
            return
        }
        if timer == nil {
            let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.refresh() }
            timer.tolerance = 3
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        refresh()
    }

    private var place: MenuBarFigureText.Place {
        MenuBarFigureText.Place(kind: model.store.currentNetwork.kind,
                                isHotspot: model.metering.verdict.isMetered)
    }

    /// Ad blocking's state now: for Ads blocked's figure, and the Dock's
    /// shield when it's first (#938).
    public var adsState: MenuBarFigureText.AdsState {
        if model.firewall.lists.isEmpty { return .off }
        switch model.firewall.listsState(on: model.currentNetwork) {
        case .paused(let until): return .paused(until: until)
        case .offHere:           return .offHere
        case .blocking:          return .blocking
        }
    }

    private func clear(_ part: MenuBarPart) {
        switch part {
        case .live:        break
        case .data:        data = nil
        case .ads:         ads = nil
        case .connections: connections = nil
        }
    }

    /// Ads blocked's today, at once: the live count goes up between reads.
    public func adsCountChanged() {
        guard shown.contains(.ads), let ads else { return }
        let today = Int64(model.listBlocks.today)
        let figure = MenuBarFigureText.ads(today: today, connection: lastAdsConnection,
                                           span: setting.adsSpan, state: adsState, place: place)
        guard figure != ads else { return }
        self.ads = figure
        didChange()
    }

    /// Reads the figures of the parts shown again.
    public func refresh(now: Date = Date()) {
        let shown = shown
        guard !shown.isEmpty, let history = model.store.history, history.isOpen else { return }
        generation += 1
        let request = generation
        let calendar = Calendar.current
        let visit = history.currentVisit(now: now)
        let networkID = model.store.currentNetwork.id == NetworkFingerprint.offline.id
            ? visit?.networkID : model.store.currentNetwork.id
        let hotspots = setting.dataNetworks == .hotspots
        let dataCount = setting.dataCount
        let liveToday = Int64(model.listBlocks.today)
        let wantsAds = shown.contains(.ads) && !model.firewall.lists.isEmpty
        let wantsAdsConnection = wantsAds && setting.adsSpan == .connection
        let connectionsSpan = setting.connectionsSpan
        let place = place
        let offline = place.isOffline
        // Through the end of this hour: History keeps whole hours.
        let end = calendar.dateInterval(of: .hour, for: now)?.end ?? now
        func hourStart(_ date: Date) -> Date { calendar.dateInterval(of: .hour, for: date)?.start ?? date }

        struct Read {
            var data: MenuBarFigureText.DataAmounts?
            var adsToday: Int64?
            var adsConnection: Int64?
            var servers: [ServerUsage]?
        }
        history.read({ [weak self] reader -> Read in
            var read = Read()
            if shown.contains(.data) {
                let filter = HistoryFilter(kind: hotspots ? .hotspot : nil)
                let day = reader.report(for: HistoryPeriod(scale: .day, containing: now, calendar: calendar),
                                        filter: filter)
                let month = reader.report(for: HistoryPeriod(scale: .month, containing: now, calendar: calendar),
                                          filter: filter).total
                var connection: Int64?
                if let visit, !offline {
                    var byVisit = filter
                    byVisit.sessionID = visit.id
                    connection = reader.report(for: HistoryPeriod(scale: .day,
                                                                  interval: DateInterval(start: hourStart(visit.start), end: end)),
                                               filter: byVisit).total
                }
                var allTime: Int64?
                if dataCount == .allTime, let networkID, !offline {
                    var byNetwork = filter
                    byNetwork.networkID = networkID
                    let since = hourStart(day.recordingSince ?? now)
                    allTime = reader.report(for: HistoryPeriod(scale: .year,
                                                               interval: DateInterval(start: min(since, hourStart(now)), end: end)),
                                            filter: byNetwork).total
                }
                read.data = MenuBarFigureText.DataAmounts(today: day.total, connection: connection,
                                                          month: month, allTime: allTime)
            }
            if wantsAds {
                read.adsToday = reader.listBlockCount(from: calendar.startOfDay(for: now), to: end)
                if wantsAdsConnection, let visit, !offline {
                    read.adsConnection = reader.listBlockCount(from: hourStart(visit.start), to: end)
                }
            }
            if shown.contains(.connections) {
                let start: Date?
                switch connectionsSpan {
                case .today:      start = calendar.startOfDay(for: now)
                case .connection: start = offline ? nil : visit.map { hourStart($0.start) }
                }
                if let start {
                    // This connection is the visit, as for Data used.
                    var filter = HistoryFilter()
                    if connectionsSpan == .connection { filter.sessionID = visit?.id }
                    read.servers = reader.servers(from: start, to: end, filter: filter)
                }
            }
            return read
        }, completion: { [weak self] read in
            guard let self, request == self.generation else { return }
            let finish = { [weak self] (counts: MenuBarFigureText.ConnectionCounts?) in
                guard let self, request == self.generation else { return }
                self.apply(read.data, adsToday: read.adsToday.map { max($0, liveToday) },
                           adsConnection: read.adsConnection, counts: counts.map { (connectionsSpan, $0) },
                           shown: shown, now: now)
            }
            guard let servers = read.servers else { return finish(nil) }
            self.naming.async { [weak self] in
                guard let self else { return }
                let counts = self.count(servers)
                DispatchQueue.main.async { finish(counts) }
            }
        })
    }

    /// The servers, their companies and their countries. On `naming`.
    private func count(_ servers: [ServerUsage]) -> MenuBarFigureText.ConnectionCounts {
        if !directoryOpened {
            directory = ServerDirectory.newest(downloaded: GeoDataUpdater.downloadedDirectory)?.directory
            directoryOpened = true
        }
        let summary = ConnectionsReport.summary(servers.map { Connection($0, directory: directory) })
        return MenuBarFigureText.ConnectionCounts(
            connections: servers.filter { $0.address != UsageHistory.otherServers }.count,
            companies: summary.companies, countries: summary.countries)
    }

    private func apply(_ amounts: MenuBarFigureText.DataAmounts?, adsToday: Int64?, adsConnection: Int64?,
                       counts: (span: MenuBarSpan, counts: MenuBarFigureText.ConnectionCounts)?,
                       shown: Set<MenuBarPart>, now: Date) {
        let place = place
        var changed = false
        func set(_ figure: MenuBarFigure?, _ path: ReferenceWritableKeyPath<MenuBarFigures, MenuBarFigure?>) {
            guard self[keyPath: path] != figure else { return }
            self[keyPath: path] = figure
            changed = true
        }
        if shown.contains(.data), var amounts {
            // Offline, this connection's figure is the last one, dimmed.
            if place.isOffline, let last = lastData {
                amounts.connection = last.connection
                amounts.allTime = last.allTime
            }
            lastData = amounts
            set(MenuBarFigureText.data(amounts, count: setting.dataCount, networks: setting.dataNetworks,
                                       place: place, now: now), \.data)
        } else if !shown.contains(.data) {
            set(nil, \.data)
        }
        if shown.contains(.ads) {
            if let adsConnection { lastAdsConnection = adsConnection }
            if setting.adsSpan == .connection, !place.isOffline, adsConnection == nil { lastAdsConnection = 0 }
            set(MenuBarFigureText.ads(today: adsToday ?? Int64(model.listBlocks.today), connection: lastAdsConnection,
                                      span: setting.adsSpan, state: adsState, place: place), \.ads)
        } else {
            set(nil, \.ads)
        }
        if shown.contains(.connections) {
            let span = setting.connectionsSpan
            if let counts { lastCounts = counts }
            // No visit while online: none yet on this connection.
            if counts == nil, span == .connection, !place.isOffline { lastCounts = nil }
            let none = MenuBarFigureText.ConnectionCounts(connections: 0, companies: 0, countries: 0)
            let shownCounts = lastCounts.flatMap { $0.span == span ? $0.counts : nil } ?? none
            set(MenuBarFigureText.connections(shownCounts, count: setting.connectionsCount,
                                              span: setting.connectionsSpan, place: place), \.connections)
        } else {
            set(nil, \.connections)
        }
        if changed { didChange() }
    }
}
