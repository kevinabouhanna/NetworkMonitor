import AppKit
import Charts
import SwiftUI

/// The Usage History window.
///
/// One column, read top to bottom: which period, what it is narrowed to, how
/// much, when, and then who — apps, networks or visits. The lists double as the
/// filters: clicking a row narrows the whole window to it, chart included, and
/// its chip above the chart undoes that. That replaces a row of pop-up menus
/// with the list the user was already reading.
public struct HistoryView: View {
    @ObservedObject var model: HistoryViewModel
    /// The row the keyboard is on (#546). Not `@State`; see `SettingsPaneState`.
    @StateObject private var cursor = ListCursor()

    public init(model: HistoryViewModel) {
        self.model = model
    }

    private var report: HistoryReport { model.report }

    public var body: some View {
        VStack(alignment: .leading, spacing: ScopeMetrics.below) {
            scopeBar
            band
            WiFiNamesNotice(model: model, wifiNames: model.wifiNames)
            heading
            // The toolbar's View (#524): the list on the left and the chart
            // on the right, the chart's legend under it, as Connections has
            // its list and map (#534).
            switch model.layout {
            case .both:
                SideBySide {
                    listStack
                } detail: {
                    VStack(alignment: .leading, spacing: 10) {
                        GeometryReader { geometry in
                            HistoryChart(model: model, height: geometry.size.height, width: geometry.size.width)
                        }
                        legend
                    }
                    .padding(12)
                    .splitCard()
                }
            case .list:
                legend
                Divider()
                listStack
            case .chart:
                GeometryReader { geometry in
                    HistoryChart(model: model, height: geometry.size.height)
                }
                .frame(minHeight: HistoryMetrics.chartHeight, maxHeight: .infinity)
                legend
            }
            Divider()
            footer
        }
        .padding(.horizontal, ScopeMetrics.inset)
        .padding(.top, ScopeMetrics.top)
        .padding(.bottom, 14)
        .background(periodShortcuts)
        .background(escape)
        .frame(minWidth: HistoryMetrics.windowMinWidth, minHeight: HistoryMetrics.windowMinHeight)
    }

    /// Overlapping while one tab's list gives way to another's.
    private var listStack: some View {
        ZStack(alignment: .top) { list }
    }

    // MARK: Scope

    /// What the list shows and which networks, in one row under the toolbar,
    /// as Connections has it (#436). The period, ‹ Today › and the gear are in
    /// the window's toolbar (`HistoryWindowController`).
    private var scopeBar: some View {
        HStack(spacing: 10) {
            // Which list, while there's one to show (#524).
            if model.layout.showsList {
                LabelledControl(L("Show")) {
                    GlassSegmented(name: L("Show"), options: HistoryViewModel.Tab.allCases, selection: $model.tab,
                                   label: { $0.label }, size: .small,
                                   help: L("Apps, networks or each visit to a network. A row narrows the window to it."))
                }
            }
            Spacer(minLength: 12)
            // Wi-Fi and Hotspot, the two kinds asked for in #70. Ethernet and
            // Other stay under All, and on the Networks list.
            GlassSegmented(name: L("Networks"), options: [nil, .wifi, .hotspot],
                           selection: Binding(get: { model.kind }, set: { model.kind = $0 }),
                           label: { $0?.historyLabel ?? L("All") }, size: .small,
                           help: L("Every connection, Wi-Fi only, or hotspots only"))
        }
        .frame(height: ScopeMetrics.height)
    }

