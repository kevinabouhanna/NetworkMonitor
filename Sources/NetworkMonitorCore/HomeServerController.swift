import Combine
import Foundation
import HomeServer
import os
import Security

/// Where the home server's password is kept.
public protocol HomePasswordStore {
    func password(for account: String) -> String?
    func set(_ password: String, for account: String) -> Bool
    func remove(_ account: String)
}

/// The login keychain, and nowhere else.
public struct HomeKeychain: HomePasswordStore {
    private let service: String

    public init(service: String = "NetworkMonitor home server") {  // untranslated: the item's name in Keychain Access
        self.service = service
    }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func password(for account: String) -> String? {
        var item = query(account)
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func set(_ password: String, for account: String) -> Bool {
        remove(account)
        var item = query(account)
        item[kSecValueData as String] = Data(password.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    public func remove(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}

/// The home's blocker, as Devices shows it (#1062): connecting to it, and its
/// day, read every few seconds while someone is looking and never otherwise.
public final class HomeServerController: ObservableObject {
    public enum State: Equatable {
        case notConnected
        case connecting
        /// Asked, and no answer yet since the app opened.
        case reading
        case connected
        /// The Mac is on another network than the server's.
        case away
        case failing(HomeError, since: Date)
    }

    /// Why the address or sign-in typed wasn't taken.
    public enum Refusal: Equatable {
        case address(HomeAddress.Problem)
        case server(HomeError)
        case keychain
        /// Not a code, or one with a wrong letter.
        case code
        /// Which network this is can't be told, so a password over http
        /// couldn't be kept to it.
        case unknownNetwork
    }

    public enum Change: Equatable {
        case site(String)
        case service(String)
        case name
        case pause
    }

    public enum Panel: Equatable {
        case day
        case naming
        case services
    }

    @Published public private(set) var state: State
    @Published public private(set) var refusal: Refusal?
    @Published public private(set) var report: HomeReport?
    @Published public private(set) var status: HomeStatus?
    /// The server writes nothing down, so there's nothing to show.
    @Published public private(set) var logIsOff = false
    /// The device whose details are beside the list.
    @Published public var chosen: String? {
        // A name being typed is for the device it was begun on.
        // The virtual machines have no services of their own.
        didSet { if chosen != oldValue, panel == .naming || chosen == HomeReport.machines { panel = .day } }
    }
    /// What was blocked and allowed from here (#1063); nil until it's read, or
    /// when this server can't be told anything.
    @Published public private(set) var rules: HomeRules?
    @Published public private(set) var services: HomeServices?
    /// The change on its way to the server. One at a time.
    @Published public private(set) var changing: Change?
    /// Why the last change didn't happen.
    @Published public private(set) var changeError: HomeError?
    /// What the right side shows for the chosen device.
    @Published public var panel = Panel.day {
        didSet { if panel == .services, oldValue != .services { readServices() } }
    }
    @Published public var typedName = ""
    @Published public var serviceSearch = ""
    /// What's shown before there's a server: which kind, then its own page.
    public enum First: Equatable { case choice, connect, setUp, linux }
    @Published public var first = First.choice {
        didSet { if first != oldValue { refusal = nil; setup.dismissFailure() } }
    }
    /// The steps after installing it on this Mac (#1064): one device, then the router.
    @Published public private(set) var showsGuide = false
    /// Where the home's devices were told to ask, on this Mac.
    @Published public private(set) var toldAddress: String?
    /// This Mac's address now, once it's no longer the one they were told.
    @Published public private(set) var movedTo: String?
    @Published public private(set) var elsewhere: Elsewhere?
    /// Whether Remove from This Mac… was pressed, and waits for a yes.
    @Published public var asksToRemove = false
    public let setup: HomeSetup
    /// Whether the steps to do without the server are open.
    @Published public var showsWayBack = false

    @Published public private(set) var address: HomeAddress?
    @Published public private(set) var user = ""

    static let addressKey = "homeServerAddress", userKey = "homeServerUser", networkKey = "homeServerNetwork"
    static let toldKey = "homeServerToldAddress", toldNetworkKey = "homeServerToldNetwork", guideKey = "homeServerGuide"
    static let namesKey = "homeServerDevices"
    static let log = Logger(subsystem: "com.kevinabouhanna.NetworkMonitor", category: "home")

    public typealias MakeBlocker = (HomeAddress, _ user: String, _ password: String) -> HomeBlocker

    private let defaults: UserDefaults
    private let passwords: HomePasswordStore
    private let make: MakeBlocker
    private let interval: TimeInterval
    /// The network the Mac is on at this very moment, by its router's hardware
    /// address; nil when that can't be told. Asked before each reading, off
    /// the main thread: what the app last settled on lags a change by seconds,
    /// and without that address two networks can look the same.
    public var network: () -> String? = { GatewayProbe.macAddress().map { "gw:\($0)" } }
    /// This Mac's addresses at home, the likeliest first.
    public var lan: () -> [String] = { HomeLAN.addresses() }
    /// Finds out what devices are called (#1089). Without it, as in tests,
    /// nothing is sent to any of them.
    public typealias Look = ([String]) -> HomeLook.Found
    private let look: Look?
    /// The day as the server tells it, before the names found here.
    private var raw: HomeReport?
    private var known: [String: HomeFacts] = [:]
    private var asked: [String: Date] = [:]
    private var mine: [String] = []
    /// Whether macOS lets the app see the local network, once it has looked.
    private var canSee = false
    private var connection: (blocker: HomeBlocker, reader: HomeReader)?
    private var work: Task<Void, Never>?
    /// Readings with no answer in a row. One alone is a moment's trouble, on
    /// the Mac's side as often as the server's, and not worth an alarm.
    private var misses = 0
    /// What the server said of a site just after a change, until the device
    /// asks for it again: its last lookup is from before.
    private var said: [String: (isBlocked: Bool, at: Date)] = [:]
    private var isShown = false
    private var isOn = true

    public init(defaults: UserDefaults = .standard, passwords: HomePasswordStore = HomeKeychain(), interval: TimeInterval = 10,
                setup: HomeSetup = HomeSetup(), look: Look? = nil, make: @escaping MakeBlocker = HomeServerController.blocker) {
        self.defaults = defaults
        self.passwords = passwords
        self.interval = interval
        self.setup = setup
        self.look = look
        self.make = make
        if let kept = defaults.data(forKey: Self.namesKey) { known = (try? JSONDecoder().decode([String: HomeFacts].self, from: kept)) ?? [:] }
        toldAddress = defaults.string(forKey: Self.toldKey)
        showsGuide = defaults.bool(forKey: Self.guideKey)
        if let saved = defaults.string(forKey: Self.addressKey), case .success(let address) = HomeAddress.read(saved) {
            self.address = address
            user = defaults.string(forKey: Self.userKey) ?? ""
            state = .reading
        } else {
            state = .notConnected
        }
        setup.connect = { [weak self] in await self?.adopt($0) }
        setup.forget = { [weak self] in
            guard let self else { return }
            // Another server may be the one that's connected.
            if self.isOwn { self.disconnect() }
            self.asksToRemove = false
        }
    }

    /// What's kept for a PC that was paired is its code: the password and the
    /// certificate to expect are both in it.
    public static func blocker(_ address: HomeAddress, user: String, password: String) -> HomeBlocker {
        if user == HomeCode.user, let code = HomeCode(password), code.address == address { return AdGuardHome(code: code) }
        return AdGuardHome(address: address, user: user, password: password)
    }

    public var isSetUp: Bool { address != nil }

    // MARK: On a Linux PC (#1065)

    /// Whether the server is a PC paired with its code.
    public var isPaired: Bool { address?.isThisMac == false && toldAddress != nil }

    public func pair(with typed: String) {
        refusal = nil
        guard let code = HomeCode(typed) else { return refusal = .code }
        let before = address
        work?.cancel()
        state = .connecting
        let blocker = make(code.address, HomeCode.user, code.text), network = self.network
        work = Task { @MainActor [weak self] in
            do {
                let status = try await blocker.status()
                let here = await Task.detached { network() }.value
                try Task.checkCancellation()
                guard let self else { return }
                self.connected(to: code.address, user: HomeCode.user, password: code.text, on: here, blocker: blocker, status: status)
                guard self.refusal == nil else { return self.goOn() }
                if let before, before != code.address { self.passwords.remove(before.url.absoluteString) }
                self.first = .choice
                self.tell(code.host, on: here)
                self.showGuide(true)
            } catch let error as HomeError {
                guard let self, !Task.isCancelled else { return }
                Self.log.notice("home server: not paired, \(String(describing: error), privacy: .public)")
                self.refusal = .server(error)
                self.goOn()
            } catch {}
        }
    }

    /// The PC has a new code: another address, or it was set up again. Until
    /// that one works, the one before is kept.
    public func pairAgain() { first = .linux }

    public func stopPairing() {
        cancelConnecting()
        refusal = nil
        first = .choice
    }

    /// After a try that came to nothing: with the server there was, if any.
    private func goOn() {
        work = nil
        state = isSetUp ? .reading : .notConnected
        follow()
    }

    /// Whether a paired PC is out of reach because the Mac is elsewhere.
    @MainActor private func isElsewhere() async -> Bool {
        guard isPaired, let home = defaults.string(forKey: Self.networkKey) else { return false }
        let network = self.network
        return await Task.detached { network() }.value != home
    }

    // MARK: On this Mac (#1064)

    /// Whether the server is the one the helper put on this Mac.
    public var isOwn: Bool { address?.isThisMac == true && toldAddress != nil }

    /// Whether it's on this Mac, connected to or not: a setup that ended early,
    /// or another person's account.
    public var isInstalledHere: Bool { setup.tools.isInstalled() }

    /// It's on this Mac, and its password isn't known here: installing it again
    /// makes another, and keeps its settings.
    public var canSetUpAgain: Bool {
        if case .failing(let error, _) = state, isOwn { return error == .wrongPassword || error == .passwordNotRead }
        return !isSetUp && isInstalledHere
    }

    /// An older version than this NetworkMonitor comes with is on this Mac.
    public var canUpdate: Bool {
        guard isOwn, let version = status?.version else { return false }
        return HomeRelease.isNewer(than: version)
    }

    /// The devices that asked it today, but for the server itself.
    public var others: [HomeDevice] {
        let own = Set((isPaired ? [] : lan()) + ["::1", toldAddress ?? ""])
        return (report?.devices ?? []).filter { $0.origin != .machines && !own.contains($0.address) && !$0.address.hasPrefix("127.") }
    }

    /// Signs in to the server just installed, once it answers.
    @MainActor private func adopt(_ key: HomeProgram.Key) async -> HomeSetup.Failure? {
        guard case .success(let address) = HomeAddress.read(key.address) else { return .notInstalled }
        let blocker = make(address, key.user, key.password)
        let isNew = !isOwn
        let network = self.network, lan = self.lan
        let here = await Task.detached { (network(), lan().first) }.value
        work?.cancel()
        // Kept before it answers: this password is the only one now, and
        // nobody else knows it. One the keychain won't take works until the
        // app quits.
        let isKept = passwords.set(key.password, for: address.url.absoluteString)
        take(address, user: key.user, on: nil, blocker: blocker, status: nil)
        if isNew {
            tell(here.1, on: here.0)
            showGuide(true)
        }
        for _ in 0..<30 {
            if let status = try? await blocker.status() {
                self.status = status
                follow()
                return isKept ? nil : .keychain
            }
            try? await Task.sleep(nanoseconds: UInt64(min(interval, 1) * 1e9))
        }
        return .noAnswer
    }

    /// Where this Mac is when that isn't the network its address was told on.
    public struct Elsewhere: Equatable {
        public let address: String
        let network: String
    }

    /// The home has a new router: the steps are for this network from now on.
    public func useThisNetwork() {
        if let elsewhere { tell(elsewhere.address, on: elsewhere.network) }
    }

    /// The address the home's devices are told, and the network it's on.
    private func tell(_ address: String?, on network: String?) {
        // The same numbers are other devices there.
        if let was = defaults.string(forKey: Self.toldNetworkKey), was != network { forgetNames() }
        toldAddress = address ?? ""
        movedTo = nil
        elsewhere = nil
        defaults.set(toldAddress, forKey: Self.toldKey)
        defaults.set(network, forKey: Self.toldNetworkKey)
    }

    public func showGuide(_ shown: Bool) {
        showsGuide = shown
        defaults.set(shown, forKey: Self.guideKey)
        // The steps name the address this Mac has now.
        if shown, let movedTo { tell(movedTo, on: defaults.string(forKey: Self.toldNetworkKey)) }
    }

    /// A router can give this Mac another address, and every device at home
    /// goes on asking the old one. Only on the network they were told it on.
    @MainActor private func checkAddress() async {
        guard isOwn, let toldAddress else { return }
        let network = self.network, lan = self.lan
        let here = await Task.detached { (network(), lan()) }.value
        guard !Task.isCancelled else { return }
        if toldAddress.isEmpty { return tell(here.1.first, on: here.0) }
        guard let now = here.1.first, let current = here.0 else { return }
        guard current == defaults.string(forKey: Self.toldNetworkKey) else {
            // It couldn't be told then, and nothing has changed since.
            if defaults.string(forKey: Self.toldNetworkKey) == nil, here.1.contains(toldAddress) { return tell(toldAddress, on: current) }
            let found = Elsewhere(address: now, network: current)
            if elsewhere != found { elsewhere = found }
            return
        }
        if elsewhere != nil { elsewhere = nil }
        let moved = here.1.contains(toldAddress) ? nil : now
        if moved != movedTo { movedTo = moved }
    }

    // MARK: Connecting

    public func connect(to typed: String, user: String, password: String) {
        refusal = nil
        let address: HomeAddress
        switch HomeAddress.read(typed) {
        case .success(let read): address = read
        case .failure(let problem): refusal = .address(problem); return
        }
        work?.cancel()
        state = .connecting
        let blocker = make(address, user, password)
        let network = self.network
        work = Task { @MainActor [weak self] in
            do {
                var here: String?
                if Self.staysOnItsNetwork(address) {
                    here = await Task.detached { network() }.value
                    try Task.checkCancellation()
                    guard here != nil else {
                        self?.refusal = .unknownNetwork
                        self?.state = .notConnected
                        return
                    }
                }
                let status = try await blocker.status()
                // Everything a reading asks, so one it can't answer is said now.
                _ = try await blocker.keepsLog()
                // Another try, or Cancel, has taken over.
                try Task.checkCancellation()
                self?.connected(to: address, user: user, password: password, on: here, blocker: blocker, status: status)
            } catch let error as HomeError {
                guard let self, !Task.isCancelled else { return }
                Self.log.notice("home server: not connected, \(String(describing: error), privacy: .public)")
                self.refusal = .server(error)
                self.state = .notConnected
            } catch {}
        }
    }

    public func cancelConnecting() {
        guard state == .connecting else { return }
        work?.cancel()
        goOn()
    }

    private func connected(to address: HomeAddress, user: String, password: String, on network: String?,
                           blocker: HomeBlocker, status: HomeStatus) {
        guard passwords.set(password, for: address.url.absoluteString) else {
            refusal = .keychain
            state = .notConnected
            return
        }
        take(address, user: user, on: network, blocker: blocker, status: status)
        Self.log.notice("home server: connected, version \(status.version, privacy: .public)")
    }

    private func take(_ address: HomeAddress, user: String, on network: String?, blocker: HomeBlocker, status: HomeStatus?) {
        defaults.set(address.url.absoluteString, forKey: Self.addressKey)
        defaults.set(user, forKey: Self.userKey)
        defaults.set(network, forKey: Self.networkKey)
        self.address = address
        self.user = user
        self.status = status
        connection = (blocker, HomeReader(blocker: blocker))
        state = .reading
        follow()
    }

    /// Forgets the server and its password. The server itself goes on as it was.
    public func disconnect() {
        work?.cancel()
        work = nil
        if let address { passwords.remove(address.url.absoluteString) }
        for key in [Self.addressKey, Self.userKey, Self.networkKey, Self.toldKey, Self.toldNetworkKey, Self.guideKey] { defaults.removeObject(forKey: key) }
        address = nil
        user = ""
        first = .choice
        showsGuide = false
        toldAddress = nil
        movedTo = nil
        elsewhere = nil
        asksToRemove = false
        connection = nil
        forgetNames()
        raw = nil
        report = nil
        status = nil
        logIsOff = false
        chosen = nil
        refusal = nil
        rules = nil
        services = nil
        changing = nil
        changeError = nil
        panel = .day
        said = [:]
        expected = nil
        changeWork?.cancel()
        changeWork = nil
        showsWayBack = false
        state = .notConnected
    }

    // MARK: Reading

    /// Devices is on screen, or no longer.
    public func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        follow()
    }

    /// The feature was switched on or off (#1045).
    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        if !on { cancelConnecting() }
        follow()
    }

    /// Try Again: asks even with a password it refused.
    public func tryAgain() { follow(tryingAgain: true) }

    /// A network was just joined.
    func networkDidChange() { follow() }

    private func follow(tryingAgain: Bool = false) {
        guard state != .connecting else { return }
        work?.cancel()
        work = nil
        guard isSetUp, isShown, isOn else { return }
        misses = 0
        work = Task { @MainActor [weak self] in
            var tryingAgain = tryingAgain
            while !Task.isCancelled {
                guard let pause = self?.interval else { return }
                self?.dropAnEarlierDay()
                // A wrong password asked again and again locks the sign-in for
                // everyone, the server's own page included.
                if tryingAgain || self?.waitsForTryAgain == false { await self?.read() }
                tryingAgain = false
                try? await Task.sleep(nanoseconds: UInt64(pause * 1e9))
            }
        }
    }

    private var waitsForTryAgain: Bool {
        if case .failing(let error, _) = state { return [.wrongPassword, .tooManyTries, .passwordNotRead].contains(error) }
        return false
    }

    /// Yesterday's figures never stand under "today", however long the server
    /// has been away.
    private func dropAnEarlierDay() {
        if let day = report?.day, !Calendar.current.isDateInToday(day) { report = nil }
    }

    /// Over http the password is sent as it is, and another network can have
    /// someone else's machine at the same number.
    private static func staysOnItsNetwork(_ address: HomeAddress) -> Bool { !address.isEncrypted && !address.isThisMac }

    @MainActor private func mayAsk(_ address: HomeAddress) async -> Bool {
        guard Self.staysOnItsNetwork(address) else { return true }
        let network = self.network
        guard let here = await Task.detached(operation: { network() }).value else { return false }
        return here == defaults.string(forKey: Self.networkKey)
    }

    @MainActor private func read() async {
        guard let address else { return }
        let isHome = await mayAsk(address)
        guard !Task.isCancelled else { return }
        guard isHome else {
            if state != .away { state = .away }
            return
        }
        // A paired PC may still be out of reach.
        if state == .away, !isPaired { state = .reading }
        await checkAddress()
        guard !Task.isCancelled else { return }
        if connection == nil {
            // Off the main thread: macOS may stop to ask whether it may.
            let passwords = self.passwords
            let kept = await Task.detached { passwords.password(for: address.url.absoluteString) }.value
            guard !Task.isCancelled else { return }
            guard let password = kept else {
                fail(.passwordNotRead)
                return
            }
            let blocker = make(address, user, password)
            connection = (blocker, HomeReader(blocker: blocker))
        }
        guard let connection else { return }
        do {
            let status = try await connection.blocker.status()
            let keepsLog = try await connection.blocker.keepsLog()
            let report = try await connection.reader.read()
            var rules: HomeRules?
            if let control = connection.blocker as? HomeControl {
                // One whose rules can't be read still has its day to show.
                do { rules = HomeRules(try await control.rules()) } catch HomeError.unreadable {}
            }
            // Where a paired PC answers is home, also after a new router. Its
            // certificate says it's that PC, so this is no other network's.
            var here: String?
            if isPaired {
                let network = self.network
                here = await Task.detached { network() }.value
            }
            try Task.checkCancellation()
            if let here, defaults.string(forKey: Self.networkKey) != here {
                // A new router gives the same numbers to other devices.
                forgetNames()
                defaults.set(here, forKey: Self.networkKey)
            }
            misses = 0
            if rules != self.rules { self.rules = rules }
            if status != self.status { self.status = status }
            if logIsOff == keepsLog { logIsOff = !keepsLog }
            raw = report
            let shown = named(report)
            if shown != self.report { self.report = shown }
            if let expected, report.devices.contains(where: { $0.id == expected.new }) {
                if chosen == expected.old { chosen = expected.new }
                self.expected = nil
            }
            keepChosen()
            if state != .connected {
                state = .connected
                showsWayBack = false
            }
            await lookAround()
        } catch let error as HomeError {
            guard !Task.isCancelled else { return }
            misses += 1
            if error == .noAnswer, misses < 2 { return }
            if error == .noAnswer || error == .untrustedCertificate, await isElsewhere() {
                if !Task.isCancelled, state != .away { state = .away }
                return
            }
            guard !Task.isCancelled else { return }
            fail(error)
        } catch {}
    }

    private func keepChosen() {
        let devices = report?.devices ?? []
        if chosen == nil || !devices.contains(where: { $0.id == chosen }) { chosen = devices.first?.id }
    }

    // MARK: Names (#1089)

    /// The day with a name for every device that has none by hand.
    private func named(_ report: HomeReport) -> HomeReport {
        var inside: Set<String> = []
        let devices = report.devices.map { device -> HomeDevice in
            guard device.id == device.address else { return device }
            // One with a choice of its own keeps its row, where it can be undone.
            let hasChoice = device.sites.contains { site in rules?.choice(site.name, on: device.id).map { $0.who != .everyDevice } ?? false }
            if !hasChoice, isInside(device.address) { inside.insert(device.address) }
            guard device.origin == .none else { return device }
            var shown = device
            if isMine(device.address) {
                (shown.name, shown.origin) = (L("This Mac"), .thisMac)
                return shown
            }
            var facts = known[device.address] ?? HomeFacts()
            facts.kind = HomeKind.of(device.sites.map(\.name)) ?? facts.kind
            guard let name = facts.name else { return device }
            shown.name = DevicesText.name(name)
            if case .own = name { shown.origin = .itself } else { shown.origin = .guess }
            return shown
        }
        return report.with(devices).gathering(inside, as: L("Virtual machines"))
    }

    private func isMine(_ address: String) -> Bool {
        mine.contains(address) || isOwn && (address == toldAddress || address == "::1" || address.hasPrefix("127."))
    }

    /// Whether it's a virtual machine's (#1085). They ask the Mac they run on,
    /// so only when that's the server.
    private func isInside(_ address: String) -> Bool {
        guard isOwn, !isMine(address) else { return false }
        if let isOutside = known[address]?.isOutside { return !isOutside }
        // Home's devices are only ever told an IPv4 address. One that asks at
        // another, and was never seen on the home's network, is inside: a
        // machine that has gone isn't on any.
        if address.hasPrefix("fe80:") { return canSee }
        // The numbers macOS gives them, for one that has gone since.
        // Never where the home itself has such numbers.
        func isLikely(_ address: String) -> Bool {
            let parts = address.split(separator: ".")
            return parts.count == 4 && address.hasPrefix("192.168.") && (64..<80).contains(Int(parts[2]) ?? 0)
        }
        return isLikely(address) && !([toldAddress ?? ""] + mine).contains(where: isLikely)
    }

    /// Asks the devices the server has no name for: at home only, as another
    /// network has strangers' devices at the same numbers. Where home is isn't
    /// known for a server over https, which can be anywhere: none is asked.
    @MainActor private func lookAround() async {
        guard let look, let raw, let home = defaults.string(forKey: isOwn ? Self.toldNetworkKey : Self.networkKey) else { return }
        let now = Date()
        let all = raw.devices.filter { $0.id == $0.address && !isMine($0.address) && known[$0.address]?.isOutside != false }.filter { device in
            guard let last = asked[device.address] else { return true }
            return now.timeIntervalSince(last) > (known[device.address]?.own == nil ? 120 : 1800)
        }
        // As many as can be asked at once; the others next time.
        let canAnswer = all.filter { HomeLook.canAsk($0.address) }.prefix(HomeLook.most)
        let due = Array(canAnswer) + all.filter { !HomeLook.canAsk($0.address) }
        guard !due.isEmpty else { return }
        let network = self.network, lan = self.lan, addresses = due.map(\.address)
        let found = await Task.detached { network() == home ? (look(addresses), lan()) : nil }.value
        guard !Task.isCancelled, let found else { return }
        mine = found.1
        canSee = found.0.canSee
        for device in due {
            asked[device.address] = now
            var facts = found.0.facts[device.address] ?? HomeFacts()
            facts.kind = HomeKind.of(device.sites.map(\.name)) ?? facts.kind
            known[device.address] = known[device.address]?.updated(with: facts) ?? facts
        }
        if known.count > 300 {
            let here = Set(raw.devices.map(\.address))
            known = known.filter { here.contains($0.key) }
        }
        defaults.set(try? JSONEncoder().encode(known), forKey: Self.namesKey)
        let shown = named(raw)
        if shown != report { report = shown }
        keepChosen()
    }

    private func forgetNames() {
        (known, asked, mine, canSee) = ([:], [:], [], false)
        defaults.removeObject(forKey: Self.namesKey)
    }

    // MARK: Changing (#1063)

    public static let pauseLength: TimeInterval = 600

    public var canChange: Bool { state == .connected && rules != nil && changing == nil }

    /// Whether a site is refused to a device now: what was chosen here, then
    /// what the server said after a change, then the device's last lookup.
    public func isBlocked(_ site: HomeSite, on device: HomeDevice) -> Bool {
        if let choice = rules?.choice(site.name, on: device.id) { return choice.choice == .block }
        let latest = [device.id, ""].compactMap { said[$0 + "\n" + site.name] }.max { $0.at < $1.at }
        if let latest, latest.at >= site.lastAt { return latest.isBlocked }
        return site.isBlockedNow
    }

    public func choose(_ choice: HomeChoice, _ site: String, for who: HomeWho, on device: HomeDevice) {
        let canCheck = status?.answersForDevices ?? true
        change(.site(site)) { home, control in
            try await HomeEditor(blocker: control).choose(choice, site, for: who, on: device.id, at: device.address, canCheck: canCheck)
            let rules = HomeRules(try await control.rules())
            try await home.show {
                home.rules = rules
                home.said[(who == .everyDevice ? "" : device.id) + "\n" + site] = (choice == .block, Date())
            }
        }
    }

    public func setPaused(_ paused: Bool) {
        change(.pause) { home, control in
            if paused { try await control.pause(for: Self.pauseLength) } else { try await control.resume() }
            let status = try await control.status()
            try await home.show { home.status = status }
        }
    }

    public func setService(_ service: HomeService, blocked: Bool, for who: HomeWho, on device: HomeDevice) {
        let isNamed = device.id != device.address
        change(.service(service.id)) { home, control in
            let editor = HomeEditor(blocker: control)
            var who = who
            // The server keeps a device's services with its name.
            if who != .everyDevice, !isNamed {
                // A name found here isn't one the person gave: its address stands
                // for it there, and it goes on being found.
                let name = try await Self.name(device, as: device.origin == .server ? device.name : device.address, with: editor)
                who = .device(name)
                try await home.show { home.follow(device, to: name) }
            }
            try await control.setService(service.id, blocked: blocked, for: who)
            let services = try await control.services()
            try await home.show { home.services = services }
        }
    }

    /// By the name the device gives itself; by its address when the server
    /// has another device of that name.
    private static func name(_ device: HomeDevice, as name: String, with editor: HomeEditor) async throws -> String {
        do {
            try await editor.setName(name, of: device.id, at: device.address)
            return name
        } catch HomeError.refused where name != device.address {
            try await editor.setName(device.address, of: device.id, at: device.address)
            return device.address
        }
    }

    public func beginNaming(_ device: HomeDevice) {
        typedName = device.origin == .none ? "" : device.name
        panel = .naming
    }

    public func setName(of device: HomeDevice) {
        let name = typedName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        guard name != device.id else { panel = .day; return }
        change(.name) { home, control in
            try await HomeEditor(blocker: control).setName(name, of: device.id, at: device.address)
            try await home.show {
                home.follow(device, to: name)
                if home.panel == .naming { home.panel = .day }
            }
        }
    }

    /// Named, it's under another id from the next reading on.
    private func follow(_ device: HomeDevice, to name: String) {
        expected = (device.id, name)
        rules?.rename(device.id, to: name)
    }
    private var expected: (old: String, new: String)?
    private var changeWork: Task<Void, Never>?

    private func readServices() {
        guard let address, let control = connection?.blocker as? HomeControl else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                guard await self.mayAsk(address) else { throw HomeError.noAnswer }
                let services = try await control.services()
                guard self.address == address else { return }
                self.services = services
            } catch {
                guard self.address == address, self.panel == .services else { return }
                // Never "reading" for good.
                self.changeError = self.changeError ?? (error as? HomeError ?? .noAnswer)
                if self.services == nil { self.panel = .day }
            }
        }
    }

