import FilterProtocol
import FirewallPolicy
import Foundation
import os

// MARK: - Model

/// One visit to a network: from joining it until leaving it for another, or
/// until a silence long enough that coming back is a new visit.
public struct HistorySession: Identifiable, Equatable {
    public let id: Int64
    public let networkID: String
    public let kind: NetworkFingerprint.Kind
    /// The network's name at the time, before any name the user gave it.
    public let defaultLabel: String
    public let start: Date
    /// The last traffic seen, not the moment the next network was joined: a
    /// lid closed at the office ends the office session when it closed.
    public let end: Date
    public let isMetered: Bool
}

/// An update that got through on a metered connection (#96), kept with the
/// visit it was first seen on.
public struct HistoryUpdate: Identifiable, Equatable {
    public let sessionID: Int64
    /// The app, not its updater's process: Google Chrome, not GoogleUpdater.
    public let appName: String
    public let bytes: Int64
    /// `bytes` is the most it could have used, not what it did.
    public let isUpperBound: Bool
    public let version: String?
    public let seenAt: Date
    public var id: String { "\(sessionID):\(appName):\(seenAt.timeIntervalSince1970)" }

    /// As the Network page says it: "Slack updated to 4.41".
    public var label: String {
        version.map { L("%@ updated to %@", appName, $0) } ?? L("%@ downloaded an update", appName)
    }

    /// "120 MB", or "up to 272 MB".
    public var amount: String {
        guard bytes > 0 else { return "—" }
        return isUpperBound ? L("up to %@", ByteFormat.bytes(bytes)) : ByteFormat.bytes(bytes)
    }
}

/// What a history view is narrowed to. Each field is optional and they combine.
public struct HistoryFilter: Equatable {
    public var networkID: String?
    /// An app, together with every process it launched.
    public var appKey: String?
    public var sessionID: Int64?
    /// One kind of network, as charted: Wi-Fi or Hotspot from the switch above
    /// the chart (#70). nil is all of them.
    public var kind: NetworkFingerprint.Kind?

    public init(networkID: String? = nil, appKey: String? = nil,
                sessionID: Int64? = nil, kind: NetworkFingerprint.Kind? = nil) {
        self.networkID = networkID
        self.appKey = appKey
        self.sessionID = sessionID
        self.kind = kind
    }

    public var isEmpty: Bool { self == HistoryFilter() }

    /// Where History opens: on Hotspot while the Mac is on one, so the first
    /// thing shown is what's being spent on it now (#70), and on everything
    /// otherwise.
    public static func opening(on current: NetworkFingerprint.Kind) -> HistoryFilter {
        HistoryFilter(kind: current == .hotspot ? .hotspot : nil)
    }
}

/// How long history is kept.
public enum HistoryRetention: String, CaseIterable, Identifiable {
    case oneMonth, threeMonths, oneYear, forever

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .oneMonth:    return L("1 Month")
        case .threeMonths: return L("3 Months")
        case .oneYear:     return L("1 Year")
        case .forever:     return L("Forever")
        }
    }

    /// The oldest moment still kept, or nil to keep everything. Whole days, so
    /// the oldest day in the window is never shown half-empty.
    public func cutoff(now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch self {
        case .oneMonth:    return calendar.date(byAdding: .month, value: -1, to: today)
        case .threeMonths: return calendar.date(byAdding: .month, value: -3, to: today)
        case .oneYear:     return calendar.date(byAdding: .year, value: -1, to: today)
        case .forever:     return nil
        }
    }
}

extension NetworkFingerprint.Kind {
    /// The four kinds the history charts, in stacking and legend order. A
    /// session that never learned its network counts as Other.
    public static let charted: [NetworkFingerprint.Kind] = [.wifi, .hotspot, .ethernet, .other]

    public var charted: NetworkFingerprint.Kind { self == .offline ? .other : self }

    public var historyLabel: String {
        switch self {
        case .wifi:     return L("Wi-Fi")
        case .hotspot:  return L("Hotspot")
        case .ethernet: return L("Ethernet")
        case .other:    return L("Other")
        case .offline:  return L("No Connection")
        }
    }
}

/// Everything one history view shows, computed in a single pass so the chart,
/// the totals and the lists always describe the same bytes.
public struct HistoryReport {

    public struct Bin: Identifiable, Equatable {
        public let interval: DateInterval
        public let byKind: [NetworkFingerprint.Kind: Int64]
        /// What of `byKind` went up (#883): drawn below the chart's line.
        public var upByKind: [NetworkFingerprint.Kind: Int64] = [:]
        public var id: Date { interval.start }
        public var total: Int64 { byKind.values.reduce(0, +) }
        public var upload: Int64 { upByKind.values.reduce(0, +) }
        public var download: Int64 { total - upload }
    }

    public struct NetworkTotal: Identifiable, Equatable {
        public let id: String
        public let kind: NetworkFingerprint.Kind
        public let defaultLabel: String
        public let bytes: Int64
        /// True if any of this period's visits to it were metered.
        public let isMetered: Bool
        /// What of `bytes` went up (#883).
        public var bytesOut: Int64 = 0
    }

    public struct SessionTotal: Identifiable, Equatable {
        public let session: HistorySession
        /// What the session used *within this period*, so the list adds up to
        /// the total above it even for a session that started yesterday.
        public let bytes: Int64
        /// What of `bytes` went up (#883).
        public var bytesOut: Int64 = 0
        public var id: Int64 { session.id }
    }

    public let period: HistoryPeriod
    public let filter: HistoryFilter
    public let bins: [Bin]
    public let byKind: [NetworkFingerprint.Kind: Int64]
    public let bytesIn: Int64
    public let bytesOut: Int64
    public let meteredBytes: Int64
    public let apps: [UsageRow]
    public let systemRows: [UsageRow]
    public let systemTotal: Int64
    /// Biggest first.
    public let networks: [NetworkTotal]
    /// Newest first.
    public let sessions: [SessionTotal]
    /// The first hour on record, whatever the filter: where stepping back stops.
    public let recordingSince: Date?
    /// Updates that got through on these sessions, oldest first.
    public var updates: [HistoryUpdate] = []

    public func updates(in session: Int64) -> [HistoryUpdate] {
        updates.filter { $0.sessionID == session }
    }

    public var total: Int64 { bytesIn + bytesOut }
    public var peakBin: Int64 { bins.map(\.total).max() ?? 0 }
    /// The tallest bar above the chart's line, and the deepest below it (#883).
    public var peakDownload: Int64 { bins.map(\.download).max() ?? 0 }
    public var peakUpload: Int64 { bins.map(\.upload).max() ?? 0 }

    static func empty(_ period: HistoryPeriod, _ filter: HistoryFilter,
                      calendar: Calendar, recordingSince: Date? = nil) -> HistoryReport {
        HistoryReport(period: period, filter: filter,
                      bins: period.bins(calendar: calendar).map { Bin(interval: $0, byKind: [:]) },
                      byKind: [:], bytesIn: 0, bytesOut: 0, meteredBytes: 0,
                      apps: [], systemRows: [], systemTotal: 0,
                      networks: [], sessions: [], recordingSince: recordingSince)
    }
}

/// Reads for `UsageHistory.read`, on the history's queue: the same figures as
/// its reports, without writing first, which only the main thread may do.
public struct HistoryReader {
    let database: SQLiteDatabase?
    public let calendar: Calendar

    /// What `UsageHistory.report(for:filter:)` gives.
    public func report(for period: HistoryPeriod, filter: HistoryFilter = HistoryFilter()) -> HistoryReport {
        guard let database else { return .empty(period, filter, calendar: calendar) }
        return UsageHistory.query(database, period: period, filter: filter, calendar: calendar)
    }

    /// The internet total of a span of whole hours: what a report of it would
    /// give as its total, without the apps and networks.
    /// On one network, or on all of them.
    public func total(_ span: DateInterval, networkID: String? = nil) -> Int64 {
        guard let database else { return 0 }
        return UsageHistory.queryTotal(database, span, networkID: networkID)
    }

    /// How many connections the lists blocked in a span of whole hours, as
    /// `UsageHistory.listBlockCount` counts them: for the menu bar's Ads
    /// blocked (#923).
    public func listBlockCount(from start: Date, to end: Date) -> Int64 {
        guard let database else { return 0 }
        return UsageHistory.queryListBlocks(database, from: start, to: end).reduce(0) { $0 + $1.count }
    }

    /// Which servers each app talked to in a span of whole hours, as
    /// `UsageHistory.servers` gives them: for the menu bar's Connections (#923).
    public func servers(from start: Date, to end: Date, filter: HistoryFilter = HistoryFilter()) -> [ServerUsage] {
        guard let database else { return [] }
        return UsageHistory.queryServers(database, from: start, to: end, filter: filter)
    }
}

// MARK: - Store

/// A durable, hourly record of internet usage per app, per visit to a network.
///
/// The popover's totals answer "what has this connection cost me" and start
/// over on every network change and at midnight, by design (spec §4.2). This
/// is the other half: nothing here is ever reset by the counter, so yesterday,
/// last week and last month stay answerable.
///
/// **Resolution.** One row per hour, per session, per app. An hour is the
/// finest grain any view needs, and it keeps a year to roughly a hundred
/// thousand rows.
///
/// **What is stored is what the popover shows.** The kernel's interface bytes,
/// the LAN bytes nettop proved, and the per-app internet bytes are all kept raw
/// and summed, and the headline is derived at read time with the same clamp as
/// `NetworkBucket.internetBytesIn` — so an hour of mirroring a screen is not
/// an hour of internet here either.
///
/// **Writes.** Samples accumulate in memory and are written when the usage file
/// is — every 15 s, on a network change, on sleep and on quit — in one
/// transaction, so a crash loses at most what the popover would.
///
/// **Threading.** Recording happens on the main thread, like the rest of the
/// store. Reads run on a private queue, so stepping through a year of data
/// never stalls the menu bar.
/// What the Connections window asks Usage History for in one go.
public struct ServerReport {
    public let servers: [ServerUsage]
    public let hours: [ServerHour]
    /// The first hour any server was recorded: how far back there is to go.
    public let recordingSince: Date?
    /// What other devices moved over connections they opened (#955), for the
    /// same span; its hours, those in no figure of the app apart; and the
    /// moment it began to be recorded.
    public var incoming: [IncomingUsage] = []
    public var incomingHours: [ServerHour] = []
    public var countedIncomingHours: [ServerHour] = []
    public var incomingSince: Date? = nil
}

/// One hour's bytes to and from servers, or its blocked connections, which
/// travel in `bytesIn` as `ServerUsage`'s do.
public struct ServerHour: Equatable {
    public let hour: Date
    public let bytesIn: Int64
    public let bytesOut: Int64
    public var bytes: Int64 { bytesIn + bytesOut }

