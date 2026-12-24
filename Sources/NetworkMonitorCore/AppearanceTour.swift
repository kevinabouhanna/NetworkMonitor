import AppKit
import SwiftUI

// Settings › Appearance you can find your way in (#974). Kevin, 23 Dec 2026:
// "I found it difficult to find the settings … I forgot that I have to click
// on the menu bar itself in the preview". Every part of the picture has a
// named button above it, and a short tour shows the page the first time it
// opens, and again from Take the Tour.

// MARK: - The names

/// A button for each part of the picture, by name, above it (#974): what a
/// click on the picture chooses, said in words, so nothing hides behind a
/// click on a drawing. Take the Tour at the end.
struct AppearanceNames: View {
    let model: MonitorViewModel
    @ObservedObject var state: AppearanceState
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var tour: AppearanceTour

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                if placement.placement.showsMenuBar {
                    group(L("Menu bar"))
                    ForEach(placement.partChoices) { part in
                        chip(part.title, pick: .part(part), group: L("Menu bar"),
                             isOn: placement.parts.contains(part))
                    }
                    group(L("Popover"))
                    ForEach(layout.rows) { section in
                        chip(section.title, pick: .popover(section), group: L("Popover"),
                             isOn: layout.isShown(section))
                    }
                }
                group(L("Dock"))
                chip(L("Dock icon"), pick: .dock, group: L("Dock"), isOn: placement.placement.showsDock)
            }
            .tourStop(.names)
            Spacer(minLength: 0)
            // While the tour points at it, a click ends the tour rather than
            // starting it over (#992's review).
            Button { withAnimation(Motion.content) { tour.stop == nil ? tour.start() : tour.finish() } } label: {
                Label(L("Take the Tour"), systemImage: "questionmark.circle")
            }
            .help(L("A short tour of this page"))
            .tourStop(.again)
        }
    }

    private func group(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .frame(height: 26)
            .accessibilityAddTraits(.isHeader)
    }

    /// One part's button: filled while it's the one shown below, faint while
    /// it's off (its settings still a click away, to turn it on).
    private func chip(_ title: String, pick: AppearancePick, group: String, isOn: Bool) -> some View {
        let chosen = state.pick == pick
        return Button { state.choose(pick, in: model) } label: {
            Text(title)
                .font(.system(size: 12, weight: chosen ? .semibold : .regular))
                .foregroundStyle(chosen ? Color.white : (isOn ? Color.primary : Color.secondary))
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(chosen ? Color.accentColor : Color.primary.opacity(0.06)))
                .overlay(Capsule().strokeBorder(chosen ? Color.clear : Color.primary.opacity(isOn ? 0.14 : 0.08),
                                                style: StrokeStyle(lineWidth: 1, dash: isOn ? [] : [3, 2])))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // "Menu bar: Ad blocking", never two plain "Ad blocking"s.
        .accessibilityLabel(L("%@: %@", group, title))
        .accessibilityValue(isOn ? "" : L("Off"))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .help(L("Show the settings for %@", title))
    }
}

/// Lines of views that wrap at the width given, as words do.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, width: proposal.width ?? .infinity)
        return places.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = arrange(subviews, width: bounds.width)
        for (subview, point) in zip(subviews, places.points) {
            subview.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading,
                          proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + lineSpacing
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (points, CGSize(width: min(widest, width), height: y + line))
    }
}

// MARK: - The tour

/// The tour's stops, in order: each points at a part of the page.
public enum AppearanceTourStop: Int, CaseIterable {
    case names, menuBar, settings, popover, dock, again

    public var title: String {
        switch self {
        case .names:    return L("Every part, by name")
        case .menuBar:  return L("Your menu bar")
        case .settings: return L("Its settings, beside it")
        case .popover:  return L("The popover")
        case .dock:     return L("The Dock")
        case .again:    return L("Any time")
        }
    }

