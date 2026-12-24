import Foundation

/// The figures of the menu bar's parts (#923): Data used, read from Usage
/// History as the popover reads it, so the part and the popover say the
/// same, and ad blocking's state (#956).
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
    /// Called on the main thread when a figure changed.
    public var didChange: () -> Void = {}

    private unowned let model: MonitorViewModel
    private let setting: AppPlacementSetting
    private var timer: Timer?
    private var generation = 0
    /// The last figures read for each part, kept while offline.
    private var lastData: MenuBarFigureText.DataAmounts?
    /// The figure parts shown, as the app last said (`update(_:)`).
    private var shown: Set<MenuBarPart> = []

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

    /// Where the Mac is: for the figures' lines, and the Dock's Network.
    public var place: MenuBarFigureText.Place {
        MenuBarFigureText.Place(kind: model.store.currentNetwork.kind,
                                isHotspot: model.metering.isHotspot)
    }

    /// Ad blocking's state now: for its shield in the menu bar and on the
    /// Dock icon (#938, #956).
    public var adsState: MenuBarFigureText.AdsState {
        if model.firewall.lists.isEmpty || !model.features.isOn(.ads) { return .off }
        switch model.firewall.listsState(on: model.currentNetwork) {
        case .paused(let until): return .paused(until: until)
        case .offHere:           return .offHere
        // The lists are chosen, but only the filter blocks (#1038). Until it
        // has said whether it was left on, at launch, it's taken as on.
        case .blocking where model.filter.hasResolved && model.filter.state != .on:
            return model.filter.state == .unavailable ? .off
                : .notOn(waiting: model.filter.state == .waitingForApproval)
        case .blocking:          return .blocking
        }
    }

    private func clear(_ part: MenuBarPart) {
        switch part {
        case .live:        break
        case .data:        data = nil
        case .ads:         ads = nil
        }
    }

    /// Reads the figures of the parts shown again.
    public func refresh(now: Date = Date()) {
        let shown = shown
        // Ad blocking's state needs no reading.
        if shown.contains(.ads) {
            let figure = MenuBarFigureText.ads(state: adsState, place: place)
            if figure != ads { ads = figure; didChange() }
        }
        guard shown.contains(.data), let history = model.store.history, history.isOpen else { return }
        generation += 1
        let request = generation
        let calendar = Calendar.current
        let visit = history.currentVisit(now: now)
        let networkID = model.store.currentNetwork.id == NetworkFingerprint.offline.id
            ? visit?.networkID : model.store.currentNetwork.id
        let hotspots = setting.dataNetworks == .hotspots
        let dataCount = setting.dataCount
        let place = place
        let offline = place.isOffline
        // Through the end of this hour: History keeps whole hours.
        let end = calendar.dateInterval(of: .hour, for: now)?.end ?? now
        func hourStart(_ date: Date) -> Date { calendar.dateInterval(of: .hour, for: date)?.start ?? date }

        struct Read {
            var data: MenuBarFigureText.DataAmounts?
        }
        history.read({ reader -> Read in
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
            return read
        }, completion: { [weak self] read in
            guard let self, request == self.generation else { return }
            self.apply(read.data, shown: shown, now: now)
        })
    }

    private func apply(_ amounts: MenuBarFigureText.DataAmounts?, shown: Set<MenuBarPart>, now: Date) {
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
        if changed { didChange() }
    }
}
