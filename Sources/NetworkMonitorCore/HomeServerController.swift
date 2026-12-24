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
    }

    @Published public private(set) var state: State
    @Published public private(set) var refusal: Refusal?
    @Published public private(set) var report: HomeReport?
    @Published public private(set) var status: HomeStatus?
    /// The server writes nothing down, so there's nothing to show.
    @Published public private(set) var logIsOff = false
    /// The device whose details are beside the list.
    @Published public var chosen: String?
    /// Whether the steps to do without the server are open.
    @Published public var showsWayBack = false

    @Published public private(set) var address: HomeAddress?
    @Published public private(set) var user = ""

    static let addressKey = "homeServerAddress", userKey = "homeServerUser", networkKey = "homeServerNetwork"
    static let log = Logger(subsystem: "com.kevinabouhanna.NetworkMonitor", category: "home")

    public typealias MakeBlocker = (HomeAddress, _ user: String, _ password: String) -> HomeBlocker

    private let defaults: UserDefaults
    private let passwords: HomePasswordStore
    private let make: MakeBlocker
    private let interval: TimeInterval
    /// The network the Mac is on, by its router's identity; nil offline.
    public var network: () -> String? = { nil }
    private var connection: (blocker: HomeBlocker, reader: HomeReader)?
    private var work: Task<Void, Never>?
    /// Readings with no answer in a row. One alone is a moment's trouble, on
    /// the Mac's side as often as the server's, and not worth an alarm.
    private var misses = 0
    private var isShown = false
    private var isOn = true

    public init(defaults: UserDefaults = .standard, passwords: HomePasswordStore = HomeKeychain(), interval: TimeInterval = 10,
                make: @escaping MakeBlocker = { AdGuardHome(address: $0, user: $1, password: $2) }) {
        self.defaults = defaults
        self.passwords = passwords
        self.interval = interval
        self.make = make
        if let saved = defaults.string(forKey: Self.addressKey), case .success(let address) = HomeAddress.read(saved) {
            self.address = address
            user = defaults.string(forKey: Self.userKey) ?? ""
            state = .reading
        } else {
            state = .notConnected
        }
    }

    public var isSetUp: Bool { address != nil }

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
        work = Task { @MainActor [weak self] in
            do {
                let status = try await blocker.status()
                // Another try, or Cancel, has taken over.
                try Task.checkCancellation()
                self?.connected(to: address, user: user, password: password, blocker: blocker, status: status)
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
        work = nil
        state = .notConnected
    }

    private func connected(to address: HomeAddress, user: String, password: String, blocker: HomeBlocker, status: HomeStatus) {
        guard passwords.set(password, for: address.url.absoluteString) else {
            refusal = .keychain
            state = .notConnected
            return
        }
        defaults.set(address.url.absoluteString, forKey: Self.addressKey)
        defaults.set(user, forKey: Self.userKey)
        defaults.set(network(), forKey: Self.networkKey)
        self.address = address
        self.user = user
        self.status = status
        connection = (blocker, HomeReader(blocker: blocker))
        state = .reading
        Self.log.notice("home server: connected, version \(status.version, privacy: .public)")
        follow()
    }

    /// Forgets the server and its password. The server itself goes on as it was.
    public func disconnect() {
        work?.cancel()
        work = nil
        if let address { passwords.remove(address.url.absoluteString) }
        for key in [Self.addressKey, Self.userKey, Self.networkKey] { defaults.removeObject(forKey: key) }
        address = nil
        user = ""
        connection = nil
        report = nil
        status = nil
        logIsOff = false
        chosen = nil
        refusal = nil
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

    /// Try Again, and a network just joined.
    public func readNow() { follow() }

    private func follow() {
        guard state != .connecting else { return }
        work?.cancel()
        work = nil
        guard isSetUp, isShown, isOn else { return }
        work = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let pause = self?.interval else { return }
                await self?.read()
                // A wrong password asked again and again locks the sign-in for
                // everyone, the server's own page included.
                if self?.waitsForTryAgain != false { return }
                try? await Task.sleep(nanoseconds: UInt64(pause * 1e9))
            }
        }
    }

    private var waitsForTryAgain: Bool {
        if case .failing(let error, _) = state { return error == .wrongPassword || error == .tooManyTries }
        return false
    }

    /// Whether the password may go to that address from here. Over http it's
    /// sent as it is, and another network can have someone else's machine at
    /// the same number.
    private var mayAsk: Bool {
        guard let address else { return false }
        if address.isEncrypted || address.isThisMac { return true }
        guard let here = network() else { return false }
        return here == defaults.string(forKey: Self.networkKey)
    }

    @MainActor private func read() async {
        guard let address else { return }
        guard mayAsk else {
            if state != .away { state = .away }
            return
        }
        if connection == nil {
            guard let password = passwords.password(for: address.url.absoluteString) else {
                fail(.wrongPassword)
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
            try Task.checkCancellation()
            misses = 0
            if status != self.status { self.status = status }
            if logIsOff == keepsLog { logIsOff = !keepsLog }
            if report != self.report { self.report = report }
            if chosen == nil || !report.devices.contains(where: { $0.id == chosen }) { chosen = report.devices.first?.id }
            if state != .connected {
                state = .connected
                showsWayBack = false
            }
        } catch let error as HomeError {
            guard !Task.isCancelled else { return }
            misses += 1
            if error == .noAnswer, state == .connected, misses < 2 { return }
            fail(error)
        } catch {}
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
    public func showForPictures(_ state: State, report: HomeReport? = nil, address: HomeAddress? = nil, refusal: Refusal? = nil) {
        work?.cancel()
        self.address = address
        self.report = report
        self.refusal = refusal
        chosen = report?.devices.first?.id
        self.state = state
    }
}
