import Combine
import Foundation

/// Which of the popover's views show (#802), from Settings › Appearance.
/// The four buttons keep one order (#970, Kevin: "forget about the priority
/// and the reordering"): Data, Connections, Ads blocked, Network.
///
/// Live is a line above the buttons rather than a button. One view always
/// shows. The popover opens on Live, or on the first view shown while Live is
/// hidden.
public final class PopoverLayout: ObservableObject {
    /// The four buttons as they came, and as Kevin keeps them.
    public static let defaultOrder: [PopoverSection] = [.today, .companies, .blocked, .connection]

    /// The four buttons, always in the order they came (#970).
    public let order: [PopoverSection] = PopoverLayout.defaultOrder
    @Published public private(set) var hidden: Set<PopoverSection>

    static let orderKey = "popoverOrder"
    static let hiddenKey = "popoverHidden"
    private let defaults: UserDefaults?

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        // An order saved before #970 is forgotten.
        defaults?.removeObject(forKey: Self.orderKey)
        var hidden = Set((defaults?.stringArray(forKey: Self.hiddenKey) ?? []).compactMap(PopoverSection.init))
        if hidden.count >= PopoverSection.allCases.count { hidden = [] }
        // Live or Network holds the speed test: one of them shows.
        if hidden.contains(.live) { hidden.remove(.connection) }
        self.hidden = hidden
    }

    /// Every view, as Settings lists them: Live, then the four.
    public var rows: [PopoverSection] { [.live] + order }

    public var showsLive: Bool { isShown(.live) }
    /// The buttons shown, in order.
    public var buttons: [PopoverSection] { order.filter(isShown) }

    public func isShown(_ section: PopoverSection) -> Bool { !hidden.contains(section) }

    /// What the popover opens on.
    public var opening: PopoverSection { showsLive ? .live : buttons.first ?? .today }

    /// Where the speed test is: Live, or Network while Live is hidden, so it's
    /// never out of reach in the popover.
    public var speedTestSection: PopoverSection { showsLive ? .live : .connection }

    /// The last view shown can't be hidden, nor the last of Live and Network,
    /// which hold the speed test.
    public func canHide(_ section: PopoverSection) -> Bool {
        guard isShown(section), hidden.count < PopoverSection.allCases.count - 1 else { return false }
        switch section {
        case .live:       return isShown(.connection)
        case .connection: return showsLive
        default:          return true
        }
    }

    /// Why a view can't be hidden, for its tick's tooltip.
    public func whyShown(_ section: PopoverSection) -> String? {
        guard isShown(section), !canHide(section) else { return nil }
        if hidden.count >= PopoverSection.allCases.count - 1 { return L("One view always shows") }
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
    }
}