    public var text: String {
        switch self {
        case .names:
            return L("Choose what to change: a part of the menu bar, a view of the popover, or the Dock. Clicking it in the preview does the same.")
        case .menuBar:
            return L("Live speed, Data used and Ad blocking. A dotted + adds one. In the real menu bar, ⌘-drag them to move them.")
        case .settings:
            return L("What you chose has its settings here, and the preview changes as you change them.")
        case .popover:
            return L("What opens when you click NetworkMonitor in the menu bar. Click its buttons to see each view and choose which it has.")
        case .dock:
            return L("Show NetworkMonitor in the menu bar, the Dock or both, and choose what its Dock icon shows.")
        case .again:
            return L("Take the Tour shows you around again whenever you like.")
        }
    }
}

/// Where the tour is (#974). It starts by itself once, the first time
/// Appearance opens in the app (never in tests or pictures), and again from
/// Take the Tour.
public final class AppearanceTour: ObservableObject {
    public static let seenKey = "appearanceTourSeen"
    /// Set by the app at launch: tests and pictures never start it by
    /// themselves.
    public static var startsByItself = false

    @Published public private(set) var stop: AppearanceTourStop?
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var isOn: Bool { stop != nil }

    public func start() { stop = AppearanceTourStop.allCases.first }

    /// The first time Appearance opens: once, ever.
    public func startIfFirstTime() {
        guard Self.startsByItself, !defaults.bool(forKey: Self.seenKey), stop == nil else { return }
        start()
    }

    /// The next stop among those on the page now, or the end.
    public func next(among stops: [AppearanceTourStop]) {
        guard let stop, let index = stops.firstIndex(of: stop) else { return finish() }
        if index + 1 < stops.count { self.stop = stops[index + 1] } else { finish() }
    }

    public func back(among stops: [AppearanceTourStop]) {
        guard let stop, let index = stops.firstIndex(of: stop), index > 0 else { return }
        self.stop = stops[index - 1]
    }

    /// The stop's part is gone from the page (the popover, once nothing
    /// shows in the menu bar): on to the next one there, or the end.
    public func skipMissing(among stops: [AppearanceTourStop]) {
        guard let stop, !stops.contains(stop) else { return }
        if let later = stops.first(where: { $0.rawValue > stop.rawValue }) { self.stop = later } else { finish() }
    }

    /// Done or Skip: it won't start by itself again.
    public func finish() {
        stop = nil
        Self.markSeen(defaults)
    }

    /// Setup's "Show me around Settings" turned off (#974).
    public static func markSeen(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: seenKey)
    }
}

/// Where each stop's part of the page is.
struct TourStops: PreferenceKey {
    static var defaultValue: [AppearanceTourStop: Anchor<CGRect>] = [:]

