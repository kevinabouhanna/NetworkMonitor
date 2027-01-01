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
        case .blocked:    return L("Ad blocking")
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
    static let on = AppPalette.on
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
    /// Ad blocking's state, not a count (#974): On, Paused or Off.
    let blocking: Blocking
    let connection: String
    let isHotspot: Bool
    /// The network's data limit is used up (#1012): in red.
    var isOverLimit = false
    /// Live, when another view is on top (#994): its download speed, read
    /// from Live's own readings, which redraw only what shows them.
    var live: LiveSpeed? = nil
    var liveUnit: SpeedUnit = .bits
    var liveColor: Color = .primary
    /// The buttons shown, in the order dragged in Settings (#802, #994).
    var order: [PopoverSection] = PopoverLayout.defaultOrder
    /// In Settings' preview, the layout the buttons are dragged in (#994).
    var arrange: PopoverLayout? = nil
    @ObservedObject var drag = PopoverDragState()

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
                    button(.blocked, value: blocking.word, label: L("Ad blocking"), period: nil,
                           color: blocking.color,
                           help: blocking.help)
                case .connection:
                    button(.connection, value: connection, label: L("Network"), period: nil,
                           color: isOverLimit ? .red : isHotspot ? PopoverPalette.hotspot : .primary,
                           help: L("What the Mac is connected to, and whether it saves data"))
                case .live:
                    button(.live, value: "–", label: L("Live"), period: nil, color: liveColor,
                           help: L("The speeds right now, and which apps are using the network"))
                }
            }
        }
    }

    private func button(_ section: PopoverSection, value: String, label: String, period: PopoverPeriod?,
                        color: Color, help: String) -> some View {
        let chosen = selection == section
        return Button { withAnimation(Motion.choice) { selection = section } } label: {
            VStack(alignment: .leading, spacing: 1) {
                Group {
                    if section == .live, let live {
                        PopoverLiveButtonValue(live: live, unit: liveUnit)
                    } else {
                        Text(value)
                    }
                }
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(Motion.content, value: value)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    // One line's height, shrunk or not: Live's speed is
                    // longer than the others' figures (#994).
                    .frame(height: 19, alignment: .leading)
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
        .popoverArrangeable(section, layout: arrange, drag: drag)
        // The period is read with the number, since the switch above isn't
        // read with the buttons: "Data, This week, 38 GB".
        .accessibilityLabel(period.map { L("%@, %@, %@", label, $0.phrase, value) } ?? L("%@, %@", label, value))
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }
}

extension PopoverButtons {
    /// Ad blocking's button (#974): its state, in its colour.
    enum Blocking: Equatable {
        case on, paused, off
        /// Chosen, but the content filter isn't on: why.
        case notOn(String)

        var word: String {
            switch self {
            case .on:     return L("On")
            case .paused: return L("Paused")
            case .off:    return L("Off")
            case .notOn:  return L("Not on")
            }
        }

        var color: Color {
            switch self {
            case .on:     return PopoverPalette.on
            case .paused, .notOn: return PopoverPalette.hotspot
            case .off:    return .secondary
            }
        }

        var help: String {
            if case .notOn(let why) = self { return why }
            return L("Whether ads, trackers and malware sites are blocked")
        }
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

/// Ad blocking's big switch (#974), what the popover's Ad blocking opens
/// on. Kevin, 22 Dec 2026: "a big, big button that is pause or play"; "the
/// color blue doesn't represent an on or off state". So a switch, the control
/// read as on or off, green while on, with the shield beside it saying the
/// same: whole while on, struck through while off or paused. The ways to
/// pause are badges under it, the one in use lit; a pause or an off on this
/// network says until when, and the switch turns it back on.
///
/// Nothing in it moves (#991): Kevin, 23 Dec 2026, "when I turn it on and
/// off … the button goes up and down". So every part is always there, in a
/// height of its own, and only dims when it can't be used.
public struct AdBlockingSwitch: View {
    @ObservedObject var firewall: FirewallRules
    @ObservedObject var filter: FilterController
    let network: FirewallRules.CurrentNetwork?
    /// Turned on: the lists, and the content filter if it isn't on yet.
    let setOn: (Bool) -> Void
    /// Whether this build has a content filter to block with; a test can
    /// say so for a build that hasn't.
    private let buildCanBlock: Bool?
    /// The shield and switch; not when Ad blocking is on top, which has
    /// them (#994). Its line and pauses stay.
    private let showsSwitch: Bool

    public init(firewall: FirewallRules, filter: FilterController, network: FirewallRules.CurrentNetwork?,
                canBlock: Bool? = nil, showsSwitch: Bool = true, setOn: @escaping (Bool) -> Void) {
        self.firewall = firewall
        self.filter = filter
        self.network = network
        self.buildCanBlock = canBlock
        self.showsSwitch = showsSwitch
        self.setOn = setOn
    }

    /// Never on in a build that can't block: it would say On and block nothing.
    private var isOn: Bool { canBlock && firewall.blocksAds(on: network) }
    private var state: FirewallRules.ListsState { firewall.listsState(on: network) }
    private var canBlock: Bool { buildCanBlock ?? (filter.state != .unavailable) }

    public var body: some View {
        VStack(spacing: 14) {
            if showsSwitch { shieldAndSwitch }
            Group {
                // On, but the filter isn't: the one way to start it here.
                if isOn, filter.state != .on, filter.state.canTurnOn {
                    Button(L("Turn On the Content Filter")) { filter.turnOn() }
                        .controlSize(.small)
                        .help(line)
                } else if isOn, filter.state == .waitingForApproval {
                    // Where it waits, a click away (#1038).
                    Button(L("Allow in System Settings…")) { WebsiteNamesRow.openSystemSettings() }
                        .controlSize(.small)
                        .help(line)
                } else {
                    Text(line)
                        .font(.system(size: 12))
                        .foregroundStyle(lineIsWarning ? Color.orange : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .truncationMode(.middle)
                        .help(line)
                }
            }
            .frame(height: 20)
            pauses.padding(.top, 6)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }

    private var shieldAndSwitch: some View {
        HStack(spacing: 18) {
            // A tick only while it blocks (#1038).
            Image(systemName: !isOn ? "shield.slash"
                  : filter.isFiltering ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(shieldColor)
                // The two shields aren't the same height.
                .frame(width: 56, height: 52)
                .accessibilityHidden(true)
            Toggle(L("Ad blocking"), isOn: Binding(get: { isOn }, set: { on in
                withAnimation(Motion.content) { setOn(on) }
            }))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.large)
            .tint(PopoverPalette.on)
            .scaleEffect(1.5)
            .frame(width: 66, height: 40)
            .disabled(!canBlock)
            .accessibilityValue(spokenState)
            .help(isOn && !filter.isFiltering ? line
                       : isOn ? L("Ads, trackers and malware sites are blocked in every app. Click to turn it off.")
                       : L("Click to block ads, trackers and malware sites in every app."))
        }
    }

    /// The ways to let ads through for a while. Off, there's nothing to pause.
    private var pauses: some View {
        let inUse = canPause ? firewall.pauseChoice(on: network) : nil
        return VStack(spacing: 8) {
            Text(L("Pause ad blocking"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                badge(L("1 Hour"), .hour, inUse, spoken: L("Pause for 1 Hour"))
                badge(L("Until Tomorrow"), .tomorrow, inUse, spoken: L("Pause Until Tomorrow"))
                if let network {
                    badge(L("This Network"), .network, inUse, spoken: L("Pause whenever on %@", network.name))
                }
            }
        }
        .opacity(canPause ? 1 : 0.4)
        .disabled(!canPause)
    }

    private var canPause: Bool { canBlock && !firewall.lists.isEmpty }

    /// A pause: lit while it's the one in use, and clicked again, it ends.
    private func badge(_ title: String, _ choice: FirewallRules.PauseChoice, _ inUse: FirewallRules.PauseChoice?,
                       spoken: String) -> some View {
        let isInUse = choice == inUse
        return Button {
            withAnimation(Motion.content) {
                if isInUse { setOn(true) } else { firewall.pause(choice, on: network) }
            }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Capsule().fill(isInUse ? PopoverPalette.hotspot.opacity(0.22) : Color.primary.opacity(0.08)))
                // Not by color alone: the one in use has an edge too.
                .overlay(Capsule().strokeBorder(isInUse ? PopoverPalette.hotspot : .clear, lineWidth: 1.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contentShape(.focusEffect, Capsule())
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(isInUse ? .isSelected : [])
        .help(isInUse ? L("Click to block ads again") : spoken)
    }

    private var shieldColor: Color {
        if isOn { return filter.isFiltering ? PopoverPalette.on : .orange }
        switch state {
        case .paused, .offHere: return firewall.lists.isEmpty ? .secondary : PopoverPalette.hotspot
        case .blocking: return .secondary
        }
    }

    /// Under the switch: where it blocks, or until when it doesn't.
    private var line: String {
        guard canBlock else { return L("This build can't block") }
        if firewall.lists.isEmpty { return L("Ads, trackers and malware sites get through") }
        switch state {
        case .paused(let until):
            return L("Paused until %@", until.formatted(date: .omitted, time: .shortened))
        case .offHere(let name): return L("Off on %@", name)
        case .blocking:
            if filter.isFiltering { return L("In every app") }
            if filter.isSilent { return PermissionNotice.silentFilter.title }
            return filter.state == .waitingForApproval ? L("Not blocking yet: waiting for you in System Settings.")
                                                       : L("The content filter isn't on")
        }
    }

    private var lineIsWarning: Bool { isOn && !filter.isFiltering }

    private var spokenState: String {
        if isOn { return L("On") }
        switch state {
        case .paused(let until):
            return L("Paused until %@", until.formatted(date: .omitted, time: .shortened))
        case .offHere(let name): return L("Off on %@", name)
        case .blocking: return L("Off")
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

/// Connections: the companies the apps talked to in the period, each opening
/// into its apps, as Data's apps open into their parts; then Open Connections
/// (#449). One list, as the window's (#978).
struct PopoverCompanies: View {
    @ObservedObject var glance: TodayGlance
    /// The list's height, every view's (#599).
    let listHeight: CGFloat
    let icon: (String, String, String?) -> NSImage
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // As tall as Data's switch over its list, so the popover keeps its
            // height from view to view (#599).
            Text(counts)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PopoverMetrics.edge)
                .frame(height: PopoverMetrics.groupingRowHeight)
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
            Divider()
            PopoverOpenRow(title: L("Open Connections"), shortcut: "⌘K", action: onOpen)
        }
    }

    /// What a row opens into: a company's apps, as the window's first section
    /// under it.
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
        default:
            return .symbol(item.isHost ? "server.rack" : "building.2", PopoverPalette.companies)
        }
    }

    private var counts: String {
        let summary = glance.summary
        return [summary.companies == 1 ? L("1 company") : L("%@ companies", String(summary.companies)),
                summary.countries == 1 ? L("1 country") : L("%@ countries", String(summary.countries)),
                summary.apps == 1 ? L("1 app") : L("%@ apps", String(summary.apps))].joined(separator: " · ")
    }

    /// The rows on screen, the open ones' parts included.
    static func rowCount(_ glance: TodayGlance) -> Int {
        glance.groups.reduce(0) { count, group in
            count + 1 + (glance.expanded.contains(group.item.id) ? parts(of: group).count : 0)
        }
    }

    /// The rows this view asks the popover's height for (#436, #599): those on
    /// screen, or as many as there are companies.
    static func rows(_ glance: TodayGlance) -> Int {
        let summary = glance.summary
        return max(rowCount(glance), min(summary.companies, TodayGlance.rows))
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
    @ObservedObject var firewall: FirewallRules
    @ObservedObject var filter: FilterController
    /// The network the Mac is on, for "Whenever on" and "Off on".
    let network: FirewallRules.CurrentNetwork?
    /// Blocked today, for the one quiet line under the switch (#974).
    let blockedToday: Int64
    let setOn: (Bool) -> Void
    let onOpen: () -> Void
    /// Its switch, but not when Ad blocking is on top with it there (#994).
    var showsSwitch = true

    /// The switch first and alone (#974): Kevin, 22 Dec 2026, "No one wants
    /// to see the number of ads they blocked". What was blocked is one line
    /// to Ads and Trackers, which has the lists.
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 8)
            AdBlockingSwitch(firewall: firewall, filter: filter, network: network, showsSwitch: showsSwitch,
                             setOn: setOn)
            Spacer(minLength: 8)
            // Its room stays when it has nothing to say, so the switch does too (#991).
            let saysBlocked = firewall.blocksAds(on: network) && blockedToday > 0
            Button(action: onOpen) {
                HStack(spacing: 3) {
                    Text(blockedToday == 1 ? L("1 blocked today") : L("%@ blocked today", blockedToday.formatted()))
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("See what was blocked, in Ads and Trackers"))
            .padding(.bottom, 10)
            .opacity(saysBlocked ? 1 : 0)
            .disabled(!saysBlocked)
            .accessibilityHidden(!saysBlocked)
            Divider()
            PopoverOpenRow(title: L("Open Ads and Trackers"), shortcut: "⌘B", action: onOpen)
        }
    }
}

/// Connection: what the Mac is on, and on every kind of network the switch to
/// save data (#1012), since a phone isn't always recognised (#436).
struct PopoverConnection: View {
    @ObservedObject var metering: MeteringController
    @ObservedObject var speedTest: SpeedTestController
    @ObservedObject var limits: DataLimitWatch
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
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Save data on this network")).font(.system(size: 13, weight: .semibold))
                                Text(!metering.isSaving ? L("Everything downloads as usual")
                                     : metering.holdsLowDataMode ? L("Updates and iCloud wait") : L("App updates wait"))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Toggle(L("Save data on this network"), isOn: Binding(get: { metering.isSaving },
                                                                                 set: setSaving))
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                        if let usage = limits.usage { PopoverDataLimit(usage: usage) }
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

    /// Turned on for the first time, it's the moment to ask for the helper,
    /// as on the Network page: macOS's own updates and iCloud need it.
    private func setSaving(_ on: Bool) {
        let isFirst = on && !metering.isEnabled
        metering.setSaving(on)
        guard isFirst else { return }
        DispatchQueue.main.async {
            guard metering.helperState != .waitingForApproval else { return }
            if metering.ensureHelper(userAsked: true) == .waitingForApproval { HelperService.openSystemSettings() }
        }
    }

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
        if metering.isHotspot { return "personalhotspot" }
        switch status.kind {
        case .ethernet: return "cable.connector"
        case .offline:  return "wifi.slash"
        default:        return "wifi"
        }
    }

    /// The word on the Connection button: Wi-Fi, Ethernet or Hotspot.
    static func word(_ status: ConnectionStatus, metering: MeteringController) -> String {
        if status.kind == .offline { return L("Offline") }
        if metering.isHotspot { return L("Hotspot") }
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

/// Live's button (#994): the download speed now, redrawn with each reading.
struct PopoverLiveButtonValue: View {
    @ObservedObject var live: LiveSpeed
    let unit: SpeedUnit

    var body: some View {
        Text(live.latest.map { "↓ " + ByteFormat.speed($0.down * 8, unit: unit) } ?? "–")
    }
}
