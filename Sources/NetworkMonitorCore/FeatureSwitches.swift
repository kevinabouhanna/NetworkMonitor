import Combine
import FirewallPolicy
import Foundation

/// A part of the app that can be switched off whole (#1045), for someone who
/// doesn't want it, or has another app for it. Live isn't one: the app is
/// always at least the speed now and who's using it.
public enum Feature: String, CaseIterable, Identifiable {
    case history, connections, ads, devices, network

    public var id: String { rawValue }

    /// Its section in the main window, which names and draws it.
    public var section: MainSection {
        switch self {
        case .history:     return .history
        case .connections: return .connections
        case .ads:         return .ads
        case .devices:     return .devices
        case .network:     return .network
        }
    }

    public var title: String { section.title }

    /// What it does for you, beside its switch and in setup.
    public var summary: String { Self.summary(of: section) }

    /// Every section's, Live's too, which setup and Settings list with them.
    static func summary(of section: MainSection) -> String {
        switch section {
        case .live:        return L("Your internet speed now, and the apps using it.")
        case .history:     return L("How much data each app used, by day, week, month or year.")
        case .connections: return L("Which companies and countries your apps talk to, and blocking them.")
        case .ads:         return L("Blocks ads and trackers in every app. Leave it off if you use another blocker.")
        case .devices:     return L("What every device at home looks up, and what was blocked. Needs a home server.")
        case .network:     return L("Uses less data on a hotspot, and warns you at a limit you set.")
        case .settings:    return ""
        }
    }

    /// What being off means: what stops, and what's kept.
    public var whileOff: String {
        switch self {
        case .history:     return L("Nothing new is recorded; what was saved is kept.")
        case .connections: return L("Nothing new is recorded, and your blocking rules are paused.")
        case .ads:         return L("Nothing is blocked or downloaded; your lists and rules are kept.")
        case .devices:     return L("Your home server isn't asked for anything; it goes on blocking.")
        case .network:     return L("Hotspot saving and data limits are stopped.")
        }
    }
}

extension MainSection {
    /// The feature whose section it is; nil for Live and Settings.
    public var feature: Feature? { Feature.allCases.first { $0.section == self } }
}

extension PopoverSection {
    /// The feature it shows; nil for Live.
    public var feature: Feature? {
        switch self {
        case .live:       return nil
        case .today:      return .history
        case .companies:  return .connections
        case .blocked:    return .ads
        case .connection: return .network
        }
    }
}

extension MenuBarPart {
    /// The feature whose figure it is; nil for Live speed.
    public var feature: Feature? {
        switch self {
        case .live: return nil
        case .data: return .history
        case .ads:  return .ads
        }
    }
}

extension DockShows {
    public var feature: Feature? {
        switch self {
        case .live:    return nil
        case .data:    return .history
        case .ads:     return .ads
        case .network: return .network
        }
    }
}

extension FirewallPolicy {
    /// The policy with nothing in it of the features in `off` (#1045). What
    /// they'd say is kept by the app, for when they're back. Enhanced ad
    /// blocking goes as it is, since its proxy is what's stopped: said to be
    /// off, the filter would throw away the certificate you approved.
    func without(_ off: Set<Feature>) -> FirewallPolicy {
        var policy = self
        if off.contains(.connections) {
            policy.mode = .anywhere
            policy.rules = []
            policy.blocksEverything = false
        }
        if off.contains(.ads) {
            policy.lists = []
            policy.adRules = []
            policy.downloadedLists = []
            policy.threatLists = []
        }
        if off.contains(.network) { policy.pausesUpdates = false }
        return policy
    }
}

/// Which features are on (#1045). All of them until one is switched off, so an
/// update changes nothing. Only the switches: what each one stops is done by
/// `MonitorViewModel`, and nothing a feature saved is touched.
public final class FeatureSwitches: ObservableObject {
    /// The app's own, which the menu bar, the popover and the model share.
    public static let shared = FeatureSwitches()

    static let offKey = "featuresOff"
    /// Setup left Ads and Trackers off for someone new, who hasn't chosen
    /// yet: switching it on turns its blocking on.
    static let adsAwaitChoiceKey = "featureAdsAwaitChoice"

    @Published public private(set) var off: Set<Feature>
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        off = Set((defaults.stringArray(forKey: Self.offKey) ?? []).compactMap(Feature.init))
    }

    public func isOn(_ feature: Feature) -> Bool { !off.contains(feature) }
    /// True for what belongs to no feature, such as Live.
    public func isOn(_ feature: Feature?) -> Bool { feature.map { !off.contains($0) } ?? true }

    /// Whether anyone has chosen yet, in setup or Settings: until then, setup
    /// opens with its own suggestion.
    public var wasChosen: Bool { defaults.object(forKey: Self.offKey) != nil }

    func set(_ feature: Feature, _ on: Bool) {
        var next = off
        if on { next.remove(feature) } else { next.insert(feature) }
        // Kept even when nothing is off: it says someone has chosen.
        defaults.set(Feature.allCases.filter(next.contains).map(\.rawValue), forKey: Self.offKey)
        if next != off { off = next }
    }

    var adsAwaitChoice: Bool {
        get { defaults.bool(forKey: Self.adsAwaitChoiceKey) }
        set {
            if newValue { defaults.set(true, forKey: Self.adsAwaitChoiceKey) }
            else { defaults.removeObject(forKey: Self.adsAwaitChoiceKey) }
        }
    }

    /// Whether anything on needs the content filter: Ads and Trackers and
    /// Connections do, encrypted lookups come with it, and so does stopping
    /// every app's updates while a hotspot's data is being saved.
    static func needsFilter(off: Set<Feature>, savesData: Bool, encryptsLookups: Bool) -> Bool {
        !off.contains(.ads) || !off.contains(.connections) || encryptsLookups
            || (!off.contains(.network) && savesData)
    }

    /// The same while it may not be known yet whether lookups are encrypted
    /// (nil), at launch: needed as if they were, so a running filter isn't
    /// switched off and on, but not known, so one that's off isn't switched on
    /// and off (#1057).
    static func filterNeed(off: Set<Feature>, savesData: Bool,
                           encryptsLookups: Bool?) -> (needed: Bool, isKnown: Bool) {
        let needed = needsFilter(off: off, savesData: savesData, encryptsLookups: encryptsLookups ?? false)
        return (needed || encryptsLookups == nil, needed || encryptsLookups != nil)
    }
}
