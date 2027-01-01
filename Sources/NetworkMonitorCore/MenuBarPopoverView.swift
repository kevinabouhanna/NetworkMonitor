import AppKit
import FirewallPolicy
import SwiftUI

public struct MenuBarPopoverView: View {
    @ObservedObject var model: MonitorViewModel
    /// Observed for its phase only, which changes a few times per test. The
    /// five-a-second readings live on `speedTest.live`, which only the gauges
    /// watch. See `SpeedTestController`.
    @ObservedObject var speedTest: SpeedTestController
    /// Observed for the updates that got through. It publishes rarely — on a
    /// network change, a setting, or a new sighting — and assigns only on
    /// change, so watching it does not re-measure the popover on every sample.
    @ObservedObject var metering: MeteringController
    /// What the ad, tracker and malware lists blocked today (#176).
    @ObservedObject var listBlocks: ListBlockCount
    /// Whether Block Everything is on (#198).
    @ObservedObject var firewall: FirewallRules
    /// Today's companies, for the Companies button and view (#436).
    @ObservedObject var glance: TodayGlance
    @ObservedObject var filter: FilterController
    /// The network's data limit (#1012).
    @ObservedObject var limits: DataLimitWatch
    /// Which views show, and the buttons' order (#802).
    @ObservedObject var layout: PopoverLayout
    var onSettings: () -> Void
    var onHistory: () -> Void
    var onConnections: () -> Void
    var onAds: () -> Void
    var onHotspotSettings: () -> Void
    /// The main window's Live page (#812), from ⊞ while Live is shown.
    var onLive: () -> Void
    /// Connections, on what other devices started, from the line naming a new one (#955).
    var onIncoming: () -> Void

    /// In Settings' preview, its buttons and top can be dragged (#994).
    @Environment(\.popoverArranges) private var arranges
    @StateObject private var drag = PopoverDragState()
    /// The lines under the buttons, measured: their room comes out of the
    /// views' list (#1004).
    @StateObject private var lines = PopoverLinesHeight()

    public init(model: MonitorViewModel, onSettings: @escaping () -> Void,
                onHistory: @escaping () -> Void, onConnections: @escaping () -> Void,
                onAds: @escaping () -> Void = {}, onHotspotSettings: @escaping () -> Void = {},
                onLive: @escaping () -> Void = {}, onIncoming: @escaping () -> Void = {}) {
        self.onIncoming = onIncoming
        self.onLive = onLive
        self.model = model
        self.speedTest = model.speedTest
        self.metering = model.metering
        self.listBlocks = model.listBlocks
        self.firewall = model.firewall
        self.glance = model.glance
        self.filter = model.filter
        self.limits = model.limits
        self.layout = model.popoverLayout
        self.onSettings = onSettings
        self.onHistory = onHistory
        self.onConnections = onConnections
        self.onAds = onAds
        self.onHotspotSettings = onHotspotSettings
    }

    /// Ad blocking paused for a while (#251), or off on this network (#253).
    ///
    /// Only while Ad blocking has no button to say so (#974): beside one, the
    /// line came and went with the switch, and pushed it down (#991).
    private var adsPausedText: String? {
        if layout.isShown(.blocked) || !layout.isAvailable(.blocked) { return nil }
        if let until = firewall.listsPausedUntil {
            return L("Ad blocking paused until %@", until.formatted(date: .omitted, time: .shortened))
        }
        guard !firewall.lists.isEmpty else { return nil }
        if let network = model.adsPausedHere { return L("Ad blocking off on %@", network) }
        return notBlockingText
    }

    /// Lists chosen, but nothing to block with: the filter is off, still
    /// waiting for your OK, or failed (#436). Said, so a 0 isn't taken for
    /// a quiet day.
    private var notBlockingText: String? {
        if filter.state == .waitingForApproval { return L("Not blocking yet: waiting for you in System Settings.") }
        if filter.state.isOffered { return L("Not blocking now: the content filter isn't running.") }
        if filter.isSilent { return PermissionNotice.silentFilter.title }
        return nil
    }

    /// What the helper notice's button does and why, on hover and for
    /// VoiceOver (#848).
    static func helperNoticeHelp(_ notice: HelperOffer) -> String {
        notice == .waitingForApproval
            ? SetupCopy.helperStep
            : L("Some apps' traffic, such as remote desktops and calls, doesn't say where it went, so it counts as internet. NetworkMonitor's background helper can tell what stayed on your own network and leave it out. Allowing it opens System Settings, to switch it on.")
    }

    /// The helper, as the Network page's Allow Helper… asks for it (#848):
    /// System Settings when macOS waits for the switch, the Network page if it
    /// couldn't be asked for, which says why (`MeteringController.helperFailure`).
    private func allowHelper() {
        switch metering.allowHelper() {
        case .waitingForApproval: HelperService.openSystemSettings()
        case .failed:             onHotspotSettings()
        case .done, .cancelled, nil: break
        }
    }

    /// One line under the total, while metered, when an update came through
    /// anyway: the popover is where someone on a hotspot actually looks, and
    /// Settings is not.
    private var gotThroughSummary: String? {
        let sightings = metering.updatesGotThrough
        guard metering.isSuppressing, let first = sightings.first else { return nil }
        let bytes = ByteFormat.bytes(sightings.reduce(0) { $0 + $1.bytes })
        let total = sightings.contains(where: \.isUpperBound) ? L("up to %@", bytes) : bytes
        if sightings.count == 1 {
            // The app, not its updater's process (#94).
            let what = first.source == .traffic && first.version == nil
                ? L("%@ is updating", first.appName)
                : HotspotSettingsPane.label(for: first)
            return first.bytes > 0 ? "\(what) · \(total)" : what
        }
        return L("%@ updates got through · %@", String(sightings.count), total)
    }

    private var showsCard: Bool {
        speedTest.phase != .idle && speedTest.isPresented && speedTest.style == .card
    }

    /// The compact style: the test above the list rather than instead of it.
    private var showsStrip: Bool {
        speedTest.phase != .idle && speedTest.isPresented && speedTest.style == .compact
    }


