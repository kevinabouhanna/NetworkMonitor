import BrowserBridge
import Combine
import FirewallPolicy
import Foundation

/// The person's rules (#114): what they blocked or always allowed in
/// Connections, and what everything else does. Kept in the app's defaults;
/// the content filter is sent a copy, with whether the Mac is on a hotspot,
/// every time any of it changes.
public final class FirewallRules: ObservableObject {
    /// Newest first, as the list in Settings shows them.
    @Published public private(set) var rules: [FirewallRule]
    @Published public var mode: FirewallMode {
        didSet { defaults.set(mode.rawValue, forKey: Self.modeKey) }
    }
    /// The ad, tracker and malware lists switched on (#176). None at first.
    @Published public var lists: Set<BlocklistTopic> {
        didSet { defaults.set(lists.map(\.rawValue).sorted(), forKey: Self.listsKey) }
    }

    /// Ad blocking paused (#251): the lists stay chosen, and the filter is
    /// sent none until then. Nil when it isn't paused.
    @Published public private(set) var listsPausedUntil: Date? {
        didSet { defaults.set(listsPausedUntil, forKey: Self.listsPausedKey) }
    }
    private var resumeTimer: Timer?

    /// Your own ad-blocking rules (#253), newest first.
    @Published public private(set) var adRules: [AdRule]
    public static let adRulesKey = "adRules"

    /// What you hid with Block Ad Manually in the browser extension (#296,
    /// #298), newest first: kept here with your other rules, so the Ads
    /// window lists them and every browser with the extension gets them.
    @Published public private(set) var hideRules: [HideRule]
    public static let hideRulesKey = "browserHideRules"

    public static let listsPausedKey = "blocklistsPausedUntil"

    /// Networks where ad blocking is off (#253), by identity, with their
    /// names: a work network that needs a listed site, say.
    @Published public private(set) var listsPausedNetworks: [String: String] {
        didSet { defaults.set(listsPausedNetworks, forKey: Self.listsPausedNetworksKey) }
    }
    public static let listsPausedNetworksKey = "blocklistsPausedNetworks"
    public static let rulesKey = "firewallRules"
    public static let modeKey = "firewallMode"
    public static let listsKey = "blocklists"
    public static let blocksEverythingKey = "blockEverything"

    /// Block Everything (#198), from the right-click menu. Kept across a
    /// relaunch, like the filter's own copy, until it's turned off.
    @Published public var blocksEverything: Bool {
        didSet { defaults.set(blocksEverything, forKey: Self.blocksEverythingKey) }
    }

    /// Enhanced ad blocking's settings (#685): the switch, the apps it
    /// reaches, the apps found to refuse its certificate, and the root the
    /// person approved. Off at first.
    @Published public var enhancedBlocking: EnhancedBlocking {
        didSet { defaults.set(try? JSONEncoder().encode(enhancedBlocking), forKey: Self.enhancedBlockingKey) }
    }
    public static let enhancedBlockingKey = "enhancedBlocking"

    private let defaults: UserDefaults
    /// The team that signed an app key's program (#202).
    private let teamOf: (String) -> String?

    public init(defaults: UserDefaults = .standard, teamOf: @escaping (String) -> String? = AppMaker.team(forAppKey:)) {
        self.defaults = defaults
        self.teamOf = teamOf
        rules = defaults.data(forKey: Self.rulesKey)
            .flatMap { try? JSONDecoder().decode([FirewallRule].self, from: $0) }?.newestOfEach ?? []
        mode = defaults.string(forKey: Self.modeKey).flatMap(FirewallMode.init) ?? .anywhere
        lists = Set((defaults.stringArray(forKey: Self.listsKey) ?? []).compactMap(BlocklistTopic.init))
        blocksEverything = defaults.bool(forKey: Self.blocksEverythingKey)
        adRules = defaults.data(forKey: Self.adRulesKey)
            .flatMap { try? JSONDecoder().decode([AdRule].self, from: $0) } ?? []
        hideRules = defaults.data(forKey: Self.hideRulesKey)
            .flatMap { try? JSONDecoder().decode([HideRule].self, from: $0) } ?? []
        listsPausedUntil = (defaults.object(forKey: Self.listsPausedKey) as? Date).flatMap { $0 > Date() ? $0 : nil }
        listsPausedNetworks = defaults.dictionary(forKey: Self.listsPausedNetworksKey) as? [String: String] ?? [:]
        enhancedBlocking = defaults.data(forKey: Self.enhancedBlockingKey)
            .flatMap { try? JSONDecoder().decode(EnhancedBlocking.self, from: $0) } ?? EnhancedBlocking()
        scheduleResume()
    }

