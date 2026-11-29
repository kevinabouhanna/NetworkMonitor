import Foundation

/// The background helper offered for accurate totals, not only for Hotspot
/// mode (#848).
///
/// Since #753 the helper also keeps your own network's traffic out of the
/// internet total when macOS can't say where a UDP socket's packets went. Only
/// the daemon counts it (`HelperService.udpUsage()`), so the offer is made
/// only where it can run: a Developer ID build in Applications.
public enum HelperOffer: Equatable {
    /// Off: **Allow Helper…**.
    case allow
    /// Registered, waiting to be switched on in System Settings.
    case waitingForApproval
    /// Switched on.
    case on

    /// The Network page's own section for it, or nil: Hotspot mode is on
    /// (its own section offers the helper then), or this copy can't run the
    /// daemon.
    public static func section(helper: HelperInstaller.State, isAvailable: Bool,
                               hotspotModeOn: Bool) -> HelperOffer? {
        guard isAvailable, !hotspotModeOn else { return nil }
        switch helper {
        case .current:            return .on
        case .waitingForApproval: return .waitingForApproval
        case .missing, .outdated: return .allow
        }
    }

    /// The popover's notice under the total, or nil: not enough went uncounted
    /// in this total, the helper is on, or this copy can't run it.
    public static func notice(uncounted: UncountedOwnNetwork, helper: HelperService.Status) -> HelperOffer? {
        guard uncounted.isWorthSaying else { return nil }
        switch helper {
        case .notRegistered:      return .allow
        case .waitingForApproval: return .waitingForApproval
        case .enabled, .unavailable: return nil
        }
    }
}

/// UDP traffic with no known peer that the helper would have been asked about
/// and wasn't there to answer (#848), added up for the current total.
///
/// Not all of it is your own network's: a call can reach the internet the
/// same way. So it only says the total **may** include it, and only past
/// `noticeAt`, so a trickle of discovery packets doesn't raise it.
public struct UncountedOwnNetwork: Equatable {
    /// 1 MB, as the app shows sizes.
    public static let noticeAt: Int64 = 1024 * 1024

    /// The total the bytes are part of: its network, and when it started.
    /// Both, since two networks first joined on the same day both count
    /// from the start of the day.
    public struct Total: Equatable {
        public let network: String
        public let countingSince: Date

        public init(network: String, countingSince: Date) {
            self.network = network
            self.countingSince = countingSince
        }
    }

    public private(set) var bytes: Int64 = 0
    public private(set) var total: Total?

    public init() {}

    /// Adds one sample's uncounted bytes to `total`. Another network's, or a
    /// total that started again, starts this again too.
    public mutating func add(_ bytes: Int64, to total: Total) {
        if self.total != total {
            self.total = total
            self.bytes = 0
        }
        self.bytes += max(0, bytes)
    }

    public var isWorthSaying: Bool { bytes >= Self.noticeAt }
}
