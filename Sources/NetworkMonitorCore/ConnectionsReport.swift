import Foundation
import ServerDirectory

/// One app's traffic with one server, with the server named.
public struct Connection: Equatable {
    public let usage: ServerUsage
    /// ISO 3166-1 alpha-2, or nil when the data places the address nowhere.
    public let country: String?
    public let owner: NetworkOwner?
    /// Set when another device opened it to this Mac (#955): then `usage`'s
    /// address is that device's, not a server's.
    public var incoming: IncomingUsage? = nil

    public init(usage: ServerUsage, country: String?, owner: NetworkOwner?, incoming: IncomingUsage? = nil) {
        self.incoming = incoming
        self.usage = usage
        self.country = country
        self.owner = owner
    }

    /// What another device moved, placed on the map when it isn't at home.
    public init(_ incoming: IncomingUsage, directory: ServerDirectory?) {
        let usage = ServerUsage(appKey: incoming.appKey, address: incoming.address, bytesIn: incoming.bytesIn,
                                bytesOut: incoming.bytesOut, firstSeen: .distantPast, appName: incoming.appName,
                                bundlePath: incoming.bundlePath, isSystem: incoming.isSystem)
        self.init(usage: usage, country: nil, owner: nil)
        if !incoming.place.isOwnNetwork { self.init(usage, directory: directory) }
        self.incoming = incoming
    }

    /// Whether its bytes are in the app's totals: all but what stayed on the
    /// Mac's own network.
    public var isCounted: Bool { incoming?.place.isCounted ?? true }

    /// What was reached, for one that came in.
    var reached: String? {
        incoming.map { IncomingService.name(app: $0.appName, isSystem: $0.isSystem, port: $0.port) }
    }

    /// Names `usage` from `directory`.
    public init(_ usage: ServerUsage, directory: ServerDirectory?) {
        let info = usage.address == UsageHistory.otherServers ? nil : directory?.lookup(usage.address)
        self.init(usage: usage, country: info?.country, owner: info?.owner)
    }

    func value(_ direction: DataDirection) -> Int64 { direction.of(in: usage.bytesIn, out: usage.bytesOut) }

    /// An app's servers past its hourly limit, added up as one.
    public var isOtherServers: Bool { usage.address == UsageHistory.otherServers }

    /// Whose server it is: from the name the filter saw it by when there is
    /// one, so `api.slack.com` on Amazon's network is Slack (#128), and from
    /// the network's owner otherwise.
    public var company: Company? {
        usage.name.flatMap(Company.named(byHostname:)) ?? owner?.company
    }
}

/// Who opened the connections shown (#955). Not which way the data went: one
/// this Mac opens can bring in gigabytes.
public enum StartedBy: String, CaseIterable, Identifiable {
    case anyone, thisMac, others
    public var id: String { rawValue }

    /// What the "Showing only" line says; nil while nothing is left out.
    public var bandLabel: String? {
        switch self {
        case .anyone:  return nil
        case .thisMac: return L("started by this Mac")
        case .others:  return L("started by others")
        }
    }