    private var expandedChildRows: Int {
        appRows
            .filter { model.expandedApps.contains($0.id) }
            .reduce(0) { $0 + $1.children.count }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            // Overlapping while they cross (#436): stacked, the popover
            // grew by the incoming view's height, then shrank again.
            ZStack(alignment: .top) {
                // The period, drawn once for the three views it scopes (#886):
                // each drawing its own, it was rebuilt with every move between
                // them and seemed to jump. The views leave its room free.
                if Self.hasPeriod(model.popoverSection) {
                    PopoverPeriodRow(period: $glance.period)
                        .transition(.opacity)
                        // Over the views, so nothing of theirs takes its
                        // clicks; still first for the keyboard and VoiceOver.
                        .zIndex(1)
                }
                Group {
                    switch model.popoverSection {
                    case .live:
                        liveView
                    case .today:
                        today
                    case .companies:
                        VStack(spacing: 0) {
                            periodRoom
                            PopoverCompanies(glance: glance, listHeight: listHeight,
                                             icon: model.icon(forApp:name:bundlePath:), onOpen: onConnections)
                        }
                    case .blocked:
                        PopoverBlocked(firewall: firewall, filter: filter, network: model.currentNetwork,
                                       blockedToday: max(Int64(listBlocks.today), glance.period == .today ? glance.ads.total : 0),
                                       setOn: setAdBlocking, onOpen: onAds,
                                       showsSwitch: !(layout.showsTop && layout.top == .blocked))
                    case .connection:
                        connection
                    }
                }
                .id(model.popoverSection)
                // In place (#886): what the views share stays where it is.
                .transition(Motion.crossfade)
            }
            // One height for the four (#599): sized to each, the popover
            // jumped as it moved to Network and back. And one width (#728): a
            // view wider than the popover was centred in it, header and all.
            .frame(width: PopoverMetrics.width, height: sectionHeight, alignment: .topLeading)
        }
        // A view hidden in Settings while it's shown (#802): to the one the
        // popover opens on.
        // Or its feature switched off (#1045).
        .onChange(of: layout.isShown(model.popoverSection)) { shown in
            if !shown { model.popoverSection = layout.opening }
        }
        .frame(width: PopoverMetrics.width, alignment: .leading)
    }

    /// Data, Connections and Ads blocked count the period chosen (#812).
    static func hasPeriod(_ section: PopoverSection) -> Bool {
        section == .today || section == .companies
    }

    /// The period's room at the top of the views it scopes, drawn over them
    /// once (#886).
    private var periodRoom: some View {
        Spacer(minLength: 0).frame(height: PopoverMetrics.periodRowHeight)
    }

    /// Every view's height under the header (#599), from the tallest list
    /// Data, Connections or Ads blocked would show. See
    /// `PopoverMetrics.sectionAreaHeight`.
    private var sectionHeight: CGFloat {
        let rows = max(max(dataRowCount, networksRowCount),
                       PopoverCompanies.rows(glance))
        let card = showsCard && layout.isShown(layout.speedTestSection)
        // And the period's row, which Data, Connections and Ads blocked have
        // at their top (#812); Live and Network have its height for their own.
        let full = PopoverMetrics.periodRowHeight + PopoverMetrics.sectionAreaHeight(rows: rows, speedCard: card)
        // A line under the buttons (a new device, the hotspot…) takes its
        // room from a long list, so the popover keeps its height (#1004):
        // Kevin, "too much height now, especially when I have the banner".
        // Never under the shortest list's height, which every view fits.
        let least = PopoverMetrics.periodRowHeight + PopoverMetrics.sectionAreaHeight(rows: 0, speedCard: card)
        return Self.sectionHeight(full: full, least: least, lines: lines.value)
    }

    /// The views' height, less the lines under the buttons, down to `least`.
    public static func sectionHeight(full: CGFloat, least: CGFloat, lines: CGFloat) -> CGFloat {
        max(least, full - max(0, lines))
    }

    /// The list's height in Data, Connections and Ads blocked: the section's,
    /// less the period's row, the grouping row, the line and the Open row.
    private var listHeight: CGFloat {
        sectionHeight - PopoverMetrics.periodRowHeight - PopoverMetrics.sectionChrome
    }

    // MARK: Data

    /// The period's apps, from Usage History on every network (#449), or the
    /// live list until History has answered for the first time.
    private var appRows: [UsageRow] { glance.report?.apps ?? model.rows }
    private var systemRows: [UsageRow] { glance.report?.systemRows ?? model.systemRows }
    private var systemTotal: Int64 { glance.report?.systemTotal ?? model.systemTotal }

    /// The apps moving bytes right now, which History can't know: their rows
    /// keep the live dot.
    private var activeApps: Set<String> {
        Set((model.rows + model.systemRows).flatMap { [$0] + $0.children }.filter(\.isActive).map(\.id))
    }

    private var dataTotal: String {
        guard let report = glance.report else {
            return glance.period == .today ? ByteFormat.bytes(model.totalBytes) : "–"
        }
        return ByteFormat.bytes(report.bytesIn + report.bytesOut)
    }

    /// Data: the apps or the networks, and the way to Usage History (#436, #449).
    private var today: some View {
        VStack(alignment: .leading, spacing: 0) {
            periodRoom
            PopoverGroupingRow(options: PopoverDataGrouping.allCases, selection: $glance.dataGrouping,
                               label: { $0.label }, count: dataCount,
                               totals: glance.report.map { (down: $0.bytesIn, up: $0.bytesOut) })
            // Overlapping while they cross (#436): stacked, the popover
            // grew by the incoming view's height, then shrank again.
            ZStack(alignment: .top) {
                Group {
                    if glance.dataGrouping == .networks {
                        networks
                    } else if appRows.isEmpty && systemRows.isEmpty {
                        emptyState
                    } else {
                        list
                    }
                }
                .id(glance.dataGrouping)
                .transition(Motion.swap)
            }
            .frame(height: listHeight, alignment: .top)
            Divider()
            PopoverOpenRow(title: L("Open Usage History"), shortcut: "⌘Y", action: onHistory)
        }
    }

    /// Live (#802): the graph, the apps moving data now and the speed test,
    /// which runs here. A test shown as a card takes the view's place while it
    /// runs; the compact one sits above it.
    @ViewBuilder
    private var liveView: some View {
        if showsCard {
            SpeedTestCard(speedTest: speedTest, height: sectionHeight)
        } else {
            VStack(spacing: 0) {
                if showsStrip {
                    SpeedTestStrip(speedTest: speedTest)
                    Divider()
                }
                PopoverLiveView(live: model.live, colors: model.menuBarColors, speedTest: speedTest,
                                listHeight: listHeight + PopoverMetrics.periodRowHeight
                                    - (showsStrip ? PopoverMetrics.speedStripHeight + 1 : 0),
                                icon: model.icon(forApp:name:bundlePath:), onOpen: onLive)
            }
        }
    }

    /// The speed test shows in Live, or in Network while Live is hidden.
    private var testsHere: Bool { layout.speedTestSection == model.popoverSection }

    /// Connection: the network and the hotspot switch, and the speed test while
    /// Live is hidden (#436, #802). A test shown as a card takes the view's
    /// place while it runs; the compact one sits above it.
    @ViewBuilder
    private var connection: some View {
        if showsCard && testsHere {
            SpeedTestCard(speedTest: speedTest, height: sectionHeight)
        } else {
            let strip = showsStrip && testsHere
            VStack(spacing: 0) {
                if strip {
                    SpeedTestStrip(speedTest: speedTest)
                    Divider()
                }
                // As tall as the other views' grouping row, list and line,
                // less the strip's share while it's shown.
                PopoverConnection(metering: metering, speedTest: speedTest, limits: limits, status: model.connection,
                                  height: PopoverMetrics.periodRowHeight + PopoverMetrics.groupingRowHeight
                                      + listHeight + 1
                                      - (strip ? PopoverMetrics.speedStripHeight + 1 : 0),
                                  showsSpeedTest: !layout.showsLive,
                                  addresses: model.addresses, tunnel: model.tunnelCarrierName,
                                  onHotspotSettings: onHotspotSettings)
            }
        }
    }

    /// As Ads and Trackers' Turn On: every built-in list, and the filter.
    /// The Ad blocking switch (#974): the lists, and the content filter
    /// when it's turned on and isn't on yet.
    private func setAdBlocking(_ on: Bool) {
        firewall.setAdBlocking(on, network: model.currentNetwork)
        if on, filter.state.canTurnOn { filter.turnOn() }
    }

    private var dataCount: String {
        if glance.dataGrouping == .networks {
            let count = glance.report?.networks.count ?? 0
            return count == 1 ? L("1 network") : L("%@ networks", String(count))
        }
        let count = appRows.count
        return count == 1 ? L("1 app") : L("%@ apps", String(count))
    }

    /// What each network used in the period, biggest first (#449): in place
    /// of the counter that started over on joining a network.
    @ViewBuilder
    private var networks: some View {
        let rows = glance.report?.networks ?? []
        if rows.isEmpty {
            emptyState
        } else {
            let total = max(rows.reduce(0) { $0 + $1.bytes }, 1)
            PopoverList(rows: rows.count, height: listHeight) {
                ForEach(rows) { network in
                    PopoverRow(title: model.store.displayLabel(for: network.id, defaultLabel: network.defaultLabel),
                               value: ByteFormat.bytes(network.bytes),
                               icon: .symbol(Self.symbol(network), network.isMetered ? PopoverPalette.hotspot
                                                                                    : PopoverPalette.data),
                               fraction: Double(network.bytes) / Double(total),
                               barColor: network.isMetered ? PopoverPalette.hotspot : PopoverPalette.data,
                               upload: network.bytesOut,
                               uploadShare: network.bytes > 0 ? Double(network.bytesOut) / Double(network.bytes) : 0)
                }
            }
        }
    }

    /// Ad blocking's state for its button (#974): on, paused (for a while
    /// or on this network), off, or chosen with no filter to do it (#991).
    private var blocking: PopoverButtons.Blocking {
        if firewall.lists.isEmpty { return .off }
        guard firewall.blocksAds(on: model.currentNetwork) else { return .paused }
        return notBlockingText.map { .notOn($0) } ?? .on
    }

    private static func symbol(_ network: HistoryReport.NetworkTotal) -> String {
        // By what it is: a home line saving data is still Wi-Fi (#1012).
        if network.kind == .hotspot { return "personalhotspot" }
        switch network.kind {
        case .ethernet: return "cable.connector"
        case .offline:  return "wifi.slash"
        default:        return "wifi"
        }
    }

    // MARK: On top (#994)

    /// What's on top of the popover, big, at one height whichever it is.
    @ViewBuilder
    private var top: some View {
        let section = layout.top
        let selected = model.popoverSection == section
        switch section {
        case .live:
            PopoverTopCard(section: .live, isSelected: selected, tint: LiveTints.down(model.menuBarColors),
                           action: { show(.live) }) {
                PopoverLiveTop(live: model.live, colors: model.menuBarColors, unit: speedTest.unit,
                               isSelected: selected)
            }
            .help(L("The speeds right now, and which apps are using the network"))
        case .today:
            PopoverTopCard(section: .today, isSelected: selected, tint: PopoverPalette.data,
                           action: { show(.today) }) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(dataTotal)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(PopoverPalette.data)
                        if let report = glance.report {
                            Text(L("↓ %@  ↑ %@", ByteFormat.bytes(report.bytesIn), ByteFormat.bytes(report.bytesOut)))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    PopoverTopLine(caption: L("Data · %@", glance.period.label), text: topApps)
                }
                .accessibilityElement(children: .combine)
            }
            .help(L("Data your apps used, on every network"))
        case .companies:
            PopoverTopCard(section: .companies, isSelected: selected, tint: PopoverPalette.companies,
                           action: { show(.companies) }) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(glance.hasLoaded ? glance.connections.formatted() : "–")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(PopoverPalette.companies)
                            .monospacedDigit()
                        Text(glance.summary.companies == 1 ? L("to 1 company")
                                                           : L("to %@ companies", String(glance.summary.companies)))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    PopoverTopLine(caption: L("Connections · %@", glance.period.label),
                                   text: L("in %@ · from %@", glance.summary.countries == 1 ? L("1 country")
                                                : L("%@ countries", String(glance.summary.countries)),
                                           glance.summary.apps == 1 ? L("1 app") : L("%@ apps", String(glance.summary.apps))))
                }
                .accessibilityElement(children: .combine)
            }
            .help(L("Connections: each app talking to a server counts once"))
        case .blocked:
            PopoverTopCard(section: .blocked, isSelected: selected, tint: blocksNow ? PopoverPalette.on : .secondary,
                           isButton: false, action: { show(.blocked) }) {
                HStack(spacing: 10) {
                    Button { show(.blocked) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: blocksNow ? "checkmark.shield.fill" : "shield.slash")
                                .font(.system(size: 24))
                                .foregroundStyle(blocksNow ? PopoverPalette.on : blocking.color)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(blockingTitle)
                                    .font(.system(size: 15, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Text(adsPausedText ?? L("In Safari and your apps"))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Whether ads, trackers and malware sites are blocked"))
                    Toggle(L("Ad blocking"), isOn: Binding(get: { blocksNow },
                                                           set: { on in withAnimation(Motion.content) { setAdBlocking(on) } }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.large)
                        .tint(PopoverPalette.on)
                        .disabled(filter.state == .unavailable)
                }
            }
        case .connection:
            PopoverTopCard(section: .connection, isSelected: selected,
                           tint: metering.verdict.isMetered ? PopoverPalette.hotspot : .secondary,
                           action: { show(.connection) }) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.connection.name ?? PopoverConnection.word(model.connection, metering: metering))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(metering.verdict.isMetered ? PopoverPalette.hotspot : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    PopoverTopLine(caption: L("Network"), text: networkLine)
                }
                .accessibilityElement(children: .combine)
            }
            .help(L("What the Mac is connected to, and whether it saves data"))
        }
    }

    /// The period's three biggest apps, for Data on top.
    private var topApps: String {
        let apps = appRows.prefix(3).map { L("%@ %@", $0.displayName, ByteFormat.bytes($0.total)) }
        return apps.isEmpty ? L("No data used yet") : apps.joined(separator: " · ")
    }

    /// On only in a build that can block, as the switch below says (#974).
    private var blocksNow: Bool { blocking == .on && filter.state != .unavailable }

    private var blockingTitle: String {
        if blocking == .on && !blocksNow { return L("Ad blocking is off") }
        switch blocking {
        case .on:     return L("Ad blocking is on")
        case .paused: return L("Ad blocking is paused")
        case .off:    return L("Ad blocking is off")
        case .notOn:  return L("Ad blocking isn't on")
        }
    }

    /// For Network on top: what it is, and what's left of its limit, or
    /// whether data is saved on it (#1012).
    private var networkLine: String {
        let word = PopoverConnection.word(model.connection, metering: metering)
        if model.connection.kind == .offline { return L("Not connected") }
        if let usage = limits.usage { return L("%@ · %@", word, usage.left) }
        return metering.isSaving ? L("%@ · saving data", word) : L("%@ · not saving data", word)
    }

    // MARK: Header

    /// One of the four views, from its button or the paused line.
    private func show(_ section: PopoverSection) { model.showPopoverSection(section) }

    /// The window section for the view shown, from the button by the gear.
    private func openWindow() {
        switch model.popoverSection {
        case .live:       onLive()
        case .today:      onHistory()
        case .companies:  onConnections()
        case .blocked:    onAds()
        case .connection: onHotspotSettings()
        }
    }

    private var openWindowHelp: String {
        switch model.popoverSection {
        case .live:       return L("Open Live (⌘L)")
        case .today:      return L("Open Usage History (⌘Y)")
        case .companies:  return L("Open Connections (⌘K)")
        case .blocked:    return L("Open Ads and Trackers (⌘B)")
        case .connection: return L("Open Network")
        }
    }

    /// The Live line, with ⊞ and Settings' gear beside it; the four buttons;
    /// then anything that needs saying (#436, #449, #812). The period is in
    /// the views it changes, not up here over Live and Network.
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 4) {
                // What's on top, big (#994); Live as it came.
                if layout.showsTop {
                    top
                        .popoverArrangeable(layout.top, layout: arranges ? layout : nil, drag: drag)
                } else {
                    Spacer(minLength: 0)
                }
                VStack(spacing: 2) {
                    Button(action: openWindow) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(openWindowHelp)
                    .accessibilityLabel(openWindowHelp)
                    Button(action: onSettings) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Settings (⌘,)"))
                    // The popover's own: with no window open, the app has no menu
                    // for ⌘, to come from.
                    .keyboardShortcut(",", modifiers: .command)
                    .accessibilityLabel(L("Settings"))
                }
            }
            .padding(.leading, PopoverMetrics.edge)
            .padding(.trailing, 6)
            .padding(.top, 8)
            .padding(.bottom, 2)
            PopoverButtons(selection: Binding(get: { model.popoverSection }, set: show),
                           period: glance.period,
                           data: dataTotal,
                           connections: glance.hasLoaded ? glance.connections.formatted() : "–",
                           blocking: blocking,
                           // What's left of a limit, in place of the word (#1012).
                           connection: limits.usage?.shortLeft ?? PopoverConnection.word(model.connection, metering: metering),
                           isHotspot: metering.verdict.isMetered,
                           isOverLimit: limits.usage?.isReached == true,
                           live: model.live, liveUnit: speedTest.unit,
                           liveColor: LiveTints.down(model.menuBarColors),
                           order: layout.buttons,
                           arrange: arranges ? layout : nil,
                           drag: drag)
                .padding(.horizontal, PopoverMetrics.edge)
            VStack(alignment: .leading, spacing: 2) {
                    if layout.isAvailable(.companies) {
                        IncomingLine(watch: model.incoming, compact: true, onShow: onIncoming)
                    }
                    if let standby = metering.standbyHotspot {
                        StandbyHotspotLine(message: standby.message,
                                           explanation: standby.explanation(inUse: model.connection))
                    }
                    if let summary = gotThroughSummary {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle.fill")
                            Text(summary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .help(L("Downloaded over this connection anyway. The Network page lists what NetworkMonitor can't stop."))
                    }
                    if model.isBlockingEverything {
                        let notice = PermissionNotice.filter(filter, for: .blockEverything)
                        HStack(spacing: 6) {
                            Image(systemName: "hand.raised.fill")
                                .accessibilityHidden(true)
                            // Never claimed while the filter doesn't run (#868).
                            Text(BlockEverythingCopy.line(filter: filter.state, resolved: filter.hasResolved,
                                                          silent: filter.isSilent))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            // Turn On… or Try Again: short enough for the
                            // line. Waiting for System Settings, or for the
                            // move to Applications, says so on hover and under
                            // Ads blocked's line.
                            if let notice, notice.action == .turnOnFilter, let button = notice.button {
                                Button(button) { PermissionNotice.perform(notice.action, filter: filter) }
                                    .buttonStyle(.link)
                                    .accessibilityHint(notice.detail)
                            }
                            Button(L("Turn Off")) { model.setBlocksEverything(false) }
                                .buttonStyle(.link)
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.red)
                        .help(notice?.detail ?? L("Block Everything is on: every app's new connections stop, apart from looking up names, the clock and your own network"))
                    }
                    if filter.isSilent {
                        let notice = PermissionNotice.silentFilter
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .accessibilityHidden(true)
                            Text(notice.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Button(L("Open System Settings")) { PermissionNotice.perform(notice.action, filter: filter) }
                                .buttonStyle(.link)
                                .help(notice.detail)
                                .accessibilityHint(notice.detail)
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                        .help(notice.detail)
                    }
                    // About Usage History's total; the helper is Network's.
                    if let notice = model.helperNotice, layout.isAvailable(.today), layout.isAvailable(.connection) {
                        // UDP traffic with no known peer the helper wasn't
                        // there to place (#848). The same button either way:
                        // registering again while macOS waits opens the switch.
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .accessibilityHidden(true)
                            Text(L("The total may include your own network"))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Button(L("Allow Helper")) { allowHelper() }
                                .buttonStyle(.link)
                                .help(Self.helperNoticeHelp(notice))
                                .accessibilityHint(Self.helperNoticeHelp(notice))
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                        .help(Self.helperNoticeHelp(notice))
                    }
                    // A silent filter has its own line above.
                    if let paused = adsPausedText, paused != PermissionNotice.silentFilter.title {
                        // To Ads blocked, whose bar has Resume (#600).
                        Button { show(.blocked) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "shield.slash")
                                Text(paused).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .help(L("Show Ads blocked, to resume"))
                    }
                    if let failure = model.perAppFailure {
                        // Grey, not orange: the total above is still right. Only the
                        // list has stopped, and saying so beats a list gone quiet.
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle")
                            Text(L("Per-app figures paused"))
                        }
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .help(L("macOS's nettop isn't reporting per-app figures (%@). The total is still counted, and NetworkMonitor keeps trying.", failure))
                    }
            }
            .background(GeometryReader { proxy in
                Color.clear.preference(key: PopoverLinesKey.self, value: proxy.size.height)
            })
            .onPreferenceChange(PopoverLinesKey.self) { height in
                if abs(lines.value - height) > 0.5 { lines.value = height }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    // MARK: List

    /// The same list as every other view's (#436), so Apps and Networks
    /// cross as Connections' and Ads blocked's groupings do. Rows sliding past
    /// each other as figures arrive animate with the figures (`TodayGlance`),
    /// never the frame, which sets the popover's size; see
    /// `PopoverMetrics.maxListHeight`.
    private var list: some View {
        PopoverList(rows: dataRowCount, height: listHeight) {
            ForEach(appRows) { row in
                appRow(row)
            }
            if !systemRows.isEmpty { systemSection }
        }
    }

    /// The list keeps one height across Apps and Networks (#436), and across
    /// the popover's four views (#599): the tallest, up to the cap. Sized to
    /// each, the popover shrank to a couple of networks and grew back for the
    /// apps at every switch. It still grows with the data, from a first
    /// launch's few rows.
    private var networksRowCount: Int { glance.report?.networks.count ?? 0 }

    /// Every row on screen: the apps, those opened, and the System group.
    ///
    /// The list's height is computed from this count rather than measured
    /// from the laid-out content: measured, the first layout runs at zero,
    /// and `NSPopover` places its window from the size it's given at show
    /// time, against a window that doesn't exist yet (see
    /// `AppDelegate.setUpPopover`).
    private var dataRowCount: Int {
        var rows = appRows.count + expandedChildRows
        if !systemRows.isEmpty { rows += 1 + (model.systemExpanded ? systemRows.count : 0) }
        return rows
    }

    /// What every bar is measured against: everything the rows account for.
    ///
    /// The sum of the top-level rows rather than the header figure, so the bars
    /// tile the width exactly. The two differ by the traffic the kernel counted
    /// but could not attribute to any process, and a set of bars that visibly
    /// fails to fill the row reads as a bug rather than as that distinction.
    private var barTotal: Int64 {
        max(appRows.reduce(0) { $0 + $1.total } + systemTotal, 1)
    }

    private func fraction(of bytes: Int64) -> Double {
        Double(bytes) / Double(barTotal)
    }

    /// One app, plus its breakdown when opened.
    ///
    /// Most apps have no children and are an ordinary row: the disclosure
    /// affordance only exists where there is something behind it, so the list
    /// does not advertise a breakdown that would turn out to be empty.
    @ViewBuilder
    private func appRow(_ row: UsageRow) -> some View {
        let isExpanded = model.expandedApps.contains(row.id)
        let active = activeApps
        PopoverRow(row: row,
                   icon: model.icon(for: row),
                   fraction: fraction(of: row.total),
                   isActive: active.contains(row.id) || row.children.contains { active.contains($0.id) },
                   isExpanded: isExpanded,
                   onToggle: row.hasChildren
                       ? { withAnimation(Motion.content) {
                             model.toggleExpanded(row.id)
                         } }
                       : nil)
        if isExpanded {
            ForEach(row.children) { child in
                PopoverRow(row: child, icon: model.icon(for: child),
                           fraction: fraction(of: child.total), isActive: active.contains(child.id),
                           indented: true)
            }
        }
    }

    /// Daemons are collapsed by default. mDNSResponder alone was measured at
    /// 263 MB against a top real app of 6 MB — left inline it would bury
    /// everything the user cares about.
    ///
    /// Rendered through `PopoverRow` like any other row, so the group carries a
    /// bar for its share of the total and puts its chevron on the right where
    /// the app rows put theirs. It used to be the one row shaped differently,
    /// which made it read as a different kind of control than it is.
    private var systemSection: some View {
        // Own bytes stay zero and the daemons hang off it as children, so
        // `total` is the group's total without stating it twice.
        let summary = UsageRow(id: "\u{1}system",
                               displayName: L("System (%@)", String(systemRows.count)),
                               bytesIn: 0, bytesOut: 0,
                               bundlePath: nil, isSystem: true,
                               isActive: false,
                               children: systemRows)
        let active = activeApps
        return VStack(alignment: .leading, spacing: 0) {
            PopoverRow(row: summary,
                       icon: model.icon(for: summary),
                       fraction: fraction(of: systemTotal),
                       isActive: systemRows.contains { active.contains($0.id) },
                       isMuted: true,
                       isExpanded: model.systemExpanded,
                       onToggle: {
                           withAnimation(Motion.content) {
                               model.systemExpanded.toggle()
                           }
                       })
            if model.systemExpanded {
                ForEach(systemRows) { row in
                    PopoverRow(row: row, icon: model.icon(for: row),
                               fraction: fraction(of: row.total), isActive: active.contains(row.id),
                               indented: true)
                }
            }
        }
    }

    /// In the middle of the list's place, which is as tall as every other
    /// view's (#599).
    private var emptyState: some View {
        VStack(spacing: 4) {
            Text(L("No network activity yet"))
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Text(L("Counted while NetworkMonitor is running, on every network"))
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A hotspot is connected but the Mac isn't using it (#355). Warned about here,
/// where someone who just joined one looks, with the why and how behind an ⓘ.
private struct StandbyHotspotLine: View {
    let message: String
    let explanation: String
    /// Not `@State`; see `SettingsPaneState`. Over a row in Settings the ⓘ
    /// appears on hover, but this line has no other way to say there's more.
    @StateObject private var info: RowInfoState = {
        let state = RowInfoState()
        state.isHovering = true
        return state
    }()

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "exclamationmark.triangle.fill")
            // One line, as the lines around it are: the wording is kept short
            // enough to fit, and a long phone name gives way in the middle.
            Text(message)
                .lineLimit(1)
                .truncationMode(.middle)
            RowInfoButton(help: explanation, state: info) { Text(explanation) }
        }
        .font(.system(size: 10))
        .foregroundStyle(.orange)
        .accessibilityElement(children: .combine)
        .accessibilityHint(explanation)
    }
}

/// Fixed row geometry of the popover list, so its height can be derived from
/// the row count instead of measured from the laid-out result.
///
/// The constants are calibrated against what SwiftUI actually lays out — see
/// `runPopoverMetricsTests`, which pins every one of them. They are only correct
/// as long as the row views keep their current padding, so a change to
/// `PopoverRow`'s insets is a change here too, and the tests say so.
public enum PopoverMetrics {

    /// Every row in the list, whatever its level.
    ///
    /// One height for all of them: an app, an adopted child and a system daemon
    /// are the same shape, differing only in indent and icon size, and the two
    /// icon sizes were chosen so the name-over-bar stack is what sets the
    /// height in both cases. That keeps the arithmetic below to one term.
    public static let rowHeight: CGFloat = 42
    /// 4 pt above the first row and below the last.
    public static let listVerticalPadding: CGFloat = 8

    /// Icon beside a top-level row, and beside an indented one.
    ///
    /// Each is sized to contain the name-over-bar stack that sits next to it, so
    /// the text never runs taller than the icon it belongs to — see
    /// `detailStackHeight(indented:)` and the test that pins the relationship.
    public static let iconSize: CGFloat = 32
    public static let childIconSize: CGFloat = 28

    /// Height every row's content occupies, whatever its level.
    ///
    /// Stated rather than derived from the tallest thing in the row. Without it
    /// the row height would follow the icon, so the smaller child icon would make
    /// child rows shorter than app rows and `rowHeight` could no longer be a
    /// single number.
    public static let rowContentHeight: CGFloat = 32

    /// Gap between an app's name and its bar.
    ///
    /// Tight on purpose: the two lines are one unit describing one app, and the
    /// pair has to fit inside the icon's height.
    public static let detailSpacing: CGFloat = 2

    /// Type sizes for the name and the byte figure, at each level.
    public static let nameFontSize: CGFloat = 12
    public static let totalFontSize: CGFloat = 11
    public static let childNameFontSize: CGFloat = 11
    public static let childTotalFontSize: CGFloat = 10
    /// The "↑ 37.3 MB" after a figure (#883): quieter than the figure.
    public static let uploadFontSize: CGFloat = 10
    /// How strong the upload's end of a bar is against its download (#883).
    public static let uploadOpacity: Double = 0.45

    /// Width of a bar at 100%.
    ///
    /// One value for every row, indented or not, so a child's bar is directly
    /// comparable with its parent's — and small enough that the byte figure
    /// following it still fits on the most indented row.
    public static let maxBarWidth: CGFloat = 150
    /// A Data row's, which has its "↑ 37.3 MB" after the figure (#883): what
    /// the row leaves the bar, so the bars keep their shares rather than all
    /// giving way to the same width.
    public static let maxBarWidthWithUpload: CGFloat = 90
    /// A row with a real but tiny share still gets a visible mark, rather than
    /// rounding away to nothing and reading as zero.
    public static let minBarWidth: CGFloat = 3
    public static let barHeight: CGFloat = 5

    /// Height of the name-over-bar stack, from the fonts it is actually drawn in.
    ///
    /// Derived rather than guessed, so shrinking the child type or tightening the
    /// spacing cannot silently push the text past its icon.
    public static func detailStackHeight(indented: Bool) -> CGFloat {
        let name = lineHeight(indented ? childNameFontSize : nameFontSize)
        let figure = lineHeight(indented ? childTotalFontSize : totalFontSize)
        return name + detailSpacing + max(figure, barHeight)
    }

    /// The icon a row of this level sits beside.
    public static func iconSize(indented: Bool) -> CGFloat {
        indented ? childIconSize : iconSize
    }

    static func lineHeight(_ size: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size)
        return font.ascender - font.descender + font.leading
    }
    /// Indent applied to a child row.
    public static let childIndent: CGFloat = 18
    /// Leading inset shared by every row.
    public static let rowHorizontalPadding: CGFloat = 12
    /// Vertical inset above and below a row's content.
    public static let rowVerticalPadding: CGFloat = 5
    /// Gap between the icon and the name-over-bar stack.
    public static let iconSpacing: CGFloat = 10

    /// The popover's width, whatever it shows.
    public static let width: CGFloat = 320
    /// Width held for the disclosure chevron on *every* row, expandable or not,
    /// so a chevron fading in never nudges the row's contents.
    public static let chevronWidth: CGFloat = 10

    /// Tallest the list may grow before it scrolls instead.
    ///
    /// A ceiling rather than a fixed height. `NSPopover` re-anchors itself
    /// whenever its content size changes, so every resize is a chance to be
    /// placed against a menu bar item that has since shifted — capping means a
    /// list long enough to reach it, which is where a day's traffic ends up,
    /// stops resizing altogether.
    ///
    /// Sized so the popover stands about as tall as it did before its header
    /// gained the four buttons, the Open Usage History row and the Settings
    /// footer (#436). That holds six rows whole and part of a seventh, which
    /// is deliberate: a row cut off at the bottom edge is what says there is
    /// more below without spending a whole row saying it.
    public static let maxListHeight: CGFloat = 290

    /// Kept between the content and the frame that holds it, so a list that fits
    /// is never *exactly* the height of its own content.
    ///
    /// Sizing the frame to the content precisely put the scroll view on a knife
    /// edge: measured at content 201.0 in a frame of 201.0, where whether the
    /// thing scrolls comes down to sub-pixel rounding. The model republishes
    /// twice a second, so that coin was flipped twice a second and the overlay
    /// scrollbar strobed in and out. One point of slack settles it, and is not
    /// visible.
    public static let fitSlack: CGFloat = 1

    /// The speed test card, which stands in for the list while it is shown.
    public static let speedCardHeight: CGFloat = 344

    /// The compact speed test, which sits above the list, in every phase.
    public static let speedStripHeight: CGFloat = 76

    /// Height the rows actually occupy, uncapped. Calibrated against SwiftUI's
    /// layout — see `runPopoverMetricsTests`.
    public static func contentHeight(appRows: Int,
                                     expandedChildRows: Int,
                                     systemRowCount: Int,
                                     systemExpanded: Bool) -> CGFloat {
        var rows = appRows + expandedChildRows
        if systemRowCount > 0 {
            rows += 1                                            // the summary
            if systemExpanded { rows += systemRowCount }
        }
        return listVerticalPadding + rowHeight * CGFloat(rows)
    }

    /// Height to give the list's frame: its content plus slack, up to the cap.
    /// `cap` is `maxListHeight` unless something else shares the popover with
    /// the list, as the compact speed test does.
    public static func listHeight(appRows: Int,
                                 expandedChildRows: Int,
                                 systemRowCount: Int,
                                 systemExpanded: Bool,
                                 cap: CGFloat = maxListHeight) -> CGFloat {
        let content = contentHeight(appRows: appRows, expandedChildRows: expandedChildRows,
                                    systemRowCount: systemRowCount,
                                    systemExpanded: systemExpanded)
        return min(content + fitSlack, cap)
    }

    /// Whether the list genuinely has more rows than fit.
    ///
    /// Drives the scrollbar's visibility directly, rather than leaving AppKit to
    /// infer it from a comparison that may be a rounding error either way.
    public static func scrolls(appRows: Int,
                               expandedChildRows: Int,
                               systemRowCount: Int,
                               systemExpanded: Bool,
                               cap: CGFloat = maxListHeight) -> Bool {
        contentHeight(appRows: appRows, expandedChildRows: expandedChildRows,
                      systemRowCount: systemRowCount, systemExpanded: systemExpanded)
            > listHeight(appRows: appRows, expandedChildRows: expandedChildRows,
                         systemRowCount: systemRowCount, systemExpanded: systemExpanded,
                         cap: cap)
    }
}

