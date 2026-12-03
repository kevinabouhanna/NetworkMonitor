import AppKit
import FirewallPolicy
import SwiftUI

/// The popover's views: Live, the line above the buttons (#802), and the four
/// buttons (#436), each showing its own view under them without opening a
/// window. Which show, and the buttons' order, are `PopoverLayout`'s.
public enum PopoverSection: String, CaseIterable, Identifiable {
    case live, today, companies, blocked, connection
    public var id: String { rawValue }

    /// Its name, on its button and in Settings.
    public var title: String {
        switch self {
        case .live:       return L("Live")
        case .today:      return L("Data")
        case .companies:  return L("Connections")
        case .blocked:    return L("Ads blocked")
        case .connection: return L("Network")
        }
    }
}

/// The popover's colours: the app's own (#436).
enum PopoverPalette {
    static let data = AppPalette.data
    static let companies = AppPalette.connections
    static let blocked = AppPalette.blocked
    static let hotspot = AppPalette.hotspot
}

extension PopoverMetrics {
    /// The least a view's list is given: a message in place of the rows, and
    /// what Network's view needs under its grouping row's place.
    public static let sectionHeight: CGFloat = 220
    /// The row at the end of a view that opens its window, and the footer.
    public static let openRowHeight: CGFloat = 40
    /// The row above a list that says what it groups by: its small switch
    /// (22) with 10 above and 4 below. Its count's text is shorter than the
    /// switch, so the switch sets it.
    public static let groupingRowHeight: CGFloat = 36
    /// Ads blocked's pause bar (#600): its 40 pt card, 8 above it.
    public static let pauseBarHeight: CGFloat = 48
    /// What each view adds around its list: the grouping row, the line over
    /// the Open row, and the Open row.
    public static let sectionChrome: CGFloat = groupingRowHeight + 1 + openRowHeight
    /// The leading edge the header's switch, its buttons' raised backgrounds
    /// and a list's switch all start from (#436).
    public static let edge: CGFloat = 12

    /// The height of every view under the popover's header (#599): Data,
    /// Connections, Ads blocked and Network alike, from the tallest list any
    /// of the first three would show (`rows`), so moving between them never
    /// changes the popover's size. Sized to each, Network was about 100 points
    /// shorter than a full list, and the popover jumped as `NSPopover`
    /// re-anchored to the new size. The speed test's card, while shown, is the
    /// least it can be.
    public static func sectionAreaHeight(rows: Int, speedCard: Bool = false) -> CGFloat {
        let list = max(listHeight(appRows: rows, expandedChildRows: 0, systemRowCount: 0,
                                  systemExpanded: false),
                       sectionHeight)
        let area = sectionChrome + list
        return speedCard ? max(area, speedCardHeight) : area
    }
}

/// The four buttons across the header: the number that matters, and what it
/// is. The first three cover the period chosen in their views (#449, #812); Network is
/// about now.
struct PopoverButtons: View {
    @Binding var selection: PopoverSection
    /// Not `@State`; see `SettingsPaneState`. A property wrapper, not a macro.
    @Namespace private var raised
    let period: PopoverPeriod
    let data: String
    let connections: String
    let blocked: String
    let blockedIsOn: Bool
    let connection: String
    let isHotspot: Bool
    /// The buttons shown, in the order chosen in Settings (#802).
    var order: [PopoverSection] = PopoverLayout.defaultOrder

    var body: some View {
        HStack(spacing: 2) {
            ForEach(order) { section in
                switch section {
                case .today:
                    button(.today, value: data, label: L("Data"), period: period, color: PopoverPalette.data,
                           help: L("Data your apps used, on every network"))
                case .companies:
                    button(.companies, value: connections, label: L("Connections"), period: period,
                           color: PopoverPalette.companies,
                           help: L("Connections: each app talking to a server counts once"))
                case .blocked:
                    button(.blocked, value: blocked, label: L("Ads blocked"), period: period,
                           color: blockedIsOn ? PopoverPalette.blocked : .primary,
                           help: L("Ads, trackers and malware sites blocked"))
                case .connection:
                    button(.connection, value: connection, label: L("Network"), period: nil,
                           color: isHotspot ? PopoverPalette.hotspot : .primary,
                           help: L("What the Mac is connected to, and whether it's a hotspot"))
                case .live:
                    EmptyView()
                }
            }
        }
    }