    public init(hour: Date, bytesIn: Int64, bytesOut: Int64) {
        self.hour = hour
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

/// What the Connections window counts: bytes, or connections the content
/// filter blocked (#114). Blocked ones travel in `bytesIn`, so everything
/// that groups and sorts servers works on either.
public enum ServerMeasure: String, CaseIterable, Identifiable {
    case bytes, blocked

    public var id: String { rawValue }
}

/// One app's traffic with one server over a period.
public struct ServerUsage: Equatable {
    public let appKey: String
    /// As `nettop` reported it, such as `142.250.180.14` or `2a00:1450:4001:82b::200e`,
    /// or `UsageHistory.otherServers` for an app's servers past its hourly limit.
    public let address: String
    public let bytesIn: Int64
    public let bytesOut: Int64
    /// The hour this app first talked to this server, as far back as history goes.
    public let firstSeen: Date
    /// The app as Usage History names it.
    public let appName: String
    public let bundlePath: String?
    public let isSystem: Bool
    /// The app that launched it, for a process with no bundle of its own.
    public let parentName: String?
    /// The name the content filter saw this app use for it, such as
    /// `api.slack.com`: the busiest, for the measure read.
    public let name: String?
    /// Any other names this app used for the same address, busiest first. A
    /// CDN or a Google front end answers for many sites at one address (#247).
    public let otherNames: [String]

    public var total: Int64 { bytesIn + bytesOut }

    public init(appKey: String, address: String, bytesIn: Int64, bytesOut: Int64,
                firstSeen: Date, appName: String, bundlePath: String? = nil,
                isSystem: Bool = false, parentName: String? = nil, name: String? = nil,
                otherNames: [String] = []) {
        self.appKey = appKey
        self.address = address
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.firstSeen = firstSeen
        self.appName = appName
        self.bundlePath = bundlePath
        self.isSystem = isSystem
        self.parentName = parentName
        self.name = name
        self.otherNames = otherNames
    }
}

/// What the ad, tracker and malware lists blocked (#250): one app's
/// connections to one site, stopped by one list, over a span.
public struct ListBlock: Equatable {
    public let appKey: String
    public let appName: String
    /// The connection's name, such as `pagead2.googlesyndication.com`.
    public let name: String
    /// The list, by its id: a `BlocklistTopic`'s raw value for the built-in
    /// ones, such as `ads`.
    public let list: String
    public let count: Int64
    /// The last hour in the span it was blocked (#536), for "last blocked at
    /// 3 PM" under a site's apps and an app's sites.
    public let last: Date?

    public init(appKey: String, appName: String, name: String, list: String, count: Int64, last: Date? = nil) {
        self.appKey = appKey
        self.appName = appName
        self.name = name
        self.list = list
        self.count = count
        self.last = last
    }
}

public final class UsageHistory {

    /// A silence this long, typically a sleep, makes the next traffic a new
    /// visit even on the same network.
    public static let sessionGap: TimeInterval = 30 * 60

    /// How long a visit opened by traffic alone may still learn which network it
    /// is on.
    ///
    /// After a wake the first packets arrive before the path monitor's 2 s
    /// debounce has said where the Mac woke up. Those bytes travelled over the
    /// network about to be named, so the visit adopts it, rather than leaving a
    /// few-KB session behind on the network the lid was closed on. The same
    /// reasoning as `UsageStore.absorbOfflineBucket`.
    static let provisionalWindow: TimeInterval = 30

    private let database: SQLiteDatabase?
    private let queue = DispatchQueue(label: "com.networkmonitor.history", qos: .utility)  // untranslated: queue label
    private let calendar: Calendar

    /// Consulted for the open session each time it is written, so a verdict that
    /// arrives a moment after the network does still lands on the right visit.
    public var isMetered: () -> Bool = { false }

    /// Applied at most once a day, from `flush()`, and immediately when changed.
    /// The most servers an app keeps by address in one hour; the rest are added
    /// up under `otherServers`. A BitTorrent client or a video call can reach
    /// thousands of peers in an hour, and each would otherwise be a row of its
    /// own, every hour, for as long as history is kept. Counted from launch, so
    /// a relaunch partway through an hour can let an app keep up to twice as many.
    public static let serversPerAppPerHour = 500
    /// Where an app's servers beyond `serversPerAppPerHour` are added up.
    public static let otherServers = "*"
    private var serversThisHour: (hour: Int64, byApp: [String: Set<String>]) = (0, [:])
    /// The same limit for addresses that came in (#955).
    private var incomingThisHour: (hour: Int64, byApp: [String: Set<String>]) = (0, [:])

    public var retention: HistoryRetention = .forever {
        didSet { if retention != oldValue { prune(now: Date()) } }
    }
    private var lastPruned: Date?

    // Main-thread state.
    private struct NetworkRef: Equatable {
        var id: String
        var kind: NetworkFingerprint.Kind
        var label: String
    }
    private struct OpenSession {
        var id: Int64
        var network: NetworkRef
        var start: Date
        var lastSeen: Date
        var isMetered: Bool
        var provisionalUntil: Date?
    }
    private var open: OpenSession?
    private var lastWrittenOpen: SessionRow?
    private var lastJoined: NetworkRef?
    private var nextSessionID: Int64 = 1
    private var pending = Pending()
    private let backgroundReader = BackgroundDownloadReader()
    private var historyGeneration: UInt64 = 0

    public init(databaseURL: URL? = nil, calendar: Calendar = .current) {
        self.calendar = calendar
        let url = databaseURL ?? Self.defaultURL()
        self.database = Self.open(at: url)
        if let database {
            loadLatestSession(from: database)
        }
    }

    /// False only if the database could not be opened or created at all, in
    /// which case history is off and the rest of the app carries on.
    public var isAvailable: Bool { database != nil }

    // MARK: Recording

    /// What's written (#1045): nothing for a feature that's switched off. What
    /// was written before stays, and is read as ever. Set on the main thread.
    struct Records: Equatable {
        /// Usage History: what each app and network used.
        var usage = true
        /// Connections: servers, their names, what was blocked, what came in.
        var servers = true
        /// Ads and Trackers: what each list blocked.
        var ads = true
    }
    var records = Records()

    /// Kernel interface bytes, from the 0.5 s sampler.
    public func recordInterface(bytesIn: Int64, bytesOut: Int64, now: Date = Date()) {
        guard records.usage, bytesIn > 0 || bytesOut > 0, let slot = slot(at: now) else { return }
        pending.traffic[slot, default: Traffic()].add(interfaceIn: bytesIn, interfaceOut: bytesOut)
    }

    /// What the virtual machines used, as the store records it (#856). Kept
    /// apart from the apps and capped per hour when read (`vm_credit`), so
    /// the hour's total doesn't change.
    public func recordVirtualMachines(_ bytes: ByteCounts, now: Date = Date()) {
        guard records.usage, bytes.bytesIn > 0 || bytes.bytesOut > 0, let slot = slot(at: now) else { return }
        pending.virtualMachines[slot, default: ByteCounts(bytesIn: 0, bytesOut: 0)] += bytes
        pending.identities[VirtualMachines.key] = VirtualMachines.identity
    }

    /// A connection the content filter saw by name: which app, which address,
    /// the name, and whether it was blocked. Counted per hour for that app and
    /// address, never for the address alone: one address serves many sites,
    /// and one app's name for it says nothing about another's traffic (#247).
    public struct NameSighting {
        public let identity: AppIdentity
        public let address: String
        public let name: String
        public let blocked: Bool

        public init(identity: AppIdentity, address: String, name: String, blocked: Bool) {
            self.identity = identity
            self.address = address
            self.name = name
            self.blocked = blocked
        }
    }

    public func recordServerNames(_ sightings: [NameSighting], now: Date = Date()) {
        guard records.servers, !sightings.isEmpty, let slot = slot(at: now) else { return }
        var names = pending.names[slot, default: [:]]
        for sighting in sightings {
            let key = NameKey(server: ServerKey(appKey: sighting.identity.key, address: sighting.address),
                              name: sighting.name)
            var counts = names[key, default: NameCounts()]
            if sighting.blocked { counts.blocked += 1 } else { counts.allowed += 1 }
            names[key] = counts
            pending.identities[sighting.identity.key] = sighting.identity
        }
        pending.names[slot] = names
    }

    /// Connections the content filter blocked (#114), one entry each, by the
    /// app they were for. Counted per hour beside the servers' bytes.
    /// Connections a list blocked (#250), by app, name and list. Kept apart
    /// from the servers' rows, which have no list, for the Ads window.
    public func recordListBlocks(_ blocks: [(identity: AppIdentity, name: String, list: String)], now: Date = Date()) {
        guard records.ads, !blocks.isEmpty, let slot = slot(at: now) else { return }
        var counts = pending.listBlocks[slot, default: [:]]
        for block in blocks {
            counts[ListBlockKey(appKey: block.identity.key, name: block.name, list: block.list), default: 0] += 1
            pending.identities[block.identity.key] = block.identity
        }
        pending.listBlocks[slot] = counts
    }

    public func recordBlocked(_ attempts: [(identity: AppIdentity, address: String)], now: Date = Date()) {
        guard records.servers, !attempts.isEmpty, let slot = slot(at: now) else { return }
        var blocked = pending.blocked[slot, default: [:]]
        for attempt in attempts {
            blocked[ServerKey(appKey: attempt.identity.key, address: attempt.address), default: 0] += 1
            pending.identities[attempt.identity.key] = attempt.identity
        }
        pending.blocked[slot] = blocked
    }

    /// One nettop sample: per-app internet bytes, the same bytes by server
    /// address (keyed by app key), and the LAN bytes that are kept out of every
    /// figure.
    public func recordApps(_ entries: [(identity: AppIdentity, bytesIn: Int64, bytesOut: Int64)],
                           servers: [String: [String: ByteCounts]] = [:],
                           localBytesIn: Int64 = 0, localBytesOut: Int64 = 0,
                           now: Date = Date()) {
        recordAppSample(entries, servers: servers, localBytesIn: localBytesIn, localBytesOut: localBytesOut,
                        backgroundDownloads: nil, now: now)
    }

    @discardableResult
    func recordAppSample(_ entries: [(identity: AppIdentity, bytesIn: Int64, bytesOut: Int64)],
                         servers: [String: [String: ByteCounts]], localBytesIn: Int64, localBytesOut: Int64,
                         backgroundDownloads: BackgroundDownloads.Observation?, now: Date) -> AppSlot? {
        var receipt: AppSlot?
        defer {
            if let backgroundDownloads, database != nil {
                backgroundReader.observe(backgroundDownloads.samples, slot: receipt, now: backgroundDownloads.time) { [weak self] matched in
                    self?.recordBackgroundClients(matched)
                }
            }
        }
        let moving = entries.filter { $0.bytesIn > 0 || $0.bytesOut > 0 }
        let keepsServers = records.servers && !servers.isEmpty
        guard records.usage || keepsServers,
              !moving.isEmpty || localBytesIn > 0 || localBytesOut > 0,
              let slot = slot(at: now)
        else { return nil }
        if records.usage {
            receipt = AppSlot(hour: slot.hour, session: slot.session, generation: historyGeneration)
            add(moving, localBytesIn: localBytesIn, localBytesOut: localBytesOut, to: slot)
        } else {
            // Connections alone still names the apps behind its servers.
            for entry in moving where servers[entry.identity.key] != nil {
                pending.identities[entry.identity.key] = entry.identity
            }
        }

        guard keepsServers else { return receipt }
        if serversThisHour.hour != slot.hour { serversThisHour = (slot.hour, [:]) }
        var byServer = pending.servers[slot, default: [:]]
        for (appKey, addresses) in servers {
            var seen = serversThisHour.byApp[appKey, default: []]
            for (address, bytes) in addresses {
                var kept = address
                if !seen.contains(address) {
                    if seen.count < Self.serversPerAppPerHour { seen.insert(address) }
                    else { kept = Self.otherServers }
                }
                byServer[ServerKey(appKey: appKey, address: kept),
                         default: ByteCounts(bytesIn: 0, bytesOut: 0)] += bytes
            }
            serversThisHour.byApp[appKey] = seen
        }
        pending.servers[slot] = byServer
        return receipt
    }

    /// One sample's bytes, by app and in all, for Usage History.
    private func add(_ moving: [(identity: AppIdentity, bytesIn: Int64, bytesOut: Int64)],
                     localBytesIn: Int64, localBytesOut: Int64, to slot: Slot) {
        var traffic = pending.traffic[slot, default: Traffic()]
        traffic.localIn += localBytesIn
        traffic.localOut += localBytesOut
        var apps = pending.apps[slot, default: [:]]
        for entry in moving {
            traffic.appIn += entry.bytesIn
            traffic.appOut += entry.bytesOut
            apps[entry.identity.key, default: (0, 0)].bytesIn += entry.bytesIn
            apps[entry.identity.key, default: (0, 0)].bytesOut += entry.bytesOut
            // Latest naming wins, as in the store: a bundle can resolve after
            // the first sighting.
            pending.identities[entry.identity.key] = entry.identity
        }
        pending.traffic[slot] = traffic
        pending.apps[slot] = apps
    }

    /// What other devices moved over connections they opened, in one sample
    /// (#955). Their internet bytes are in `recordApps`' too: this says which.
    public func recordIncoming(_ incoming: [SampleSummary.Incoming], now: Date = Date()) {
        guard records.servers, !incoming.isEmpty, let slot = slot(at: now) else { return }
        if incomingThisHour.hour != slot.hour { incomingThisHour = (slot.hour, [:]) }
        var sums = pending.incoming[slot, default: [:]]
        for item in incoming {
            var address = item.address
            if incomingThisHour.byApp[item.identity.key]?.contains(address) != true {
                if incomingThisHour.byApp[item.identity.key]?.count ?? 0 < Self.serversPerAppPerHour {
                    incomingThisHour.byApp[item.identity.key, default: []].insert(address)
                } else {
                    address = Self.otherServers
                }
            }
            sums[IncomingKey(appKey: item.identity.key, address: address, port: item.port, place: item.place.rawValue),
                 default: ByteCounts(bytesIn: 0, bytesOut: 0)] += item.bytes
            pending.identities[item.identity.key] = item.identity
        }
        pending.incoming[slot] = sums
    }

    /// Since when who started a connection is recorded, kept once.
    private static func markIncomingRecorded(_ database: SQLiteDatabase) throws {
        try database.prepare("INSERT OR IGNORE INTO incoming_known (key, first_seen) VALUES ('', ?1)")
            .run([.real(Date().timeIntervalSince1970)])
    }

    /// Which devices and apps have been said already (`IncomingWatch`).
    public func knownIncoming() -> Set<String> {
        guard let database else { return [] }
        return queue.sync {
            var known = Set<String>()
            guard let query = try? database.prepare("SELECT key FROM incoming_known") else { return known }
            while (try? query.step()) == true { if let key = query.string(0), !key.isEmpty { known.insert(key) } }
            return known
        }
    }

    func rememberIncoming(_ keys: [String], now: Date = Date()) {
        write("remembering what came in") { database in
            for key in keys {
                try database.prepare("INSERT OR IGNORE INTO incoming_known (key, first_seen) VALUES (?1, ?2)")
                    .run([.text(key), .real(now.timeIntervalSince1970)])
            }
        }
    }

    private func write(_ what: String, _ body: @escaping (SQLiteDatabase) throws -> Void) {
        guard let database else { return }
        queue.async {
            do { try body(database) } catch { NSLog("NetworkMonitor: \(what) failed: \(error)") }
        }
    }

    /// A whole report window must belong to the current visit and to one
    /// hour: the hour it was in, which may be the last one by the time it's
    /// recorded. A window across a boundary may belong to either side.
    func recordFilterDownloads(_ reports: [FilterDownload], now: Date) {
        guard records.usage, !reports.isEmpty else { return }
        let diagnostics = UserDefaults.standard.bool(forKey: "flowBytesProbe")
        guard let current = open, current.network.kind != .offline,
              now.timeIntervalSince(current.lastSeen) < Self.sessionGap else {
            if diagnostics { FilterController.log.notice("download-history no-active-visit count=\(reports.count, privacy: .public)") }
            return
        }
        for report in reports {
            let slot = Slot(hour: hourStart(report.from), session: current.id)
            let validWindow = report.bytes > 0 && report.from < report.through && report.through <= now
            let inVisit = report.from >= current.start
            let inHour = validWindow && inVisit && hourStart(report.through.addingTimeInterval(-0.001)) == slot.hour
            if diagnostics {
                FilterController.log.notice("download-history record bytes=\(report.bytes, privacy: .public) validWindow=\(validWindow, privacy: .public) inVisit=\(inVisit, privacy: .public) inHour=\(inHour, privacy: .public)")
            }
            guard validWindow, inVisit, inHour else { continue }
            let identity = pending.identities[report.appKey] ?? AppIdentityResolver.identity(forKey: report.appKey)
            pending.filterDownloads[slot, default: [:]][identity.key, default: 0] += report.bytes
            if pending.identities[identity.key] == nil { pending.identities[identity.key] = identity }
            pending.filterSessionStarts[slot.session] = current.start.timeIntervalSince1970
        }
    }

    /// Closed background downloads, each matched to one label in the log:
    /// their bytes go to the app or service the label is, or to the label's
    /// own row (#898). `resolve` is the tests' stand-in for the lookup.
    func recordBackgroundClients(_ matched: [(String, BackgroundDownloads.Closed)],
                                 resolve: (String) -> AppIdentity? = { AppIdentityResolver.backgroundClient(label: $0) }) {
        for (label, sockets) in Dictionary(grouping: matched, by: { $0.0 }) {
            guard let owner = resolve(label) else { continue }
            for (_, socket) in sockets { recordBackgroundOwner(owner, charges: socket.charges) }
        }
    }

    /// A post-close correction affects Usage History only. The slot is the
    /// original receipt, even when the active network or day has moved on.
    func recordBackgroundOwner(_ owner: AppIdentity, charges: [BackgroundDownloads.Charge: ByteCounts]) {
        for (charge, counts) in charges
        where charge.slot.generation == historyGeneration && charge.source != owner.key {
            guard counts.bytesIn >= 0, counts.bytesOut >= 0, counts.bytesIn > 0 || counts.bytesOut > 0 else { continue }
            let slot = Slot(hour: charge.slot.hour, session: charge.slot.session)
            pending.identities[owner.key] = owner
            pending.appMoves.append(AppMove(slot: slot, source: charge.source, destination: owner.key, counts: counts))
        }
    }

    /// The store has pointed accumulation at `fingerprint`.
    ///
    /// `switched` is the store's own verdict that this is a different network
    /// from the last one joined. Offline is never a place, here as there, so it
    /// neither ends a visit nor starts one.
    public func join(_ fingerprint: NetworkFingerprint, label: String,
                     switched: Bool, now: Date = Date()) {
        guard database != nil, fingerprint.id != NetworkFingerprint.offline.id else { return }
        let network = NetworkRef(id: fingerprint.id, kind: fingerprint.kind, label: label)
        lastJoined = network

        if var current = open {
            let quiet = now.timeIntervalSince(current.lastSeen) >= Self.sessionGap
            // A change of kind is a new visit, so hours already counted keep the
            // kind they were counted as. Relabelled in place, one visit that
            // spanned home Wi-Fi and a hotspot read as all Hotspot (#70).
            if current.network.id == network.id && current.network.kind == network.kind
                && !switched && !quiet {
                // The same visit, perhaps renamed.
                current.network = network
                current.provisionalUntil = nil
                open = current
                return
            }
            if let until = current.provisionalUntil, now <= until {
                // The visit traffic opened was on this network all along.
                current.network = network
                current.provisionalUntil = nil
                open = current
                return
            }
        }
        closeOpenSession(reevaluatingMetered: true)
        startSession(on: network, at: now, provisional: false)
    }

    /// The visit the Mac is on (#923), as Usage History › Sessions lists it:
    /// for the menu bar's **This connection**, which counts it the same way.
    /// Nil before any traffic, or after a silence long enough that the next
    /// traffic starts a new visit.
    public func currentVisit(now: Date = Date()) -> (id: Int64, start: Date, networkID: String)? {
        guard let open, now.timeIntervalSince(open.lastSeen) < Self.sessionGap else { return nil }
        return (open.id, open.start, open.network.id)
    }

    /// The session traffic at `now` belongs to, and the hour it falls in.
    private func slot(at now: Date) -> Slot? {
        guard database != nil else { return nil }
        if var current = open, now.timeIntervalSince(current.lastSeen) < Self.sessionGap {
            // `max`, so a clock set backwards cannot rewind a session's end.
            current.lastSeen = max(current.lastSeen, now)
            open = current
        } else {
            // The first traffic ever, or the first after a long silence.
            let network = lastJoined ?? NetworkRef(
                id: NetworkFingerprint.offline.id, kind: .offline,
                label: NetworkFingerprint.offline.defaultLabel)
            startSession(on: network, at: now, provisional: true)
        }
        return Slot(hour: hourStart(now), session: open!.id)
    }

    private func startSession(on network: NetworkRef, at now: Date, provisional: Bool) {
        closeOpenSession(reevaluatingMetered: false)
        open = OpenSession(id: nextSessionID, network: network, start: now, lastSeen: now,
                           isMetered: false,
                           provisionalUntil: provisional ? now + Self.provisionalWindow : nil)
        nextSessionID += 1
    }

    /// Settles the open session's row.
    ///
    /// On a network change the verdict is read once more, because it still
    /// describes the session being closed: the store reports a new network
    /// before metering re-evaluates. After a long silence it is not read, since
    /// by then it may describe wherever the Mac woke up; the session keeps the
    /// verdict from its last write.
    private func closeOpenSession(reevaluatingMetered: Bool) {
        guard var current = open else { return }
        if reevaluatingMetered { current.isMetered = isMetered() }
        if records.usage || !pending.isEmpty || lastWrittenOpen != nil {
            pending.sessions[current.id] = SessionRow(current)
        }
        open = nil
        lastWrittenOpen = nil
    }

    private func hourStart(_ date: Date) -> Int64 {
        let start = calendar.dateInterval(of: .hour, for: date)?.start ?? date
        return Int64(start.timeIntervalSince1970)
    }

    /// The watch's list for one metered connection (#96), written with the next
    /// flush. Each update is kept once per report, with the visit on
    /// `networkID` it was first seen on: History can split one connection into
    /// several visits, and the list goes on growing across them.
    public func recordUpdates(_ sightings: [UpdateWatch.Sighting], report: Date, networkID: String) {
        guard records.usage else { return }
        for sighting in sightings {
            pending.updates["\(report.timeIntervalSince1970)|\(sighting.id)"] =
                UpdateRow(report: report, networkID: networkID, sighting: sighting)
        }
    }

    // MARK: Writing

    /// Writes everything recorded since the last flush, synchronously.
    ///
    /// Synchronous on purpose: it is called on quit, when an asynchronous
    /// write would race the process exiting. A flush is a handful of upserts in
    /// one transaction, well under a millisecond.
    public func flush(now: Date = Date()) {
        guard let database else { return }
        // The visit is Usage History's, and what's kept for the other two is
        // filed under it: with nothing to file, it isn't written (#1045).
        if var current = open, records.usage || !pending.isEmpty {
            current.isMetered = isMetered()
            open = current
            let row = SessionRow(current)
            if row != lastWrittenOpen {
                pending.sessions[current.id] = row
                lastWrittenOpen = row
            }
        }
        if !pending.isEmpty {
            let batch = pending
            pending = Pending()
            if !queue.sync(execute: { Self.write(batch, to: database) }) {
                // Receipts from a rolled-back batch might share a row with
                // earlier traffic. They can no longer authorize a debit.
                historyGeneration &+= 1
            }
        }
        if let lastPruned, calendar.isDate(lastPruned, inSameDayAs: now) { return }
        prune(now: now)
    }

    private static func write(_ batch: Pending, to database: SQLiteDatabase) -> Bool {
        let wroteUsage: Bool
        do {
            try database.transaction {
                let sessions = try database.prepare("""
                    INSERT INTO sessions (id, network_id, kind, label, started_at, ended_at, metered)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                    ON CONFLICT(id) DO UPDATE SET
                        network_id = excluded.network_id, kind = excluded.kind,
                        label = excluded.label, ended_at = excluded.ended_at,
                        metered = excluded.metered
                    """)
                for row in batch.sessions.values {
                    try sessions.run([.int(row.id), .text(row.networkID), .text(row.kind.rawValue),
                                      .text(row.label), .real(row.start.timeIntervalSince1970),
                                      .real(row.end.timeIntervalSince1970),
                                      .int(row.isMetered ? 1 : 0)])
                }

                let apps = try database.prepare("""
                    INSERT INTO apps (key, name, bundle_path, is_system, parent_key, parent_name, parent_bundle_path)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                    ON CONFLICT(key) DO UPDATE SET
                        name = excluded.name, bundle_path = excluded.bundle_path,
                        is_system = excluded.is_system, parent_key = excluded.parent_key,
                        parent_name = excluded.parent_name,
                        parent_bundle_path = excluded.parent_bundle_path
                    """)
                for identity in batch.identities.values {
                    try apps.run([.text(identity.key), .text(identity.displayName),
                                  identity.bundlePath.map { .text($0) } ?? .null,
                                  .int(identity.isSystem ? 1 : 0),
                                  identity.parent.map { .text($0.key) } ?? .null,
                                  identity.parent.map { .text($0.displayName) } ?? .null,
                                  identity.parent.map { .text($0.bundlePath) } ?? .null])
                }

                let traffic = try database.prepare("""
                    INSERT INTO traffic (hour, session_id, iface_in, iface_out, local_in, local_out, app_in, app_out)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
                    ON CONFLICT(hour, session_id) DO UPDATE SET
                        iface_in = iface_in + excluded.iface_in,
                        iface_out = iface_out + excluded.iface_out,
                        local_in = local_in + excluded.local_in,
                        local_out = local_out + excluded.local_out,
                        app_in = app_in + excluded.app_in,
                        app_out = app_out + excluded.app_out
                    """)
                for (slot, sums) in batch.traffic {
                    try traffic.run([.int(slot.hour), .int(slot.session),
                                     .int(sums.interfaceIn), .int(sums.interfaceOut),
                                     .int(sums.localIn), .int(sums.localOut),
                                     .int(sums.appIn), .int(sums.appOut)])
                }

                let appTraffic = try database.prepare("""
                    INSERT INTO app_traffic (hour, session_id, app_key, bytes_in, bytes_out)
                    VALUES (?1, ?2, ?3, ?4, ?5)
                    ON CONFLICT(hour, session_id, app_key) DO UPDATE SET
                        bytes_in = bytes_in + excluded.bytes_in,
                        bytes_out = bytes_out + excluded.bytes_out
                    """)
                for (slot, apps) in batch.apps {
                    for (key, sums) in apps {
                        try appTraffic.run([.int(slot.hour), .int(slot.session), .text(key),
                                            .int(sums.bytesIn), .int(sums.bytesOut)])
                    }
                }

                if !batch.filterDownloads.isEmpty {
                    let downloads = try database.prepare("""
                        INSERT INTO filter_downloads (hour, session_id, app_key, session_start, bytes_in)
                        VALUES (?1, ?2, ?3, ?4, ?5)
                        ON CONFLICT(hour, session_id, app_key) DO UPDATE SET
                            bytes_in = CASE WHEN session_start = excluded.session_start
                                           THEN bytes_in + excluded.bytes_in ELSE excluded.bytes_in END,
                            session_start = excluded.session_start
                        """)
                    for (slot, apps) in batch.filterDownloads {
                        guard let start = batch.filterSessionStarts[slot.session] else { continue }
                        for (key, bytes) in apps {
                            try downloads.run([.int(slot.hour), .int(slot.session), .text(key), .real(start), .int(bytes)])
                        }
                    }
                }

                if !batch.virtualMachines.isEmpty {
                    let machines = try database.prepare("""
                        INSERT INTO vm_traffic (hour, session_id, bytes_in, bytes_out)
                        VALUES (?1, ?2, ?3, ?4)
                        ON CONFLICT(hour, session_id) DO UPDATE SET
                            bytes_in = bytes_in + excluded.bytes_in,
                            bytes_out = bytes_out + excluded.bytes_out
                        """)
                    for (slot, bytes) in batch.virtualMachines {
                        try machines.run([.int(slot.hour), .int(slot.session),
                                          .int(bytes.bytesIn), .int(bytes.bytesOut)])
                    }
                }

                if !batch.appMoves.isEmpty {
                    try moveAppTraffic(batch.appMoves, credit: appTraffic, in: database)
                }

                let listBlocks = try database.prepare("""
                    INSERT INTO list_blocks (hour, session_id, app_key, name, list, count)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                    ON CONFLICT(hour, session_id, app_key, name, list) DO UPDATE SET
                        count = count + excluded.count
                    """)
                for (slot, blocks) in batch.listBlocks {
                    for (key, count) in blocks {
                        try listBlocks.run([.int(slot.hour), .int(slot.session), .text(key.appKey),
                                            .text(key.name), .text(key.list), .int(count)])
                    }
                }

                // After the sessions, so a visit opened since the last flush
                // is there to be found. The visit and the time are the first
                // seen; later scans only bring the figures up to date.
                let updates = try database.prepare("""
                    INSERT INTO updates (report, source, name, session_id, app, bytes, upper_bound,
                                         version, seen_at)
                    SELECT ?1, ?2, ?3, id, ?4, ?5, ?6, ?7, ?8 FROM sessions
                    WHERE network_id = ?9 AND started_at <= ?8
                    ORDER BY started_at DESC LIMIT 1
                    ON CONFLICT(report, source, name) DO UPDATE SET
                        app = excluded.app, bytes = excluded.bytes,
                        upper_bound = excluded.upper_bound, version = excluded.version
                    """)
                for row in batch.updates.values {
                    let sighting = row.sighting
                    try updates.run([.real(row.report.timeIntervalSince1970), .text(sighting.source.rawValue),
                                     .text(sighting.name), sighting.app.map { .text($0) } ?? .null,
                                     .int(sighting.bytes), .int(sighting.isUpperBound ? 1 : 0),
                                     sighting.version.map { .text($0) } ?? .null,
                                     .real((sighting.downloadStart ?? sighting.lastSeen).timeIntervalSince1970),
                                     .text(row.networkID)])
                }
            }
            wroteUsage = true
        } catch {
            wroteUsage = false
            // Dropped rather than retried: a database that refuses one write
            // will refuse the next, and holding the batch would grow without
            // bound. The popover's own totals are unaffected.
            NSLog("NetworkMonitor: history write failed: \(error)")
        }

        if !batch.filterDownloads.isEmpty && UserDefaults.standard.bool(forKey: "flowBytesProbe") {
            FilterController.log.notice("download-history transaction committed=\(wroteUsage, privacy: .public) slots=\(batch.filterDownloads.count, privacy: .public)")
        }

        if !batch.incoming.isEmpty {
            do {
                try database.transaction {
                    let incoming = try database.prepare("""
                        INSERT INTO incoming_traffic (hour, session_id, app_key, address, port, place, bytes_in, bytes_out)
                        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
                        ON CONFLICT(hour, session_id, app_key, address, port, place) DO UPDATE SET
                            bytes_in = bytes_in + excluded.bytes_in, bytes_out = bytes_out + excluded.bytes_out
                        """)
                    for (slot, sums) in batch.incoming {
                        for (key, bytes) in sums {
                            try incoming.run([.int(slot.hour), .int(slot.session), .text(key.appKey), .text(key.address),
                                              .int(Int64(key.port)), .int(Int64(key.place)),
                                              .int(bytes.bytesIn), .int(bytes.bytesOut)])
                        }
                    }
                }
            } catch {
                NSLog("NetworkMonitor: writing what came in failed: \(error)")
            }
        }

        // Servers in a transaction of their own: whatever goes wrong with them
        // must never cost Usage History the figures above.
        guard !batch.servers.isEmpty || !batch.blocked.isEmpty || !batch.names.isEmpty else { return wroteUsage }
        do {
            try database.transaction {
                // Three small upserts per app and server, each on an index. A
                // flush carries at most a few hundred, so resolving ids in SQL
                // costs less than keeping a cache of them in sync. `MIN`, because
                // a flush that spans an hour boundary holds two hours in no
                // particular order.
                let server = try database.prepare("""
                    INSERT INTO servers (address) VALUES (?1) ON CONFLICT(address) DO NOTHING
                    """)
                let appServer = try database.prepare("""
                    INSERT INTO app_servers (app_key, server_id, first_seen)
                    VALUES (?1, (SELECT id FROM servers WHERE address = ?2), ?3)
                    ON CONFLICT(app_key, server_id) DO UPDATE SET
                        first_seen = MIN(first_seen, excluded.first_seen)
                    """)
                let serverTraffic = try database.prepare("""
                    INSERT INTO server_traffic (hour, session_id, app_server_id, bytes_in, bytes_out)
                    VALUES (?1, ?2,
                            (SELECT a.id FROM app_servers a JOIN servers v ON v.id = a.server_id
                             WHERE a.app_key = ?3 AND v.address = ?4),
                            ?5, ?6)
                    ON CONFLICT(hour, session_id, app_server_id) DO UPDATE SET
                        bytes_in = bytes_in + excluded.bytes_in,
                        bytes_out = bytes_out + excluded.bytes_out
                    """)
                for (slot, servers) in batch.servers {
                    for (key, sums) in servers {
                        try server.run([.text(key.address)])
                        try appServer.run([.text(key.appKey), .text(key.address),
                                           .real(TimeInterval(slot.hour))])
                        try serverTraffic.run([.int(slot.hour), .int(slot.session),
                                               .text(key.appKey), .text(key.address),
                                               .int(sums.bytesIn), .int(sums.bytesOut)])
                    }
                }

                let blocked = try database.prepare("""
                    INSERT INTO server_traffic (hour, session_id, app_server_id, blocked)
                    VALUES (?1, ?2,
                            (SELECT a.id FROM app_servers a JOIN servers v ON v.id = a.server_id
                             WHERE a.app_key = ?3 AND v.address = ?4),
                            ?5)
                    ON CONFLICT(hour, session_id, app_server_id) DO UPDATE SET
                        blocked = blocked + excluded.blocked
                    """)
                for (slot, attempts) in batch.blocked {
                    for (key, count) in attempts {
                        try server.run([.text(key.address)])
                        try appServer.run([.text(key.appKey), .text(key.address),
                                           .real(TimeInterval(slot.hour))])
                        try blocked.run([.int(slot.hour), .int(slot.session),
                                         .text(key.appKey), .text(key.address), .int(count)])
                    }
                }

                let named = try database.prepare("""
                    INSERT INTO server_names (hour, session_id, app_server_id, name, allowed, blocked)
                    VALUES (?1, ?2,
                            (SELECT a.id FROM app_servers a JOIN servers v ON v.id = a.server_id
                             WHERE a.app_key = ?3 AND v.address = ?4),
                            ?5, ?6, ?7)
                    ON CONFLICT(hour, session_id, app_server_id, name) DO UPDATE SET
                        allowed = allowed + excluded.allowed,
                        blocked = blocked + excluded.blocked
                    """)
                for (slot, names) in batch.names {
                    for (key, counts) in names {
                        try server.run([.text(key.server.address)])
                        try appServer.run([.text(key.server.appKey), .text(key.server.address),
                                           .real(TimeInterval(slot.hour))])
                        try named.run([.int(slot.hour), .int(slot.session),
                                       .text(key.server.appKey), .text(key.server.address),
                                       .text(key.name), .int(counts.allowed), .int(counts.blocked)])
                    }
                }
            }
        } catch {
            NSLog("NetworkMonitor: writing servers failed: \(error)")
        }
        return wroteUsage
    }

    // MARK: Retention

    /// Deletes everything older than the retention window allows.
    public func prune(now: Date = Date()) {
        lastPruned = now
        guard let database, let cutoff = retention.cutoff(now: now, calendar: calendar) else { return }
        let keep = open?.id ?? -1
        queue.sync {
            do {
                try database.transaction {
                    let hour = Int64(cutoff.timeIntervalSince1970)
                    try database.prepare("DELETE FROM traffic WHERE hour < ?1").run([.int(hour)])
                    try database.prepare("DELETE FROM app_traffic WHERE hour < ?1").run([.int(hour)])
                    try database.prepare("DELETE FROM filter_downloads WHERE hour < ?1").run([.int(hour)])
                    try database.prepare("DELETE FROM vm_traffic WHERE hour < ?1").run([.int(hour)])
                    try database.prepare("DELETE FROM server_traffic WHERE hour < ?1").run([.int(hour)])
                    try database.prepare("DELETE FROM server_names WHERE hour < ?1").run([.int(hour)])
                    try database.prepare("DELETE FROM list_blocks WHERE hour < ?1").run([.int(hour)])
                    try database.prepare("DELETE FROM incoming_traffic WHERE hour < ?1").run([.int(hour)])
                    try database.prepare("DELETE FROM sessions WHERE ended_at < ?1 AND id != ?2")
                        .run([.real(cutoff.timeIntervalSince1970), .int(keep)])
                    try database.execute("DELETE FROM updates WHERE session_id NOT IN (SELECT id FROM sessions)")
                    try database.execute("""
                        DELETE FROM app_servers
                        WHERE id NOT IN (SELECT DISTINCT app_server_id FROM server_traffic)
                          AND id NOT IN (SELECT DISTINCT app_server_id FROM server_names)
                        """)
                    // A server's app keeps its name too: with Usage History
                    // off (#1045) that's all there is of it.
                    try database.execute("""
                        DELETE FROM apps WHERE key NOT IN (SELECT DISTINCT app_key FROM app_traffic)
                          AND key NOT IN (SELECT DISTINCT app_key FROM app_servers)
                          AND key NOT IN (SELECT DISTINCT app_key FROM list_blocks)
                          AND key NOT IN (SELECT DISTINCT app_key FROM incoming_traffic)
                          AND key NOT IN (SELECT DISTINCT app_key FROM filter_downloads)
                          AND key NOT IN (SELECT '\(VirtualMachines.key)' FROM vm_traffic LIMIT 1)
                        """)
                    try database.execute("""
                        DELETE FROM servers WHERE id NOT IN (SELECT DISTINCT server_id FROM app_servers)
                        """)
                }
                try database.execute("PRAGMA incremental_vacuum")
            } catch {
                NSLog("NetworkMonitor: history prune failed: \(error)")
            }
        }
    }

    /// Deletes all history. The visit in progress carries on as a new session
    /// from `now`, so nothing from before the clear can reappear.
    public func clear(now: Date = Date()) {
        guard let database else { return }
        historyGeneration &+= 1
        pending = Pending()
        serversThisHour = (0, [:])
        incomingThisHour = (0, [:])
        lastWrittenOpen = nil
        if let current = open {
            open = OpenSession(id: nextSessionID, network: current.network, start: now,
                               lastSeen: now, isMetered: current.isMetered,
                               provisionalUntil: current.provisionalUntil)
            nextSessionID += 1
        }
        queue.sync {
            do {
                try database.transaction {
                    for table in ["list_blocks", "server_names", "server_traffic", "app_servers", "servers",
                                  "filter_downloads", "vm_traffic", "app_traffic", "traffic", "updates", "sessions",
                                  "incoming_traffic", "incoming_known", "apps"] {
                        try database.execute("DELETE FROM \(table)")
                    }
                    try Self.markIncomingRecorded(database)
                }
                try database.execute("PRAGMA incremental_vacuum")
            } catch {
                NSLog("NetworkMonitor: clearing history failed: \(error)")
            }
        }
    }

    // MARK: Reading

    /// The report for one period, computed off the main thread and delivered on
    /// it. Writes what is pending first, so the current hour is never missing.
    public func loadReport(for period: HistoryPeriod, filter: HistoryFilter = HistoryFilter(),
                           completion: @escaping (HistoryReport) -> Void) {
        guard let database else {
            completion(.empty(period, filter, calendar: calendar))
            return
        }
        flush()
        let calendar = calendar
        queue.async {
            let report = Self.query(database, period: period, filter: filter, calendar: calendar)
            DispatchQueue.main.async { completion(report) }
        }
    }

    /// The same report, synchronously. For tests and for export.
    public func report(for period: HistoryPeriod,
                       filter: HistoryFilter = HistoryFilter()) -> HistoryReport {
        guard let database else { return .empty(period, filter, calendar: calendar) }
        flush()
        let calendar = calendar
        return queue.sync { Self.query(database, period: period, filter: filter, calendar: calendar) }
    }

    /// Which servers each app talked to in `period`, biggest first,
    /// synchronously. The Connections window names them and groups them by
    /// company, country and app.
    public func servers(in period: HistoryPeriod,
                        filter: HistoryFilter = HistoryFilter()) -> [ServerUsage] {
        servers(from: period.start, to: period.end, filter: filter)
    }

    /// The same for any span of whole hours, such as the part of a day picked
    /// on the Connections window's timeline.
    public func servers(from start: Date, to end: Date, filter: HistoryFilter = HistoryFilter(),
                        measure: ServerMeasure = .bytes) -> [ServerUsage] {
        guard let database else { return [] }
        flush()
        return queue.sync { Self.queryServers(database, from: start, to: end, filter: filter, measure: measure) }
    }

    /// Whether the database opened: without it, every report is empty.
    public var isOpen: Bool { database != nil }

    /// Several reads in one go, off the main thread, after writing what's
    /// pending: the widget's figures (#108) need a day, an hour and a few
    /// totals, and the menu bar shouldn't wait for any of them. `work` runs on
    /// the history's queue; its result comes back on the main thread.
    public func read<T>(_ work: @escaping (HistoryReader) -> T, completion: @escaping (T) -> Void) {
        flush()
        let reader = HistoryReader(database: database, calendar: calendar)
        queue.async {
            let result = work(reader)
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// The same, synchronously. For tests.
    public func readNow<T>(_ work: (HistoryReader) -> T) -> T {
        flush()
        let reader = HistoryReader(database: database, calendar: calendar)
        return queue.sync { work(reader) }
    }

    /// What the lists blocked in a span (#250), by app, name and list, most
    /// first. Synchronous, after writing what's pending.
    public func listBlocks(from start: Date, to end: Date) -> [ListBlock] {
        guard let database else { return [] }
        flush()
        return queue.sync { Self.queryListBlocks(database, from: start, to: end) }
    }

    /// The same, read on History's queue and handed back on the main thread:
    /// for the popover, which mustn't wait for a month's blocks as it opens
    /// (#436).
    public func loadListBlocks(from start: Date, to end: Date, completion: @escaping ([ListBlock]) -> Void) {
        guard let database else {
            completion([])
            return
        }
        flush()
        queue.async {
            let rows = Self.queryListBlocks(database, from: start, to: end)
            DispatchQueue.main.async { completion(rows) }
        }
    }

    static func queryListBlocks(_ database: SQLiteDatabase, from start: Date, to end: Date) -> [ListBlock] {
        do {
            let query = try database.prepare("""
                SELECT b.app_key, p.name, b.name, b.list, SUM(b.count), MAX(b.hour)
                FROM list_blocks b
                LEFT JOIN apps p ON p.key = b.app_key
                WHERE b.hour >= ?1 AND b.hour < ?2
                GROUP BY b.app_key, b.name, b.list
                ORDER BY SUM(b.count) DESC, b.name
                """)
            query.bind([.int(Int64(start.timeIntervalSince1970)), .int(Int64(end.timeIntervalSince1970))])
            var rows: [ListBlock] = []
            while try query.step() {
                let key = query.string(0) ?? ""
                rows.append(ListBlock(appKey: key, appName: query.string(1) ?? (key as NSString).lastPathComponent,
                                      name: query.string(2) ?? "", list: query.string(3) ?? "",
                                      count: query.int64(4),
                                      last: Date(timeIntervalSince1970: TimeInterval(query.int64(5)))))
            }
            return rows
        } catch {
            NSLog("NetworkMonitor: reading list blocks failed: \(error)")
            return []
        }
    }

    /// How many connections the lists blocked in a span (#250).
    public func listBlockCount(from start: Date, to end: Date) -> Int64 {
        listBlocks(from: start, to: end).reduce(0) { $0 + $1.count }
    }

    /// What the lists blocked, hour by hour, for the Ads window's chart (#251).
    /// Hours with none are left out.
    ///
    /// Narrowed to one app, one site, or one site in one app (#536): a row
    /// chosen in the window's list shows its share of each bar. A site is the
    /// name and every name under it whose site it is, as the list groups them.
    public func listBlockHours(from start: Date, to end: Date, appKey: String? = nil,
                               site: String? = nil) -> [(hour: Date, count: Int64)] {
        guard let database else { return [] }
        flush()
        return queue.sync {
            do {
                var conditions = ["hour >= ?1", "hour < ?2"]
                var values: [SQLiteStatement.Value] = [.int(Int64(start.timeIntervalSince1970)),
                                             .int(Int64(end.timeIntervalSince1970))]
                if let appKey {
                    values.append(.text(appKey))
                    conditions.append("app_key = ?\(values.count)")
                }
                if let site {
                    // The names that could be under it; SiteName decides below.
                    values.append(.text(site))
                    conditions.append("(name = ?\(values.count) OR name LIKE '%.' || ?\(values.count))")
                }
                let query = try database.prepare("""
                    SELECT hour, name, SUM(count) FROM list_blocks
                    WHERE \(conditions.joined(separator: " AND "))
                    GROUP BY hour, name ORDER BY hour
                    """)
                query.bind(values)
                var hours: [(hour: Date, count: Int64)] = []
                while try query.step() {
                    if let site, SiteName.site(of: query.string(1) ?? "") != site { continue }
                    let hour = Date(timeIntervalSince1970: TimeInterval(query.int64(0)))
                    if hours.last?.hour == hour {
                        hours[hours.count - 1].count += query.int64(2)
                    } else {
                        hours.append((hour, query.int64(2)))
                    }
                }
                return hours
            } catch {
                NSLog("NetworkMonitor: reading list block hours failed: \(error)")
                return []
            }
        }
    }

    /// The first hour anything was blocked by a list, or nil.
    public func listBlocksSince() -> Date? {
        guard let database else { return nil }
        return queue.sync {
            (try? database.scalar("SELECT MIN(hour) FROM list_blocks"))
                .map { Date(timeIntervalSince1970: TimeInterval($0)) }
        }
    }

    /// Bytes to and from servers, hour by hour, for the Connections window's
    /// timeline. Hours with none are left out.
    public func serverHours(from start: Date, to end: Date, filter: HistoryFilter = HistoryFilter(),
                            measure: ServerMeasure = .bytes) -> [ServerHour] {
        guard let database else { return [] }
        flush()
        return queue.sync {
            Self.queryServerHours(database, from: start, to: end, filter: filter, measure: measure)
        }
    }

    /// What the Connections window shows: the servers in `span`, the period's
    /// hourly totals, and the first hour any server was recorded. Computed off
    /// the main thread and delivered on it, after writing what's pending, as
    /// `loadReport` does.
    public func loadServers(in span: DateInterval, hoursOf period: DateInterval,
                            filter: HistoryFilter, measure: ServerMeasure = .bytes,
                            completion: @escaping (ServerReport) -> Void) {
        guard let database else {
            completion(ServerReport(servers: [], hours: [], recordingSince: nil))
            return
        }
        flush()
        queue.async {
            var report = ServerReport(
                servers: Self.queryServers(database, from: span.start, to: span.end, filter: filter,
                                           measure: measure),
                hours: Self.queryServerHours(database, from: period.start, to: period.end, filter: filter,
                                             measure: measure),
                recordingSince: (try? database.scalar("SELECT MIN(hour) FROM server_traffic"))
                    .map { Date(timeIntervalSince1970: TimeInterval($0)) })
            if measure == .bytes {
                report.incoming = Self.queryIncoming(database, from: span.start, to: span.end, filter: filter)
                report.incomingHours = Self.queryIncomingHours(database, period, filter, countedOnly: false)
                report.countedIncomingHours = Self.queryIncomingHours(database, period, filter, countedOnly: true)
                report.incomingSince = (try? database.scalar("SELECT CAST(first_seen AS INTEGER) FROM incoming_known WHERE key = ''"))
                    .flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
            }
            DispatchQueue.main.async { completion(report) }
        }
    }

    static func queryIncoming(_ database: SQLiteDatabase, from start: Date, to end: Date,
                              filter: HistoryFilter) -> [IncomingUsage] {
        let (whereSQL, values) = conditions(filter, hourColumn: "t.hour", appTable: "t")
        do {
            let query = try database.prepare("""
                SELECT t.app_key, p.name, p.bundle_path, p.is_system, t.address, t.port, t.place,
                       SUM(t.bytes_in), SUM(t.bytes_out)
                FROM incoming_traffic t
                JOIN sessions s ON s.id = t.session_id
                LEFT JOIN apps p ON p.key = t.app_key
                WHERE \(whereSQL)
                GROUP BY t.app_key, t.address, t.port, t.place
                """)
            query.bind([.int(Int64(start.timeIntervalSince1970)), .int(Int64(end.timeIntervalSince1970))] + values)
            var rows: [IncomingUsage] = []
            while try query.step() {
                let key = query.string(0) ?? ""
                rows.append(IncomingUsage(
                    appKey: key, appName: query.string(1) ?? (key as NSString).lastPathComponent,
                    bundlePath: query.string(2), isSystem: query.int64(3) != 0,
                    address: query.string(4) ?? "", port: Int(query.int64(5)),
                    place: IncomingPlace(rawValue: Int(query.int64(6))) ?? .internet,
                    bytesIn: query.int64(7), bytesOut: query.int64(8)))
            }
            return rows
        } catch {
            NSLog("NetworkMonitor: reading what came in failed: \(error)")
            return []
        }
    }

    private static func queryIncomingHours(_ database: SQLiteDatabase, _ span: DateInterval, _ filter: HistoryFilter,
                                           countedOnly: Bool) -> [ServerHour] {
        let (whereSQL, values) = conditions(filter, hourColumn: "t.hour", appTable: "t")
        do {
            let query = try database.prepare("""
                SELECT t.hour, SUM(t.bytes_in), SUM(t.bytes_out)
                FROM incoming_traffic t
                JOIN sessions s ON s.id = t.session_id
                LEFT JOIN apps p ON p.key = t.app_key
                WHERE \(whereSQL)\(countedOnly ? " AND t.place != \(IncomingPlace.ownNetwork.rawValue)" : "")
                GROUP BY t.hour
                ORDER BY t.hour
                """)
            query.bind([.int(Int64(span.start.timeIntervalSince1970)),
                        .int(Int64(span.end.timeIntervalSince1970))] + values)
            var hours: [ServerHour] = []
            while try query.step() {
                hours.append(ServerHour(hour: Date(timeIntervalSince1970: TimeInterval(query.int64(0))),
                                        bytesIn: query.int64(1), bytesOut: query.int64(2)))
            }
            return hours
        } catch {
            NSLog("NetworkMonitor: reading what came in failed: \(error)")
            return []
        }
    }

    /// The columns a measure is read from: bytes in and out, or blocked
    /// connections as "in" with nothing out.
    private static func columns(_ measure: ServerMeasure) -> (in: String, out: String) {
        switch measure {
        case .bytes:   return ("SUM(t.bytes_in)", "SUM(t.bytes_out)")
        case .blocked: return ("SUM(t.blocked)", "0")
        }
    }

    static func queryServers(_ database: SQLiteDatabase, from start: Date, to end: Date,
                                     filter: HistoryFilter, measure: ServerMeasure = .bytes) -> [ServerUsage] {
        let (whereSQL, values) = conditions(filter, hourColumn: "t.hour", appTable: "a")
        let (inSQL, outSQL) = columns(measure)
        do {
            // HAVING leaves out servers with none of the measure: one that was
            // only ever blocked moved no bytes, and one that moved bytes was
            // never blocked.
            // `v.name` is the address's last name from any app, all there was
            // before #247: used only for a row with no names of its own, ever.
            let query = try database.prepare("""
                SELECT a.app_key, v.address, \(inSQL), \(outSQL), a.first_seen,
                       p.name, p.bundle_path, p.is_system, p.parent_name,
                       CASE WHEN EXISTS (SELECT 1 FROM server_names n WHERE n.app_server_id = t.app_server_id)
                            THEN NULL ELSE v.name END,
                       t.app_server_id
                FROM server_traffic t
                JOIN app_servers a ON a.id = t.app_server_id
                JOIN servers v ON v.id = a.server_id
                JOIN sessions s ON s.id = t.session_id
                LEFT JOIN apps p ON p.key = a.app_key
                WHERE \(whereSQL)
                GROUP BY t.app_server_id
                HAVING \(inSQL) + \(outSQL) > 0
                ORDER BY \(inSQL) + \(outSQL) DESC
                """)
            query.bind([.int(Int64(start.timeIntervalSince1970)),
                        .int(Int64(end.timeIntervalSince1970))] + values)
            let names = try queryNames(database, from: start, to: end, filter: filter, measure: measure)
            var rows: [ServerUsage] = []
            while try query.step() {
                let key = query.string(0) ?? ""
                let own = names[query.int64(10)] ?? []
                rows.append(ServerUsage(
                    appKey: key, address: query.string(1) ?? "",
                    bytesIn: query.int64(2), bytesOut: query.int64(3),
                    firstSeen: Date(timeIntervalSince1970: query.double(4)),
                    appName: query.string(5) ?? (key as NSString).lastPathComponent,
                    bundlePath: query.string(6), isSystem: query.int64(7) != 0,
                    parentName: query.string(8), name: own.first ?? query.string(9),
                    otherNames: Array(own.dropFirst())))
            }
            return rows
        } catch {
            NSLog("NetworkMonitor: reading servers failed: \(error)")
            return []
        }
    }

    /// Each app and address's names in the span, busiest first: the names it
    /// was let through to, for traffic, or the names blocked, for Blocked. So
    /// a name that was only ever blocked never labels bytes (#247).
    private static func queryNames(_ database: SQLiteDatabase, from start: Date, to end: Date,
                                   filter: HistoryFilter, measure: ServerMeasure) throws -> [Int64: [String]] {
        let (whereSQL, values) = conditions(filter, hourColumn: "n.hour", appTable: "a")
        let count = measure == .bytes ? "SUM(n.allowed)" : "SUM(n.blocked)"
        let query = try database.prepare("""
            SELECT n.app_server_id, n.name, \(count)
            FROM server_names n
            JOIN app_servers a ON a.id = n.app_server_id
            JOIN sessions s ON s.id = n.session_id
            LEFT JOIN apps p ON p.key = a.app_key
            WHERE \(whereSQL)
            GROUP BY n.app_server_id, n.name
            HAVING \(count) > 0
            ORDER BY n.app_server_id, \(count) DESC, n.name
            """)
        query.bind([.int(Int64(start.timeIntervalSince1970)), .int(Int64(end.timeIntervalSince1970))] + values)
        var names: [Int64: [String]] = [:]
        while try query.step() {
            guard let name = query.string(1) else { continue }
            names[query.int64(0), default: []].append(name)
        }
        return names
    }

    private static func queryServerHours(_ database: SQLiteDatabase, from start: Date, to end: Date,
                                         filter: HistoryFilter,
                                         measure: ServerMeasure = .bytes) -> [ServerHour] {
        let (whereSQL, values) = conditions(filter, hourColumn: "t.hour", appTable: "a")
        let (inSQL, outSQL) = columns(measure)
        do {
            let query = try database.prepare("""
                SELECT t.hour, \(inSQL), \(outSQL)
                FROM server_traffic t
                JOIN app_servers a ON a.id = t.app_server_id
                JOIN sessions s ON s.id = t.session_id
                LEFT JOIN apps p ON p.key = a.app_key
                WHERE \(whereSQL)
                GROUP BY t.hour
                HAVING \(inSQL) + \(outSQL) > 0
                ORDER BY t.hour
                """)
            query.bind([.int(Int64(start.timeIntervalSince1970)),
                        .int(Int64(end.timeIntervalSince1970))] + values)
            var hours: [ServerHour] = []
            while try query.step() {
                hours.append(ServerHour(hour: Date(timeIntervalSince1970: TimeInterval(query.int64(0))),
                                        bytesIn: query.int64(1), bytesOut: query.int64(2)))
            }
            return hours
        } catch {
            NSLog("NetworkMonitor: reading server hours failed: \(error)")
            return []
        }
    }

    /// `WHERE` terms shared by every query, for the table aliased `s`
    /// (sessions) and the hour column `hourColumn`.
    private static func conditions(_ filter: HistoryFilter, hourColumn: String,
                                   appTable: String?) -> (sql: String, values: [SQLiteStatement.Value]) {
        var terms = ["\(hourColumn) >= ?1", "\(hourColumn) < ?2"]
        var values: [SQLiteStatement.Value] = []
        func add(_ term: String, _ value: SQLiteStatement.Value) {
            values.append(value)
            terms.append(term.replacingOccurrences(of: "?", with: "?\(values.count + 2)"))
        }
        if let id = filter.networkID { add("s.network_id = ?", .text(id)) }
        if let id = filter.sessionID { add("s.id = ?", .int(id)) }
        // `charted` folds a session that never learned its network into Other.
        if let kind = filter.kind?.charted {
            if kind == .other { terms.append("s.kind IN ('other', 'offline')") }
            else { add("s.kind = ?", .text(kind.rawValue)) }
        }
        if let key = filter.appKey, let appTable {
            values.append(.text(key))
            let index = values.count + 2
            terms.append("(\(appTable).app_key = ?\(index) OR p.parent_key = ?\(index))")
        }
        return (terms.joined(separator: " AND "), values)
    }

    /// A span's internet total, clamped hour by hour exactly as `query`
    /// clamps it.
    static func queryTotal(_ database: SQLiteDatabase, _ span: DateInterval, networkID: String? = nil) -> Int64 {
        do {
            let statement = try database.prepare("""
                SELECT SUM(MAX(MIN(t.iface_in, MAX(t.iface_in - t.local_in, t.app_in)), 0)
                         + MAX(MIN(t.iface_out, MAX(t.iface_out - t.local_out, t.app_out)), 0))
                FROM traffic t
                JOIN sessions s ON s.id = t.session_id
                WHERE t.hour >= ?1 AND t.hour < ?2 \(networkID == nil ? "" : "AND s.network_id = ?3")
                """)
            statement.bind([.int(Int64(span.start.timeIntervalSince1970)),
                            .int(Int64(span.end.timeIntervalSince1970))] + (networkID.map { [.text($0)] } ?? []))
            guard try statement.step() else { return 0 }
            return statement.int64(0)
        } catch {
            return 0
        }
    }

    static func query(_ database: SQLiteDatabase, period: HistoryPeriod,
                      filter: HistoryFilter, calendar: Calendar) -> HistoryReport {
        let range: [SQLiteStatement.Value] = [.int(Int64(period.start.timeIntervalSince1970)),
                                              .int(Int64(period.end.timeIntervalSince1970))]
        do {
            // Sessions that overlap the period. Their kind colours the chart and
            // their totals fill the Sessions list.
            var sessions: [Int64: HistorySession] = [:]
            let sessionQuery = try database.prepare("""
                SELECT id, network_id, kind, label, started_at, ended_at, metered
                FROM sessions WHERE ended_at >= ?1 AND started_at < ?2
                """)
            sessionQuery.bind([.real(period.start.timeIntervalSince1970),
                               .real(period.end.timeIntervalSince1970)])
            while try sessionQuery.step() {
                let session = HistorySession(
                    id: sessionQuery.int64(0),
                    networkID: sessionQuery.string(1) ?? "",
                    kind: NetworkFingerprint.Kind(rawValue: sessionQuery.string(2) ?? "") ?? .other,
                    defaultLabel: sessionQuery.string(3) ?? "Network",
                    start: Date(timeIntervalSince1970: sessionQuery.double(4)),
                    end: Date(timeIntervalSince1970: sessionQuery.double(5)),
                    isMetered: sessionQuery.int64(6) != 0)
                sessions[session.id] = session
            }

            // Hourly totals. With an app chosen they are that app's bytes;
            // otherwise the internet figure, clamped exactly as the popover's is.
            let hourly: SQLiteStatement
            if filter.appKey != nil {
                let (whereSQL, values) = conditions(filter, hourColumn: "a.hour", appTable: "a")
                hourly = try database.prepare("""
                    SELECT a.hour, a.session_id, SUM(a.bytes_in), SUM(a.bytes_out)
                    FROM history_app_traffic a
                    JOIN apps p ON p.key = a.app_key
                    JOIN sessions s ON s.id = a.session_id
                    WHERE \(whereSQL)
                    GROUP BY a.hour, a.session_id
                    """)
                hourly.bind(range + values)
            } else {
                let (whereSQL, values) = conditions(filter, hourColumn: "t.hour", appTable: nil)
                hourly = try database.prepare("""
                    SELECT t.hour, t.session_id,
                           MIN(t.iface_in, MAX(t.iface_in - t.local_in, t.app_in)),
                           MIN(t.iface_out, MAX(t.iface_out - t.local_out, t.app_out))
                    FROM traffic t
                    JOIN sessions s ON s.id = t.session_id
                    WHERE \(whereSQL)
                    """)
                hourly.bind(range + values)
            }

            let binIntervals = period.bins(calendar: calendar)
            let binStarts = binIntervals.map(\.start)
            var binKinds = Array(repeating: [NetworkFingerprint.Kind: Int64](), count: binIntervals.count)
            var binUp = binKinds
            var byKind: [NetworkFingerprint.Kind: Int64] = [:]
            var bytesIn: Int64 = 0, bytesOut: Int64 = 0, metered: Int64 = 0
            var bySession: [Int64: Int64] = [:]
            var bySessionOut: [Int64: Int64] = [:]

            while try hourly.step() {
                let hour = Date(timeIntervalSince1970: TimeInterval(hourly.int64(0)))
                let sessionID = hourly.int64(1)
                let inBytes = max(hourly.int64(2), 0), outBytes = max(hourly.int64(3), 0)
                let bytes = inBytes + outBytes
                guard bytes > 0 else { continue }
                let session = sessions[sessionID]
                let kind = (session?.kind ?? .other).charted

                bytesIn += inBytes
                bytesOut += outBytes
                byKind[kind, default: 0] += bytes
                bySession[sessionID, default: 0] += bytes
                bySessionOut[sessionID, default: 0] += outBytes
                if session?.isMetered == true { metered += bytes }
                if let index = binIndex(of: hour, in: binStarts) {
                    binKinds[index][kind, default: 0] += bytes
                    if outBytes > 0 { binUp[index][kind, default: 0] += outBytes }
                }
            }

            // Per-app totals, nested and grouped exactly as the popover does,
            // and split by the kind of network, which colours each app's bar.
            let (appWhere, appValues) = conditions(filter, hourColumn: "a.hour", appTable: "a")
            let appQuery = try database.prepare("""
                SELECT a.app_key, p.name, p.bundle_path, p.is_system,
                       p.parent_key, p.parent_name, p.parent_bundle_path,
                       SUM(a.bytes_in), SUM(a.bytes_out), s.kind
                FROM history_app_traffic a
                JOIN apps p ON p.key = a.app_key
                JOIN sessions s ON s.id = a.session_id
                WHERE \(appWhere)
                GROUP BY a.app_key, s.kind
                """)
            appQuery.bind(range + appValues)
            var apps: [String: AppTotals] = [:]
            var appKinds: [String: [NetworkFingerprint.Kind: Int64]] = [:]
            var appKindsOut = appKinds
            while try appQuery.step() {
                let key = appQuery.string(0) ?? ""
                let parent: ParentApp? = appQuery.string(4).map {
                    ParentApp(key: $0, displayName: appQuery.string(5) ?? "",
                              bundlePath: appQuery.string(6) ?? "")
                }
                let inBytes = appQuery.int64(7), outBytes = appQuery.int64(8)
                var totals = apps[key] ?? AppTotals(displayName: VirtualMachines.displayName(
                                                        key: key, stored: appQuery.string(1) ?? key),
                                                    bundlePath: appQuery.string(2),
                                                    isSystem: appQuery.int64(3) != 0,
                                                    parent: parent)
                totals.bytesIn += inBytes
                totals.bytesOut += outBytes
                apps[key] = totals
                let kind = (NetworkFingerprint.Kind(rawValue: appQuery.string(9) ?? "") ?? .other).charted
                appKinds[key, default: [:]][kind, default: 0] += inBytes + outBytes
                if outBytes > 0 { appKindsOut[key, default: [:]][kind, default: 0] += outBytes }
            }
            let partitioned = UsageRow.partition(apps: apps, lastActivity: [:], now: period.start,
                                                 kinds: appKinds, kindsOut: appKindsOut)

            // Networks: the period's visits grouped by where they were, named
            // after the most recent one.
            var networks: [String: HistoryReport.NetworkTotal] = [:]
            let sessionTotals = bySession.compactMap { id, bytes -> HistoryReport.SessionTotal? in
                sessions[id].map { HistoryReport.SessionTotal(session: $0, bytes: bytes,
                                                              bytesOut: bySessionOut[id] ?? 0) }
            }
            for total in sessionTotals.sorted(by: { $0.session.start < $1.session.start }) {
                let session = total.session
                let previous = networks[session.networkID]
                networks[session.networkID] = HistoryReport.NetworkTotal(
                    id: session.networkID, kind: session.kind,
                    defaultLabel: session.defaultLabel,
                    bytes: (previous?.bytes ?? 0) + total.bytes,
                    isMetered: (previous?.isMetered ?? false) || session.isMetered,
                    bytesOut: (previous?.bytesOut ?? 0) + total.bytesOut)
            }

            let since = try database.scalar("SELECT MIN(hour) FROM traffic")
                .map { Date(timeIntervalSince1970: TimeInterval($0)) }

            // Session ids are integers from this database, so they're written
            // into the statement rather than bound one by one.
            var updates: [HistoryUpdate] = []
            if !sessionTotals.isEmpty {
                let ids = sessionTotals.map { String($0.session.id) }.joined(separator: ",")
                let statement = try database.prepare("""
                    SELECT session_id, COALESCE(app, name), bytes, upper_bound, version, seen_at
                    FROM updates WHERE session_id IN (\(ids)) ORDER BY seen_at
                    """)
                while try statement.step() {
                    updates.append(HistoryUpdate(
                        sessionID: statement.int64(0), appName: statement.string(1) ?? "",
                        bytes: statement.int64(2), isUpperBound: statement.int64(3) != 0,
                        version: statement.string(4),
                        seenAt: Date(timeIntervalSince1970: statement.double(5))))
                }
            }

            return HistoryReport(
                period: period, filter: filter,
                bins: binIntervals.indices.map {
                    HistoryReport.Bin(interval: binIntervals[$0], byKind: binKinds[$0], upByKind: binUp[$0])
                },
                byKind: byKind, bytesIn: bytesIn, bytesOut: bytesOut, meteredBytes: metered,
                apps: partitioned.apps, systemRows: partitioned.system,
                systemTotal: partitioned.systemTotal,
                networks: networks.values.sorted {
                    $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.defaultLabel < $1.defaultLabel
                },
                sessions: sessionTotals.sorted { $0.session.start > $1.session.start },
                recordingSince: since,
                updates: updates)
        } catch {
            NSLog("NetworkMonitor: history query failed: \(error)")
            return .empty(period, filter, calendar: calendar)
        }
    }

    /// The bar `date` falls in, by binary search over the bars' start times.
    public static func binIndex(of date: Date, in starts: [Date]) -> Int? {
        guard let first = starts.first, date >= first else { return nil }
        var low = 0, high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= date { low = middle } else { high = middle - 1 }
        }
        return low
    }

    // MARK: Export

    /// The period as CSV, one line per app per hour per visit, in bytes.
    ///
    /// Hourly and per app because that is everything the history holds; a
    /// spreadsheet can total it up any way it likes, and could not split a
    /// daily figure back apart. Without an app filter, each hour also carries a
    /// "Not attributed to an app" line for the bytes the kernel counted that no
    /// process owned, so the file adds up to the same total as the window.
    public func exportCSV(for period: HistoryPeriod, filter: HistoryFilter = HistoryFilter(),
                          networkName: (String) -> String? = { _ in nil }) -> String {
        var lines = [[L("Hour"), L("Network"), L("Network Type"), L("Metered"), L("App"),
                      L("Downloaded (bytes)"), L("Uploaded (bytes)"), L("Update That Got Through")]
                        .map(Self.csvField).joined(separator: ",")]
        guard let database else { return lines.joined(separator: "\n") + "\n" }
        flush()

        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        let range: [SQLiteStatement.Value] = [.int(Int64(period.start.timeIntervalSince1970)),
                                              .int(Int64(period.end.timeIntervalSince1970))]
        queue.sync {
            do {
                func line(_ hour: Int64, _ networkID: String, _ label: String, _ kind: String,
                          _ metered: Bool, _ app: String, _ bytesIn: Int64, _ bytesOut: Int64,
                          note: String = "") -> String {
                    let date = Date(timeIntervalSince1970: TimeInterval(hour))
                    let kindLabel = (NetworkFingerprint.Kind(rawValue: kind) ?? .other).historyLabel
                    return [formatter.string(from: date), networkName(networkID) ?? label, kindLabel,
                            metered ? L("Yes") : L("No"), app, String(bytesIn), String(bytesOut), note]
                        .map(Self.csvField).joined(separator: ",")
                }

                // Updates that got through (#96), on their app's line in the
                // hour each was first seen, or a line of their own with no
                // bytes, so the columns still add up.
                struct Note { var text: String; let networkID: String, label: String, kind: String, metered: Bool }
                var notes: [String: Note] = [:]
                let found = try database.prepare("""
                    SELECT u.seen_at, u.session_id, COALESCE(u.app, u.name), u.bytes, u.upper_bound,
                           u.version, s.network_id, s.label, s.kind, s.metered
                    FROM updates u JOIN sessions s ON s.id = u.session_id
                    WHERE u.seen_at >= ?1 AND u.seen_at < ?2
                    """)
                found.bind([.real(period.start.timeIntervalSince1970), .real(period.end.timeIntervalSince1970)])
                while try found.step() {
                    let update = HistoryUpdate(sessionID: found.int64(1), appName: found.string(2) ?? "",
                                               bytes: found.int64(3), isUpperBound: found.int64(4) != 0,
                                               version: found.string(5),
                                               seenAt: Date(timeIntervalSince1970: found.double(0)))
                    let key = "\(self.hourStart(update.seenAt)):\(update.sessionID):\(update.appName)"
                    let text = "\(update.label), \(update.amount)"
                    if notes[key] != nil { notes[key]?.text += "; " + text; continue }
                    notes[key] = Note(text: text, networkID: found.string(6) ?? "", label: found.string(7) ?? "",
                                      kind: found.string(8) ?? "", metered: found.int64(9) != 0)
                }

                // App lines, keyed by hour and session so the unattributed
                // remainder can be slotted in after each group.
                var appLines: [String: [String]] = [:]
                let (appWhere, appValues) = Self.conditions(filter, hourColumn: "a.hour", appTable: "a")
                let apps = try database.prepare("""
                    SELECT a.hour, s.id, s.network_id, s.label, s.kind, s.metered, p.name,
                           a.bytes_in, a.bytes_out, a.app_key
                    FROM history_app_traffic a
                    JOIN apps p ON p.key = a.app_key
                    JOIN sessions s ON s.id = a.session_id
                    WHERE \(appWhere)
                    ORDER BY a.hour, s.id, a.bytes_in + a.bytes_out DESC
                    """)
                apps.bind(range + appValues)
                var order: [String] = []
                while try apps.step() {
                    let key = "\(apps.int64(0)):\(apps.int64(1))"
                    if appLines[key] == nil { order.append(key) }
                    let note = notes.removeValue(forKey: key + ":" + (apps.string(6) ?? ""))
                    appLines[key, default: []].append(line(
                        apps.int64(0), apps.string(2) ?? "", apps.string(3) ?? "",
                        apps.string(4) ?? "", apps.int64(5) != 0,
                        BackgroundClient.exportName(key: apps.string(9) ?? "", stored: VirtualMachines.displayName(
                            key: apps.string(9) ?? "", stored: apps.string(6) ?? "")),
                        apps.int64(7), apps.int64(8), note: note?.text ?? ""))
                }
                // Within the filter, as the lines above are.
                for (key, note) in notes.sorted(by: { $0.key < $1.key }) where filter.appKey == nil {
                    let parts = key.split(separator: ":", maxSplits: 2).map(String.init)
                    guard parts.count == 3, let hour = Int64(parts[0]), let session = Int64(parts[1]),
                          filter.networkID.map({ $0 == note.networkID }) ?? true,
                          filter.sessionID.map({ $0 == session }) ?? true,
                          filter.kind.map({ $0 == (NetworkFingerprint.Kind(rawValue: note.kind) ?? .other).charted })
                              ?? true
                    else { continue }
                    let group = "\(parts[0]):\(parts[1])"
                    if appLines[group] == nil { order.append(group) }
                    appLines[group, default: []].append(line(hour, note.networkID, note.label, note.kind,
                                                             note.metered, parts[2], 0, 0, note: note.text))
                }

                guard filter.appKey == nil else {
                    for key in order { lines += appLines[key] ?? [] }
                    return
                }

                let (whereSQL, values) = Self.conditions(filter, hourColumn: "t.hour", appTable: nil)
                let totals = try database.prepare("""
                    SELECT t.hour, s.id, s.network_id, s.label, s.kind, s.metered,
                           MIN(t.iface_in, MAX(t.iface_in - t.local_in, t.app_in)) - t.app_in -
                             COALESCE(c.bytes_in, 0) - COALESCE(v.bytes_in, 0),
                           MIN(t.iface_out, MAX(t.iface_out - t.local_out, t.app_out)) - t.app_out -
                             COALESCE(v.bytes_out, 0)
                    FROM traffic t
                    JOIN sessions s ON s.id = t.session_id
                    LEFT JOIN (
                        SELECT hour, session_id, SUM(bytes_in) AS bytes_in
                        FROM download_credit GROUP BY hour, session_id
                    ) c ON c.hour = t.hour AND c.session_id = t.session_id
                    LEFT JOIN vm_credit v ON v.hour = t.hour AND v.session_id = t.session_id
                    WHERE \(whereSQL)
                    ORDER BY t.hour, s.id
                    """)
                totals.bind(range + values)
                var written = Set<String>()
                while try totals.step() {
                    let key = "\(totals.int64(0)):\(totals.int64(1))"
                    lines += appLines[key] ?? []
                    written.insert(key)
                    let restIn = max(totals.int64(6), 0), restOut = max(totals.int64(7), 0)
                    if restIn > 0 || restOut > 0 {
                        lines.append(line(totals.int64(0), totals.string(2) ?? "",
                                          totals.string(3) ?? "", totals.string(4) ?? "",
                                          totals.int64(5) != 0, L("Not attributed to an app"),
                                          restIn, restOut))
                    }
                }
                // App lines in an hour the interface sampler never reached.
                for key in order where !written.contains(key) { lines += appLines[key] ?? [] }
            } catch {
                NSLog("NetworkMonitor: history export failed: \(error)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Quoted only when it has to be, with quotes doubled, per RFC 4180.
    public static func csvField(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" })
        else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: Opening

    private static func defaultURL() -> URL {
        // `-historyDatabase <path>`, for a development build's screenshots
        // and checks against test data (#251). Launch arguments only.
        if let path = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["historyDatabase"]
            as? String, !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                               in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let directory = support.appendingPathComponent("NetworkMonitor", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("history.sqlite")
    }

    /// Opens or creates the database. A file that will not open is moved aside,
    /// never deleted: it is the user's history, and it might be recoverable.
    private static func open(at url: URL) -> SQLiteDatabase? {
        if let database = try? openAndMigrate(url) { return database }
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = url.deletingPathExtension()
            .appendingPathExtension("unreadable-\(stamp).sqlite")
        try? FileManager.default.moveItem(at: url, to: aside)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
        }
        return try? openAndMigrate(url)
    }

    private static func openAndMigrate(_ url: URL) throws -> SQLiteDatabase {
        let database = try SQLiteDatabase(url: url)
        // Must precede the first table, or it has no effect on this file.
        try database.execute("PRAGMA auto_vacuum = INCREMENTAL")
        // WAL with NORMAL sync: a write every 15 s costs an append, not an
        // fsync, and a crash can lose only the last moments — never corrupt.
        try database.execute("PRAGMA journal_mode = WAL")
        try database.execute("PRAGMA synchronous = NORMAL")
        try database.execute("""
            CREATE TABLE IF NOT EXISTS sessions (
                id INTEGER PRIMARY KEY,
                network_id TEXT NOT NULL,
                kind TEXT NOT NULL,
                label TEXT NOT NULL,
                started_at REAL NOT NULL,
                ended_at REAL NOT NULL,
                metered INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS sessions_by_end ON sessions (ended_at);
            CREATE TABLE IF NOT EXISTS apps (
                key TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                bundle_path TEXT,
                is_system INTEGER NOT NULL DEFAULT 0,
                parent_key TEXT,
                parent_name TEXT,
                parent_bundle_path TEXT
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS traffic (
                hour INTEGER NOT NULL,
                session_id INTEGER NOT NULL,
                iface_in INTEGER NOT NULL DEFAULT 0,
                iface_out INTEGER NOT NULL DEFAULT 0,
                local_in INTEGER NOT NULL DEFAULT 0,
                local_out INTEGER NOT NULL DEFAULT 0,
                app_in INTEGER NOT NULL DEFAULT 0,
                app_out INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (hour, session_id)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS vm_traffic (
                hour INTEGER NOT NULL,
                session_id INTEGER NOT NULL,
                bytes_in INTEGER NOT NULL DEFAULT 0,
                bytes_out INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (hour, session_id)
            ) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS app_traffic (
                hour INTEGER NOT NULL,
                session_id INTEGER NOT NULL,
                app_key TEXT NOT NULL,
                bytes_in INTEGER NOT NULL DEFAULT 0,
                bytes_out INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (hour, session_id, app_key)
            ) WITHOUT ROWID;
            -- #799. Keep the two sources separate. Reconcile at read time so
            -- a later nettop sample can replace an earlier credit.
            CREATE TABLE IF NOT EXISTS filter_downloads (
                hour INTEGER NOT NULL,
                session_id INTEGER NOT NULL,
                app_key TEXT NOT NULL,
                session_start REAL NOT NULL,
                bytes_in INTEGER NOT NULL,
                PRIMARY KEY (hour, session_id, app_key)
            ) WITHOUT ROWID;
            -- Connections (#115). Each app and server pair is stored once, so the
            -- hourly rows carry a small number instead of an app's path.
            CREATE TABLE IF NOT EXISTS servers (
                id INTEGER PRIMARY KEY,
                address TEXT NOT NULL UNIQUE,
                name TEXT
            );
            CREATE TABLE IF NOT EXISTS app_servers (
                id INTEGER PRIMARY KEY,
                app_key TEXT NOT NULL,
                server_id INTEGER NOT NULL,
                first_seen REAL NOT NULL,
                UNIQUE (app_key, server_id)
            );
            CREATE TABLE IF NOT EXISTS server_traffic (
                hour INTEGER NOT NULL,
                session_id INTEGER NOT NULL,
                app_server_id INTEGER NOT NULL,
                bytes_in INTEGER NOT NULL DEFAULT 0,
                bytes_out INTEGER NOT NULL DEFAULT 0,
                -- Connections the content filter blocked (#114).
                blocked INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (hour, session_id, app_server_id)
            ) WITHOUT ROWID;
            -- The names each app used for an address, and how many of those
            -- connections went through or were blocked (#247). An address
            -- alone can't be named: a CDN answers for many sites at one.
            CREATE TABLE IF NOT EXISTS server_names (
                hour INTEGER NOT NULL,
                session_id INTEGER NOT NULL,
                app_server_id INTEGER NOT NULL,
                name TEXT NOT NULL,
                allowed INTEGER NOT NULL DEFAULT 0,
                blocked INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (hour, session_id, app_server_id, name)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS server_names_by_server ON server_names (app_server_id);
            -- What the ad, tracker and malware lists blocked (#250): per hour,
            -- session, app, the connection's name and the list.
            CREATE TABLE IF NOT EXISTS list_blocks (
                hour INTEGER NOT NULL,
                session_id INTEGER NOT NULL,
                app_key TEXT NOT NULL,
                name TEXT NOT NULL,
                list TEXT NOT NULL,
                count INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (hour, session_id, app_key, name, list)
            ) WITHOUT ROWID;
            -- What other devices moved over connections they opened (#955): per
            -- hour, session and app, the device's address, the port it reached
            -- and where it is (IncomingPlace). Nothing here adds to any total.
            CREATE TABLE IF NOT EXISTS incoming_traffic (
                hour INTEGER NOT NULL,
                session_id INTEGER NOT NULL,
                app_key TEXT NOT NULL,
                address TEXT NOT NULL,
                port INTEGER NOT NULL,
                place INTEGER NOT NULL,
                bytes_in INTEGER NOT NULL DEFAULT 0,
                bytes_out INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY (hour, session_id, app_key, address, port, place)
            ) WITHOUT ROWID;
            -- Which devices and apps were said to be new, so each is once.
            -- The one with no name is when this began to be recorded.
            CREATE TABLE IF NOT EXISTS incoming_known (
                key TEXT PRIMARY KEY,
                first_seen REAL NOT NULL
            ) WITHOUT ROWID;
            -- Updates that got through on a metered connection (#96), once per
            -- report: the watch's list for one connection, which can span
            -- several sessions. Kept with the session it was first seen on.
            CREATE TABLE IF NOT EXISTS updates (
                report REAL NOT NULL,
                source TEXT NOT NULL,
                name TEXT NOT NULL,
                session_id INTEGER NOT NULL,
                app TEXT,
                bytes INTEGER NOT NULL,
                upper_bound INTEGER NOT NULL DEFAULT 0,
                version TEXT,
                seen_at REAL NOT NULL,
                PRIMARY KEY (report, source, name)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS updates_by_session ON updates (session_id);
            """)
        // Databases from before #128 have servers without a name column.
        if (try? database.scalar("SELECT COUNT(*) FROM pragma_table_info('servers') WHERE name = 'name'")) == 0 {
            try database.execute("ALTER TABLE servers ADD COLUMN name TEXT")
        }
        // And from before #114, without a count of blocked connections.
        if (try? database.scalar(
            "SELECT COUNT(*) FROM pragma_table_info('server_traffic') WHERE name = 'blocked'")) == 0 {
            try database.execute("ALTER TABLE server_traffic ADD COLUMN blocked INTEGER NOT NULL DEFAULT 0")
        }
        try markIncomingRecorded(database)
        try makeCreditViews(database)
        try renameTools(database)
        // Once: rows of copies of one app, stored apart before #663.
        // A fold that fails leaves the history as it was, to try again next
        // time: never a reason to set the file aside as unreadable.
        if (try? database.scalar("PRAGMA user_version")) ?? 0 < 2 {
            do {
                try foldCopies(database)
                try database.execute("PRAGMA user_version = 2")
            } catch {
                Logger(subsystem: "com.kevinabouhanna.NetworkMonitor", category: "history")
                    .error("Couldn't fold copies of one app together (#663): \(String(describing: error), privacy: .public)")
            }
        }
        return database
    }

    /// Files every row under the key it has now (#663): the 65 rows one iOS
    /// simulator app left, one per install, become one, and builds of an
    /// installed app join it. Bytes, servers, names and blocks are added
    /// together, never dropped.
    static func foldCopies(_ database: SQLiteDatabase, installedFolder: String = "/Applications") throws {
        let query = try database.prepare("SELECT key, name FROM apps")
        var moves: [(from: String, to: String, name: String)] = []
        while try query.step() {
            guard let key = query.string(0) else { continue }
            let current = AppIdentityResolver.currentKey(forStored: key, installedFolder: installedFolder)
            if current != key { moves.append((key, current, query.string(1) ?? "")) }
        }
        guard !moves.isEmpty else { return }
        try database.transaction {
            for move in moves { try foldApp(move.from, into: move.to, name: move.name, database) }
        }
    }

    private static func foldApp(_ old: String, into new: String, name: String, _ database: SQLiteDatabase) throws {
        let keys: [SQLiteStatement.Value] = [.text(old), .text(new)]
        // The row naming it: the one already there, or this one moved.
        if try database.prepare("SELECT 1 FROM apps WHERE key = ?1").bind([.text(new)]).step() {
            try database.prepare("DELETE FROM apps WHERE key = ?1").run([.text(old)])
        } else {
            // Named, and nested, as the row is now: "(Simulator)", "(other
            // copies)", under the app that started it as that app is now filed.
            var newName = name
            if AppKey.isSimulatorApp(new), !name.hasSuffix(L("%@ (Simulator)", "")) {
                newName = L("%@ (Simulator)", name)
            } else if AppKey.installedApp(ofCopiesKey: new) != nil {
                newName = AppIdentityResolver.identity(forKey: new).displayName
            }
            let parent = new.contains(AppKey.separator) ? AppIdentityResolver.identity(forKey: new).parent : nil
            try database.prepare("""
                UPDATE apps SET key = ?2, name = ?3,
                    parent_key = COALESCE(?4, parent_key), parent_name = COALESCE(?5, parent_name),
                    parent_bundle_path = COALESCE(?6, parent_bundle_path)
                WHERE key = ?1
                """).run(keys + [.text(newName), parent.map { .text($0.key) } ?? .null,
                                 parent.map { .text($0.displayName) } ?? .null,
                                 parent.map { .text($0.bundlePath) } ?? .null])
        }
        try database.prepare("UPDATE apps SET parent_key = ?2 WHERE parent_key = ?1").run(keys)

        try database.prepare("""
            INSERT INTO app_traffic (hour, session_id, app_key, bytes_in, bytes_out)
            SELECT hour, session_id, ?2, bytes_in, bytes_out FROM app_traffic WHERE app_key = ?1
            ON CONFLICT(hour, session_id, app_key) DO UPDATE SET
                bytes_in = bytes_in + excluded.bytes_in, bytes_out = bytes_out + excluded.bytes_out
            """).run(keys)
        try database.prepare("DELETE FROM app_traffic WHERE app_key = ?1").run([.text(old)])

        // The filter's counts (#799), added together within one visit.
        try database.prepare("""
            INSERT INTO filter_downloads (hour, session_id, app_key, session_start, bytes_in)
            SELECT hour, session_id, ?2, session_start, bytes_in FROM filter_downloads WHERE app_key = ?1
            ON CONFLICT(hour, session_id, app_key) DO UPDATE SET
                bytes_in = CASE WHEN session_start = excluded.session_start
                               THEN bytes_in + excluded.bytes_in ELSE excluded.bytes_in END,
                session_start = excluded.session_start
            """).run(keys)
        try database.prepare("DELETE FROM filter_downloads WHERE app_key = ?1").run([.text(old)])

        try database.prepare("""
            INSERT INTO list_blocks (hour, session_id, app_key, name, list, count)
            SELECT hour, session_id, ?2, name, list, count FROM list_blocks WHERE app_key = ?1
            ON CONFLICT(hour, session_id, app_key, name, list) DO UPDATE SET count = count + excluded.count
            """).run(keys)
        try database.prepare("DELETE FROM list_blocks WHERE app_key = ?1").run([.text(old)])

        try database.prepare("""
            INSERT INTO incoming_traffic (hour, session_id, app_key, address, port, place, bytes_in, bytes_out)
            SELECT hour, session_id, ?2, address, port, place, bytes_in, bytes_out FROM incoming_traffic WHERE app_key = ?1
            ON CONFLICT(hour, session_id, app_key, address, port, place) DO UPDATE SET
                bytes_in = bytes_in + excluded.bytes_in, bytes_out = bytes_out + excluded.bytes_out
            """).run(keys)
        try database.prepare("DELETE FROM incoming_traffic WHERE app_key = ?1").run([.text(old)])

        // Each server it talked to: moved, or added to the one the new key
        // already has, with its traffic and names.
        let servers = try database.prepare("""
            SELECT o.id, n.id FROM app_servers o
            LEFT JOIN app_servers n ON n.app_key = ?2 AND n.server_id = o.server_id
            WHERE o.app_key = ?1
            """)
        servers.bind(keys)
        var pairs: [(old: Int64, new: Int64?)] = []
        while try servers.step() { pairs.append((servers.int64(0), servers.isNull(1) ? nil : servers.int64(1))) }
        for pair in pairs {
            guard let target = pair.new else {
                try database.prepare("UPDATE app_servers SET app_key = ?2 WHERE id = ?1").run([.int(pair.old), .text(new)])
                continue
            }
            let ids: [SQLiteStatement.Value] = [.int(pair.old), .int(target)]
            try database.prepare("""
                INSERT INTO server_traffic (hour, session_id, app_server_id, bytes_in, bytes_out, blocked)
                SELECT hour, session_id, ?2, bytes_in, bytes_out, blocked FROM server_traffic WHERE app_server_id = ?1
                ON CONFLICT(hour, session_id, app_server_id) DO UPDATE SET
                    bytes_in = bytes_in + excluded.bytes_in, bytes_out = bytes_out + excluded.bytes_out,
                    blocked = blocked + excluded.blocked
                """).run(ids)
            try database.prepare("""
                INSERT INTO server_names (hour, session_id, app_server_id, name, allowed, blocked)
                SELECT hour, session_id, ?2, name, allowed, blocked FROM server_names WHERE app_server_id = ?1
                ON CONFLICT(hour, session_id, app_server_id, name) DO UPDATE SET
                    allowed = allowed + excluded.allowed, blocked = blocked + excluded.blocked
                """).run(ids)
            try database.prepare("""
                UPDATE app_servers SET first_seen = MIN(first_seen, (SELECT first_seen FROM app_servers WHERE id = ?1))
                WHERE id = ?2
                """).run(ids)
            try database.prepare("DELETE FROM server_traffic WHERE app_server_id = ?1").run([.int(pair.old)])
            try database.prepare("DELETE FROM server_names WHERE app_server_id = ?1").run([.int(pair.old)])
            try database.prepare("DELETE FROM app_servers WHERE id = ?1").run([.int(pair.old)])
        }
    }

    /// Programs outside any app stored under their file name when a better
    /// one exists (#385): Claude Code as "2.1.319". A program seen again is
    /// renamed as it's written, but one from an earlier version, or a program
    /// gone since, would keep the old name in its history.
    /// #799's credit, worked out when Usage History is read, so a later
    /// nettop sample can replace an earlier credit. Each view is made again
    /// only when its definition here differs from the file's, so a fix
    /// reaches every file and an ordinary open changes nothing.
    static let creditViews: [(name: String, sql: String)] = [
        ("download_credit", """
            CREATE VIEW download_credit AS
                WITH needs AS (
                    SELECT f.hour, f.session_id, f.app_key,
                           f.bytes_in - COALESCE(a.bytes_in, 0) AS need,
                           t.iface_in - t.local_in - t.app_in AS spare
                    FROM filter_downloads f
                    JOIN sessions s ON s.id = f.session_id AND s.started_at = f.session_start
                    JOIN traffic t USING (hour, session_id)
                    LEFT JOIN app_traffic a USING (hour, session_id, app_key)
                    WHERE f.bytes_in > COALESCE(a.bytes_in, 0) AND t.iface_in - t.local_in > t.app_in
                ), allocated AS (
                    SELECT hour, session_id, app_key,
                           MIN(need, spare - COALESCE(SUM(need) OVER (
                               PARTITION BY hour, session_id ORDER BY app_key
                               ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING
                           ), 0)) AS bytes_in
                    FROM needs
                )
                SELECT hour, session_id, app_key, bytes_in FROM allocated WHERE bytes_in > 0
            """),
        // #856: what the VMs used, up to the hour's bytes no app was counted
        // for, after #799's credit.
        ("vm_credit", """
            CREATE VIEW vm_credit AS
                SELECT v.hour, v.session_id,
                       MIN(v.bytes_in, MAX(MIN(t.iface_in, MAX(t.iface_in - t.local_in, t.app_in)) - t.app_in
                                           - COALESCE(d.bytes_in, 0), 0)) AS bytes_in,
                       MIN(v.bytes_out, MAX(MIN(t.iface_out, MAX(t.iface_out - t.local_out, t.app_out))
                                            - t.app_out, 0)) AS bytes_out
                FROM vm_traffic v
                JOIN traffic t USING (hour, session_id)
                LEFT JOIN (
                    SELECT hour, session_id, SUM(bytes_in) AS bytes_in FROM download_credit GROUP BY hour, session_id
                ) d USING (hour, session_id)
            """),
        ("history_app_traffic", """
            CREATE VIEW history_app_traffic AS
                SELECT a.hour, a.session_id, a.app_key,
                       a.bytes_in + COALESCE(c.bytes_in, 0) AS bytes_in, a.bytes_out
                FROM app_traffic a LEFT JOIN download_credit c USING (hour, session_id, app_key)
                UNION ALL
                SELECT c.hour, c.session_id, c.app_key, c.bytes_in, 0
                FROM download_credit c
                WHERE NOT EXISTS (
                    SELECT 1 FROM app_traffic a WHERE a.hour = c.hour
                        AND a.session_id = c.session_id AND a.app_key = c.app_key
                )
                UNION ALL
                SELECT hour, session_id, '\(VirtualMachines.key)', bytes_in, bytes_out
                FROM vm_credit WHERE bytes_in > 0 OR bytes_out > 0
            """),
    ]

    static func makeCreditViews(_ database: SQLiteDatabase) throws {
        func stored(_ name: String) throws -> String? {
            let query = try database.prepare("SELECT sql FROM sqlite_master WHERE type = 'view' AND name = ?1")
            query.bind([.text(name)])
            return try query.step() ? query.string(0) : nil
        }
        var stale = false
        for view in creditViews where try stored(view.name) != view.sql { stale = true }
        guard stale else { return }
        // The one built on the other goes first, and comes back last.
        try database.transaction {
            for view in creditViews.reversed() { try database.execute("DROP VIEW IF EXISTS \(view.name)") }
            for view in creditViews { try database.execute(view.sql) }
        }
    }

    static func renameTools(_ database: SQLiteDatabase) throws {
        let query = try database.prepare("SELECT key, name FROM apps WHERE bundle_path IS NULL")
        var renames: [(key: String, name: String)] = []
        while try query.step() {
            guard let key = query.string(0), let stored = query.string(1) else { continue }
            let path = key.split(separator: AppIdentityResolver.keySeparator).last.map(String.init) ?? key
            // Only a name taken from the file: not a speed test's, a daemon's
            // fallback or anything else chosen for it.
            guard stored == (path as NSString).lastPathComponent,
                  let name = AppIdentityResolver.toolName(forExecutablePath: path), name != stored else { continue }
            renames.append((key, name))
        }
        guard !renames.isEmpty else { return }
        let update = try database.prepare("UPDATE apps SET name = ?2 WHERE key = ?1")
        for rename in renames { try update.run([.text(rename.key), .text(rename.name)]) }
    }

    /// Picks up where the last run left off: the newest session stays open, so
    /// a relaunch on the same network inside `sessionGap` continues it.
    private func loadLatestSession(from database: SQLiteDatabase) {
        queue.sync {
            guard let statement = try? database.prepare("""
                SELECT id, network_id, kind, label, started_at, ended_at, metered
                FROM sessions ORDER BY id DESC LIMIT 1
                """),
                  (try? statement.step()) == true
            else { return }
            let network = NetworkRef(
                id: statement.string(1) ?? NetworkFingerprint.offline.id,
                kind: NetworkFingerprint.Kind(rawValue: statement.string(2) ?? "") ?? .other,
                label: statement.string(3) ?? "Network")
            let session = OpenSession(
                id: statement.int64(0), network: network,
                start: Date(timeIntervalSince1970: statement.double(4)),
                lastSeen: Date(timeIntervalSince1970: statement.double(5)),
                isMetered: statement.int64(6) != 0, provisionalUntil: nil)
            open = session
            lastWrittenOpen = SessionRow(session)
            nextSessionID = session.id + 1
            if network.id != NetworkFingerprint.offline.id { lastJoined = network }
        }
    }

    /// Debit and credit within the writer's transaction. A missing or pruned
    /// source row can't create bytes, and direction totals stay unchanged.
    private static func moveAppTraffic(_ moves: [AppMove], credit: SQLiteStatement, in database: SQLiteDatabase) throws {
        let available = try database.prepare(
            "SELECT bytes_in, bytes_out FROM app_traffic WHERE hour = ?1 AND session_id = ?2 AND app_key = ?3")
        let debit = try database.prepare("""
            UPDATE app_traffic SET bytes_in = bytes_in - ?4, bytes_out = bytes_out - ?5
            WHERE hour = ?1 AND session_id = ?2 AND app_key = ?3
            """)
        let removeEmpty = try database.prepare("""
            DELETE FROM app_traffic WHERE hour = ?1 AND session_id = ?2 AND app_key = ?3 AND bytes_in = 0 AND bytes_out = 0
            """)
        for move in moves {
            let slot: [SQLiteStatement.Value] = [.int(move.slot.hour), .int(move.slot.session)]
            let source = slot + [.text(move.source)]
            available.bind(source)
            guard try available.step(),
                  available.int64(0) >= move.counts.bytesIn,
                  available.int64(1) >= move.counts.bytesOut else { continue }
            let counts: [SQLiteStatement.Value] = [.int(move.counts.bytesIn), .int(move.counts.bytesOut)]
            try debit.run(source + counts)
            try credit.run(slot + [.text(move.destination)] + counts)
            try removeEmpty.run(source)
        }
    }

    // MARK: Pending writes

    struct AppSlot: Hashable {
        let hour: Int64
        let session: Int64
        let generation: UInt64
    }

    private struct AppMove {
        let slot: Slot
        let source: String
        let destination: String
        let counts: ByteCounts
    }

    private struct Slot: Hashable {
        let hour: Int64
        let session: Int64
    }

    private struct Traffic {
        var interfaceIn: Int64 = 0
        var interfaceOut: Int64 = 0
        var localIn: Int64 = 0
        var localOut: Int64 = 0
        var appIn: Int64 = 0
        var appOut: Int64 = 0

        mutating func add(interfaceIn: Int64, interfaceOut: Int64) {
            self.interfaceIn += interfaceIn
            self.interfaceOut += interfaceOut
        }
    }

    private struct SessionRow: Equatable {
        let id: Int64
        let networkID: String
        let kind: NetworkFingerprint.Kind
        let label: String
        let start: Date
        let end: Date
        let isMetered: Bool

        init(_ session: OpenSession) {
            id = session.id
            networkID = session.network.id
            kind = session.network.kind
            label = session.network.label
            start = session.start
            end = session.lastSeen
            isMetered = session.isMetered
        }
    }

    private struct ServerKey: Hashable {
        let appKey: String
        let address: String
    }

    private struct NameKey: Hashable {
        let server: ServerKey
        let name: String
    }

    private struct ListBlockKey: Hashable {
        let appKey: String
        let name: String
        let list: String
    }

    private struct NameCounts {
        var allowed: Int64 = 0
        var blocked: Int64 = 0
    }

    private struct Pending {
        var traffic: [Slot: Traffic] = [:]
        var apps: [Slot: [String: (bytesIn: Int64, bytesOut: Int64)]] = [:]
        var appMoves: [AppMove] = []
        var filterDownloads: [Slot: [String: Int64]] = [:]
        var filterSessionStarts: [Int64: Double] = [:]
        /// The virtual machines' internet bytes, before the cap (#856).
        var virtualMachines: [Slot: ByteCounts] = [:]
        var servers: [Slot: [ServerKey: ByteCounts]] = [:]
        /// Connections the content filter blocked, counted.
        var blocked: [Slot: [ServerKey: Int64]] = [:]
        /// Names from the content filter, by app and address (#247).
        var names: [Slot: [NameKey: NameCounts]] = [:]
        /// What the lists blocked (#250).
        var listBlocks: [Slot: [ListBlockKey: Int64]] = [:]
        /// What other devices opened connections for (#955).
        var incoming: [Slot: [IncomingKey: ByteCounts]] = [:]
        var identities: [String: AppIdentity] = [:]
        var sessions: [Int64: SessionRow] = [:]
        var updates: [String: UpdateRow] = [:]

        var isEmpty: Bool {
            traffic.isEmpty && apps.isEmpty && servers.isEmpty && blocked.isEmpty && names.isEmpty && listBlocks.isEmpty
                && identities.isEmpty && sessions.isEmpty && updates.isEmpty && appMoves.isEmpty && filterDownloads.isEmpty
                && virtualMachines.isEmpty && incoming.isEmpty
        }
    }

    private struct IncomingKey: Hashable {
        let appKey: String
        let address: String
        let port: Int
        let place: Int
    }

    private struct UpdateRow {
        let report: Date
        let networkID: String
        let sighting: UpdateWatch.Sighting
    }
}