    /// What the filter is sent of Enhanced ad blocking: the settings, with
    /// the sites the person always allows for every app never opened (#685),
    /// as banks' aren't; on for a test run too (#702).
    public static func enhancedPolicy(_ settings: EnhancedBlocking, adRules: [AdRule],
                                      onForTesting: Bool = false) -> EnhancedBlocking {
        var policy = settings
        policy.isOn = settings.isOn || onForTesting
        policy.excludedSites.formUnion(adRules.compactMap { rule in
            rule.kind == .neverBlock && rule.appKey == nil ? rule.site : nil
        })
        return policy
    }

    /// The lists the filter is sent: none while paused, or on a network
    /// where ad blocking is off.
    public static func activeLists(_ lists: Set<BlocklistTopic>, pausedUntil: Date?, network: String? = nil,
                                   pausedNetworks: Set<String> = [], now: Date = Date()) -> Set<BlocklistTopic> {
        if let network, pausedNetworks.contains(network) { return [] }
        guard let pausedUntil, pausedUntil > now else { return lists }
        return []
    }

    /// Ad blocking off, or on again, wherever the Mac is on `network`.
    public func pauseLists(on network: CurrentNetwork, _ paused: Bool) {
        var updated = listsPausedNetworks
        updated[network.id] = paused ? network.name : nil
        listsPausedNetworks = updated
    }

    public func resumeLists(onNetwork id: String) {
        var updated = listsPausedNetworks
        updated[id] = nil
        listsPausedNetworks = updated
    }

    /// Pauses ad blocking until `date`, or resumes it with nil.
    public func pauseLists(until date: Date?) {
        listsPausedUntil = date.flatMap { $0 > Date() ? $0 : nil }
        scheduleResume()
    }

    /// The Pause menus' choices (#251), the window's, the popover's and the
    /// right-click menu's alike (#600), so all three pause the same way.
    public func pauseListsForAnHour(now: Date = Date()) {
        pauseLists(until: now.addingTimeInterval(3600))
    }