/// What a row of the popover's lists shows beside its name: an app's icon, or
/// a symbol in a tinted square for a company or a site.
enum PopoverRowIcon {
    case image(NSImage)
    case symbol(String, Color)
    /// A country's flag (#449).
    case text(String)
}

/// One row of the popover's lists, Today's apps, Companies and Ads blocked
/// alike (#436): an icon, the name over a bar, the figure, and a chevron
/// where there's something to open, so all three read and open the same way.
struct PopoverRow: View {
    let title: String
    let value: String
    var isActive = false
    let icon: PopoverRowIcon
    /// This row's share of everything the list accounts for, 0...1.
    let fraction: Double
    var barColor: Color = AppPalette.data
    var indented = false
    /// The System group, which is a heading over other rows rather than an app.
    var isMuted = false
    var isExpanded = false
    /// Non-nil only when the row has a breakdown to show.
    var onToggle: (() -> Void)?
    /// What an ⓘ beside the name explains, shown while the pointer is over
    /// the row, as in Settings; VoiceOver reads it as the name's hint (#856).
    var info: String?
    /// What of `value` went up, shown after it, quieter: "↑ 37.3 MB" (#883).
    /// nil on lists that count something else (Connections, Ads blocked).
    var upload: Int64?
    /// The share of the bar that's upload, drawn paler at its end (#883).
    var uploadShare: Double = 0

