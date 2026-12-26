import Foundation

/// One hour of a device's day.
public struct HomeHour: Equatable {
    public var opened = 0
    public var blocked = 0
    public init(opened: Int = 0, blocked: Int = 0) { self.opened = opened; self.blocked = blocked }
}

/// A site a device looked up today.
public struct HomeSite: Equatable, Identifiable {
    public let name: String
    public var opened = 0
    public var blocked = 0
    /// How its latest lookup ended.
    public var isBlockedNow = false
    /// When that was.
    public var lastAt = Date.distantPast
    public var id: String { name }
    public var lookups: Int { opened + blocked }
}

/// A device at home, and its day.
public struct HomeDevice: Equatable, Identifiable {
    /// Where its name comes from (#1089).
    public enum Origin: Equatable {
        /// Given by hand, on the server.
        case hand
        case server
        case itself
        /// Its maker, or what it looks up.
        case guess
        case thisMac
        /// Not a device: the virtual machines on this Mac, in one row (#1085).
        case machines
        /// It goes by its address.
        case none
    }

    /// The name given to it on the server, or its address: what stays the
    /// same between two readings.
    public let id: String
    public var name: String
    public var origin: Origin
    /// The address it was last seen at.
    public let address: String
    public let hours: [HomeHour]
    /// Most looked up first.
    public let sites: [HomeSite]
    public let opened: Int
    public let blocked: Int
    public var lookups: Int { opened + blocked }
}

extension HomeDevice {
    /// Several in one, with all their lookups.
    static func together(_ devices: [HomeDevice], id: String, name: String, origin: Origin) -> HomeDevice {
        var hours = [HomeHour](repeating: HomeHour(), count: 24), sites: [String: HomeSite] = [:]
        for device in devices {
            for (hour, count) in device.hours.enumerated() {
                hours[hour].opened += count.opened
                hours[hour].blocked += count.blocked
            }
            for site in device.sites {
                guard var sum = sites[site.name] else { sites[site.name] = site; continue }
                sum.opened += site.opened
                sum.blocked += site.blocked
                if site.lastAt > sum.lastAt { (sum.lastAt, sum.isBlockedNow) = (site.lastAt, site.isBlockedNow) }
                sites[site.name] = sum
            }
        }
        return HomeDevice(id: id, name: name, origin: origin, address: "", hours: hours, sites: sites.values.sorted(by: HomeSite.order),
                          opened: devices.reduce(0) { $0 + $1.opened }, blocked: devices.reduce(0) { $0 + $1.blocked })
    }

    static func order(_ a: HomeDevice, _ b: HomeDevice) -> Bool { (b.blocked, b.lookups, a.id) < (a.blocked, a.lookups, b.id) }
}

extension HomeSite {
    static func order(_ a: HomeSite, _ b: HomeSite) -> Bool { (b.lookups, a.name) < (a.lookups, b.name) }
}

/// The home's day so far.
public struct HomeReport: Equatable {
    /// The midnight it begins at.
    public let day: Date
    /// Most lookups blocked first.
    public let devices: [HomeDevice]
    public let opened: Int
    public let blocked: Int
    /// Set when the log didn't reach back to midnight, or was too long to read
    /// whole: since when it counts.
    public let since: Date?
    public var lookups: Int { opened + blocked }

    public static let machines = "\n"

    /// The same day, with these addresses in one row.
    public func gathering(_ addresses: Set<String>, as name: String) -> HomeReport {
        let inside = devices.filter { $0.id == $0.address && addresses.contains($0.address) }
        guard !inside.isEmpty else { return self }
        let row = HomeDevice.together(inside, id: Self.machines, name: name, origin: .machines)
        let ids = Set(inside.map(\.id))
        return with((devices.filter { !ids.contains($0.id) } + [row]).sorted(by: HomeDevice.order))
    }

    public func with(_ devices: [HomeDevice]) -> HomeReport {
        HomeReport(day: day, devices: devices, opened: opened, blocked: blocked, since: since)
    }

    public static let empty = HomeReport(day: Calendar.current.startOfDay(for: Date()), devices: [], opened: 0, blocked: 0, since: nil)
}

/// Adds up a day's lookups as they're read, a page at a time.
public struct HomeDay {
    private struct Tally {
        var name = ""
        var address = ""
        var last = LogTime(seconds: .min)
        var hours = [HomeHour](repeating: HomeHour(), count: 24)
        var sites: [String: (site: HomeSite, last: LogTime)] = [:]
    }

    public let start: Date
    private let calendar: Calendar
    private var tallies: [String: Tally] = [:]
    /// The newest lookup counted, where the next reading stops.
    public private(set) var newest: LogTime?
    public var since: Date?

    public init(containing now: Date, calendar: Calendar = .current) {
        self.calendar = calendar
        start = calendar.startOfDay(for: now)
    }

    public func contains(_ date: Date) -> Bool { calendar.isDate(date, inSameDayAs: start) }

