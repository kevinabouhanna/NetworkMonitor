import AppKit
import FirewallPolicy
import ServerDirectory
import SwiftUI

/// The Connections window: which companies, countries and servers your apps
/// talk to.
///
/// One column, read top to bottom like History: what it's grouped by and which
/// period, what it's narrowed to, how much, and then who, with the map or the
/// chart of when beside it (#798). The list doubles as the filter: a row's
/// Filter narrows the window to it, and the line saying "Showing only …"
/// undoes that.
public struct ConnectionsView: View {
    @ObservedObject var model: ConnectionsViewModel
    @ObservedObject var firewall: FirewallRules
    /// The row the keyboard is on (#546). Not `@State`; see `SettingsPaneState`.
    @StateObject private var cursor = ListCursor()

    public init(model: ConnectionsViewModel) {
        self.model = model
        self.firewall = model.firewall
    }

    public var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: ScopeMetrics.below) {
                RulesNoticeOrOffer(filter: model.filter, firewall: firewall,
                                   offers: model.offersWebsiteNames) { model.offersWebsiteNames = false }
                scopeBar
                band
                if model.showsRules {
                    // Your rules (#592), in place of what was recorded.
                    ConnectionsRulesView(model: model)
                } else {
                    IncomingLine(watch: model.incoming, onShow: model.showIncoming)
                    header
                    // List is only the list, as in the other sections; Both
                    // and Map show the map or the chart (#798).
                    switch shownLayout(width: geometry.size.width) {
                    case .list:
                        list
                    case .map:
                        pane
                    case .both:
                        SideBySide { list } detail: { pane }
                    }
                    Divider()
                    footer
                }
            }
            .padding(.horizontal, ScopeMetrics.inset)
            .padding(.top, ScopeMetrics.top)
            .padding(.bottom, 14)
        }
        .frame(minWidth: ConnectionsMetrics.minWidth, minHeight: ConnectionsMetrics.minHeight)
        .background(periodShortcuts)
        .background(escape)
    }

    /// Escape lets go of the bar picked, then of the narrowest chip (#593),
    /// as in Usage History and Ads and Trackers. Only while there's one, so
    /// Escape still closes search the rest of the time.
    @ViewBuilder private var escape: some View {
        if model.canGoBack {
            Button(L("Show Everything Again")) { model.goBack() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    /// Both needs room for the list and a map worth reading; narrower, it's the
    /// list, and Both comes back when the window is widened.
    private func shownLayout(width: CGFloat) -> ConnectionsViewModel.Layout {
        model.layout == .both && width < ConnectionsMetrics.bothMinWidth ? .list : model.layout
    }

    // MARK: Scope

    /// What the list is grouped by and narrowed to, in one labelled row under
    /// the toolbar. The view, the period and search are in the toolbar itself
    /// (`ConnectionsWindowController`).
    private var scopeBar: some View {
        HStack(spacing: 10) {
            // Rules aren't grouped (#592).
            if !model.showsRules {
                LabelledControl(L("Group by")) {
                    GlassSegmented(name: L("Group by"), options: ConnectionsGrouping.allCases,
                                   selection: Binding(get: { model.grouping }, set: { model.grouping = $0 }),
                                   label: { $0.dimension.plural(model.startedBy) }, size: .small,
                                   help: L("Group the list by company, app or country. A row inside a group narrows the window to it."))
                }
            }
            // What was blocked (#114), and your rules, with how many (#592): in
            // every build, as Ads and Trackers' Overview · Log · Rules is (#638).
            LabelledControl(L("Show")) {
                GlassSegmented(name: L("Show"), options: [ConnectionsShow.traffic, .blocked, .rules],
                               selection: Binding(get: { model.show }, set: { model.show = $0 }),
                               label: { show in
                                   switch show {
                                   case .traffic: return L("Traffic")
                                   case .blocked: return L("Blocked")
                                   case .rules:   return L("Rules (%@)", String(firewall.rules.count))
                                   }
                               }, size: .small,
                               help: L("What your apps sent and received, the connections that were blocked, or your rules"))
            }
            Spacer(minLength: 12)
            // All, Wi-Fi and Hotspot say what they are; no label needed.
            GlassSegmented(name: L("Networks"), options: [nil, .wifi, .hotspot],
                           selection: Binding(get: { model.kind }, set: { model.setKind($0) }),
                           label: { $0?.historyLabel ?? L("All") }, size: .small,
                           help: L("Every connection, Wi-Fi only, or hotspots only"))
        }
        .frame(height: ScopeMetrics.height)
    }

    private var query: String { model.search.trimmingCharacters(in: .whitespaces) }

    /// What the list is narrowed to, in words, with Show everything (#798).
    /// Rules are narrowed only by the search.
    @ViewBuilder private var band: some View {
        let filters = bandFilters
        if !filters.isEmpty {
            // Only what it shows: on Rules, the search, not Traffic's
            // narrowing out of sight (#833 review).
            FilterBand(filters: filters, onShowEverything: model.showsRules ? { model.search = "" } : model.showEverything)
        }
    }

    /// In the order Escape lets go of them from the end: the items, then
    /// the time picked on the chart, then the direction, then who started it. The search stays until it's cleared.
    private var bandFilters: [FilterBand.Filter] {
        var filters: [FilterBand.Filter] = []
        if !query.isEmpty {
            filters.append(.search(query) { model.search = "" })
        }
        guard !model.showsRules else { return filters }
        for item in model.chips {
            filters.append(FilterBand.Filter(id: item.dimension.rawValue, label: item.title,
                                             onClear: { model.clear(item.dimension) }))
        }
        if let span = model.spanTitle {
            filters.append(FilterBand.Filter(id: "span", label: span, onClear: model.clearSpan))
        }
        if let label = model.direction.bandLabel {
            filters.append(FilterBand.Filter(id: "direction", label: label, onClear: { model.direction = .both }))
        }
        if let label = model.startedBy.bandLabel {
            filters.append(FilterBand.Filter(id: "startedBy", label: label, onClear: { model.startedBy = .anyone }))
        }
        return filters
    }

    // MARK: Map or chart

    /// The map, or the chart of the period in its place (#798), with the
    /// switch between them in the top-left corner, opposite the map's zoom
    /// buttons: beside what it changes, so the toolbar keeps its width.
    private var pane: some View {
        ZStack(alignment: .topLeading) {
            switch model.pane {
            case .map:   ConnectionsMap(model: model)
            case .chart: ConnectionsChart(model: model)
            }
            GlassSegmented(name: L("Map or chart"), options: ConnectionsViewModel.Pane.allCases,
                           selection: Binding(get: { model.pane }, set: { model.pane = $0 }),
                           label: { $0.label }, size: .small,
                           help: L("Show where your apps' traffic went, or when"))
                .padding(8)
        }
    }

    // MARK: Header

    /// When, then how much, then who.
    @ViewBuilder private var header: some View {
        let summary = model.summary
        let title = model.spanTitle.map { L("%@, %@", model.title, $0) } ?? model.title
        let companies = summary.companies == 1 ? L("1 company") : L("%@ companies", String(summary.companies))
        let countries = summary.countries == 1 ? L("1 country") : L("%@ countries", String(summary.countries))
        let apps = summary.apps == 1 ? L("1 app") : L("%@ apps", String(summary.apps))
        let servers = summary.servers == 1 ? L("1 server") : L("%@ servers", String(summary.servers))
        let details = model.startedBy == .others
            ? [summary.devices == 1 ? L("1 device") : L("%@ devices", String(summary.devices)), apps]
            : [companies] + (summary.devices > 0 ? [L("%@ came in", String(summary.devices))] : []) + [countries, apps, servers]
        if model.measure == .bytes {
            // The total is the switch between down and up (#955).
            PeriodHeading(title: title, details: details, trailing: AnyView(startedBySwitch)) {
                DirectionSwitch(bytesIn: summary.bytesIn, bytesOut: summary.bytesOut,
                                selection: Binding(get: { model.direction }, set: { model.direction = $0 }))
            }
            if let note = headerNote(summary) {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            PeriodHeading(title: title, figure: summary.total.formatted(),
                          caption: summary.total == 1 ? L("connection blocked") : L("connections blocked"),
                          details: details)
        }
    }

    /// Who opened the connections (#955), on the date's line: the row above
    /// is full at the window's least width.
    private var startedBySwitch: some View {
        LabelledControl(L("Started by")) {
            GlassSegmented(name: L("Started by"), options: StartedBy.allCases,
                           selection: Binding(get: { model.startedBy }, set: { model.startedBy = $0 }),
                           label: { who in
                               switch who {
                               case .anyone:  return L("Anyone")
                               case .thisMac: return L("This Mac")
                               case .others:  return L("Others (%@)", String(model.deviceCount))
                               }
                           }, size: .small,
                           help: L("Every connection, those this Mac's apps opened, or those other devices opened to this Mac, from the internet or your own network"))
        }
    }

    /// What the total leaves out, or holds that your data doesn't.
    private func headerNote(_ summary: ConnectionsSummary) -> String? {
        let own = model.direction.of(in: summary.ownNetworkIn, out: summary.ownNetworkOut)
        var parts: [String] = []
        if own > 0 {
            let bytes = model.direction.format(own)
            parts.append(model.startedBy == .others
                ? L("%@ on your own network, part of this total but not of your data.", bytes)
                : L("%@ on your own network, not in this total.", bytes))
        }
        if let note = model.startedByNote { parts.append(note) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// ⌘← and ⌘→ step through periods, as in History. The toolbar's arrows do
    /// the same with the pointer.
    private var periodShortcuts: some View {
        ZStack {
            Button(L("Previous")) { model.step(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
                .disabled(!model.canStepBack)
            Button(L("Next")) { model.step(1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
                .disabled(!model.canStepForward)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        if model.groups.isEmpty {
            VStack(spacing: 6) {
                Spacer()
                Text(emptyTitle)
                    .font(.system(size: 13, weight: .medium))
                Text(emptyDetail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let largest = model.groups.first?.item.value(model.direction) ?? 1
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // One element per group, its rows inside it. Flattened, the
                        // same company or country under two apps gave the lazy stack
                        // two rows with one identity, and it left a blank where one
                        // group's sections should have been.
                        ForEach(model.groups) { group in
                            VStack(alignment: .leading, spacing: 0) {
                                groupRows(group, largest: largest)
                            }
                        }
                    }
                }
                // One stop, the arrow keys moving through it (#546).
                .listKeys(keyRows, cursor: cursor, name: model.grouping.dimension.plural(model.startedBy), proxy: proxy,
                          open: { row, open in model.setExpanded(row.id, open) },
                          filter: filter)
            }
            .frame(maxHeight: .infinity)
        }
    }

    /// A row inside a group, kept apart from the same item in another group.
    private static func rowID(_ item: ConnectionsItem, in group: ConnectionsGroup,
                              _ section: ConnectionsGroup.Section) -> String {
        group.id + "/" + section.id + "/" + item.id
    }

    /// The sections' rows shown under an open group.
    private func shownItems(_ section: ConnectionsGroup.Section, in group: ConnectionsGroup) -> [ConnectionsItem] {
        model.showingAll.contains(group.id + "/" + section.id)
            ? section.items : Array(section.items.prefix(ConnectionsViewModel.sectionPreview))
    }

    /// The rows shown, in order, as the arrow keys go through them.
    private var keyRows: [KeyRow] {
        model.groups.flatMap { group -> [KeyRow] in
            let open = model.expanded.contains(group.id)
            var rows = [KeyRow(id: group.id, spoken: L("%@, %@", group.item.title, model.spokenShown(group.item.value(model.direction))),
                               isOpen: open, name: group.item.title, isFiltered: model.isChosen(group.item))]
            if open {
                for section in group.sections where !section.items.isEmpty {
                    rows += shownItems(section, in: group).map {
                        KeyRow(id: Self.rowID($0, in: group, section),
                               spoken: L("%@, %@", $0.title, model.spokenShown($0.value(model.direction))), parent: group.id,
                               name: $0.title, isFiltered: model.isChosen($0))
                    }
                }
            }
            return rows
        }
    }

    /// Return on a row, or its Filter button: filters the window to it, or
    /// lets go (#593).
    private func filter(_ row: KeyRow) {
        cursor.id = row.id
        guard let parent = row.parent else {
            if let group = model.groups.first(where: { $0.id == row.id }) { model.toggleFilter(group.item) }
            return
        }
        guard let group = model.groups.first(where: { $0.id == parent }) else { return }
        for section in group.sections {
            if let item = section.items.first(where: { Self.rowID($0, in: group, section) == row.id }) {
                return model.narrow(to: item, in: group.item)
            }
        }
    }

    private var emptyTitle: String {
        if !model.hasLoaded { return L("Loading…") }
        if !model.search.isEmpty || !model.chips.isEmpty { return L("Nothing matches") }
        if model.startedBy == .others { return model.isBeforeIncoming ? L("Not recorded yet") : L("Nothing came in") }
        let when = model.span == nil ? model.scale.label.lowercased() : L("span")
        return model.measure == .blocked ? L("Nothing blocked in this %@", when) : L("No connections in this %@", when)
    }

    private var emptyDetail: String {
        if !model.hasLoaded { return "" }
        if !query.isEmpty || !model.chips.isEmpty { return L("Choose Show everything to see more.") }
        if model.startedBy == .others {
            if model.isBeforeIncoming { return L("NetworkMonitor didn't record yet who started a connection.") }
            return model.isCurrent && model.scale == .day && model.span == nil
                ? L("No other device has reached this Mac today.") : L("No other device reached this Mac then.")
        }
        if model.measure == .blocked {
            return L("Right-click a company, app, country or server under Traffic to block it.")
        }
        return L("Connections are recorded from this version on, while NetworkMonitor is running.")
    }

    @ViewBuilder
    private func groupRows(_ group: ConnectionsGroup, largest: Int64) -> some View {
        let isOpen = model.expanded.contains(group.id)
        // A click anywhere opens or closes it, as its ▸ does; only its Filter
        // filters (#593), as in every list of the window.
        ConnectionsRow(item: group.item, subtitle: subtitle(for: group.item),
                       icon: model.icon(for: group.item), fraction: fraction(group.item.value(model.direction), of: largest),
                       indent: 0, disclosure: isOpen, rule: group.item.cameIn ? nil : firewall.rule(for: group.item),
                       listed: group.item.cameIn ? nil : model.listed(group.item),
                       isSelected: model.isChosen(group.item),
                       isCurrent: cursor.marks(group.id),
                       onToggleDisclosure: { model.toggle(group.id) },
                       onFilter: { cursor.id = group.id; model.toggleFilter(group.item) },
                       onClick: {
                           cursor.id = group.id
                           withAnimation(.easeInOut(duration: 0.15)) { model.toggle(group.id) }
                       },
                       direction: model.direction, showsUpload: model.measure == .bytes && model.direction == .both,
                       showsCameIn: model.startedBy == .anyone,
                       format: model.formatShown)
            .contextMenu { ruleMenu(for: group.item) }
            .id(group.id)
        if isOpen {
            ForEach(group.sections.filter { !$0.items.isEmpty }) { section in
                sectionRows(section, in: group)
            }
        }
    }

    @ViewBuilder
    private func sectionRows(_ section: ConnectionsGroup.Section, in group: ConnectionsGroup) -> some View {
        let sectionID = group.id + "/" + section.id
        let shown = shownItems(section, in: group)
        let largest = section.items.first?.value(model.direction) ?? 1
        Text(L("%@ · %@", section.dimension.plural(model.startedBy), String(section.items.count)))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 38)
            .padding(.top, 6)
            .padding(.bottom, 2)
        ForEach(shown) { item in
            let id = Self.rowID(item, in: group, section)
            ConnectionsRow(item: item, subtitle: subtitle(for: item), icon: model.icon(for: item),
                           fraction: fraction(item.value(model.direction), of: largest), indent: 1, disclosure: nil,
                           rule: item.cameIn ? nil : firewall.rule(for: item),
                           listed: item.cameIn ? nil : model.listed(item),
                           isSelected: model.isChosen(item),
                           isCurrent: cursor.marks(id),
                           onToggleDisclosure: {},
                           onFilter: { cursor.id = id; model.narrow(to: item, in: group.item) },
                           onClick: { cursor.id = id },
                           direction: model.direction, showsUpload: model.measure == .bytes && model.direction == .both,
                       showsCameIn: model.startedBy == .anyone,
                       format: model.formatShown)
                .contextMenu { ruleMenu(for: item) }
                .id(id)
        }
        if section.items.count > shown.count {
            Button(L("Show all %@", String(section.items.count))) { model.showingAll.insert(sectionID) }
                .buttonStyle(.link)
                .font(.system(size: 11))
                .padding(.leading, 46)
                .padding(.vertical, 4)
        }
    }

    // MARK: Rules

    /// Right-click a row (#114): block it, block it on hotspots, or always
    /// allow it. The one it has is ticked. In every build, as Ads and
    /// Trackers' menus are (#638): the rule is saved in the shared settings,
    /// which the installed filter follows.
    @ViewBuilder
    private func ruleMenu(for item: ConnectionsItem) -> some View {
        if FirewallRules.canHaveRule(item), let name = FirewallRules.serverName(of: item) {
            siteRuleMenu(for: item, name: name)
        } else if FirewallRules.canHaveRule(item) {
            let current = firewall.rule(for: item)
            ForEach(RuleAction.allCases, id: \.self) { action in
                Toggle(Self.menuTitle(action, item.title), isOn: Binding(
                    get: { current?.action == action && current?.network == nil },
                    set: { isOn in
                        if isOn { model.setRule(action, for: item) } else if let current { firewall.remove(current) }
                    }))
            }
            // Only on the network the Mac is on (#200).
            if let network = model.currentNetwork {
                Toggle(L("Block “%@” on “%@”", item.title, network.name), isOn: Binding(
                    get: { current?.action == .block && current?.network == network.id },
                    set: { isOn in
                        if isOn {
                            model.setRule(.block, for: item, onThisNetwork: true)
                        } else if let current {
                            firewall.remove(current)
                        }
                    }))
            }
            if let current {
                Divider()
                Button(L("Remove Rule")) { firewall.remove(current) }
            }
        }
    }

    /// A server with a name is ruled by name, not by its address, which a
    /// CDN changes (#197): the name itself, or the whole site, for each action.
    @ViewBuilder
    private func siteRuleMenu(for item: ConnectionsItem, name: String) -> some View {
        let current = firewall.rule(for: item)
        let scopes = FirewallRules.siteScopes(for: name)
        ForEach(RuleAction.allCases, id: \.self) { action in
            if scopes.count == 1 {
                Toggle(Self.menuTitle(action, name), isOn: siteBinding(action, scopes[0], name, current))
            } else {
                Menu(Self.menuTitle(action)) {
                    ForEach(scopes, id: \.self) { domain in
                        Toggle(domain == name ? name : L("All of *.%@", domain),
                               isOn: siteBinding(action, domain, name, current))
                    }
                }
            }
        }
        // Only on the network the Mac is on (#200).
        if let network = model.currentNetwork {
            if scopes.count == 1 {
                Toggle(L("Block “%@” on “%@”", name, network.name),
                       isOn: siteBinding(.block, scopes[0], name, current, network: network))
            } else {
                Menu(L("Block on “%@”", network.name)) {
                    ForEach(scopes, id: \.self) { domain in
                        Toggle(domain == name ? name : L("All of *.%@", domain),
                               isOn: siteBinding(.block, domain, name, current, network: network))
                    }
                }
            }
        }
        if let current {
            Divider()
            Button(L("Remove Rule")) { firewall.remove(current) }
        }
    }

    private func siteBinding(_ action: RuleAction, _ domain: String, _ name: String,
                             _ current: FirewallRule?, network: FirewallRules.CurrentNetwork? = nil) -> Binding<Bool> {
        Binding(
            get: {
                current?.subject == .site && current?.key == domain && current?.action == action
                    && current?.network == network?.id
            },
            set: { isOn in
                if isOn {
                    model.setSiteRule(action, domain: domain, forName: name, onThisNetwork: network != nil)
                } else if let current {
                    firewall.remove(current)
                }
            })
    }

    /// A submenu's title, whose items name what it applies to.
    static func menuTitle(_ action: RuleAction) -> String {
        switch action {
        case .block:           return L("Block")
        case .blockOnHotspots: return L("Block on Hotspots")
        case .allow:           return L("Always Allow")
        }
    }

    static func menuTitle(_ action: RuleAction, _ title: String) -> String {
        switch action {
        case .block:           return L("Block “%@”", title)
        case .blockOnHotspots: return L("Block “%@” on Hotspots", title)
        case .allow:           return L("Always Allow “%@”", title)
        }
    }

    private func subtitle(for item: ConnectionsItem) -> String? {
        item.dimension == .app && !item.cameIn ? model.subtitle(forApp: item) : item.subtitle
    }

    private func fraction(_ bytes: Int64, of largest: Int64) -> Double {
        largest > 0 ? Double(bytes) / Double(largest) : 0
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Link(GeoDataUpdater.credit, destination: ServerDirectory.creditURL)
                .font(.system(size: 10))
            Text("·").foregroundStyle(.tertiary)
            Text(L("Everything is named on this Mac: nothing is looked up online."))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
        }
    }
}

/// Above Connections' list: while any of your rules waits on the content
/// filter, the notice that says so (#868), which can't be closed while they
/// do; otherwise website names, offered until closed.
private struct RulesNoticeOrOffer: View {
    @ObservedObject var filter: FilterController
    @ObservedObject var firewall: FirewallRules
    let offers: Bool
    let onClose: () -> Void

    var body: some View {
        if firewall.hasRulesToEnforce, PermissionNotice.filter(filter, for: .rules) != nil {
            FilterNotice(filter: filter, feature: .rules)
        } else if offers {
            WebsiteNamesOffer(filter: filter, onClose: onClose)
        }
    }
}

/// One row: a group at the top level, or an item inside one.
/// Website names, offered where they'd show (#134), while they're off: a
/// slim row above the list, closed for good with its ×.
private struct WebsiteNamesOffer: View {
    @ObservedObject var filter: FilterController
    let onClose: () -> Void

    var body: some View {
        if filter.state.isOffered {
            HStack(alignment: .top, spacing: 10) {
                WebsiteNamesRow(filter: filter)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Close. Connections' settings, behind the gear, still have it."))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

/// What a row's rule says, beside its name: red for blocked, orange for
/// blocked on hotspots, green for always allowed. As an icon where the name
/// needs the room (#534).
struct RuleBadge: View {
    let action: RuleAction
    /// A rule for one network says which (#200).
    var networkTitle: String? = nil
    var iconOnly = false

    var body: some View {
        RowTag(word: (networkTitle.map { L("%@ on %@", action.badge, $0) } ?? action.badge).uppercased(),
               symbol: symbol, color: color, iconOnly: iconOnly)
    }

    private var symbol: String {
        switch action {
        case .block, .blockOnHotspots: return "nosign"
        case .allow:                   return "checkmark.circle.fill"
        }
    }

    private var color: Color {
        if networkTitle != nil { return .orange }
        switch action {
        case .block:           return .red
        case .blockOnHotspots: return .orange
        case .allow:           return .green
        }
    }
}

/// ADS or MALWARE, beside a server a list holds (#176), whether the lists are
/// switched on or not: Connections says what it is either way.
struct ListTag: View {
    let topic: BlocklistTopic
    var iconOnly = false

    var body: some View {
        RowTag(word: tag, symbol: topic == .malware ? "ladybug.fill" : "megaphone.fill", color: color,
               detail: L("On the %@ list, from %@", topic.shownTitle.lowercased(), topic.source),
               iconOnly: iconOnly)
    }

    /// `topic.tag` in the language shown: FirewallPolicy can't call `L` (#433).
    private var tag: String {
        switch topic {
        case .ads:     return L("ADS")
        case .malware: return L("MALWARE")
        }
    }

    private var color: Color { topic == .malware ? .purple : .red }
}

/// A word in a capsule beside a row's name: METERED, HOST, ADS, a rule. Where
/// the name needs the room it's the word's icon, which still says the word
/// to VoiceOver and in its tooltip (#534).
struct RowTag: View {
    let word: String
    let symbol: String
    let color: Color
    /// The tooltip's explanation, after the word.
    var detail: String? = nil
    var iconOnly = false

    var body: some View {
        if let tooltip { capsule.help(tooltip) } else { capsule }
    }

    /// The icon's says its word; the word's says only what explains it.
    private var tooltip: String? {
        guard iconOnly else { return detail }
        return detail.map { L("%@: %@", word, $0) } ?? word
    }

    private var capsule: some View {
        Group {
            if iconOnly {
                Image(systemName: symbol)
                    .font(.system(size: 8, weight: .bold))
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .accessibilityLabel(word)
            } else {
                Text(word)
                    .font(.system(size: 8, weight: .bold))
                    .padding(.horizontal, 4).padding(.vertical, 1)
            }
        }
        .background(color.opacity(0.18), in: Capsule())
        .foregroundStyle(color)
        .fixedSize()
    }
}

/// A row's name and its tags, the name first (#534): the name and the tags'
/// words if they fit; then the name in full with the tags as icons; and only
/// then the name shortened, beside the icons.
struct NameBeforeTags<Name: View, Tags: View>: View {
    @ViewBuilder let name: Name
    @ViewBuilder let tags: (_ iconOnly: Bool) -> Tags

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { name.fixedSize(horizontal: true, vertical: false); tags(false) }
            HStack(spacing: 6) { name.fixedSize(horizontal: true, vertical: false); tags(true) }
            HStack(spacing: 6) { name; tags(true) }
        }
    }
}

private struct ConnectionsRow: View {
    let item: ConnectionsItem
    let subtitle: String?
    let icon: NSImage?
    let fraction: Double
    let indent: Int
    /// nil for a row with nothing to open; otherwise whether it's open.
    let disclosure: Bool?
    /// The person's rule for it, if any (#114).
    let rule: FirewallRule?
    /// A named server on an ad, tracker or malware list (#176).
    let listed: BlocklistTopic?
    /// What the window is filtered to: marked, its Filter button on, as in
    /// Usage History (#593).
    var isSelected = false
    /// The row the keyboard is on (#546).
    var isCurrent = false
    let onToggleDisclosure: () -> Void
    /// Its Filter button (#593).
    let onFilter: () -> Void
    /// A click anywhere on it: opens or closes a company, app or country,
    /// and puts the ring on a row inside one.
    let onClick: () -> Void
    var direction: DataDirection = .both
    /// The upload under the figure and at the bar's end, as in Usage History,
    /// while both directions are shown (#955).
    var showsUpload = false
    /// While both sides are shown: under Others every row came in (#955).
    var showsCameIn = false
    /// Bytes, or blocked connections (#114).
    var format: (Int64) -> String = { ByteFormat.bytes($0) }

    /// Not `@State`, which needs Xcode from the macOS 27 SDK on.
    @StateObject private var hover = HistoryRowHover()
    @Environment(\.splitListWidth) private var listWidth
    private var barWidth: CGFloat {
        SplitMetrics.bar(listWidth: listWidth,
                         fixed: ConnectionsMetrics.rowFixed + RowFilterMetrics.rowWidth
                             + (indent > 0 ? ConnectionsMetrics.rowIndent : 0),
                         most: ConnectionsMetrics.rowBarWidth)
    }

    var body: some View {
        HStack(spacing: 8) {
            if indent > 0 { Spacer().frame(width: 22) }
            if let disclosure {
                Button(action: onToggleDisclosure) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(disclosure ? 90 : 0))
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
                // The list is the stop; → and ← open and close a row (#546).
                .focusable(false)
                .accessibilityLabel(disclosure ? L("Collapse") : L("Expand"))
                .accessibilityValue(item.title)
                .foregroundStyle(.secondary)
            } else {
                Spacer().frame(width: 14)
            }
            // The row's name says what it is.
            leading.accessibilityHidden(true)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                NameBeforeTags {
                    Text(item.title)
                        .font(.system(size: 12))
                        .foregroundStyle(indent > 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } tags: { iconOnly in
                    if item.isHost {
                        RowTag(word: L("HOST"), symbol: "server.rack", color: .secondary,
                               detail: L("A network that carries many companies' traffic"), iconOnly: iconOnly)
                    }
                    if item.cameIn, showsCameIn {
                        RowTag(word: L("CAME IN"), symbol: "arrow.down.left", color: .indigo,
                               detail: L("Another device opened it to this Mac"), iconOnly: iconOnly)
                    }
                    if let listed { ListTag(topic: listed, iconOnly: iconOnly) }
                    if let rule { RuleBadge(action: rule.action, networkTitle: rule.networkTitle, iconOnly: iconOnly) }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(item.cameIn ? subtitle : "")
                }
            }
            Spacer(minLength: 12)
            bar
                .frame(width: barWidth, alignment: .leading)
            VStack(alignment: .trailing, spacing: -1) {
                Text(format(item.value(direction)))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                if showsUpload {
                    Text("↑ " + ByteFormat.bytes(item.bytesOut))
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityLabel(L("%@ uploaded", ByteFormat.bytes(item.bytesOut)))
                }
            }
            .frame(width: 76, alignment: .trailing)
            RowFilterButton(name: item.title, isOn: isSelected, isLit: hover.isHovering || isCurrent,
                            action: onFilter)
        }
        .padding(.horizontal, 8)
        .frame(height: (subtitle?.isEmpty ?? true) ? 30 : 38)
        .listRow(isFiltered: isSelected, isCurrent: isCurrent, hover: hover,
                 help: ListRowHelp.click(opens: disclosure), onClick: onClick)
    }

    @ViewBuilder
    private var leading: some View {
        if let icon {
            Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
        } else if let symbol = item.symbol {
            Text(symbol).font(.system(size: 14))
        } else {
            Image(systemName: systemSymbol)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var systemSymbol: String {
        if item.cameIn, item.dimension != .app {
            return item.isOwnNetwork ? (item.dimension == .country ? "house" : "laptopcomputer.and.iphone") : "globe"
        }
        switch item.dimension {
        case .company:
            if item.key == ConnectionsReport.unknownKey { return "questionmark.circle" }
            if item.key == ConnectionsReport.otherKey { return "ellipsis.circle" }
            return item.isHost ? "server.rack" : "building.2"
        case .app:     return "gearshape"
        case .country: return "globe"
        case .server:  return "point.3.connected.trianglepath.dotted"
        }
    }

    private var bar: some View {
        let width = max(3, barWidth * min(max(fraction, 0), 1))
        let share = showsUpload && item.total > 0 ? Double(item.bytesOut) / Double(item.total) : 0
        return HStack(spacing: 0) {
            Rectangle().fill(AppPalette.connections).frame(width: width * (1 - share))
            // Paler for what went up, as in Usage History (#883).
            Rectangle().fill(AppPalette.connections.opacity(PopoverMetrics.uploadOpacity))
        }
        .frame(width: width, height: 6)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .opacity(indent > 0 ? 0.55 : 0.85)
    }
}

/// The period's traffic to servers, one bar per hour, day or month, in the
/// map's place when Chart is chosen (#798). Drag across it, or click a bar,
/// to narrow the list to that span; it stays narrowed in List, where the
/// line under the switches says so.
private struct ConnectionsChart: View {
    @ObservedObject var model: ConnectionsViewModel

    var body: some View {
        let bins = model.bins
        let largest = max(bins.map { $0.value(model.direction) }.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Click a bar, or drag across bars, to show only that time."))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: 3) {
                    bars(bins, largest: largest)
                    axis(bins)
                }
                // No figures over an empty chart: "1 B" would be made up.
                if bins.contains(where: { $0.value(model.direction) > 0 }) { scale(largest) }
            }
        }
        .padding(.top, 40)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .splitCard()
    }

    private func bars(_ bins: [ConnectionsViewModel.Bin], largest: Int64) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width / CGFloat(max(bins.count, 1))
            ZStack(alignment: .bottomLeading) {
                // Lines at the top, the middle and the bottom, as the
                // figures on the right name them.
                VStack(spacing: 0) {
                    ForEach(0..<2, id: \.self) { _ in
                        Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 1)
                        Spacer(minLength: 0)
                    }
                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 1)
                }
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(bins.enumerated()), id: \.element.id) { index, bin in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(color(for: index))
                            .frame(width: max(min(width - 2, 24), 1),
                                   height: bin.value(model.direction) > 0
                                       ? max(2, geometry.size.height * CGFloat(Double(bin.value(model.direction)) / Double(largest)))
                                       : 1)
                            .frame(width: width, height: geometry.size.height, alignment: .bottom)
                            .help(L("%@: %@", HistoryFormat.binTitle(bin.interval, scale: model.scale),
                                    model.formatShown(bin.value(model.direction))))
                            // Each bar read, and picked, with VoiceOver as a
                            // click picks it (#833 review).
                            .accessibilityElement()
                            .accessibilityLabel(L("%@: %@", HistoryFormat.binTitle(bin.interval, scale: model.scale),
                                                  model.spokenShown(bin.value(model.direction))))
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { model.pick(index...index) }
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let first = index(at: value.startLocation.x, width: width, count: bins.count)
                        let last = index(at: value.location.x, width: width, count: bins.count)
                        model.dragging = min(first, last)...max(first, last)
                    }
                    .onEnded { _ in
                        if let picked = model.dragging { model.pick(picked) }
                        model.dragging = nil
                    })
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Chart of the period, bar by bar. Click a bar, or drag across bars, to show only that time."))
    }

    private func axis(_ bins: [ConnectionsViewModel.Bin]) -> some View {
        let marks = bins.isEmpty ? [] : Array(Set([0, bins.count / 2, bins.count - 1])).sorted()
        return HStack {
            ForEach(marks, id: \.self) { index in
                Text(HistoryFormat.axisLabel(bins[index].interval.start, scale: model.scale))
                if index != marks.last { Spacer() }
            }
        }
        .font(.system(size: 9))
        .foregroundStyle(.secondary)
        .frame(height: 12)
    }

    /// The top line's figure and the middle's, beside the bars.
    private func scale(_ largest: Int64) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.format(largest))
            Spacer(minLength: 0)
            Text(model.format(largest / 2))
            Spacer(minLength: 0)
            Text(model.format(0))
            Spacer().frame(height: 15)
        }
        .font(.system(size: 9))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .frame(width: 58, alignment: .leading)
        .offset(y: -6)
    }

    private func index(at x: CGFloat, width: CGFloat, count: Int) -> Int {
        guard count > 0, width > 0 else { return 0 }
        return min(max(Int(x / width), 0), count - 1)
    }

    private func color(for index: Int) -> Color {
        let picked = model.dragging ?? model.span
        guard let picked else { return AppPalette.connections.opacity(0.75) }
        return picked.contains(index) ? AppPalette.connections : Color.secondary.opacity(0.3)
    }
}

enum ConnectionsMetrics {
    /// Wide enough for the toolbar, which overflows below 920 with search open
    /// (#315, #436; `make design-shots` with `--measure`): no control is ever
    /// hidden in the toolbar's » menu.
    static let minWidth: CGFloat = 920
    static let minHeight: CGFloat = 520
    static let rowBarWidth: CGFloat = 140
    /// A row's width besides its name and bar: 8 pt padding each side, the
    /// disclosure (14), the icon (18), five 8 pt gaps, the least space before
    /// the bar (12) and the figure (76).
    static let rowFixed: CGFloat = 16 + 14 + 18 + 5 * 8 + 12 + 76
    /// An indented row's indent and its gap.
    static let rowIndent: CGFloat = 22 + 8
    /// Below this, Both shows the list alone.
    static let bothMinWidth: CGFloat = 900
}