    /// ⌘← and ⌘→ step through periods, as in Connections. The toolbar's arrows
    /// do the same with the pointer.
    private var periodShortcuts: some View {
        ZStack {
            Button(L("Previous Period")) { model.step(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
                .disabled(!model.canStepBack)
            Button(L("Next Period")) { model.step(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
                .disabled(!model.canStepForward)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// Escape lets go of the latest choice (#593), as a click on its row or
    /// its chip does, in every list of the window. Only while there's one,
    /// so Escape still closes search the rest of the time.
    @ViewBuilder private var escape: some View {
        if model.canGoBack {
            Button(L("Show Everything Again")) { model.goBack() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    // MARK: Filters

    /// What History is narrowed to, in words, with Show everything (#798),
    /// as Connections and Ads and Trackers say theirs.
    @ViewBuilder
    private var band: some View {
        let filters = bandFilters
        if !filters.isEmpty {
            FilterBand(filters: filters, onShowEverything: model.showEverything)
        }
    }

    private var bandFilters: [FilterBand.Filter] {
        var filters: [FilterBand.Filter] = []
        if !query.isEmpty {
            filters.append(.search(query) { model.search = "" })
        }
        if let name = model.filteredAppName {
            filters.append(FilterBand.Filter(id: "app", label: name, onClear: model.clearApp))
        }
        if let name = model.filteredNetworkName {
            filters.append(FilterBand.Filter(id: "network", label: name, onClear: model.clearNetwork))
        }
        if let session = model.filteredSession {
            filters.append(FilterBand.Filter(
                id: "session",
                label: model.networkName(session.networkID, defaultLabel: session.defaultLabel)
                    + " · " + HistoryFormat.sessionSpan(session),
                onClear: model.clearSession))
        } else if model.filter.sessionID != nil {
            filters.append(FilterBand.Filter(id: "session", label: L("Session"), onClear: model.clearSession))
        }
        if let label = model.direction.bandLabel {
            filters.append(FilterBand.Filter(id: "direction", label: label, onClear: { model.direction = .both }))
        }
        return filters
    }

    // MARK: Heading

    /// The period's name, then the total, what went down and what went up,
    /// which are the switch between them (#883, #955), then what was metered and the daily average as one quieter line.
    private var heading: some View {
        var details: [String] = []
        // Only when there's some: "0 B on metered connections" says nothing.
        // It isn't kept by direction.
        if model.direction == .both && model.kind == nil && report.meteredBytes > 0 {
            details.append(L("%@ on metered connections", ByteFormat.bytes(report.meteredBytes)))
        }
        if model.scale != .day {
            let days = report.period.elapsedDays(now: Date())
            if days > 0 { details.append(L("%@ a day on average", figure(report.total, up: report.bytesOut, over: days))) }
        }
        return PeriodHeading(title: model.title, details: details) {
            DirectionSwitch(bytesIn: report.bytesIn, bytesOut: report.bytesOut,
                            selection: Binding(get: { model.direction }, set: { model.direction = $0 }))
        }
    }

    /// What of a figure is shown (#955), with its arrow when it's one direction.
    private func value(_ total: Int64, up: Int64) -> Int64 { model.direction.of(total: total, up: up) }
    private func figure(_ total: Int64, up: Int64, over days: Int = 1) -> String {
        model.direction.format(value(total, up: up) / Int64(max(days, 1)))
    }
    /// The upload under a row's figure and at its bar's end: only beside the total.
    private func upload(_ up: Int64) -> Int64? { model.direction == .both ? up : nil }
    private func uploadShare(_ up: Int64, of total: Int64) -> Double {
        model.direction == .both ? Self.share(up, of: total) : 0
    }

    // MARK: Legend

    /// Each network type with its total for the period. Doubles as the chart's
    /// table of values, so no figure is only readable by hovering.
    private var legend: some View {
        HStack(spacing: 18) {
            ForEach(NetworkFingerprint.Kind.charted, id: \.self) { kind in
                let bytes = model.bytes(of: kind)
                if bytes > 0 {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(HistoryPalette.color(for: kind))
                            .frame(width: 10, height: 10)
                        Text(kind.historyLabel)
                            .foregroundStyle(.secondary)
                        Text(model.direction.format(bytes))
                            .monospacedDigit()
                    }
                    .font(.system(size: 11))
                }
            }
            // What hangs below the line (#883).
            if model.direction == .both && report.bytesOut > 0 {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(HistoryPalette.color(for: mainKind, upload: true))
                        .frame(width: 10, height: 10)
                    Text(L("Uploaded, below the line"))
                        .foregroundStyle(.secondary)
                    Text(ByteFormat.bytes(report.bytesOut))
                        .monospacedDigit()
                }
                .font(.system(size: 11))
            }
            Spacer()
        }
        .frame(height: 14)
    }

    /// The period's biggest network type: the upload swatch's colour, as
    /// most of what's below the line is.
    private var mainKind: NetworkFingerprint.Kind {
        NetworkFingerprint.Kind.charted.max { (report.byKind[$0] ?? 0) < (report.byKind[$1] ?? 0) } ?? .wifi
    }

    // MARK: Lists

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    switch model.tab {
                    case .apps:     appRows
                    case .networks: networkRows
                    case .sessions: sessionRows
                    }
                }
            }
            // One stop, the arrow keys moving through it (#546).
            .listKeys(keyRows, cursor: cursor, name: model.tab.label, proxy: proxy,
                      open: { row, open in model.setExpanded(row.id, open) },
                      filter: filter)
        }
        .frame(minHeight: HistoryMetrics.listMinHeight, maxHeight: .infinity)
        .overlay {
            if isListEmpty { emptyList }
        }
        // Another tab's list fades in as the switch's pill slides (#436).
        .id(model.tab)
        .transition(Motion.swap)
    }

    /// The row everything System does sits under.
    static let systemID = HistoryViewModel.systemID

    /// The rows shown, in order, as the arrow keys go through them.
    private var keyRows: [KeyRow] {
        switch model.tab {
        case .apps:
            var rows: [KeyRow] = []
            func appRow(_ app: UsageRow, parent: String? = nil, opens: Bool? = nil) -> KeyRow {
                KeyRow(id: app.id, spoken: spoken(app.displayName, app.total, up: app.totalOut),
                       parent: parent, isOpen: opens, name: app.displayName,
                       isFiltered: model.filter.appKey == app.id)
            }
            for app in apps {
                let open = model.expandedApps.contains(app.id)
                rows.append(appRow(app, opens: app.hasChildren ? open : nil))
                if open { rows += model.shown(app.children).map { appRow($0, parent: app.id) } }
            }
            if !systemRows.isEmpty {
                // A heading over macOS's own processes: it opens, and has no
                // Filter (#593).
                rows.append(KeyRow(id: Self.systemID,
                                   spoken: spoken(L("System (%@)", String(systemRows.count)),
                                                       report.systemTotal,
                                                       up: systemUp),
                                   isOpen: model.systemExpanded, isFiltered: nil))
                if model.systemExpanded { rows += systemRows.map { appRow($0, parent: Self.systemID) } }
            }
            return rows
        case .networks:
            return networks.map {
                let name = model.networkName($0.id, defaultLabel: $0.defaultLabel)
                return KeyRow(id: $0.id, spoken: spoken(name, $0.bytes, up: $0.bytesOut), name: name,
                              isFiltered: model.filter.networkID == $0.id)
            }
        case .sessions:
            return sessions.map {
                let name = model.networkName($0.session.networkID, defaultLabel: $0.session.defaultLabel)
                return KeyRow(id: String($0.session.id), spoken: spoken(name, $0.bytes, up: $0.bytesOut),
                              name: name, isFiltered: model.filter.sessionID == $0.session.id)
            }
        }
    }

    /// What VoiceOver reads for a row: its name, its total and what of it
    /// went up (#883).
    static func spoken(_ name: String, _ total: Int64, up: Int64) -> String {
        up > 0 ? L("%@, %@, %@ uploaded", name, ByteFormat.bytes(total), ByteFormat.bytes(up))
               : L("%@, %@", name, ByteFormat.bytes(total))
    }

    private func spoken(_ name: String, _ total: Int64, up: Int64) -> String {
        model.direction == .both ? Self.spoken(name, total, up: up)
            : L("%@, %@", name, model.direction.spoken(value(total, up: up)))
    }

    static func share(_ up: Int64, of total: Int64) -> Double {
        total > 0 ? Double(up) / Double(total) : 0
    }

    /// Return on a row, or its Filter button: filters the window to it, or
    /// lets go (#593).
    private func filter(_ row: KeyRow) {
        cursor.id = row.id
        switch model.tab {
        case .apps:
            if row.id != Self.systemID { model.toggleApp(row.id) }
        case .networks:
            model.toggleNetwork(row.id)
        case .sessions:
            if let id = Int64(row.id) { model.toggleSession(id) }
        }
    }

    /// A click on a row: opens or closes one with something inside, and
    /// puts the ring on any other (#593).
    private func click(_ id: String, opens: Bool) {
        cursor.id = id
        if opens { withAnimation(.easeInOut(duration: 0.15)) { model.toggleExpanded(id) } }
    }

    private var isListEmpty: Bool {
        switch model.tab {
        case .apps:     return apps.isEmpty && systemRows.isEmpty
        case .networks: return networks.isEmpty
        case .sessions: return sessions.isEmpty
        }
    }

    // MARK: Search (#436)

    private var query: String { model.search.trimmingCharacters(in: .whitespaces) }

    private func matches(_ name: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    /// An app shows when its name or one of its parts' matches.
    private var apps: [UsageRow] {
        model.shown(report.apps).filter { matches($0.displayName) || $0.children.contains { matches($0.displayName) } }
    }

    private var systemRows: [UsageRow] { model.shown(report.systemRows).filter { matches($0.displayName) } }

    private var networks: [HistoryReport.NetworkTotal] {
        model.shownNetworks.filter { matches(model.networkName($0.id, defaultLabel: $0.defaultLabel)) }
    }

    private var sessions: [HistoryReport.SessionTotal] {
        model.shownSessions.filter {
            matches(model.networkName($0.session.networkID, defaultLabel: $0.session.defaultLabel))
        }
    }

    private var emptyList: some View {
        VStack(spacing: 4) {
            if !query.isEmpty && report.recordingSince != nil {
                Text(L("Nothing matches “%@”", query))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else if !model.hasRead {
                EmptyView()
            } else if report.recordingSince == nil {
                Text(L("No history yet"))
                    .font(.system(size: 13, weight: .medium))
                Text(L("NetworkMonitor keeps every hour from now on, per app and per network."))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Text(L("Nothing used in this period"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Every row's bar is measured against the biggest row on its list.
    private func fraction(_ bytes: Int64, of largest: Int64) -> Double {
        largest > 0 ? Double(bytes) / Double(largest) : 0
    }

    @ViewBuilder
    private var appRows: some View {
        let largest = max((report.apps.map(model.value) + [systemValue]).max() ?? 0, 1)
        ForEach(apps) { row in
            appRow(row, largest: largest, indented: false)
            if model.expandedApps.contains(row.id) {
                ForEach(model.shown(row.children)) { child in
                    appRow(child, largest: largest, indented: true)
                }
            }
        }
        if !systemRows.isEmpty {
            HistoryListRow(
                leading: { AnyView(Image(nsImage: model.icon(for: systemSummary))
                    .resizable().frame(width: 18, height: 18).accessibilityHidden(true)) },
                title: L("System (%@)", String(systemRows.count)),
                subtitle: nil,
                figure: model.direction.format(systemValue),
                upload: upload(systemUp),
                uploadShare: uploadShare(systemUp, of: report.systemTotal),
                fraction: fraction(systemValue, of: largest),
                kinds: systemRows.reduce(into: [:]) {
                    $0.merge($1.kinds(model.direction), uniquingKeysWith: +)
                },
                isMuted: true,
                isSelected: false,
                isCurrent: cursor.marks(Self.systemID),
                disclosure: model.systemExpanded,
                onToggleDisclosure: { model.toggleExpanded(Self.systemID) },
                disclosureTakesFocus: false,
                onClick: { click(Self.systemID, opens: true) })
            .id(Self.systemID)
            if model.systemExpanded {
                ForEach(systemRows) { row in
                    appRow(row, largest: largest, indented: true)
                }
            }
        }
    }

    private var systemUp: Int64 { report.systemRows.reduce(0) { $0 + $1.totalOut } }
    private var systemValue: Int64 { value(report.systemTotal, up: systemUp) }

    private var systemSummary: UsageRow {
        UsageRow(id: "\u{1}system", displayName: "System", bytesIn: 0, bytesOut: 0,
                 bundlePath: nil, isSystem: true, isActive: false)
    }

    private func appRow(_ row: UsageRow, largest: Int64, indented: Bool) -> some View {
        HistoryListRow(
            leading: {
                if row.id == VirtualMachines.key {
                    // Tinted by SwiftUI, so it follows Light and Dark as they change.
                    return AnyView(Image(systemName: VirtualMachines.symbol)
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(AppPalette.data)
                        .frame(width: 18, height: 18)
                        .background(RoundedRectangle(cornerRadius: 4).fill(AppPalette.data.opacity(0.15)))
                        .accessibilityHidden(true))
                }
                return AnyView(Image(nsImage: model.icon(for: row))
                    .resizable().frame(width: 18, height: 18).accessibilityHidden(true))
            },
            title: row.displayName,
            // The VMs' row says what it is (#856): there's no app behind it.
            // So does a background download's label (#898): a name from the
            // log, not an app NetworkMonitor found.
            subtitle: row.id == VirtualMachines.key ? VirtualMachines.historyLine
                : BackgroundClient.label(ofKey: row.id) != nil ? BackgroundClient.historyLine : nil,
            figure: model.direction.format(model.value(row)),
            upload: upload(row.totalOut),
            uploadShare: uploadShare(row.totalOut, of: row.total),
            fraction: fraction(model.value(row), of: largest),
            kinds: row.kinds(model.direction),
            indented: indented,
            isSelected: model.filter.appKey == row.id,
            isCurrent: cursor.marks(row.id),
            disclosure: row.hasChildren && !indented ? model.expandedApps.contains(row.id) : nil,
            onToggleDisclosure: { model.toggleExpanded(row.id) },
            disclosureTakesFocus: false,
            onFilter: { cursor.id = row.id; model.toggleApp(row.id) },
            onClick: { click(row.id, opens: row.hasChildren && !indented) })
            .id(row.id)
    }

    @ViewBuilder
    private var networkRows: some View {
        let largest = max(networks.map { value($0.bytes, up: $0.bytesOut) }.max() ?? 0, 1)
        ForEach(networks) { network in
            HistoryListRow(
                leading: { AnyView(KindBadge(kind: network.kind)) },
                title: model.networkName(network.id, defaultLabel: network.defaultLabel),
                subtitle: nil,
                isMetered: network.isMetered,
                figure: figure(network.bytes, up: network.bytesOut),
                upload: upload(network.bytesOut),
                uploadShare: uploadShare(network.bytesOut, of: network.bytes),
                fraction: fraction(value(network.bytes, up: network.bytesOut), of: largest),
                barColor: HistoryPalette.color(for: network.kind),
                isSelected: model.filter.networkID == network.id,
                isCurrent: cursor.marks(network.id),
                onFilter: { cursor.id = network.id; model.toggleNetwork(network.id) },
                onClick: { click(network.id, opens: false) })
            .id(network.id)
            .contextMenu {
                Button(L("Rename…")) {
                    model.rename(networkID: network.id, defaultLabel: network.defaultLabel,
                                 in: NSApp.keyWindow)
                }
            }
        }
    }

    @ViewBuilder
    private var sessionRows: some View {
        let largest = max(sessions.map { value($0.bytes, up: $0.bytesOut) }.max() ?? 0, 1)
        ForEach(sessions) { total in
            let session = total.session
            let updates = report.updates(in: session.id)
            HistoryListRow(
                leading: { AnyView(KindBadge(kind: session.kind)) },
                title: model.networkName(session.networkID, defaultLabel: session.defaultLabel),
                subtitle: HistoryFormat.sessionSpan(session) + " · "
                    + HistoryFormat.duration(session.end.timeIntervalSince(session.start))
                    + (updates.isEmpty ? "" : " · " + Self.gotThrough(updates.count)),
                isMetered: session.isMetered,
                figure: figure(total.bytes, up: total.bytesOut),
                upload: upload(total.bytesOut),
                uploadShare: uploadShare(total.bytesOut, of: total.bytes),
                fraction: fraction(value(total.bytes, up: total.bytesOut), of: largest),
                barColor: HistoryPalette.color(for: session.kind),
                isSelected: model.filter.sessionID == session.id,
                isCurrent: cursor.marks(String(session.id)),
                onFilter: { cursor.id = String(session.id); model.toggleSession(session.id) },
                onClick: { click(String(session.id), opens: false) })
            .id(String(session.id))
            // Listed once the visit is chosen: what got through on it (#96).
            if model.filter.sessionID == session.id {
                ForEach(updates) { update in
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle").foregroundStyle(.orange)
                        Text(update.label)
                        Spacer(minLength: 8)
                        Text(update.amount).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11))
                    .padding(.leading, 34)
                    .padding(.trailing, 8)
                    .padding(.vertical, 3)
                }
            }
        }
    }

    static func gotThrough(_ count: Int) -> String {
        count == 1 ? L("1 update got through") : L("%@ updates got through", String(count))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Text(L("Every hour is kept on this Mac, per app and per network."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button(L("Export CSV…")) { model.export(in: NSApp.keyWindow) }
        }
    }
}

/// Usage History's settings (#436): how long to keep it, and clearing it. The
/// history itself is in the Usage History window.
struct HistorySettingsPane: View {
    @ObservedObject var model: HistoryViewModel
    let onOpen: () -> Void

    var body: some View {
        Form {
            Section {
                SettingsStatusLine(title: L("%@ used today", ByteFormat.bytes(model.todayTotal)),
                                   detail: L("Every hour is kept on this Mac, per app and per network"),
                                   action: L("Open Usage History…"), help: L("Also ⌘Y"), onAction: onOpen)
            }
            Section {
                LabeledContent(L("Keep history for")) {
                    Picker(L("Keep history for"),
                           selection: Binding(get: { model.retention },
                                              set: { model.requestRetention($0, in: NSApp.keyWindow) })) {
                        ForEach(HistoryRetention.allCases) { retention in
                            Text(retention.label).tag(retention)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                LabeledContent(L("Clear History")) {
                    Button(L("Clear History…")) { model.confirmClear(in: NSApp.keyWindow) }
                }
            } footer: {
                SettingsFootnote(L("Usage History never leaves this Mac. Clearing it can't be undone."))
            }
        }
        .settingsForm()
    }
}

// MARK: - Chart

/// Stacked bars by network type, one per hour, day or month.
///
/// Stacked by hand rather than with `foregroundStyle(by:)`, for two things
/// Swift Charts will not do on its own: a 2 pt gap between the segments of a
/// bar, and rounding only the top of the bar, so it still stands square on
/// the baseline.
private struct HistoryChart: View {
    @ObservedObject var model: HistoryViewModel
    /// The chart's height: fixed above the list, the window's when it's
    /// the chart alone (#524).
    var height: CGFloat = HistoryMetrics.chartHeight
    /// The chart's width, beside the list (#534); otherwise the bars are
    /// as wide as they always were.
    var width: CGFloat?

    private var report: HistoryReport { model.report }

    /// Downloads above the line, uploads below it, on one scale (#883).
    private var axis: HistoryAxis.Mirrored {
        switch model.direction {
        case .both: return HistoryAxis.mirrored(down: report.peakDownload, up: report.peakUpload)
        // One direction alone stands on the line, whichever it is (#955).
        case .down: return HistoryAxis.mirrored(down: report.peakDownload, up: 0)
        case .up:   return HistoryAxis.mirrored(down: report.peakUpload, up: 0)
        }
    }

    private var ticks: [Int64] { axis.ticks }

    private var top: Double { Double(axis.top) }

    private var bottom: Double { Double(axis.bottom) }

    var body: some View {
        Chart {
            ForEach(segments) { segment in
                BarMark(x: .value("Time", segment.binStart, unit: model.scale.binComponent),
                        yStart: .value("Bytes", segment.low),
                        yEnd: .value("Bytes", segment.high),
                        width: .fixed(barWidth))
                    .foregroundStyle(HistoryPalette.color(for: segment.kind,
                                                          dimmed: isDimmed(segment.binStart),
                                                          upload: segment.isUpload))
                    .cornerRadius(segment.roundsTop ? HistoryMetrics.barRadius : 0)
                    .accessibilityLabel(segment.spokenName)
                    .accessibilityValue(ByteFormat.bytes(segment.bytes))
                    // The square half under a rounded end is one mark drawn twice.
                    .accessibilityHidden(segment.isRepeat)
            }
        }
        .chartXScale(domain: report.period.start...report.period.end)
        .chartYScale(domain: -bottom...top)
        .chartYAxis {
            AxisMarks(position: .leading, values: ticks.map(Double.init)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.18))
                AxisValueLabel {
                    if let bytes = value.as(Double.self) {
                        // Below the line, uploads count down from zero too.
                        Text(HistoryAxis.label(Int64(abs(bytes)), inUnitOf: Int64(max(top, bottom))))
                            .font(.system(size: 10))
                            .monospacedDigit()
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: axisDates) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(HistoryFormat.axisLabel(date, scale: model.scale))
                            .font(.system(size: 10))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                hoverLayer(proxy: proxy, geometry: geometry)
            }
        }
        .frame(height: height)
        .accessibilityLabel(model.scale.binComponent == .hour ? L("Usage by hour") : model.scale == .year ? L("Usage by month") : L("Usage by day"))
    }

    // MARK: Geometry

    private var plotWidth: CGFloat {
        (width ?? SettingsMetrics.paneWidth - 40) - HistoryMetrics.yAxisWidth
    }

    /// At most 24 pt, and never more than 60% of a bar's slot.
    private var barWidth: CGFloat {
        let slot = plotWidth / CGFloat(max(report.bins.count, 1))
        return min(HistoryMetrics.maxBarWidth, (slot * 0.6).rounded())
    }

    /// One data unit, in bytes, per point of plot height.
    private var bytesPerPoint: Double {
        (top + bottom) / Double(max(height - HistoryMetrics.xAxisHeight, 1))
    }

    struct Segment: Identifiable {
        let binStart: Date
        let kind: NetworkFingerprint.Kind
        let low: Double
        let high: Double
        let roundsTop: Bool
        /// Below the line: what went up (#883).
        var isUpload = false
        /// The square half drawn again under a rounded end.
        var isRepeat = false
        var bytes: Int64 = 0
        var spokenName = ""
        var id: String {
            "\(binStart.timeIntervalSince1970)-\(kind.rawValue)-\(isUpload)-\(isRepeat)"
        }
    }

    /// Each bar's segments in legend order, from the line outwards, with the
    /// gap taken from the segment beyond it so the bar's height is still its
    /// total. Downloads stand above the line and uploads hang below it (#883).
    ///
    /// The outermost segment is drawn twice: rounded, and again square over
    /// its half nearer the line, which is how a bar gets rounded corners on
    /// its far end only.
    private var segments: [Segment] {
        let gap = HistoryMetrics.segmentGap * bytesPerPoint
        let radius = HistoryMetrics.barRadius * bytesPerPoint
        let axisGap = HistoryMetrics.axisGap * bytesPerPoint
        var result: [Segment] = []
        for bin in report.bins {
            let when = HistoryFormat.binTitle(bin.interval, scale: model.scale)
            for isUpload in [false, true] where model.direction != (isUpload ? .down : .up) {
                let below = isUpload && model.direction == .both
                let parts = NetworkFingerprint.Kind.charted.compactMap { kind -> (NetworkFingerprint.Kind, Int64)? in
                    let up = bin.upByKind[kind] ?? 0
                    let bytes = isUpload ? up : (bin.byKind[kind] ?? 0) - up
                    return bytes > 0 ? (kind, bytes) : nil
                }
                // Uploads start a point below the line, so the two halves
                // never touch.
                var base = below ? axisGap : 0.0
                for (index, part) in parts.enumerated() {
                    let isOuter = index == parts.count - 1
                    let size = Double(part.1)
                    let near = index > 0 && size > 2 * gap ? base + gap : base
                    // A sliver still shows: a real but tiny hour is not zero.
                    let far = max(base + size, near + bytesPerPoint)
                    let sign = below ? -1.0 : 1.0
                    let spoken = isUpload ? L("%@, %@, uploaded", when, part.0.historyLabel)
                                          : L("%@, %@, downloaded", when, part.0.historyLabel)
                    result.append(Segment(binStart: bin.interval.start, kind: part.0,
                                          low: min(sign * near, sign * far), high: max(sign * near, sign * far),
                                          roundsTop: isOuter, isUpload: below,
                                          bytes: part.1, spokenName: spoken))
                    if isOuter && far - near > 2 * radius {
                        let middle = near + (far - near) / 2
                        result.append(Segment(binStart: bin.interval.start, kind: part.0,
                                              low: min(sign * near, sign * middle),
                                              high: max(sign * near, sign * middle),
                                              roundsTop: false, isUpload: below, isRepeat: true,
                                              bytes: part.1, spokenName: spoken))
                    }
                    base += size
                }
            }
        }
        return result
    }

    /// Every bar but the hovered one steps back, so the one being read stands out.
    private func isDimmed(_ binStart: Date) -> Bool {
        model.hoveredBin.map { $0 != binStart } ?? false
    }

    /// Where the x-axis labels go: every third hour of a day, every day of a
    /// week, every seventh of a month, every month of a year — centred under
    /// their bar.
    private var axisDates: [Date] {
        let bins = report.bins
        let stride: Int
        switch model.scale {
        case .day:   stride = 3
        case .week:  stride = 1
        case .month: stride = 7
        case .year:  stride = 1
        }
        return bins.enumerated()
            .filter { $0.offset % stride == 0 }
            .map { $0.element.interval.start + $0.element.interval.duration / 2 }
    }

    // MARK: Hover

    @ViewBuilder
    private func hoverLayer(proxy: ChartProxy, geometry: GeometryProxy) -> some View {
        let plot = plotFrame(proxy, geometry)
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        model.hover(bin(at: location.x - plot.minX, proxy: proxy)?.interval.start)
                    case .ended:
                        model.hover(nil)
                    }
                }
                .onTapGesture { location in
                    if let bin = bin(at: location.x - plot.minX, proxy: proxy), bin.total > 0 {
                        model.open(binStarting: bin.interval.start)
                    }
                }

            if let start = model.hoveredBin,
               let bin = report.bins.first(where: { $0.interval.start == start }),
               let x = proxy.position(forX: bin.interval.start + bin.interval.duration / 2) {
                let width = HistoryMetrics.tooltipWidth
                HistoryTooltip(bin: bin, scale: model.scale,
                               canOpen: model.scale.drillDown != nil && bin.total > 0)
                    .frame(width: width)
                    .position(x: min(max(plot.minX + x, width / 2), geometry.size.width - width / 2),
                              y: tooltipY(for: bin, proxy: proxy, plot: plot))
                    .allowsHitTesting(false)
            }
        }
    }

    /// Above the bar when there is room, otherwise over the top of the plot.
    private func tooltipY(for bin: HistoryReport.Bin, proxy: ChartProxy, plot: CGRect) -> CGFloat {
        let barTop = proxy.position(forY: Double(model.direction == .up ? bin.upload : bin.download)).map { plot.minY + $0 } ?? plot.minY
        let height = HistoryTooltip.height(kinds: bin.byKind.filter { $0.value > 0 }.count
                                               + (bin.total > 0 ? 2 : 0))
        let above = barTop - 8 - height / 2
        return max(above, plot.minY + height / 2)
    }

    private func plotFrame(_ proxy: ChartProxy, _ geometry: GeometryProxy) -> CGRect {
        if #available(macOS 14, *) {
            return proxy.plotFrame.map { geometry[$0] } ?? .zero
        }
        return geometry[proxy.plotAreaFrame]
    }

    private func bin(at x: CGFloat, proxy: ChartProxy) -> HistoryReport.Bin? {
        guard let date: Date = proxy.value(atX: x) else { return nil }
        guard let index = UsageHistory.binIndex(of: date, in: report.bins.map(\.interval.start)),
              report.bins[index].interval.contains(date)
        else { return nil }
        return report.bins[index]
    }
}

/// The hovered bar's figures: the total first, then each network type, then
/// what went down and what went up (#883).
private struct HistoryTooltip: View {
    let bin: HistoryReport.Bin
    let scale: HistoryScale
    let canOpen: Bool

    static func height(kinds: Int) -> CGFloat { ChartTooltip.height(lines: kinds) }

    var body: some View {
        let kinds = NetworkFingerprint.Kind.charted.compactMap { kind -> ChartTooltip.Line? in
            guard let bytes = bin.byKind[kind], bytes > 0 else { return nil }
            return .init(color: HistoryPalette.color(for: kind), value: ByteFormat.bytes(bytes),
                         label: kind.historyLabel)
        }
        let main = NetworkFingerprint.Kind.charted.max { (bin.byKind[$0] ?? 0) < (bin.byKind[$1] ?? 0) } ?? .wifi
        let ways: [ChartTooltip.Line] = bin.total > 0 ? [
            .init(color: HistoryPalette.color(for: main), value: "↓ " + ByteFormat.bytes(bin.download),
                  label: L("downloaded")),
            .init(color: HistoryPalette.color(for: main, upload: true), value: "↑ " + ByteFormat.bytes(bin.upload),
                  label: L("uploaded")),
        ] : []
        ChartTooltip(title: HistoryFormat.binTitle(bin.interval, scale: scale),
                     figure: ByteFormat.bytes(bin.total),
                     lines: kinds + ways)
    }
}

/// A hovered bar's figures, over the chart: when, how much, then each part
/// with its colour. Usage History's and Ads and Trackers' (#536).
struct ChartTooltip: View {
    struct Line: Identifiable {
        let color: Color
        let value: String
        let label: String
        var id: String { label }
    }

    let title: String
    let figure: String
    var lines: [Line] = []

    static func height(lines: Int) -> CGFloat {
        CGFloat(38 + 15 * lines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(figure)
                .font(.system(size: 13, weight: .semibold))
            ForEach(lines) { line in
                HStack(spacing: 5) {
                    Capsule()
                        .fill(line.color)
                        .frame(width: 8, height: 2)
                    Text(line.value)
                        .monospacedDigit()
                    Text(line.label)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 10))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
    }
}

// MARK: - Rows

/// One row of any of the three lists: something on the left, a name, a bar
/// for its share, its figure, and its Filter button (#593). Ads and Trackers'
/// Sites and Apps are made of it too (#536), so a row looks and behaves the
/// same in both: a click opens or closes it, and only Filter filters.
struct HistoryListRow: View {
    let leading: () -> AnyView
    let title: String
    let subtitle: String?
    var isMetered = false
    /// Tags after METERED, as icons when `iconOnly` (Ads' ADS and MALWARE).
    var tags: (_ iconOnly: Bool) -> AnyView = { _ in AnyView(EmptyView()) }
    /// "1.2 GB", or Ads and Trackers' "1,234".
    let figure: String
    /// What of the figure went up, in a quieter column after it, and the
    /// paler end of the bar (#883). nil on Ads and Trackers' lists.
    var upload: Int64? = nil
    /// The share of the figure that went up, 0...1.
    var uploadShare: Double = 0
    let fraction: Double
    /// An app's bytes by network type, which split its bar into the chart's
    /// colours (#70). Empty for Networks and Sessions, which are one type each.
    var kinds: [NetworkFingerprint.Kind: Int64] = [:]
    var indented = false
    var isMuted = false
    /// The network type's colour on the Networks and Sessions lists, so a row
    /// matches its part of the chart. Apps take theirs from `kinds`.
    var barColor: Color = AppPalette.data
    /// Whether the window is filtered to it: marked, its button on.
    let isSelected: Bool
    /// The row the keyboard is on, in a list it moves through (#546).
    var isCurrent = false
    /// nil for a row with nothing to expand; otherwise whether it is open.
    var disclosure: Bool?
    var onToggleDisclosure: () -> Void = {}
    /// Whether Tab stops on the ▸. Not in a list the arrow keys move
    /// through, where → and ← open and close a row (#455).
    var disclosureTakesFocus = true
    /// How a name too long for the row is shortened: a site's in the middle.
    var truncation: Text.TruncationMode = .tail
    /// The bar's usual width: Ads and Trackers' are shorter, so a site's
    /// name and its tags have the room (#536).
    var barMost: CGFloat = HistoryMetrics.rowBarWidth
    /// The figure's column: bytes need 76 pt, Ads and Trackers' counts 48.
    var figureWidth: CGFloat = 76
    /// Its Filter button's action; nil for a row that can't filter (System,
    /// a heading), which keeps the slot empty so the figures line up.
    var onFilter: (() -> Void)? = nil
    /// A click anywhere on it: opens or closes a row with something inside,
    /// and puts the keyboard's ring on any other (#593).
    let onClick: () -> Void

    /// Not `@State`, which needs Xcode from the macOS 27 SDK on.
    @StateObject private var hover = HistoryRowHover()
    @Environment(\.splitListWidth) private var listWidth
    private var barWidth: CGFloat {
        SplitMetrics.bar(listWidth: listWidth,
                         fixed: HistoryMetrics.rowFixed - 76 + figureWidth + RowFilterMetrics.rowWidth
                             + (indented ? HistoryMetrics.rowIndent : 0),
                         most: barMost)
    }

    var body: some View {
        HStack(spacing: 8) {
            if indented { Spacer().frame(width: 22) }
            disclosureButton
            leading()
            VStack(alignment: .leading, spacing: 1) {
                NameBeforeTags {
                    Text(title)
                        .font(.system(size: 12))
                        .foregroundStyle(indented || isMuted
                                         ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .truncationMode(truncation)
                } tags: { iconOnly in
                    if isMetered {
                        RowTag(word: L("METERED"), symbol: "antenna.radiowaves.left.and.right",
                               color: .orange, iconOnly: iconOnly)
                    }
                    tags(iconOnly)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            bar
                .frame(width: barWidth, alignment: .leading)
            // The upload under its figure, quieter (#883), so the name keeps
            // its room.
            VStack(alignment: .trailing, spacing: -1) {
                Text(figure)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                if let upload {
                    Text("↑ " + ByteFormat.bytes(upload))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityLabel(L("%@ uploaded", ByteFormat.bytes(upload)))
                }
            }
            .frame(width: figureWidth, alignment: .trailing)
            if let onFilter {
                RowFilterButton(name: title, isOn: isSelected, isLit: hover.isHovering || isCurrent, action: onFilter)
            } else {
                Spacer().frame(width: RowFilterMetrics.slot)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: subtitle == nil ? 30 : 38)
        .listRow(isFiltered: isSelected, isCurrent: isCurrent, hover: hover,
                 help: ListRowHelp.click(opens: disclosure), onClick: onClick)
    }

    /// The row's share of the biggest row. Split by network type, it reads as
    /// that row's part of the chart: Wi-Fi then Hotspot, left to right, 1 pt
    /// apart as the chart's segments are 2 pt apart.
    private var bar: some View {
        let width = max(3, barWidth * min(max(fraction, 0), 1))
        let total = Double(kinds.values.reduce(0, +))
        let gap: CGFloat = 1
        // Parts under 2 pt read as noise on a short bar, not as a share. The
        // Networks list has the exact split.
        var parts = NetworkFingerprint.Kind.charted.filter { kind in
            total > 0 && Double(kinds[kind] ?? 0) / total * width >= 2
        }
        if parts.isEmpty, let largest = kinds.max(by: { $0.value < $1.value })?.key {
            parts = [largest.charted]
        }
        let room = width - gap * CGFloat(max(parts.count - 1, 0))
        let share = min(max(uploadShare.isFinite ? uploadShare : 0, 0), 1)
        let shown = Double(parts.reduce(0) { $0 + (kinds[$1] ?? 0) })
        return HStack(spacing: gap) {
            if parts.isEmpty {
                HStack(spacing: 0) {
                    Rectangle().fill(barColor).frame(width: width * (1 - share))
                    Rectangle().fill(barColor.opacity(PopoverMetrics.uploadOpacity))
                }
            } else {
                ForEach(parts, id: \.self) { kind in
                    let part = room * Double(kinds[kind] ?? 0) / max(shown, 1)
                    // Each type's upload is its part's paler end (#883), as
                    // it's paler below the chart's line, so no type looks as
                    // if it carried another's.
                    HStack(spacing: 0) {
                        Rectangle().fill(HistoryPalette.color(for: kind))
                            .frame(width: part * (1 - share))
                        Rectangle().fill(HistoryPalette.color(for: kind, upload: true))
                    }
                    .frame(width: part)
                }
            }
        }
        .frame(width: width, height: 5)
        .clipShape(Capsule())
        .opacity(isMuted ? 0.5 : 0.85)
    }

    @ViewBuilder
    private var disclosureButton: some View {
        if let open = disclosure {
            Button(action: { withAnimation(.easeInOut(duration: 0.15)) { onToggleDisclosure() } }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: 12, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tabStop(disclosureTakesFocus)
            .accessibilityLabel(open ? L("Collapse") : L("Expand"))
            // Which row, as Tab goes down them (#455).
            .accessibilityValue(title)
            .foregroundStyle(.secondary)
        } else {
            Spacer().frame(width: 12)
        }
    }
}

final class HistoryRowHover: ObservableObject {
    @Published var isHovering = false
}

/// A network type's chart colour, as a swatch, with its symbol.
private struct KindBadge: View {
    let kind: NetworkFingerprint.Kind

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(HistoryPalette.color(for: kind))
            .frame(width: 18, height: 18)
            .overlay(
                Image(systemName: HistoryPalette.symbol(for: kind))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white))
    }
}

// MARK: - Shared values

enum HistoryMetrics {
    /// The Usage History window (#436): wide enough for its toolbar and the
    /// scope row with search open, measured on the app as #315 asks.
    static let windowMinWidth: CGFloat = 894
    static let windowMinHeight: CGFloat = 560
    /// The list's least height, under the chart.
    static let listMinHeight: CGFloat = 160
    static let chartHeight: CGFloat = 200
    static let xAxisHeight: CGFloat = 22
    static let yAxisWidth: CGFloat = 46
    static let maxBarWidth: CGFloat = 24
    static let barRadius: CGFloat = 3
    static let segmentGap: CGFloat = 2
    static let tooltipWidth: CGFloat = 150
    static let listHeight: CGFloat = 220
    static let rowBarWidth: CGFloat = 150
    /// A list row's width besides its name and bar: 8 pt padding each side,
    /// the disclosure (12), what's on the left (18), five 8 pt gaps, the
    /// least space before the bar (12) and the figure (76).
    static let rowFixed: CGFloat = 16 + 12 + 18 + 5 * 8 + 12 + 76
    /// An indented row's indent and its gap.
    static let rowIndent: CGFloat = 22 + 8
    /// The gap between a bar's download above the line and its upload below.
    static let axisGap: CGFloat = 1
}

/// The chart's four colours, one per network type, in light and dark steps.
///
/// Fixed to the type, never to rank, so Hotspot is the same orange whether or
/// not Wi-Fi is in the period. Checked as a set with the data-viz palette
/// validator: adjacent pairs clear the colour-blind separation target in both
/// modes. Two light steps sit under 3:1 against the window, which is why the
/// legend and the Networks list carry every figure as text.
public enum HistoryPalette {

    /// `dimmed` mixes the colour into the window background rather than
    /// lowering its opacity: a bar's top segment is drawn as two overlapping
    /// marks, and two translucent marks would show their overlap.
    ///
    /// `upload` is the paler step drawn below the chart's line and at the end
    /// of a list's bar (#883), mixed the same way.
    public static func color(for kind: NetworkFingerprint.Kind, dimmed: Bool = false,
                             upload: Bool = false) -> Color {
        let fade: CGFloat = upload ? (dimmed ? 0.8 : 0.5) : (dimmed ? 0.55 : 0)
        switch kind.charted {
        // Data is blue everywhere (#436): the kinds of network are shades
        // of it, and a hotspot, the one that costs, is orange.
        case .wifi:     return AppPalette.dynamic(light: 0x1A6BD8, dark: 0x5AA9FF, fade: fade)
        case .hotspot:  return AppPalette.dynamic(light: 0xD9570F, dark: 0xFF9A3D, fade: fade)
        case .ethernet: return AppPalette.dynamic(light: 0x0F4C9E, dark: 0x2F7BE0, fade: fade)
        default:        return AppPalette.dynamic(light: 0x7EA6DA, dark: 0x9CC7FF, fade: fade)
        }
    }

    static func symbol(for kind: NetworkFingerprint.Kind) -> String {
        switch kind.charted {
        case .wifi:     return "wifi"
        case .hotspot:  return "personalhotspot"
        case .ethernet: return "cable.connector.horizontal"
        default:        return "network"
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32, fade: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let color = NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                                green: CGFloat((hex >> 8) & 0xFF) / 255,
                                blue: CGFloat(hex & 0xFF) / 255,
                                alpha: 1)
            guard fade > 0 else { return color }
            // Resolved under the same appearance, so the mix is against the
            // background actually behind the chart.
            var background = NSColor.windowBackgroundColor
            appearance.performAsCurrentDrawingAppearance {
                background = NSColor.windowBackgroundColor.usingColorSpace(.sRGB) ?? background
            }
            return color.blended(withFraction: fade, of: background) ?? color
        })
    }
}

/// Date and duration wording for the window.
enum HistoryFormat {

    static func axisLabel(_ date: Date, scale: HistoryScale) -> String {
        switch scale {
        case .day:   return date.formatted(.dateTime.hour().locale(Localization.shared.locale))
        case .week:  return date.formatted(.dateTime.weekday(.abbreviated).locale(Localization.shared.locale))
        case .month: return date.formatted(.dateTime.day().locale(Localization.shared.locale))
        case .year:  return date.formatted(.dateTime.month(.abbreviated).locale(Localization.shared.locale))
        }
    }

    /// "9 – 10 AM", "Wed, Oct 21", "October 2026".
    static func binTitle(_ interval: DateInterval, scale: HistoryScale) -> String {
        switch scale {
        case .day:
            let formatter = DateIntervalFormatter()
            formatter.locale = Localization.shared.locale
            formatter.dateTemplate = "j"
            return formatter.string(from: interval.start, to: interval.end)
        case .week, .month:
            return interval.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(Localization.shared.locale))
        case .year:
            return interval.start.formatted(.dateTime.month(.wide).year().locale(Localization.shared.locale))
        }
    }

    /// "Today 09:02 – 12:30", "Oct 21, 22:10 – Oct 22, 07:45".
    static func sessionSpan(_ session: HistorySession) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = Localization.shared.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        if Calendar.current.isDate(session.start, inSameDayAs: session.end) {
            let day = Calendar.current.isDateInToday(session.start) ? L("Today")
                : Calendar.current.isDateInYesterday(session.start) ? L("Yesterday")
                : session.start.formatted(.dateTime.month(.abbreviated).day().locale(Localization.shared.locale))
            formatter.dateStyle = .none
            return L("%@, %@", day, formatter.string(from: session.start, to: session.end))
        }
        return formatter.string(from: session.start, to: session.end)
    }

    /// "3 h 28 min", "12 min", "under a minute".
    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds >= 60 else { return L("under a minute") }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 86_400 ? [.day, .hour] : [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? ""
    }
}

/// Wi-Fi networks shown by a code because Location isn't allowed (#868):
/// what's missing, its button, and a close button, since it's an offer.
private struct WiFiNamesNotice: View {
    @ObservedObject var model: HistoryViewModel
    @ObservedObject var wifiNames: WiFiNames

    var body: some View {
        if let notice = model.wifiNamesNotice {
            PermissionNoticeView(notice: notice, onClose: model.closeWiFiNamesNotice) {
                // macOS asks once; once told no, only System Settings can change it.
                if notice.action == .openLocationSettings || !wifiNames.ask() { WiFiNamesRow.openSystemSettings() }
            }
            .onAppear { wifiNames.refresh() }
        }
    }
}
