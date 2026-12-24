import Foundation

/// Who a choice is for: one device, or the whole home.
public enum HomeWho: Hashable {
    case everyDevice
    /// The device's `HomeDevice.id`: the name given to it by hand, or its address.
    case device(String)
}

public enum HomeChoice: Equatable {
    case block
    case allow
    public var opposite: HomeChoice { self == .block ? .allow : .block }
}

/// The server's own list of rules, with the ones Devices made in it (#1063).
/// They stand between two marker lines, and nothing outside them is ever
/// changed: a server may have years of rules someone else wrote.
public struct HomeRules: Equatable {
    public static let first = "! NetworkMonitor: made in Devices. It rewrites what's between these two lines."
    public static let last = "! NetworkMonitor: end"

    /// What was chosen here, by site.
    public private(set) var sites: [String: [HomeWho: HomeChoice]] = [:]
    /// Every other line, as it was.
    public private(set) var others: [String] = []

    public init(_ lines: [String] = []) {
        var isInside = false
        for line in lines {
            if line == Self.first { isInside = true; continue }
            if line == Self.last { isInside = false; continue }
            // A line someone added between them is theirs: kept, outside.
            if isInside, let (site, who, choice) = Self.read(line) { sites[site, default: [:]][who] = choice }
            else { others.append(line) }
        }
    }

    public var lines: [String] {
        guard !sites.isEmpty else { return others }
        return others + [Self.first] + sites.sorted { $0.key < $1.key }.flatMap { Self.write($0.key, $0.value) } + [Self.last]
    }

    /// What was chosen here for a site on a device, as the server settles it:
    /// at each name the device's own choice before the whole home's, and
    /// between a site and a wider one, whichever allows it.
    public func choice(_ site: String, on device: String) -> (choice: HomeChoice, who: HomeWho)? {
        var name = Substring(site), nearest: (choice: HomeChoice, who: HomeWho)?
        while true {
            if let choices = sites[String(name)] {
                for who in [HomeWho.device(device), .everyDevice] {
                    guard let choice = choices[who] else { continue }
                    if choice == .allow { return (choice, who) }
                    nearest = nearest ?? (choice, who)
                    break
                }
            }
            guard let dot = name.firstIndex(of: ".") else { return nearest }
            name = name[name.index(after: dot)...]
        }
    }

    /// Nil takes the choice back. One for every device replaces each device's.
    public mutating func set(_ choice: HomeChoice?, _ site: String, for who: HomeWho) {
        var choices = who == .everyDevice ? [:] : sites[site] ?? [:]
        choices[who] = choice
        sites[site] = choices.isEmpty ? nil : choices
    }

    /// A device's choices follow it to its new name.
    /// - Parameter keepsOld: under both names, while the server changes from one to the other.
    public mutating func rename(_ old: String, to new: String, keepsOld: Bool = false) {
        guard old != new else { return }
        sites = sites.mapValues { choices in
            var choices = choices
            if let choice = choices[.device(old)] {
                choices[.device(new)] = choice
                if !keepsOld { choices[.device(old)] = nil }
            }
            return choices
        }
    }

    /// These rules, with the choices another copy had.
    func with(_ sites: [String: [HomeWho: HomeChoice]]) -> HomeRules {
        var copy = self
        copy.sites = sites
        return copy
    }

    /// A site's name comes from whatever a device asked for, so only what a
    /// name can hold is ever written into a rule.
    public static func isSite(_ name: String) -> Bool {
        name.count <= 253 && name.contains(".") && !name.hasPrefix(".") && name.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 || $0 == 95
        }
    }

    // MARK: A rule

    /// `$important` holds over the server's lists and its own rules, both ways;
    /// between two of them, the one that allows wins. So a site allowed for
    /// every device but one names the one left out.
    private static func write(_ site: String, _ choices: [HomeWho: HomeChoice]) -> [String] {
        var devices: [(name: String, choice: HomeChoice)] = []
        for case (.device(let name), let choice) in choices { devices.append((name, choice)) }
        devices.sort { $0.name < $1.name }
        func rule(_ choice: HomeChoice, _ clients: String) -> String {
            "\(choice == .allow ? "@@" : "")||\(site)^$important\(clients.isEmpty ? "" : ",client=" + clients)"
        }
        var lines: [String] = []
        if let all = choices[.everyDevice] {
            let left = all == .allow ? devices.filter { $0.choice == .block }.map { "~" + quoted($0.name) } : []
            lines.append(rule(all, left.joined(separator: "|")))
        }
        return lines + devices.map { rule($0.choice, quoted($0.name)) }
    }

    private static func read(_ line: String) -> (String, HomeWho, HomeChoice)? {
        var rest = Substring(line)
        let choice: HomeChoice = rest.hasPrefix("@@") ? .allow : .block
        if choice == .allow { rest = rest.dropFirst(2) }
        guard rest.hasPrefix("||"), let end = rest.range(of: "^$important") else { return nil }
        let site = String(rest[rest.index(rest.startIndex, offsetBy: 2)..<end.lowerBound])
        guard isSite(site) else { return nil }
        rest = rest[end.upperBound...]
        if rest.isEmpty { return (site, .everyDevice, choice) }
        guard rest.hasPrefix(",client=") else { return nil }
        rest = rest.dropFirst(8)
        if rest.hasPrefix("~") { return (site, .everyDevice, choice) }
        guard let name = unquoted(rest) else { return nil }
        return (site, .device(name), choice)
    }

    private static func isAddress(_ name: String) -> Bool {
        var four = in_addr(), six = in6_addr()
        return inet_pton(AF_INET, name, &four) == 1 || inet_pton(AF_INET6, name, &six) == 1
    }

    /// What a rule gives a meaning of its own, unless a \ comes before it.
    private static let special = "',|$"

    private static func quoted(_ name: String) -> String {
        guard !isAddress(name) else { return name }
        return "'" + name.map { Self.special.contains($0) ? "\\\($0)" : String($0) }.joined() + "'"
    }

    private static func unquoted(_ text: Substring) -> String? {
        if isAddress(String(text)) { return String(text) }
        guard text.count > 2, text.hasPrefix("'"), text.hasSuffix("'") else { return nil }
        var name = "", isEscaped = false
        for character in text.dropFirst().dropLast() {
            if !isEscaped, character == "\\" { isEscaped = true; continue }
            if isEscaped, !special.contains(character) { name.append("\\") }
            // Two devices in one rule isn't one of ours.
            if !isEscaped, special.contains(character) { return nil }
            name.append(character)
            isEscaped = false
        }
        return name
    }
}