    init(title: String, value: String, isActive: Bool = false, icon: PopoverRowIcon, fraction: Double,
         barColor: Color = AppPalette.data, indented: Bool = false, isMuted: Bool = false, isExpanded: Bool = false,
         onToggle: (() -> Void)? = nil, info: String? = nil, upload: Int64? = nil, uploadShare: Double = 0) {
        self.title = title
        self.value = value
        self.isActive = isActive
        self.icon = icon
        self.fraction = fraction
        self.barColor = barColor
        self.indented = indented
        self.isMuted = isMuted
        self.isExpanded = isExpanded
        self.onToggle = onToggle
        self.info = info
        self.upload = upload
        self.uploadShare = uploadShare
    }

    /// An app's row in Today.
    /// `isActive` overrides the row's own, for a row read from History, which
    /// can't know what's moving now (#449).
    /// The VMs' row (#856) brings its ⓘ.
    init(row: UsageRow, icon: NSImage, fraction: Double, isActive: Bool? = nil, indented: Bool = false,
         isMuted: Bool = false, isExpanded: Bool = false, onToggle: (() -> Void)? = nil) {
        self.init(title: row.displayName, value: ByteFormat.bytes(row.total), isActive: isActive ?? row.isActive,
                  // A symbol SwiftUI tints, so it follows Light and Dark as they change.
                  icon: row.id == VirtualMachines.key ? .symbol(VirtualMachines.symbol, AppPalette.data) : .image(icon),
                  fraction: fraction, indented: indented, isMuted: isMuted,
                  isExpanded: isExpanded, onToggle: onToggle,
                  info: row.id == VirtualMachines.key ? VirtualMachines.explanation : nil,
                  upload: row.totalOut,
                  uploadShare: row.total > 0 ? Double(row.totalOut) / Double(row.total) : 0)
    }