    /// Until the start of tomorrow.
    public func pauseListsUntilTomorrow(calendar: Calendar = .current, now: Date = Date()) {
        pauseLists(until: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)))
    }

    /// The popover's ways to pause (#991): one at a time.
    public enum PauseChoice: CaseIterable {
        case hour, tomorrow, network
    }

    /// The one in use on `network`, if ad blocking is paused.
    public func pauseChoice(on network: CurrentNetwork?, calendar: Calendar = .current) -> PauseChoice? {
        switch listsState(on: network) {
        case .blocking: return nil
        case .offHere: return .network
        // Until Tomorrow ends as a day starts; an hour from now, all but never.
        case .paused(let until): return calendar.startOfDay(for: until) == until ? .tomorrow : .hour
        }
    }

    /// Pauses that way and no other: one chosen while another is in use
    /// takes its place.
    public func pause(_ choice: PauseChoice, on network: CurrentNetwork?) {
        if let network { pauseLists(on: network, choice == .network) }
        switch choice {
        case .hour: pauseListsForAnHour()
        case .tomorrow: pauseListsUntilTomorrow()
        case .network: pauseLists(until: nil)
        }
    }

    /// Whether any of your rules, or Only Allowed or Ask Me, waits on the
    /// content filter to be enforced (#868).
    public var hasRulesToEnforce: Bool { !rules.isEmpty || mode != .anywhere }

    /// Paused, or off on `network` (#253): the state the Pause menus and
    /// the popover's bar show, in that order.
    public enum ListsState: Equatable {
        case blocking
        case paused(until: Date)
        case offHere(network: String)
    }

    public func listsState(on network: CurrentNetwork?) -> ListsState {
        if let until = listsPausedUntil { return .paused(until: until) }
        if let network, let name = listsPausedNetworks[network.id] { return .offHere(network: name) }
        return .blocking
    }

    /// The lists the popover's switch turned off (#974), put back when it's
    /// turned on again.
    public static let listsBeforeOffKey = "blocklistsBeforeOff"

    /// Whether ads are blocked here now: lists chosen, not paused, not off
    /// on this network. What the popover's switch shows (#974).
    public func blocksAds(on network: CurrentNetwork?) -> Bool {
        !lists.isEmpty && listsState(on: network) == .blocking
    }

    /// Ad blocking on or off, from the popover's switch (#974). Off keeps
    /// the lists that were chosen, to put back; on ends a pause and an off
    /// on this network too, so it's on as the switch says.
    public func setAdBlocking(_ on: Bool, network: CurrentNetwork?) {
        if on {
            if lists.isEmpty {
                let saved = (defaults.stringArray(forKey: Self.listsBeforeOffKey) ?? []).compactMap(BlocklistTopic.init)
                lists = saved.isEmpty ? Set(BlocklistTopic.allCases) : Set(saved)
            }
            if listsPausedUntil != nil { pauseLists(until: nil) }
            if let network, listsPausedNetworks[network.id] != nil { resumeLists(onNetwork: network.id) }
        } else {
            if !lists.isEmpty { defaults.set(lists.map(\.rawValue).sorted(), forKey: Self.listsBeforeOffKey) }
            lists = []
        }
    }

    /// Ad blocking on again: until a time, or on `network`.
    public func resumeLists(on network: CurrentNetwork?) {
        if listsPausedUntil != nil { pauseLists(until: nil); return }
        if let network { resumeLists(onNetwork: network.id) }
    }

    private func scheduleResume() {
        resumeTimer?.invalidate()
        resumeTimer = nil
        guard let until = listsPausedUntil else { return }
        let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in
            self?.pauseLists(until: nil)
        }
        RunLoop.main.add(timer, forMode: .common)
        resumeTimer = timer
    }

    // MARK: Ad-blocking rules (#253)

    /// Adds a rule, replacing one for the same site and app: a site is
    /// either never or always blocked, not both. One app's rule remembers the
    /// team that signed it (#320).
    public func add(_ rule: AdRule) {
        guard rule.isValid else { return }
        let rule = signed(rule)
        var updated = adRules.filter { !($0.site == rule.site && $0.appKey == rule.appKey) }
        updated.insert(rule, at: 0)
        saveAdRules(updated)
    }

    /// Several at once, as an import brings them, saved and sent once. The
    /// last for a site and app wins.
    public func add(_ rules: [AdRule]) {
        var updated = adRules
        for rule in rules.map(signed) where rule.isValid {
            updated.removeAll { $0.site == rule.site && $0.appKey == rule.appKey }
            updated.insert(rule, at: 0)
        }
        saveAdRules(updated)
    }

    private func signed(_ rule: AdRule) -> AdRule {
        rule.team == nil ? rule.appKey.flatMap(teamOf).map(rule.signed(by:)) ?? rule : rule
    }

    public func remove(_ rule: AdRule) {
        saveAdRules(adRules.filter { $0.id != rule.id })
    }

    /// The rule a report names, by its id.
    public func adRule(id: String) -> AdRule? {
        adRules.first { $0.id == id }
    }

    private func saveAdRules(_ updated: [AdRule]) {
        adRules = updated
        defaults.set(try? JSONEncoder().encode(updated), forKey: Self.adRulesKey)
    }

    // MARK: Block Ad Manually's rules (#298)

    /// Adds what the extension hid, once: the same site and selector again
    /// changes nothing.
    public func add(_ rule: HideRule) {
        guard !rule.site.isEmpty, !rule.selector.isEmpty, !hideRules.contains(where: { $0.id == rule.id }) else { return }
        saveHideRules([rule] + hideRules)
    }

    public func remove(_ rule: HideRule) {
        saveHideRules(hideRules.filter { $0.id != rule.id })
    }

    private func saveHideRules(_ updated: [HideRule]) {
        hideRules = updated
        defaults.set(try? JSONEncoder().encode(updated), forKey: Self.hideRulesKey)
    }

    /// The rule for every app on a row. Rules for one app, made by answering
    /// Ask Me, are listed in Settings. A server with a name follows the
    /// narrowest site rule covering it (#197), then a rule for its address.
    public func rule(for item: ConnectionsItem) -> FirewallRule? {
        if let name = Self.serverName(of: item) {
            for domain in SiteName.domains(of: name) {
                if let rule = rules.first(where: { $0.subject == .site && $0.key == domain && $0.appKey == nil }) {
                    return rule
                }
            }
        }
        guard let subject = Self.subject(of: item) else { return nil }
        return rules.first { $0.subject == subject && $0.key == item.key && $0.appKey == nil }
    }

    /// A server row's name, when the filter saw one (#197).
    public static func serverName(of item: ConnectionsItem) -> String? {
        guard item.dimension == .server, item.title != item.key else { return nil }
        return SiteName.normalized(item.title)
    }

    /// What a server named `name` can have a rule on: the name itself, and
    /// its whole site when that's wider. `stats.wp.com` offers `wp.com` too.
    public static func siteScopes(for name: String) -> [String] {
        let site = SiteName.site(of: name)
        return site == name ? [name] : [name, site]
    }

    /// A rule for a site: `domain` and every name under it (#197). The whole
    /// site reads `*.wp.com`; one name reads as itself.
    public func setSite(_ action: RuleAction, domain: String, forName name: String,
                        network: CurrentNetwork? = nil) {
        let title = domain == name ? domain : "*.\(domain)"
        add(FirewallRule(subject: .site, key: domain, title: title, action: action,
                         network: network?.id, networkTitle: network?.name))
    }

    /// Whether a row can have a rule: not "Unknown", and not "Other servers",
    /// which are many things at once.
    public static func canHaveRule(_ item: ConnectionsItem) -> Bool {
        // A rule stops what this Mac opens, not what another device does (#955).
        !item.cameIn && item.key != ConnectionsReport.unknownKey && item.key != ConnectionsReport.otherKey
    }

    /// One rule per row: a new one replaces the old. With `network`, it
    /// applies only there (#200).
    public func set(_ action: RuleAction, for item: ConnectionsItem, network: CurrentNetwork? = nil) {
        guard Self.canHaveRule(item), let subject = Self.subject(of: item) else { return }
        add(FirewallRule(subject: subject, key: item.key, title: Self.savedTitle(of: item), action: action,
                         network: network?.id, networkTitle: network?.name))
    }

    /// The title a rule is saved with: in English, whatever language the row
    /// is shown in (#433). Only a host's row has words of the app's own,
    /// "Hosted on …"; every other title is a name from the data.
    static func savedTitle(of item: ConnectionsItem) -> String {
        guard item.isHost else { return item.title }
        let marker = "\u{1}"
        let parts = L("Hosted on %@", marker).components(separatedBy: marker)
        guard parts.count == 2, item.title.hasPrefix(parts[0]), item.title.hasSuffix(parts[1]),
              item.title.count >= parts[0].count + parts[1].count else { return item.title }
        let name = item.title.dropFirst(parts[0].count).dropLast(parts[1].count)
        return "Hosted on " + name // untranslated: saved with the rule
    }

    /// The network a rule can be made for (#200): its identity and its name.
    public struct CurrentNetwork: Equatable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// Any rule, replacing one with the same subject, key and app. A rule
    /// about an app remembers the team that signed it (#202).
    public func add(_ rule: FirewallRule) {
        let rule = rule.team == nil ? rule.ruledApp.flatMap(teamOf).map(rule.signed(by:)) ?? rule : rule
        var updated = rules.filter { $0.id != rule.id }
        updated.insert(rule, at: 0)
        save(updated)
    }

    public func remove(_ rule: FirewallRule) {
        save(rules.filter { $0.id != rule.id })
    }

    /// An app quit: its answers for this session go (#199).
    public func removeRules(untilQuitOf appKey: String) {
        let kept = rules.filter { !($0.lastsUntilQuit && $0.appKey == appKey) }
        if kept.count != rules.count { save(kept) }
    }

    /// At launch: answers for apps that aren't running any more, quit while
    /// NetworkMonitor wasn't, go too.
    public func pruneUntilQuit(running appKeys: Set<String>) {
        let kept = rules.filter { !$0.lastsUntilQuit || $0.appKey.map(appKeys.contains) == true }
        if kept.count != rules.count { save(kept) }
    }

    // MARK: Export and import (#201)

    /// What Export writes: the rules, in a file that says what it is.
    public struct RulesFile: Codable, Equatable {
        public let networkMonitorRules: Int
        public let rules: [FirewallRule]

        public static let format = 1
    }

    public enum ImportError: Error, Equatable {
        case notRules
    }

    /// Every rule, newest first, as a file another Mac can import. Answers
    /// "until it quits" (#199) are for this session on this Mac, so they stay.
    public func exportData() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let lasting = rules.filter { !$0.lastsUntilQuit }
        return (try? encoder.encode(RulesFile(networkMonitorRules: RulesFile.format, rules: lasting))) ?? Data()
    }

    /// Adds the rules in an exported file, or a plain list of them, that
    /// aren't here already. Never replaces one: a rule here wins. Returns how
    /// many were added, and how many were already here.
    @discardableResult
    public func importRules(from data: Data) throws -> (added: Int, alreadyHere: Int) {
        let decoder = JSONDecoder()
        guard let incoming = (try? decoder.decode(RulesFile.self, from: data))?.rules
                ?? (try? decoder.decode([FirewallRule].self, from: data))
        else { throw ImportError.notRules }
        var seen = Set(rules.map(\.id))
        var added: [FirewallRule] = []
        for rule in incoming where !seen.contains(rule.id) {
            seen.insert(rule.id)
            added.append(rule)
        }
        if !added.isEmpty { save(added + rules) }
        return (added.count, incoming.count - added.count)
    }

    /// "Added 3 rules. 2 were already here."
    public static func importSummary(added: Int, alreadyHere: Int) -> String {
        let first = added == 0 ? L("No new rules.")
            : added == 1 ? L("Added 1 rule.") : L("Added %@ rules.", String(added))
        guard alreadyHere > 0 else { return first }
        let rest = alreadyHere == 1 ? L("1 was already here.") : L("%@ were already here.", String(alreadyHere))
        return first + " " + rest
    }

    public func policy(onHotspot: Bool) -> FirewallPolicy {
        FirewallPolicy(mode: mode, rules: rules, onHotspot: onHotspot, lists: lists, adRules: adRules)
    }

    static func subject(of item: ConnectionsItem) -> RuleSubject? {
        RuleSubject(rawValue: item.dimension.rawValue)
    }

    private func save(_ updated: [FirewallRule]) {
        rules = updated
        defaults.set(try? JSONEncoder().encode(updated), forKey: Self.rulesKey)
    }
}

extension RuleAction {
    /// What a row with this rule says about itself.
    public var badge: String {
        switch self {
        case .block:           return L("Blocked")
        case .blockOnHotspots: return L("Blocked on hotspots")
        case .allow:           return L("Always allowed")
        }
    }
}

extension FirewallRule {
    /// The rule's title as Settings shows it. The title is saved with the
    /// rule in English; the one Ask Me writes for a host's network, "Hosted
    /// on …", is put in the language shown here (#433).
    public var shownTitle: String {
        let hosted = "Hosted on "
        guard subject == .company, title.hasPrefix(hosted) else { return title }
        return L("Hosted on %@", String(title.dropFirst(hosted.count)))
    }
}