    private func button(_ section: PopoverSection, value: String, label: String, period: PopoverPeriod?,
                        color: Color, help: String) -> some View {
        let chosen = selection == section
        return Button { withAnimation(Motion.choice) { selection = section } } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(Motion.content, value: value)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 5)
            .padding(.vertical, 5)
            .background {
                if chosen {
                    // Raised, in the control's own grey: no colour for a state.
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(color.opacity(0.14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(color.opacity(0.35), lineWidth: 1)
                        }
                        .matchedGeometryEffect(id: "raised", in: raised)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(period.map { L("%@ · %@", help, $0.phrase) } ?? help)
        // The period is read with the number, since the switch above isn't
        // read with the buttons: "Data, This week, 38 GB".
        .accessibilityLabel(period.map { L("%@, %@, %@", label, $0.phrase, value) } ?? L("%@, %@", label, value))
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
}

/// A small segmented switch: the popover's period, and what each view
/// groups by (#449).
struct PopoverSwitch<Value: Hashable & Identifiable>: View {
    let name: String
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    /// The period is the larger: it scopes everything under it.
    var size: GlassSegmented<Value>.Size = .regular
    /// The tooltip, given to the switch itself (see `GlassSegmented.help`).
    var help: String? = nil

    var body: some View {
        GlassSegmented(name: name, options: options, selection: $selection, label: label, size: size, help: help)
    }
}

/// Above a view's list: what it groups by, and how many there are (#449).
struct PopoverGroupingRow<Value: Hashable & Identifiable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String
    let count: String
    /// Data's period downloaded and uploaded (#883), shown in the count's
    /// place; the count moves to the switch's tooltip.
    var totals: (down: Int64, up: Int64)?

    var body: some View {
        HStack(spacing: 8) {
            // One switch, whether or not the totals are in yet (#886): two
            // branches made a new one when they came in.
            PopoverSwitch(name: L("Group by"), options: options, selection: $selection, label: label, size: .small,
                          help: totals == nil ? nil : count)
            Spacer(minLength: 4)
            if let totals {
                HStack(spacing: 8) {
                    Text("↓ " + ByteFormat.bytes(totals.down))
                    Text("↑ " + ByteFormat.bytes(totals.up))
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("%@ downloaded, %@ uploaded", ByteFormat.bytes(totals.down),
                                      ByteFormat.bytes(totals.up)))
                // The count it took the place of, still read (#883).
                .accessibilityValue(count)
            } else {
                Text(count)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, PopoverMetrics.edge)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

/// The row at the end of a view that opens its window: "Open Connections ⌘K".
struct PopoverOpenRow: View {
    let title: String
    let shortcut: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
                Text(shortcut).font(.system(size: 11)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(PopoverShortcut(shortcut))
        .padding(.horizontal, 12)
        .frame(height: PopoverMetrics.openRowHeight)
    }
}

/// "⌘K" shown on an Open row also works there (#436): the app has no menu
/// to answer it while no window is open.
private struct PopoverShortcut: ViewModifier {
    let key: Character?
    init(_ shortcut: String) {
        key = shortcut.hasPrefix("⌘") ? shortcut.dropFirst().first.map { Character($0.lowercased()) } : nil
    }

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(KeyEquivalent(key), modifiers: .command)
        } else {
            content
        }
    }
}

/// Ads blocked's first line (#600): whether ad blocking is on now, and the
/// one button that changes it, as AdGuard and uBlock Origin put theirs first.
/// Pause stops for an hour at a click; its arrow has the window's other
/// choices. One setting with the window's Pause and the right-click menu's,
/// so the three always agree.
public struct PopoverAdsPauseBar: View {
    @ObservedObject var firewall: FirewallRules
    @ObservedObject var filter: FilterController
    let network: FirewallRules.CurrentNetwork?

    public init(firewall: FirewallRules, filter: FilterController, network: FirewallRules.CurrentNetwork?) {
        self.firewall = firewall
        self.filter = filter
        self.network = network
    }

    private var state: FirewallRules.ListsState { firewall.listsState(on: network) }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(state == .blocking ? Color.primary : Color.orange)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 6)
            button
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: PopoverMetrics.pauseBarHeight - 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
        .padding(.horizontal, PopoverMetrics.edge)
        .padding(.top, 8)
        .frame(height: PopoverMetrics.pauseBarHeight)
    }

    @ViewBuilder private var button: some View {
        switch state {
        case .paused, .offHere:
            Button(resumeTitle) { firewall.resumeLists(on: network) }
                .buttonStyle(.borderedProminent)
                .help(L("Block ads and trackers again now"))
        case .blocking:
            Menu {
                Button(L("For 1 Hour")) { firewall.pauseListsForAnHour() }
                Button(L("Until Tomorrow")) { firewall.pauseListsUntilTomorrow() }
                if let network {
                    Divider()
                    Button(L("Whenever on %@", network.name)) { firewall.pauseLists(on: network, true) }
                }
            } label: {
                Label(L("Pause"), systemImage: "pause.fill")
            }
            .menuStyle(.borderedButton)
            .fixedSize()
            // More than the symbol's own name, which is also "Pause".
            .accessibilityLabel(L("Pause Ad Blocking"))
            .help(L("Let ads through for a while, in every app"))
        }
    }

    private var resumeTitle: String {
        if case .offHere = state { return L("Turn On Here") }
        return L("Resume")
    }

    /// Not running is said only while nothing else is: a pause is what you
    /// chose, and says when it ends.
    private var isRunning: Bool { filter.state == .on }

    private var title: String {
        switch state {
        case .paused(let until): return L("Paused until %@", until.formatted(date: .omitted, time: .shortened))
        case .offHere(let name): return L("Off on %@", name)
        case .blocking: return isRunning ? L("Blocking ads") : L("Not blocking now")
        }
    }

    private var detail: String {
        switch state {
        case .paused: return L("Ads get through until then")
        case .offHere: return L("Ads get through here")
        case .blocking:
            if isRunning { return L("In every app") }
            return filter.state == .unavailable ? L("This build can't block")
                                                : L("The content filter isn't on")
        }
    }

    private var symbol: String {
        switch state {
        case .blocking: return isRunning ? "shield.lefthalf.filled" : "exclamationmark.shield"
        default: return "shield.slash"
        }
    }

    private var color: Color {
        switch state {
        case .blocking: return isRunning ? PopoverPalette.blocked : .secondary
        default: return .orange
        }
    }
}

private struct SummaryMessage: View {
    let title: String
    let detail: String
    var action: (title: String, run: () -> Void)?

    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 12, weight: .medium))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let action {
                Button(action.title, action: action.run).controlSize(.small)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The list Companies and Ads blocked share with Today (#436), in the
/// height every view is given (#599), scrolling past it, with rows that open.
struct PopoverList<Content: View>: View {
    /// The rows on screen, the open ones' children included.
    let rows: Int
    /// The popover's, the same in every view: see `sectionAreaHeight`.
    let height: CGFloat
    @ViewBuilder let content: Content
    /// Not `@State`; see `SettingsPaneState`.
    @StateObject private var scrollBar = ScrollBarStyle()

    init(rows: Int, height: CGFloat, @ViewBuilder content: () -> Content) {
        self.rows = rows
        self.height = height
        self.content = content()
    }

    /// Only when the rows genuinely don't fit, rather than left to AppKit to
    /// infer from a comparison that may be a rounding error either way.
    private var scrolls: Bool {
        PopoverMetrics.contentHeight(appRows: rows, expandedChildRows: 0, systemRowCount: 0,
                                     systemExpanded: false) > height
    }

    var body: some View {
        ScrollView {
            // Every row laid out, not a `LazyVStack` (#660): a lazy stack
            // guesses the height of the rows it hasn't drawn from those it
            // has, and an opened entry's rows changed the guess as the list
            // scrolled past it, so the scroll bar's knob grew, shrank and
            // jumped. The lists are short enough to lay out whole: Today's
            // apps and System's daemons were 105 rows with every entry open
            // on a busy Mac; Connections and Ads blocked show 25 entries and
            // up to 25 parts under each one opened.
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.vertical, PopoverMetrics.listVerticalPadding / 2)
                // Clear of the scroll bar, in a list that scrolls and in one
                // that doesn't (#728), so the rows end at the same place in
                // every view, and opening one moves nothing sideways.
                .frame(width: PopoverMetrics.width - scrollBar.width, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Never wider than the popover: a scroll view is as wide as its rows
        // and its bar together, whatever it's offered.
        .frame(width: PopoverMetrics.width, height: height)
        .scrollIndicators(scrolls ? .automatic : .never)
        // Tab goes through every row before the Open row under the list,
        // those scrolled out of sight too (#455).
        .focusSection()
    }
}

/// The room a scroll bar takes beside what it scrolls: none where it shows
/// over it, as with only a trackpad; 17 points where it has a place of its
/// own, as with a mouse, or with Show scroll bars on Always.
private final class ScrollBarStyle: ObservableObject {
    private var change: NSObjectProtocol?

    /// Read each time: as the app starts, macOS answers as for a trackpad
    /// until it has found the mouse.
    var width: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
    }

    init() {
        // A mouse connected or put away, or the setting changed.
        change = NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.objectWillChange.send() }
    }

    deinit { change.map(NotificationCenter.default.removeObserver) }
}

/// Connections: who the apps talked to in the period, by company, country
/// or app, each opening into what's behind it, as Data's apps open into their
/// parts; then Open Connections (#449).
struct PopoverCompanies: View {
    @ObservedObject var glance: TodayGlance
    /// The list's height, every view's (#599).
    let listHeight: CGFloat
    let icon: (String, String, String?) -> NSImage
    let onOpen: () -> Void

    /// In the order Kevin named them (#449).
    static let groupings: [ConnectionsGrouping] = [.companies, .countries, .apps]

    var body: some View {
        VStack(spacing: 0) {
            PopoverGroupingRow(options: Self.groupings, selection: $glance.connectionsGrouping,
                               label: { $0.label }, count: count)
            // Overlapping while they cross (#436): stacked, the popover
            // grew by the incoming view's height, then shrank again.
            ZStack(alignment: .top) {
                Group {
                    if glance.groups.isEmpty {
                        SummaryMessage(title: glance.hasLoaded ? L("No connections yet") : L("Reading…"),
                                       detail: L("Connections are counted while NetworkMonitor is running."))
                            .frame(height: listHeight)
                    } else {
                        PopoverList(rows: Self.rowCount(glance), height: listHeight) {
                            ForEach(glance.groups) { group in
                                let item = group.item
                                let parts = self.parts(of: group)
                                let open = glance.expanded.contains(item.id)
                                PopoverRow(title: item.title, value: ByteFormat.bytes(item.total),
                                           icon: rowIcon(item),
                                           fraction: fraction(item.total), barColor: PopoverPalette.companies,
                                           isExpanded: open,
                                           onToggle: parts.isEmpty ? nil : {
                                               withAnimation(Motion.content) { glance.toggle(item.id) }
                                           })
                                if open {
                                    ForEach(parts) { part in
                                        PopoverRow(title: part.title, value: ByteFormat.bytes(part.total),
                                                   icon: rowIcon(part),
                                                   fraction: fraction(part.total), barColor: PopoverPalette.companies,
                                                   indented: true)
                                    }
                                }
                            }
                        }
                    }
                }
                .id(glance.connectionsGrouping)
                .transition(Motion.swap)
            }
            Divider()
            PopoverOpenRow(title: L("Open Connections"), shortcut: "⌘K", action: onOpen)
        }
    }

    /// What a row opens into: a company's or a country's apps or companies,
    /// an app's companies, as the window's first section under it.
    private func parts(of group: ConnectionsGroup) -> [ConnectionsItem] {
        Self.parts(of: group)
    }

    private static func parts(of group: ConnectionsGroup) -> [ConnectionsItem] {
        Array((group.sections.first?.items ?? []).prefix(TodayGlance.rows))
    }

    private func rowIcon(_ item: ConnectionsItem) -> PopoverRowIcon {
        switch item.dimension {
        case .app:
            return .image(icon(item.key, item.title, item.bundlePath))
        case .country:
            if let flag = item.symbol { return .text(flag) }
            return .symbol("globe", PopoverPalette.companies)
        default:
            return .symbol(item.isHost ? "server.rack" : "building.2", PopoverPalette.companies)
        }
    }

    private var count: String {
        let summary = glance.summary
        switch glance.connectionsGrouping {
        case .companies:
            return summary.companies == 1 ? L("1 company") : L("%@ companies", String(summary.companies))
        case .countries:
            return summary.countries == 1 ? L("1 country") : L("%@ countries", String(summary.countries))
        case .apps:
            return summary.apps == 1 ? L("1 app") : L("%@ apps", String(summary.apps))
        }
    }

    /// The rows on screen, the open ones' parts included.
    static func rowCount(_ glance: TodayGlance) -> Int {
        glance.groups.reduce(0) { count, group in
            count + 1 + (glance.expanded.contains(group.item.id) ? parts(of: group).count : 0)
        }
    }

    /// The rows this view asks the popover's height for (#436, #599): those on
    /// screen, or the most any grouping has, so switching grouping never
    /// shrinks the popover and grows it again.
    static func rows(_ glance: TodayGlance) -> Int {
        let summary = glance.summary
        return max(rowCount(glance), min(max(summary.companies, summary.countries, summary.apps), TodayGlance.rows))
    }

    /// Each bar is a share of all the period's traffic to servers.
    private func fraction(_ bytes: Int64) -> Double {
        let total = glance.summary.bytesIn + glance.summary.bytesOut
        return total > 0 ? Double(bytes) / Double(total) : 0
    }
}

/// Ads blocked: what the lists stopped in the period, by site or by app,
/// each opening into the apps that tried a site or the sites an app tried;
/// then Open Ads and Trackers (#449).
struct PopoverBlocked: View {
    @ObservedObject var glance: TodayGlance
    @ObservedObject var firewall: FirewallRules
    @ObservedObject var filter: FilterController
    /// The network the Mac is on, for "Whenever on" and "Turn On Here".
    let network: FirewallRules.CurrentNetwork?
    /// The list's height, every view's (#599).
    let listHeight: CGFloat
    let icon: (String, String, String?) -> NSImage
    let onTurnOn: () -> Void
    let onOpen: () -> Void

    /// The list gives up the pause bar's height, so the view stays as tall
    /// as the others.
    private var height: CGFloat { listHeight - PopoverMetrics.pauseBarHeight }

    var body: some View {
        VStack(spacing: 0) {
            if firewall.lists.isEmpty {
                SummaryMessage(title: L("Ad blocking is off"),
                               detail: L("Turn it on to stop ads, trackers and malware sites in every app."),
                               action: filter.state == .unavailable ? nil : (L("Turn On"), onTurnOn))
                    .frame(height: PopoverMetrics.groupingRowHeight + listHeight)
            } else {
                // Pause or resume first, as other ad blockers put it (#600);
                // the stats under it.
                PopoverAdsPauseBar(firewall: firewall, filter: filter, network: network)
                PopoverGroupingRow(options: PopoverAdsGrouping.allCases, selection: $glance.adsGrouping,
                                   label: { $0.label }, count: count)
                // Overlapping while they cross (#436): stacked, the popover
                // grew by the incoming view's height, then shrank again.
                ZStack(alignment: .top) {
                    Group {
                        if items.isEmpty {
                            SummaryMessage(title: L("Nothing blocked yet"),
                                           detail: L("Sites the lists stop show here, busiest first."))
                                .frame(height: height)
                        } else {
                            PopoverList(rows: rowCount, height: height) {
                                ForEach(items) { item in
                                    let parts = self.parts(of: item)
                                    let open = glance.expanded.contains(rowID(item))
                                    PopoverRow(title: item.title, value: item.count.formatted(),
                                               icon: rowIcon(item, isApp: !bySite),
                                               fraction: fraction(item.count), barColor: PopoverPalette.blocked,
                                               isExpanded: open,
                                               onToggle: parts.isEmpty ? nil : {
                                                   withAnimation(Motion.content) { glance.toggle(rowID(item)) }
                                               })
                                    if open {
                                        ForEach(parts) { part in
                                            PopoverRow(title: part.title, value: part.count.formatted(),
                                                       icon: rowIcon(part, isApp: bySite),
                                                       fraction: fraction(part.count), barColor: PopoverPalette.blocked,
                                                       indented: true)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .id(glance.adsGrouping)
                    .transition(Motion.swap)
                }
            }
            Divider()
            PopoverOpenRow(title: L("Open Ads and Trackers"), shortcut: "⌘B", action: onOpen)
        }
    }

    private var bySite: Bool { glance.adsGrouping == .sites }

    private var items: [AdsItem] {
        Array((bySite ? glance.ads.sites : glance.ads.apps).prefix(TodayGlance.rows))
    }

    private func parts(of item: AdsItem) -> [AdsItem] {
        Array(((bySite ? glance.siteApps : glance.appSites)[item.id] ?? []).prefix(TodayGlance.rows))
    }

    private func rowIcon(_ item: AdsItem, isApp: Bool) -> PopoverRowIcon {
        isApp ? .image(icon(item.id, item.title, item.bundlePath))
              : .symbol("shield.lefthalf.filled", PopoverPalette.blocked)
    }

    /// Kept apart from a company of the same name in `expanded`, and a site
    /// from an app.
    private func rowID(_ item: AdsItem) -> String { (bySite ? "site:" : "blockedApp:") + item.id }

    private var count: String {
        if bySite {
            let sites = glance.ads.sites.count
            return sites == 1 ? L("1 site") : L("%@ sites", String(sites))
        }
        let apps = glance.ads.apps.count
        return apps == 1 ? L("1 app") : L("%@ apps", String(apps))
    }

    private var rowCount: Int { Self.rowCount(glance) }

    /// The rows on screen, the open ones' parts included.
    static func rowCount(_ glance: TodayGlance) -> Int {
        let bySite = glance.adsGrouping == .sites
        let items = (bySite ? glance.ads.sites : glance.ads.apps).prefix(TodayGlance.rows)
        let parts = bySite ? glance.siteApps : glance.appSites
        return items.reduce(0) { count, item in
            let id = (bySite ? "site:" : "blockedApp:") + item.id
            return count + 1 + (glance.expanded.contains(id) ? min((parts[item.id] ?? []).count, TodayGlance.rows) : 0)
        }
    }

    /// The rows this view asks the popover's height for (#436, #599): those
    /// on screen, or the most Sites or Apps has, as for Connections' groupings.
    /// None while ad blocking is off: a message stands in for the list.
    static func rows(_ glance: TodayGlance, isOn: Bool) -> Int {
        guard isOn else { return 0 }
        return max(rowCount(glance), min(max(glance.ads.sites.count, glance.ads.apps.count), TodayGlance.rows))
    }

    /// Each bar is a share of everything blocked in the period.
    private func fraction(_ count: Int64) -> Double {
        glance.ads.total > 0 ? Double(count) / Double(glance.ads.total) : 0
    }
}

/// Connection: what the Mac is on, and on every kind of network a switch to
/// say it's a hotspot, since a phone isn't always recognised (#436).
struct PopoverConnection: View {
    @ObservedObject var metering: MeteringController
    @ObservedObject var speedTest: SpeedTestController
    let status: ConnectionStatus
    /// Above the Open row: what the other views give their grouping row,
    /// their list and the line under it, so this view is as tall as they
    /// are (#599).
    let height: CGFloat
    /// The speed test is Live's (#802), and here only while Live is hidden.
    var showsSpeedTest = true
    /// The Mac's addresses (#803), and the VPN or proxy they go through.
    var addresses: InternetAddress?
    var tunnel: String?
    let onHotspotSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 17))
                        .foregroundStyle(isHotspot ? Color.white : Color.primary)
                        .frame(width: 34, height: 34)
                        .background(RoundedRectangle(cornerRadius: 9)
                            .fill(isHotspot ? PopoverPalette.hotspot : Color.primary.opacity(0.08)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(status.name ?? status.medium ?? L("No connection"))
                            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(PopoverConnection.word(status, metering: metering))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                if status.kind != .offline, let addresses {
                    PopoverAddresses(addresses: addresses, tunnel: tunnel)
                }
                if status.kind != .offline {
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("This is a hotspot")).font(.system(size: 13, weight: .semibold))
                            Text(subtext)
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Toggle(L("This is a hotspot"), isOn: Binding(get: { metering.verdict.isMetered },
                                                                     set: metering.setHotspot))
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)))
                    // Hotspot mode on, the helper not allowed (#868).
                    if let notice = metering.hotspotHelperNotice {
                        // One line, as the popover's other notices: the view
                        // is as tall as the others, with no room for a box.
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .accessibilityHidden(true)
                            Text(notice.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if let button = notice.button {
                                Button(button) { perform(notice.action) }
                                    .buttonStyle(.link)
                                    .fixedSize()
                                    .accessibilityHint(notice.detail)
                            }
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                        .help(notice.detail)
                    }
                    if showsSpeedTest && SpeedTestRunner.isAvailable { PopoverSpeedTestRow(speedTest: speedTest) }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(height: height, alignment: .top)
            PopoverOpenRow(title: L("Open Network"), shortcut: "", action: onHotspotSettings)
        }
    }

    private var isHotspot: Bool { metering.verdict.isMetered }

    /// The helper notice's button, as the popover's other Allow Helper:
    /// System Settings when macOS waits for the switch, the Network page if it
    /// couldn't be asked for, which says why.
    private func perform(_ action: PermissionNotice.Action?) {
        switch action {
        case .allowHelper:
            switch metering.allowHelper() {
            case .waitingForApproval: HelperService.openSystemSettings()
            case .failed:             onHotspotSettings()
            case .done, .cancelled, nil: break
            }
        case .openHelperSettings:
            HelperService.openSystemSettings()
        default:
            break
        }
    }

    private var symbol: String {
        if isHotspot { return "personalhotspot" }
        switch status.kind {
        case .ethernet: return "cable.connector"
        case .offline:  return "wifi.slash"
        default:        return "wifi"
        }
    }

    /// What the switch does, and that you set it, once you have.
    private var subtext: String {
        let what = metering.isEnabled
            ? L("Pauses app updates and iCloud downloads while you're on this network.")
            : L("Stopping app updates on hotspots is off: switch it on in Network.")
        return metering.override == nil ? what : what + "\n" + L("Marked by you for this network.")
    }

    /// The word on the Connection button: Wi-Fi, Ethernet or Hotspot.
    static func word(_ status: ConnectionStatus, metering: MeteringController) -> String {
        if status.kind == .offline { return L("Offline") }
        if metering.verdict.isMetered { return L("Hotspot") }
        switch status.kind {
        case .ethernet:      return L("Ethernet")
        case .wifi, .hotspot: return L("Wi-Fi")
        default:             return status.medium ?? L("Other")
        }
    }
}

/// The speed test, for this connection: the last result, and a button. In
/// Live (#802), or in Network while Live is hidden.
struct PopoverSpeedTestRow: View {
    @ObservedObject var speedTest: SpeedTestController

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Speed test")).font(.system(size: 12, weight: .medium))
                Text(lastResult).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            Button(speedTest.phase.isRunning ? L("Show") : L("Test Speed")) {
                if speedTest.phase != .idle && !speedTest.isPresented { speedTest.present() } else { speedTest.run() }
            }
            .controlSize(.small)
            .disabled(speedTest.phase.isRunning && speedTest.isPresented)
        }
        .padding(.horizontal, 2)
    }

    private var lastResult: String { Self.lastResult(speedTest) }

    /// The last result on this connection, or that there's none: here and
    /// in Live's speed test column (#825).
    static func lastResult(_ speedTest: SpeedTestController) -> String {
        guard let result = speedTest.lastResult else { return L("Not tested yet") }
        return L("↓ %@  ↑ %@ · %@", ByteFormat.speed(result.downloadBitsPerSecond, unit: speedTest.unit),
                 ByteFormat.speed(result.uploadBitsPerSecond, unit: speedTest.unit),
                 result.finishedAt.formatted(date: .omitted, time: .shortened))
    }
}