    /// Not `@State`, which needs Xcode from the macOS 27 SDK on — see
    /// `SettingsPaneState`.
    @StateObject private var hover = HoverState()
    @StateObject private var infoState = RowInfoState()

    var body: some View {
        if let onToggle {
            Button(action: onToggle) { content }
                .buttonStyle(.plain)
                .onHover { hover.isHovering = $0 }
        } else if info != nil {
            content.onHover { infoState.isHovering = $0 }
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: PopoverMetrics.iconSpacing) {
            if indented { Spacer().frame(width: PopoverMetrics.childIndent) }
            iconView
                // The name is beside it.
                .accessibilityHidden(true)

            // Name over bar, vertically centred against the icon.
            VStack(alignment: .leading, spacing: PopoverMetrics.detailSpacing) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: indented ? PopoverMetrics.childNameFontSize
                                                     : PopoverMetrics.nameFontSize))
                        // Dimmer than a top-level app: a child is a part of the
                        // row above it, not a peer of the rows around it.
                        .foregroundStyle(indented || isMuted
                                         ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .lineLimit(1).truncationMode(.tail)
                        .accessibilityHint(info ?? "")

                    // Live indicator: moved bytes within the last 2 seconds.
                    Circle()
                        .fill(AppPalette.data)
                        .frame(width: 5, height: 5)
                        .opacity(isActive ? 1 : 0)
                    if let info {
                        RowInfoButton(help: info, state: infoState) { Text(info) }
                            .font(.system(size: 11))
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    bar
                    Text(value)
                        .font(.system(size: indented ? PopoverMetrics.childTotalFontSize
                                                     : PopoverMetrics.totalFontSize,
                                      weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(isMuted ? AnyShapeStyle(.secondary)
                                                 : AnyShapeStyle(.primary))
                        // Whole, always: the bar gives way to it (#728).
                        .lineLimit(1)
                        .fixedSize()
                    if let upload {
                        // Quieter than the total it's part of (#883).
                        Text("↑ " + ByteFormat.bytes(upload))
                            .font(.system(size: PopoverMetrics.uploadFontSize))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                            .accessibilityLabel(L("%@ uploaded", ByteFormat.bytes(upload)))
                    }
                }
            }
            // Held to the stack's own height and centred, so the name and the bar
            // stay vertically centred on the icon beside them.
            // As wide as the row leaves it, never wider (#728), so a long name
            // truncates instead of shoving the row about. At a fixed 220 a row
            // was 316 pt wide, and beside a 17 pt scroll bar that made the
            // list, and the header centred on it, wider than the popover.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .frame(height: PopoverMetrics.detailStackHeight(indented: indented))

            // Faint at rest, full strength when pointed at or open. Only rows
            // with something behind them get one, so the chevron doubles as the
            // answer to "which of these can I open?" — invisible until hover,
            // that question could only be answered by sweeping the whole list.
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .opacity(chevronOpacity)
                .frame(width: PopoverMetrics.chevronWidth)
        }
        .frame(height: PopoverMetrics.rowContentHeight)
        .padding(.horizontal, PopoverMetrics.rowHorizontalPadding)
        .padding(.vertical, PopoverMetrics.rowVerticalPadding)
        // Drawn as a background rather than inside the HStack so it spans the
        // row's vertical padding too, making one continuous line down a run of
        // children instead of a dashed stack of segments.
        .background(alignment: .leading) { rail }
        // The whole row is the hit target, not just the chevron.
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var iconView: some View {
        let size = PopoverMetrics.iconSize(indented: indented)
        switch icon {
        case .image(let image):
            Image(nsImage: image)
                .resizable()
                .frame(width: size, height: size)
        case .symbol(let name, let color):
            Image(systemName: name)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(color)
                .frame(width: size - 4, height: size - 4)
                .background(RoundedRectangle(cornerRadius: 7).fill(color.opacity(0.15)))
                .frame(width: size, height: size)
        case .text(let text):
            Text(text)
                .font(.system(size: size * 0.6))
                .frame(width: size, height: size)
        }
    }

    /// This row's share of the total, drawn to scale.
    ///
    /// Animated on width so a figure ticking up slides the bar out rather than
    /// snapping it. The rows are rebuilt from scratch on every sample, so the
    /// animation is attached to the value and not to the transaction that
    /// produced it — `withAnimation` at the call site would not survive a row
    /// being replaced.
    ///
    /// Download first, in the row's colour, then upload paler at its end
    /// (#883), as the chart draws uploads paler below its line.
    private var bar: some View {
        Capsule()
            .fill(barColor.opacity(isMuted ? 0.5 : 1))
            .frame(minWidth: PopoverMetrics.minBarWidth, maxWidth: barWidth)
            .frame(height: PopoverMetrics.barHeight)
            .mask {
                GeometryReader { geometry in
                    let share = min(max(uploadShare.isFinite ? uploadShare : 0, 0), 1)
                    HStack(spacing: 0) {
                        Rectangle().frame(width: geometry.size.width * (1 - share))
                        Rectangle().opacity(PopoverMetrics.uploadOpacity)
                    }
                }
            }
            .animation(.easeOut(duration: 0.45), value: barWidth)
    }

    private var barWidth: CGFloat {
        guard fraction.isFinite else { return PopoverMetrics.minBarWidth }
        let share = min(max(fraction, 0), 1)
        let most = upload == nil ? PopoverMetrics.maxBarWidth : PopoverMetrics.maxBarWidthWithUpload
        return max(PopoverMetrics.minBarWidth, most * share)
    }

    /// Absent on rows with no breakdown, dim at rest, solid on hover or when open.
    private var chevronOpacity: Double {
        guard onToggle != nil else { return 0 }
        return (hover.isHovering || isExpanded) ? 1 : 0.35
    }

    /// Vertical line tying a child to the app it belongs to.
    ///
    /// Indentation alone carried the whole relationship, and 16 pt of it is easy
    /// to miss in a list where every other row is flush — the breakdown looked
    /// like more top-level apps that happened to sit slightly to the right.
    @ViewBuilder
    private var rail: some View {
        if indented {
            Rectangle()
                .fill(.secondary.opacity(0.25))
                .frame(width: 1)
                // Centred under the parent's icon, so the line appears to
                // descend from the app it belongs to.
                .padding(.leading, PopoverMetrics.rowHorizontalPadding
                         + PopoverMetrics.iconSize / 2)
        }
    }
}

/// Whether the pointer is over one row. A class so that `PopoverRow` can own it
/// with `@StateObject`; see its `hover` property.
private final class HoverState: ObservableObject {
    @Published var isHovering = false
}

/// The height of the lines under the popover's buttons (#1004). Not
/// `@State`; see `SettingsPaneState`.
final class PopoverLinesHeight: ObservableObject {
    @Published var value: CGFloat = 0
}

struct PopoverLinesKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