    /// The servers the record holds and what came in, as three lists that
    /// never count a byte twice: what came from the internet is in both.
    public static func split(_ servers: [ServerUsage], incoming: [IncomingUsage]) -> [ServerUsage] {
        var left: [String: [String: ByteCounts]] = [:]
        for item in incoming where item.place.isCounted {
            left[item.appKey, default: [:]][item.address, default: ByteCounts(bytesIn: 0, bytesOut: 0)]
                += ByteCounts(bytesIn: item.bytesIn, bytesOut: item.bytesOut)
        }
        guard !left.isEmpty else { return servers }
        /// Without `bytes`, and what of them it didn't hold.
        func take(_ usage: ServerUsage, _ bytes: ByteCounts) -> (ServerUsage, ByteCounts) {
            let missing = ByteCounts(bytesIn: max(bytes.bytesIn - usage.bytesIn, 0),
                                     bytesOut: max(bytes.bytesOut - usage.bytesOut, 0))
            return (ServerUsage(appKey: usage.appKey, address: usage.address,
                        bytesIn: max(usage.bytesIn - bytes.bytesIn, 0), bytesOut: max(usage.bytesOut - bytes.bytesOut, 0),
                        firstSeen: usage.firstSeen, appName: usage.appName, bundlePath: usage.bundlePath,
                        isSystem: usage.isSystem, parentName: usage.parentName, name: usage.name,
                        otherNames: usage.otherNames), missing)
        }
        var own = servers.map { usage -> ServerUsage in
            guard let bytes = left[usage.appKey]?[usage.address] else { return usage }
            let (rest, missing) = take(usage, bytes)
            left[usage.appKey]?[usage.address] = missing
            return rest
        }
        // One past the app's hourly limit was added up with its other servers,
        // in some hours if not in all of them.
        for (app, addresses) in left {
            guard let index = own.firstIndex(where: { $0.appKey == app && $0.address == UsageHistory.otherServers }) else { continue }
            for bytes in addresses.values { own[index] = take(own[index], bytes).0 }
        }
        return own.filter { $0.total > 0 }
    }
}

/// The four things a connection is: a row's company, and what's inside it.
public enum ConnectionsDimension: String, CaseIterable, Identifiable {
    case company, app, country, server

    public var id: String { rawValue }

    /// The same where everything came in: devices, not companies.
    public func plural(_ startedBy: StartedBy) -> String {
        guard startedBy == .others else { return plural }
        switch self {
        case .company: return L("Devices")
        case .server:  return L("Addresses")
        default:       return plural
        }
    }

    /// A section's heading inside a group.
    public var plural: String {
        switch self {
        case .company: return L("Companies")
        case .app:     return L("Apps")
        case .country: return L("Countries")
        case .server:  return L("Servers")
        }
    }
}

/// One row of the list: a company, app, country or server, and what went to it.
public struct ConnectionsItem: Identifiable, Equatable {
    public let dimension: ConnectionsDimension
    public let key: String
    public let title: String
    public var subtitle: String?
    /// Everything in it was started by another device (#955).
    public var cameIn = false
    /// For a device, or the row of the Mac's own network: it's at home.
    public var isOwnNetwork = false
    /// A network that carries other companies' traffic.
    public let isHost: Bool
    /// The flag for a country.
    public let symbol: String?
    /// For an app, to draw its icon and read who made it.
    public let bundlePath: String?
    public var bytesIn: Int64 = 0
    public var bytesOut: Int64 = 0

    public var id: String { "\(dimension.rawValue):\(key)" }
    public var total: Int64 { bytesIn + bytesOut }
    public func value(_ direction: DataDirection) -> Int64 { direction.of(in: bytesIn, out: bytesOut) }

    public init(dimension: ConnectionsDimension, key: String, title: String, subtitle: String?, isHost: Bool,
                symbol: String?, bundlePath: String?) {
        self.dimension = dimension
        self.key = key
        self.title = title
        self.subtitle = subtitle
        self.isHost = isHost
        self.symbol = symbol
        self.bundlePath = bundlePath
    }
}

/// A row of the list with the sections it opens into.
public struct ConnectionsGroup: Identifiable, Equatable {
    public struct Section: Identifiable, Equatable {
        public let dimension: ConnectionsDimension
        public let items: [ConnectionsItem]
        public var id: String { dimension.rawValue }
    }

    public let item: ConnectionsItem
    public let sections: [Section]
    public var id: String { item.id }
}

/// What the window is narrowed to, chosen from the list and undone from the
/// chips above it.
public struct ConnectionsFilter: Equatable {
    public var keys: [ConnectionsDimension: String] = [:]

    public init(keys: [ConnectionsDimension: String] = [:]) {
        self.keys = keys
    }

    public var isEmpty: Bool { keys.isEmpty }

    public func matches(_ connection: Connection) -> Bool {
        keys.allSatisfy { ConnectionsReport.key(of: connection, $0.key) == $0.value }
    }
}

