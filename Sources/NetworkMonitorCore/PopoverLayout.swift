import Combine
import Foundation

/// Which of the popover's views show (#802), which is on top and the
/// buttons' order (#994), from Settings › Appearance.
///
/// One view is on top, shown big (Live as it came); the other four are the
/// buttons under it. Kevin dropped the 1–4 numbers that set their order
/// (#970), and asked for dragging instead (#994): "I didn't like the 1, 2, 3,
/// 4 approach, but I still want the feature to be able to drag". One view
/// always shows. The popover opens on what's on top, or on the first button
/// shown while it's hidden.
public final class PopoverLayout: ObservableObject {
    /// The four buttons as they came, and as Kevin keeps them.
    public static let defaultOrder: [PopoverSection] = [.today, .companies, .blocked, .connection]

    /// What's on top, shown big (#994).
    @Published public private(set) var top: PopoverSection
    /// The buttons under it, in the order dragged in Settings (#994).
    @Published public private(set) var order: [PopoverSection]
    @Published public private(set) var hidden: Set<PopoverSection>

    /// The order the 1–4 numbers set, forgotten since #970.
    static let orderKey = "popoverOrder"
    static let topKey = "popoverTop"
    static let buttonsKey = "popoverButtons"
    static let hiddenKey = "popoverHidden"
    private let defaults: UserDefaults?
    /// Which features are on (#1045): one that's off has no view here,
    /// whatever was chosen for it, which is kept for when it's back.
    private let features: FeatureSwitches
    private var featuresObserver: AnyCancellable?

    public init(defaults: UserDefaults? = nil, features: FeatureSwitches = .shared) {
        self.defaults = defaults
        self.features = features
        // An order saved before #970 is forgotten.
        defaults?.removeObject(forKey: Self.orderKey)
        var hidden = Set((defaults?.stringArray(forKey: Self.hiddenKey) ?? []).compactMap(PopoverSection.init))
        if hidden.count >= PopoverSection.allCases.count { hidden = [] }
        // Live or Network holds the speed test: one of them shows.
        if hidden.contains(.live) { hidden.remove(.connection) }
        self.hidden = hidden
        let top = defaults?.string(forKey: Self.topKey).flatMap(PopoverSection.init) ?? .live
        let saved = (defaults?.stringArray(forKey: Self.buttonsKey) ?? []).compactMap(PopoverSection.init)
        let others = PopoverSection.allCases.filter { $0 != top }
        self.top = top
        // Anything but the other four, once each, is put back as they came.
        self.order = Set(saved) == Set(others) && saved.count == others.count
            ? saved : Self.standardOrder(without: top)
        featuresObserver = features.$off.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// Whether a view's feature is on: Live's always is.
    public func isAvailable(_ section: PopoverSection) -> Bool { features.isOn(section.feature) }

    /// The buttons as they came, with Live first among them when another
    /// view is on top.
    static func standardOrder(without top: PopoverSection) -> [PopoverSection] {
        ([.live] + defaultOrder).filter { $0 != top }
    }

    /// Every view, as Settings lists them: what's on top, then the buttons.
    /// Not a view whose feature is off.
    public var rows: [PopoverSection] { ([top] + order).filter(isAvailable) }

    public var showsLive: Bool { isShown(.live) }
    /// The buttons shown, in order.
    public var buttons: [PopoverSection] { order.filter(isShown) }

    public func isShown(_ section: PopoverSection) -> Bool {
        guard isAvailable(section) else { return false }
        // Live has the speed test when Network, which has it otherwise, is off.
        if section == .live, !isAvailable(.connection) { return true }
        return !hidden.contains(section)
    }
    private var shownCount: Int { rows.filter(isShown).count }

    /// Whether what's on top shows.
    public var showsTop: Bool { isShown(top) }

    /// What the popover opens on.
    public var opening: PopoverSection { showsTop ? top : buttons.first ?? .live }

    // MARK: On top, and the order (#994)

    /// Puts a view on top; what was there takes its place among the buttons.
    /// A hidden view is shown.
    public func setTop(_ section: PopoverSection) {
        guard section != top, let index = order.firstIndex(of: section) else { return }
        order[index] = top
        top = section
        hidden.remove(section)
        save()
    }

    /// A button dropped on another, or on the top (#994): on the top, it
    /// goes there; the top dropped on a button swaps with it; a button on
    /// a button takes its place, the rest moving along.
    public func drop(_ dragged: PopoverSection, on target: PopoverSection) {
        guard dragged != target else { return }
        if target == top { return setTop(dragged) }
        if dragged == top { return setTop(target) }
        guard let from = order.firstIndex(of: dragged), let to = order.firstIndex(of: target) else { return }
        order.remove(at: from)
        order.insert(dragged, at: to)
        save()
    }

    /// One place left or right among the buttons, for the keyboard and
    /// VoiceOver.
    public func move(_ section: PopoverSection, by offset: Int) {
        guard let from = order.firstIndex(of: section), let to = place(section, by: offset) else { return }
        order.swapAt(from, to)
        save()
    }

    /// Where it goes: past a view whose feature is off, which isn't there to
    /// see (#1045).
    private func place(_ section: PopoverSection, by offset: Int) -> Int? {
        let there = order.filter(isAvailable)
        guard let from = there.firstIndex(of: section), there.indices.contains(from + offset) else { return nil }
        return order.firstIndex(of: there[from + offset])
    }

    public func canMove(_ section: PopoverSection, by offset: Int) -> Bool {
        place(section, by: offset) != nil
    }

    /// Live on top and the buttons as they came.
    public var isStandardArrangement: Bool { top == .live && order == Self.defaultOrder }

    public func restoreArrangement() {
        top = .live
        order = Self.defaultOrder
        save()
    }

    /// Where the speed test is: Live, or Network while Live is hidden, so it's
    /// never out of reach in the popover.
    public var speedTestSection: PopoverSection { showsLive ? .live : .connection }

    /// The last view shown can't be hidden, nor the last of Live and Network,
    /// which hold the speed test.
    public func canHide(_ section: PopoverSection) -> Bool {
        guard isShown(section), shownCount > 1 else { return false }
        switch section {
        case .live:       return isShown(.connection)
        case .connection: return showsLive
        default:          return true
        }
    }

    /// Why a view can't be hidden, for its tick's tooltip.
    public func whyShown(_ section: PopoverSection) -> String? {
        guard isShown(section), !canHide(section) else { return nil }
        if shownCount <= 1 { return L("One view always shows") }
        return L("The speed test is in Live, or in Network while Live is hidden: one of them always shows")
    }

    public func setShown(_ section: PopoverSection, _ shown: Bool) {
        if shown {
            hidden.remove(section)
        } else {
            guard canHide(section) else { return }
            hidden.insert(section)
        }
        save()
    }

    public var isDefault: Bool { hidden.isEmpty }

    /// Every view shown.
    public func restore() {
        hidden = []
        save()
    }

    private func save() {
        defaults?.set(PopoverSection.allCases.filter(hidden.contains).map(\.rawValue), forKey: Self.hiddenKey)
        defaults?.set(top.rawValue, forKey: Self.topKey)
        defaults?.set(order.map(\.rawValue), forKey: Self.buttonsKey)
    }
}