    static func reduce(value: inout [AppearanceTourStop: Anchor<CGRect>],
                       nextValue: () -> [AppearanceTourStop: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// This view is where `stop` points.
    func tourStop(_ stop: AppearanceTourStop) -> some View {
        anchorPreference(key: TourStops.self, value: .bounds) { [stop: $0] }
    }
}

/// The page dimmed but for the stop's part, and a card beside it: what it
/// is, Next, Back and Skip Tour. Return goes on, Escape ends it.
struct AppearanceTourOverlay: View {
    @ObservedObject var tour: AppearanceTour
    let anchors: [AppearanceTourStop: Anchor<CGRect>]

    static let cardWidth: CGFloat = 300

    var body: some View {
        GeometryReader { proxy in
            if let stop = tour.stop, let anchor = anchors[stop] {
                let stops = AppearanceTourStop.allCases.filter { anchors[$0] != nil }
                let hole = proxy[anchor].insetBy(dx: -6, dy: -6)
                // The names' row stays bright and takes clicks on every step
                // (#1003): Kevin clicked a name on the tour's second step, and
                // nothing happened.
                let top = [AppearanceTourStop.names, .again].compactMap { anchors[$0].map { proxy[$0].maxY + 5 } }
                    .max() ?? 0
                ZStack(alignment: .topLeading) {
                    let dimmed = AppearanceTour.dimmed(size: proxy.size, hole: hole, from: top)
                    dimmed
                        .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                        // The rest of the page waits while the tour is on;
                        // the part it points at still takes a click (#992):
                        // Kevin clicked the names during the tour, and
                        // nothing happened.
                        .contentShape(AppearanceTour.clickable(size: proxy.size, hole: hole, from: top))
                        .onTapGesture {}
                    .accessibilityHidden(true)
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .frame(width: hole.width, height: hole.height)
                        .offset(x: hole.minX, y: hole.minY)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    card(stop, stops: stops)
                        .frame(width: Self.cardWidth)
                        .offset(Self.cardOrigin(beside: hole, in: proxy.size))
                }
                .transition(.opacity)
            } else if tour.isOn {
                // Its part went from the page: never a tour on with no card.
                Color.clear.onAppear {
                    tour.skipMissing(among: AppearanceTourStop.allCases.filter { anchors[$0] != nil })
                }
            }
        }
    }

    /// Right of the part if it fits, else left, else under it (or over it).
    static func cardOrigin(beside hole: CGRect, in size: CGSize) -> CGSize {
        let height: CGFloat = 190
        let y = min(max(hole.minY, 8), max(8, size.height - height - 8))
        if hole.maxX + 16 + cardWidth <= size.width { return CGSize(width: hole.maxX + 16, height: y) }
        if hole.minX - 16 - cardWidth >= 0 { return CGSize(width: hole.minX - 16 - cardWidth, height: y) }
        let x = min(max(hole.minX, 8), max(8, size.width - cardWidth - 8))
        let below = hole.maxY + 12
        return CGSize(width: x, height: below + height <= size.height ? below : max(8, hole.minY - height - 12))
    }

    private func card(_ stop: AppearanceTourStop, stops: [AppearanceTourStop]) -> some View {
        let index = stops.firstIndex(of: stop) ?? 0
        let last = index == stops.count - 1
        return VStack(alignment: .leading, spacing: 8) {
            Text(stop.title)
                .font(.system(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(stop.text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(L("%@ of %@", String(index + 1), String(stops.count)))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(L("Skip Tour")) { withAnimation(Motion.content) { tour.finish() } }
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
                if index > 0 {
                    Button(L("Back")) { withAnimation(Motion.content) { tour.back(among: stops) } }
                        .controlSize(.small)
                        // Said in full, never taken for the chevron's name.
                        .accessibilityLabel(L("Previous Step"))
                }
                Button(last ? L("Done") : L("Next")) {
                    withAnimation(Motion.content) { tour.next(among: stops) }
                }
                .keyboardShortcut(.defaultAction)
                .controlSize(.small)
            }
            .padding(.top, 4)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Tour"))
    }
}

extension AppearanceTour {
    /// The page, dimmed, with a hole over what the tour points at. Filled
    /// even-odd, and taking clicks only where it's dimmed (#992): Kevin
    /// clicked the names during the tour, and nothing happened. The page's
    /// top, down to `from` (the names and Take the Tour), is never dimmed:
    /// the names choose a part on every step (#1003).
    public static func dimmed(size: CGSize, hole: CGRect, from top: CGFloat = 0) -> Path {
        let area = dimmedArea(size: size, from: top)
        let hole = hole.intersection(area)
        return Path { path in
            path.addRect(area)
            if !hole.isNull, !hole.isEmpty {
                path.addRoundedRect(in: hole, cornerSize: CGSize(width: 10, height: 10))
            }
        }
    }

    /// Where the dimmed page takes clicks: the four bands around the hole,
    /// filled the ordinary way. Not the even-odd shape above, which older
    /// macOS doesn't count as having a hole (#1001). Nothing above `from`:
    /// the names take their own clicks (#1003).
    public static func clickable(size: CGSize, hole: CGRect, from top: CGFloat = 0) -> Path {
        let area = dimmedArea(size: size, from: top)
        let hole = hole.intersection(area)
        guard !hole.isNull, !hole.isEmpty else { return Path(area) }
        return Path { path in
            path.addRect(CGRect(x: 0, y: area.minY, width: size.width, height: hole.minY - area.minY))
            path.addRect(CGRect(x: 0, y: hole.maxY, width: size.width, height: area.maxY - hole.maxY))
            path.addRect(CGRect(x: 0, y: hole.minY, width: hole.minX, height: hole.height))
            path.addRect(CGRect(x: hole.maxX, y: hole.minY, width: size.width - hole.maxX, height: hole.height))
        }
    }

    private static func dimmedArea(size: CGSize, from top: CGFloat) -> CGRect {
        let top = min(max(top, 0), size.height)
        return CGRect(x: 0, y: top, width: size.width, height: size.height - top)
    }
}