/// The totals above the list.
public struct ConnectionsSummary: Equatable {
    public var bytesIn: Int64 = 0
    public var bytesOut: Int64 = 0
    public var companies = 0
    public var countries = 0
    public var apps = 0
    public var servers = 0
    /// Devices that reached this Mac (#955).
    public var devices = 0
    /// What they moved without leaving the Mac's own network, which is in no
    /// total of the app; in this one only when it's of what came in.
    public var ownNetworkIn: Int64 = 0
    public var ownNetworkOut: Int64 = 0

    public var total: Int64 { bytesIn + bytesOut }
}

/// What moved to and from one country, or the Mac's own network (#979).
public struct ConnectionsPlace: Equatable {
    public var bytesIn: Int64 = 0
    public var bytesOut: Int64 = 0
    /// Another device there started a connection to this Mac.
    public var cameIn = false

    public init(bytesIn: Int64 = 0, bytesOut: Int64 = 0, cameIn: Bool = false) {
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.cameIn = cameIn
    }

    public func value(_ direction: DataDirection) -> Int64 { direction.of(in: bytesIn, out: bytesOut) }

    static func + (place: Self, connection: Connection) -> Self {
        Self(bytesIn: place.bytesIn + connection.usage.bytesIn, bytesOut: place.bytesOut + connection.usage.bytesOut,
             cameIn: place.cameIn || connection.incoming != nil)
    }
}

/// What the map draws: each country's data both ways, and apart from them
/// what went to networks that answer from everywhere, which no one country
/// can stand for.
public struct ConnectionsGeography: Equatable {
    public var places: [String: ConnectionsPlace] = [:]
    public var everywhere: Int64 = 0
    /// Those networks, biggest first: "Cloudflare", "Fastly".
    public var everywhereCompanies: [String] = []
    /// The Mac's own network, which is nowhere on a map (#955): a line of its
    /// own under it.
    public var ownNetwork: ConnectionsPlace?

    public init(places: [String: ConnectionsPlace] = [:]) { self.places = places }

    /// Countries, biggest first by what's shown; by code where they're even.
    public func ranked(_ direction: DataDirection) -> [(code: String, place: ConnectionsPlace)] {
        places.map { (code: $0.key, place: $0.value) }.sorted {
            let (left, right) = ($0.place.value(direction), $1.place.value(direction))
            return left != right ? left > right : $0.code < $1.code
        }
    }
}

/// Groups named connections into the window's list. No AppKit and no storage,
/// so all of it is tested directly.
public enum ConnectionsReport {

    public static let unknownKey = "unknown"
    public static let otherKey = "other"
    /// The Mac's own network, among the countries (#955).
    public static let ownNetworkKey = "own"

    /// One device, by its address: its name can't be read without macOS's
    /// Local Network permission.
    static func deviceKey(_ incoming: IncomingUsage) -> String {
        incoming.place.isOwnNetwork ? "device:own:" + incoming.address
                                    : "device:" + incoming.address
    }

    /// What `connection` is, along `dimension`. Two connections with the same
    /// key share a row.
    public static func key(of connection: Connection, _ dimension: ConnectionsDimension) -> String {
        if let incoming = connection.incoming {
            switch dimension {
            case .company: return deviceKey(incoming)
            // Apart from what the app itself opened: AirPlay Receiver isn't
            // Control Center's own traffic.
            case .app:     return incoming.appKey + "|" + (connection.reached ?? "")
            case .country: if incoming.place.isOwnNetwork { return ownNetworkKey }
            case .server:  break
            }
        }
        switch dimension {
        case .company:
            if connection.isOtherServers { return otherKey }
            guard let company = connection.company else { return unknownKey }
            return company.key
        case .app:
            return connection.usage.appKey
        case .country:
            if connection.isOtherServers { return otherKey }
            return connection.country ?? unknownKey
        case .server:
            return connection.usage.address
        }
    }