    /// - Parameter named: the names given by hand, with what each is known by.
    ///   They hold a device together when its address changes. A name a device
    ///   gives itself doesn't: two of them can both be "iPhone".
    public mutating func add(_ lookups: [HomeLookup], named: [String: [String]]) {
        for lookup in lookups where lookup.time.date >= start {
            let id = named[lookup.name].map { Self.isKnown(lookup.device, by: $0) } == true ? lookup.name : lookup.device
            var tally = tallies.removeValue(forKey: id) ?? Tally()
            let isBlocked = lookup.outcome == .blocked
            if lookup.time >= tally.last {
                tally.last = lookup.time
                tally.address = lookup.device
                if !lookup.name.isEmpty { tally.name = lookup.name }
            } else if tally.name.isEmpty {
                tally.name = lookup.name
            }
            let hour = calendar.component(.hour, from: lookup.time.date)
            var entry = tally.sites.removeValue(forKey: lookup.site)
                ?? (HomeSite(name: lookup.site), LogTime(seconds: .min))
            if isBlocked {
                tally.hours[hour].blocked += 1
                entry.site.blocked += 1
            } else {
                tally.hours[hour].opened += 1
                entry.site.opened += 1
            }
            if lookup.time >= entry.last {
                entry.last = lookup.time
                entry.site.isBlockedNow = isBlocked
                entry.site.lastAt = lookup.time.date
            }
            tally.sites[lookup.site] = entry
            tallies[id] = tally
            newest = max(newest ?? lookup.time, lookup.time)
        }
    }

    /// Known by plain addresses only, it's at one of them, and anything else
    /// with its name is another device. A hardware address, a range or a name
    /// of its own can't be checked from a lookup: the server's word is taken.
    private static func isKnown(_ address: String, by ids: [String]) -> Bool {
        var four = in_addr(), six = in6_addr()
        let isPlain = ids.allSatisfy { inet_pton(AF_INET, $0, &four) == 1 || inet_pton(AF_INET6, $0, &six) == 1 }
        return !isPlain || ids.contains(address)
    }

    public var report: HomeReport {
        let devices = tallies.map { id, tally -> HomeDevice in
            let opened = tally.hours.reduce(0) { $0 + $1.opened }, blocked = tally.hours.reduce(0) { $0 + $1.blocked }
            let name = tally.name.isEmpty ? tally.address : tally.name
            return HomeDevice(id: id, name: name, origin: name == tally.address ? .none : id == tally.address ? .server : .hand,
                              address: tally.address,
                              hours: tally.hours,
                              sites: tally.sites.values.map(\.site).sorted(by: HomeSite.order),
                              opened: opened, blocked: blocked)
        }.sorted(by: HomeDevice.order)
        return HomeReport(day: start, devices: devices, opened: devices.reduce(0) { $0 + $1.opened },
                          blocked: devices.reduce(0) { $0 + $1.blocked }, since: since)
    }
}

/// Reads the day from a blocker's log: all of it the first time, then only
/// what's new. An actor: a day of a busy home is tens of thousands of lines.
public actor HomeReader {
    private let blocker: HomeBlocker
    private let pageSize: Int
    private let mostPages: Int
    private var day: HomeDay?
    private var named: [String: [String]] = [:]

    public init(blocker: HomeBlocker, pageSize: Int = 1000, mostPages: Int = 60) {
        self.blocker = blocker
        self.pageSize = pageSize
        self.mostPages = mostPages
    }

    public func read(now: Date = Date(), calendar: Calendar = .current) async throws -> HomeReport {
        let named = try await blocker.namedDevices()
        // A device just named or renamed: the whole day again, so what it did
        // before is its own too.
        let known = named == self.named ? day.flatMap { $0.contains(now) ? $0 : nil } : nil
        let fresh = HomeDay(containing: now, calendar: calendar)
        let floor = known?.newest
        var pages: [[HomeLookup]] = [], older: String?, reachedEnd = false, ranOut = false
        while !reachedEnd {
            try Task.checkCancellation()
            guard pages.count < mostPages else { ranOut = true; break }
            let page = try await blocker.log(olderThan: older, limit: pageSize)
            let new = page.lookups.filter { lookup in
                floor.map { lookup.time > $0 } ?? (lookup.time.date >= fresh.start)
            }
            pages.append(new)
            // Older ones from here on, or the log's end; and never the same
            // page twice, whatever the server says.
            if new.count < page.lookups.count { reachedEnd = true }
            else if page.lookups.isEmpty || page.older == nil || page.older == older {
                // The log itself begins after midnight.
                reachedEnd = true
                ranOut = floor == nil
            }
            older = page.older
        }
        // Too much has happened since the last reading to join the two: what
        // was just read stands alone, and says since when.
        var next = ranOut ? fresh : known ?? fresh
        for page in pages { next.add(page, named: named) }
        if ranOut { next.since = pages.joined().map(\.time).min()?.date }
        day = next
        self.named = named
        return next.report
    }
}
