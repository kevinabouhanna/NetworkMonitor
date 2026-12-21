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
    private var lastCounts: MenuBarFigureText.ConnectionCounts?
    /// Opened once, on History's queue, and only used there.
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

    /// The figure parts shown in the menu bar now.
    private var shown: Set<MenuBarPart> {
        Set(setting.itemsShown.filter { $0 != .live })
    }

    /// Starts or stops reading as parts are shown or hidden, and reads at
    /// once.
    public func update() {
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

    private var adsState: MenuBarFigureText.AdsState {
        if model.firewall.lists.isEmpty { return .off }
        switch model.firewall.listsState(on: model.currentNetwork) {
        case .paused(let until): return .paused(until: until)
        case .offHere:           return .offHere
        case .blocking:          return .blocking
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
            var counts: MenuBarFigureText.ConnectionCounts?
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
                if let start, let self {
                    let servers = reader.servers(from: start, to: end)
                    if !self.directoryOpened {
                        self.directory = ServerDirectory.newest(downloaded: GeoDataUpdater.downloadedDirectory)?.directory
                        self.directoryOpened = true
                    }
                    let named = servers.map { Connection($0, directory: self.directory) }
                    let summary = ConnectionsReport.summary(named)
                    read.counts = MenuBarFigureText.ConnectionCounts(
                        connections: servers.filter { $0.address != UsageHistory.otherServers }.count,
                        companies: summary.companies, countries: summary.countries)
                }
            }
            return read
        }, completion: { [weak self] read in
            guard let self, request == self.generation else { return }
            self.apply(read.data, adsToday: read.adsToday.map { max($0, liveToday) },
                       adsConnection: read.adsConnection, counts: read.counts, shown: shown, now: now)
        })
    }

    private func apply(_ amounts: MenuBarFigureText.DataAmounts?, adsToday: Int64?, adsConnection: Int64?,
                       counts: MenuBarFigureText.ConnectionCounts?, shown: Set<MenuBarPart>, now: Date) {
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
            if let counts { lastCounts = counts }
            let shownCounts = lastCounts ?? MenuBarFigureText.ConnectionCounts(connections: 0, companies: 0, countries: 0)
            set(MenuBarFigureText.connections(shownCounts, count: setting.connectionsCount,
                                              span: setting.connectionsSpan, place: place), \.connections)
        } else {
            set(nil, \.connections)
        }
        if changed { didChange() }
    }
}