    /// The row `connection` belongs to along `dimension`, with no bytes yet.
    public static func item(for connection: Connection, _ dimension: ConnectionsDimension,
                            locale: Locale = .current) -> ConnectionsItem {
        let key = key(of: connection, dimension)
        if let item = incomingItem(for: connection, dimension, key: key) { return item }
        switch dimension {
        case .company:
            if connection.isOtherServers {
                return ConnectionsItem(dimension: dimension, key: key, title: L("Other servers"),
                                       subtitle: L("Past an app's %@ in an hour", String(UsageHistory.serversPerAppPerHour)),
                                       isHost: false, symbol: nil, bundlePath: nil)
            }
            guard let company = connection.company else {
                return ConnectionsItem(dimension: dimension, key: key, title: L("Unknown network"),
                                       subtitle: L("A private, carrier or VPN address, or one the data doesn't list"),
                                       isHost: false, symbol: nil, bundlePath: nil)
            }
            if company.isHost {
                return ConnectionsItem(dimension: dimension, key: key,
                                       title: L("Hosted on %@", company.name),
                                       subtitle: L("Company unknown"),
                                       isHost: true, symbol: nil, bundlePath: nil)
            }
            return ConnectionsItem(dimension: dimension, key: key, title: company.name,
                                   subtitle: nil, isHost: false, symbol: nil, bundlePath: nil)
        case .app:
            let usage = connection.usage
            return ConnectionsItem(dimension: dimension, key: key, title: usage.appName,
                                   subtitle: usage.parentName.map { L("Started by %@", $0) },
                                   isHost: false, symbol: nil, bundlePath: usage.bundlePath)
        case .country:
            guard let code = connection.country else {
                return ConnectionsItem(dimension: dimension, key: key, title: L("Unknown country"),
                                       subtitle: nil, isHost: false, symbol: nil, bundlePath: nil)
            }
            return ConnectionsItem(dimension: dimension, key: key,
                                   title: countryName(code, locale: locale),
                                   subtitle: nil, isHost: false, symbol: flag(code), bundlePath: nil)
        case .server:
            if connection.isOtherServers {
                return ConnectionsItem(dimension: dimension, key: key, title: L("Other servers"),
                                       subtitle: nil, isHost: false, symbol: nil, bundlePath: nil)
            }
            let place = connection.country.map { countryName($0, locale: locale) }
            let owner = connection.owner.map { "\($0.registeredName) · AS\($0.asn)" }
            // By name when the filter saw one, with the address underneath,
            // and any other names the app used for it (#247).
            let address = connection.usage.name == nil ? nil : connection.usage.address
            let others = connection.usage.otherNames
            let also: String? = switch others.count {
            case 0: nil
            case 1: L("Also %@", others[0])
            default: L("Also %@ and %@ more", others[0], String(others.count - 1))
            }
            return ConnectionsItem(dimension: dimension, key: key,
                                   title: connection.usage.name ?? connection.usage.address,
                                   subtitle: [also, address, owner, place].compactMap { $0 }.joined(separator: " · "),
                                   isHost: false, symbol: nil, bundlePath: nil)
        }
    }

    /// The row of one that came in; nil where it's as any other's.
    private static func incomingItem(for connection: Connection, _ dimension: ConnectionsDimension,
                                     key: String) -> ConnectionsItem? {
        guard let incoming = connection.incoming else { return nil }
        let own = incoming.place.isOwnNetwork
        var item: ConnectionsItem
        switch dimension {
        case .company:
            let title = connection.isOtherServers ? L("Other devices") : incoming.address
            item = ConnectionsItem(dimension: dimension, key: key, title: title, subtitle: nil,
                                   isHost: false, symbol: nil, bundlePath: nil)
        case .app:
            item = ConnectionsItem(dimension: dimension, key: key, title: connection.reached ?? incoming.appName,
                                   subtitle: nil, isHost: false, symbol: nil, bundlePath: incoming.bundlePath)
        case .country:
            guard own else { return nil }
            item = ConnectionsItem(dimension: dimension, key: key, title: L("Your own network"), subtitle: nil,
                                   isHost: false, symbol: nil, bundlePath: nil)
        case .server:
            guard own else { return nil }
            item = ConnectionsItem(dimension: dimension, key: key, title: incoming.address,
                                   subtitle: L("On your own network"), isHost: false, symbol: nil, bundlePath: nil)
        }
        item.isOwnNetwork = own
        return item
    }