    /// Shows what a change did, unless Disconnect came first.
    @MainActor private func show(_ body: () -> Void) throws {
        try Task.checkCancellation()
        body()
    }

    public func dismissChangeError() { changeError = nil }

    private func change(_ what: Change, _ body: @escaping (HomeServerController, HomeControl) async throws -> Void) {
        guard canChange, let address, let control = connection?.blocker as? HomeControl else { return }
        changing = what
        changeError = nil
        changeWork = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                // The password goes with a change as with a reading.
                guard await self.mayAsk(address) else { throw HomeError.noAnswer }
                try await body(self, control)
            } catch {
                guard !Task.isCancelled else { return }
                let error = error as? HomeError ?? .noAnswer
                Self.log.notice("home server: a change didn't happen, \(String(describing: error), privacy: .public)")
                self.changeError = error
                // What it did get to is on the server: read, not guessed.
                if case .service = what { self.readServices() }
            }
            guard !Task.isCancelled else { return }
            self.changing = nil
            self.follow()
        }
    }

    private func fail(_ error: HomeError) {
        if case .failing(error, _) = state { return }
        // The same trouble under another name keeps its start.
        if case .failing(_, let since) = state { state = .failing(error, since: since) }
        else { state = .failing(error, since: Date()) }
        Self.log.notice("home server: \(String(describing: error), privacy: .public)")
    }

    // MARK: Pictures and tests

    /// Shows a state without a server.
    public func showForPictures(_ state: State, report: HomeReport? = nil, address: HomeAddress? = nil, refusal: Refusal? = nil,
                                rules: HomeRules? = nil, services: HomeServices? = nil, panel: Panel = .day, status: HomeStatus? = nil,
                                changeError: HomeError? = nil, first: First = .choice, setup: HomeSetup.State = .ready,
                                told: String? = nil, guide: Bool = false, movedTo: String? = nil,
                                elsewhere: String? = nil) {
        work?.cancel()
        self.first = first
        self.setup.showForPictures(setup)
        toldAddress = told
        showsGuide = guide
        self.movedTo = movedTo
        self.elsewhere = elsewhere.map { Elsewhere(address: $0, network: "") }
        asksToRemove = false
        self.rules = rules
        self.services = services
        self.panel = panel
        self.status = status
        self.changeError = changeError
        said = [:]
        self.address = address
        self.report = report
        self.refusal = refusal
        chosen = report?.devices.first?.id
        self.state = state
    }
}