/// An app or a site as a whole, YouTube or Roblox, which the server knows by
/// all of its addresses.
public struct HomeService: Equatable, Identifiable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// The services the server can block, and those it does.
public struct HomeServices: Equatable {
    public let all: [HomeService]
    public let everywhere: Set<String>
    /// Devices with a list of their own, which the home's doesn't reach.
    public let own: [String: Set<String>]

    public init(all: [HomeService], everywhere: Set<String>, own: [String: Set<String>]) {
        self.all = all
        self.everywhere = everywhere
        self.own = own
    }

    public func isBlocked(_ id: String, on device: String) -> Bool { (own[device] ?? everywhere).contains(id) }
}

/// A blocker the app can change too.
public protocol HomeControl: HomeBlocker {
    func rules() async throws -> [String]
    /// Replaces every rule with these.
    func setRules(_ rules: [String]) async throws
    /// Whether filtering is on for a device, so a rule does anything at all.
    func isFiltering(_ device: String) async throws -> Bool
    /// Whether the rules refuse a site to the device at an address, a pause aside.
    func isBlocked(_ site: String, for address: String) async throws -> Bool
    /// The server counts the time itself, so blocking comes back without the app.
    func pause(for seconds: TimeInterval) async throws
    func resume() async throws
    func services() async throws -> HomeServices
    /// A device has to have a name first.
    func setService(_ id: String, blocked: Bool, for who: HomeWho) async throws
    /// Names the device at an address, or renames one that has a name.
    func setName(_ name: String, of device: String, at address: String) async throws
}

/// Makes a choice hold: writes it, asks the server whether it does, and puts
/// things back when it doesn't.
public struct HomeEditor {
    private let blocker: HomeControl
    private let pause: TimeInterval
    private let tries: Int

    public init(blocker: HomeControl, pause: TimeInterval = 0.5, tries: Int = 40) {
        self.blocker = blocker
        self.pause = pause
        self.tries = tries
    }

    /// - Parameters:
    ///   - device: the one the choice is made on, which the server is asked about.
    ///   - canCheck: an older server can't be asked about one device.
    public func choose(_ choice: HomeChoice, _ site: String, for who: HomeWho, on device: String, at address: String,
                       canCheck: Bool) async throws {
        guard HomeRules.isSite(site) else { throw HomeError.refused }
        // Its answer about a site leaves this out: it says blocked all the same.
        if choice == .block {
            guard try await blocker.isFiltering(device) else { throw HomeError.noEffect }
        }
        let before = HomeRules(try await blocker.rules())
        do {
            var next = before
            next.set(nil, site, for: who)
            // Taking back what was chosen before is often all it needs, and
            // leaves nothing behind. Not for every device: only this one is asked about.
            if canCheck, who != .everyDevice, next != before {
                try await write(next.sites)
                if try await holds(choice, site, address, tries: min(4, tries)) { return }
            }
            next.set(choice, site, for: who)
            try await write(next.sites)
            // A small server reads its lists again first, which takes it a while.
            if canCheck, try await !holds(choice, site, address, tries: tries) { throw HomeError.noEffect }
        } catch {
            await putBack(before)
            throw error
        }
    }

    public func setName(_ name: String, of device: String, at address: String) async throws {
        let before = HomeRules(try await blocker.rules())
        var both = before, after = before
        both.rename(device, to: name, keepsOld: true)
        after.rename(device, to: name)
        // Under both names while it changes: at no moment, and after no
        // failure, are its choices under a name nobody has.
        if both != before { try await write(both.sites) }
        do { try await blocker.setName(name, of: device, at: address) } catch {
            if both != before { await putBack(before) }
            throw error
        }
        if after != both { try? await write(after.sites) }
    }

    /// Even when the change was given up halfway, by Disconnect say.
    private func putBack(_ rules: HomeRules) async {
        await Task.detached { try? await write(rules.sites) }.value
    }

    /// Reads the rules again first: someone may be writing theirs on the
    /// server's own page.
    private func write(_ sites: [String: [HomeWho: HomeChoice]]) async throws {
        try await blocker.setRules(HomeRules(try await blocker.rules()).with(sites).lines)
    }

    private func holds(_ choice: HomeChoice, _ site: String, _ address: String, tries: Int) async throws -> Bool {
        for attempt in 0..<tries {
            if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(pause * 1e9)) }
            if try await blocker.isBlocked(site, for: address) == (choice == .block) { return true }
        }
        return false
    }
}