    /// Under a device, what it reached and from where; under what was reached,
    /// who reached it.
    static func incomingSubtitle(_ dimension: ConnectionsDimension, _ connections: [Connection],
                                 locale: Locale) -> String? {
        switch dimension {
        case .company:
            var reached: [String] = []
            for name in connections.sorted(by: { $0.usage.total > $1.usage.total }).compactMap(\.reached)
            where !reached.contains(name) { reached.append(name) }
            let what = reached.count > 2 ? L("%@ and %@ more", reached[0], String(reached.count - 1))
                                         : reached.joined(separator: L(", "))
            guard let first = connections.first else { return nil }
            if first.incoming?.place.isOwnNetwork == true { return L("Reached %@ · your own network", what) }
            guard let country = first.country else { return L("Reached %@ · from the internet", what) }
            return L("Reached %@ · from %@", what, countryName(country, locale: locale))
        case .app:
            let own = connections.filter { $0.incoming?.place.isOwnNetwork == true }
            let devices = Set(connections.compactMap { $0.incoming.map(deviceKey) }).count
            guard let name = connections.first?.incoming?.address else { return nil }
            if own.count == connections.count {
                return devices == 1 ? L("Reached by %@, on your own network", name)
                                    : L("Reached by %@ devices on your own network", String(devices))
            }
            if own.isEmpty {
                return devices == 1 ? L("Reached by %@, from the internet", name)
                                    : L("Reached by %@ devices from the internet", String(devices))
            }
            return L("Reached by %@ devices", String(devices))
        case .country, .server:
            return nil
        }
    }

    /// What a company opens into, in order.
    static let sections: [ConnectionsDimension] = [.app, .country, .server]

    /// The list (#978): `connections` narrowed by `filter` and `search`, by
    /// company, naming the apps and countries of each. Each
    /// group and each section biggest first, by what went `direction` (#955);
    /// what moved nothing that way is left out.
    public static func groups(_ connections: [Connection],
                              filter: ConnectionsFilter = ConnectionsFilter(),
                              search: String = "", direction: DataDirection = .both,
                              locale: Locale = .current) -> [ConnectionsGroup] {
        let shown = narrowed(connections, filter: filter, search: search, locale: locale)
            .filter { $0.value(direction) > 0 }
        let biggestFirst = biggestFirst(direction)
        var order: [String] = []
        var heads: [String: ConnectionsItem] = [:]
        var sections: [String: [ConnectionsDimension: [String: ConnectionsItem]]] = [:]
        // What came in, by the row it's in, for the words under it (#955).
        var cameIn: [String: [Connection]] = [:]
        // Rows this Mac started anything in.
        var started = Set<String>()
        func note(_ connection: Connection, _ id: String) {
            if connection.incoming == nil { started.insert(id) } else { cameIn[id, default: []].append(connection) }
        }
        func finished(_ item: ConnectionsItem, _ id: String) -> ConnectionsItem {
            guard let incoming = cameIn[id], !started.contains(id) else { return item }
            var item = item
            item.cameIn = true
            item.subtitle = incomingSubtitle(item.dimension, incoming, locale: locale) ?? item.subtitle
            return item
        }

        for connection in shown {
            let key = key(of: connection, .company)
            if heads[key] == nil {
                heads[key] = item(for: connection, .company, locale: locale)
                order.append(key)
            }
            heads[key]?.add(connection.usage)
            note(connection, key)
            for dimension in Self.sections {
                let child = self.key(of: connection, dimension)
                if sections[key, default: [:]][dimension, default: [:]][child] == nil {
                    sections[key, default: [:]][dimension, default: [:]][child]
                        = item(for: connection, dimension, locale: locale)
                }
                sections[key]?[dimension]?[child]?.add(connection.usage)
                note(connection, key + "/" + dimension.rawValue + "/" + child)
            }
        }

        return order.compactMap { key -> ConnectionsGroup? in
            guard let head = heads[key] else { return nil }
            let groupSections = Self.sections.map { dimension in
                ConnectionsGroup.Section(
                    dimension: dimension,
                    items: (sections[key]?[dimension] ?? [:]).values
                        .map { finished($0, key + "/" + dimension.rawValue + "/" + $0.key) }
                        .sorted(by: biggestFirst))
            }
            var item = finished(head, key)
            if item.key != unknownKey, item.key != otherKey, !item.cameIn {
                item.subtitle = names(in: groupSections)
            }
            return ConnectionsGroup(item: item, sections: groupSections)
        }
        .sorted { biggestFirst($0.item, $1.item) }
    }

    /// Under a company: its apps, then its countries, the biggest two of each
    /// named, "Google Chrome, Slack and 1 more · United States" (#978).
    static func names(in sections: [ConnectionsGroup.Section]) -> String? {
        let parts = [ConnectionsDimension.app, .country].compactMap { dimension -> String? in
            // Two copies of one tool share a name: said once.
            var seen = Set<String>()
            let titles = (sections.first { $0.dimension == dimension }?.items.map(\.title) ?? []).filter { seen.insert($0).inserted }
            guard !titles.isEmpty else { return nil }
            let shown = titles.prefix(2).joined(separator: L(", "))
            return titles.count > 2 ? L("%@ and %@ more", shown, String(titles.count - 2)) : shown
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The totals for the same narrowing: both directions' bytes, which the
    /// switch between them shows, and how many moved anything `direction`.
    /// What stayed on the Mac's own network is apart, and in the total only
    /// where the total is of what came in (#955), or of that network alone (#979).
    public static func summary(_ connections: [Connection], filter: ConnectionsFilter = ConnectionsFilter(),
                               search: String = "", direction: DataDirection = .both,
                               startedBy: StartedBy = .anyone, locale: Locale = .current) -> ConnectionsSummary {
        let shown = narrowed(connections, filter: filter, search: search, locale: locale)
        var summary = ConnectionsSummary()
        var seen: [ConnectionsDimension: Set<String>] = [:]
        let countsOwn = startedBy == .others || filter.keys[.country] == ownNetworkKey
        var devices = Set<String>(), apps = Set<String>()
        for connection in shown {
            if connection.isCounted || countsOwn {
                summary.bytesIn += connection.usage.bytesIn
                summary.bytesOut += connection.usage.bytesOut
            }
            if !connection.isCounted {
                summary.ownNetworkIn += connection.usage.bytesIn
                summary.ownNetworkOut += connection.usage.bytesOut
            }
            guard connection.value(direction) > 0 else { continue }
            apps.insert(connection.usage.appKey)
            if let incoming = connection.incoming {
                devices.insert(deviceKey(incoming))
                seen[.country, default: []].insert(key(of: connection, .country))
                continue
            }
            for dimension in ConnectionsDimension.allCases {
                seen[dimension, default: []].insert(key(of: connection, dimension))
            }
        }
        // Rows that stand for no one company or country aren't counted as one.
        let placeholders: Set<String> = [unknownKey, otherKey, ownNetworkKey]
        summary.devices = devices.count
        summary.companies = seen[.company, default: []].subtracting(placeholders).count
        summary.countries = seen[.country, default: []].subtracting(placeholders).count
        summary.apps = apps.count
        summary.servers = seen[.server, default: []].subtracting([UsageHistory.otherServers]).count
        return summary
    }

    /// The map for the same narrowing, each country with both directions. Addresses the data places
    /// nowhere, and an app's servers past its hourly limit, aren't on it.
    public static func geography(_ connections: [Connection], filter: ConnectionsFilter = ConnectionsFilter(),
                                 search: String = "", direction: DataDirection = .both,
                                 locale: Locale = .current) -> ConnectionsGeography {
        var geography = ConnectionsGeography()
        var everywhere: [String: Int64] = [:]
        for connection in narrowed(connections, filter: filter, search: search, locale: locale) {
            let bytes = connection.value(direction)
            guard bytes > 0 else { continue }
            if let incoming = connection.incoming, incoming.place.isOwnNetwork {
                geography.ownNetwork = (geography.ownNetwork ?? ConnectionsPlace()) + connection
                continue
            }
            if let company = connection.owner?.company, company.answersEverywhere {
                geography.everywhere += bytes
                everywhere[company.name, default: 0] += bytes
            } else if let country = connection.country, !connection.isOtherServers {
                geography.places[country] = (geography.places[country] ?? ConnectionsPlace()) + connection
            }
        }
        geography.everywhereCompanies = everywhere.sorted { $0.value > $1.value }.map(\.key)
        return geography
    }

    /// The companies with servers in `country`, biggest first, for the map's card.
    public static func companies(inCountry country: String, _ connections: [Connection],
                                 filter: ConnectionsFilter = ConnectionsFilter(), search: String = "",
                                 direction: DataDirection = .both, locale: Locale = .current) -> [(item: ConnectionsItem, bytes: Int64)] {
        var totals: [String: (item: ConnectionsItem, bytes: Int64)] = [:]
        for connection in narrowed(connections, filter: filter, search: search, locale: locale)
        where connection.value(direction) > 0 && connection.country == country && connection.owner?.company.answersEverywhere != true {
            let key = key(of: connection, .company)
            totals[key, default: (item(for: connection, .company, locale: locale), 0)].bytes += connection.value(direction)
        }
        return totals.values.sorted { $0.bytes > $1.bytes }
    }

    /// The companies an app talks to that aren't hosts: whose traffic it is, as
    /// far as the network's owner can tell.
    public static func companies(ofApp appKey: String, in connections: [Connection]) -> Set<String> {
        Set(connections.compactMap { connection -> String? in
            guard connection.usage.appKey == appKey, connection.incoming == nil, let company = connection.company,
                  !company.isHost else { return nil }
            return company.name
        })
    }

    static func narrowed(_ connections: [Connection], filter: ConnectionsFilter,
                         search: String, locale: Locale) -> [Connection] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return connections.filter { connection in
            filter.matches(connection) && (query.isEmpty || matches(connection, query, locale: locale))
        }
    }

    /// True when anything shown about `connection` contains `query`.
    static func matches(_ connection: Connection, _ query: String, locale: Locale) -> Bool {
        var fields = [connection.usage.appName, connection.usage.address]
        if let name = connection.usage.name { fields.append(name) }
        fields += connection.usage.otherNames
        if let incoming = connection.incoming {
            if let reached = connection.reached { fields.append(reached) }
            if incoming.place.isOwnNetwork { fields.append(L("Your own network")) }
        }
        if let company = connection.company { fields.append(company.name) }
        if let parent = connection.usage.parentName { fields.append(parent) }
        if let owner = connection.owner {
            fields += [owner.company.name, owner.registeredName, "AS\(owner.asn)"]
        }
        if let code = connection.country { fields += [code, countryName(code, locale: locale)] }
        return fields.contains { $0.lowercased().contains(query) }
    }

    private static func biggestFirst(_ direction: DataDirection) -> (ConnectionsItem, ConnectionsItem) -> Bool {
        { lhs, rhs in
            let (left, right) = (lhs.value(direction), rhs.value(direction))
            return left != right ? left > right : lhs.title < rhs.title
        }
    }

    public static func countryName(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forRegionCode: code) ?? code
    }

    /// 🇱🇧 for "LB": each letter as its regional indicator symbol.
    public static func flag(_ code: String) -> String? {
        let letters = code.uppercased().unicodeScalars
        guard letters.count == 2, letters.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) else { return nil }
        return String(String.UnicodeScalarView(letters.compactMap { UnicodeScalar(127_397 + $0.value) }))
    }
}

private extension ConnectionsItem {
    mutating func add(_ usage: ServerUsage) {
        bytesIn += usage.bytesIn
        bytesOut += usage.bytesOut
    }
}
