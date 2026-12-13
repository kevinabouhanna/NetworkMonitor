import BrowserBridge
import Combine
import Darwin
import FirewallPolicy
import Foundation
import os

/// NetworkMonitor's browser extension (#257), from the app's side (#298): one set of rules for
/// both. The app listens on a socket in its folder, where the native messaging host each browser
/// starts for the extension reaches it. The extension is sent your rules (Always Allow, Block,
/// and what Block Ad Manually hid) and whether ad blocking is paused, again whenever they
/// change; it sends what it changed, and what it blocked for the Ads window. What it changed
/// while the app was closed waits in a file, read here at launch. The browsers it has said
/// hello from are kept, for Settings, and while one is connected Enhanced ad blocking leaves it
/// alone: the extension stays connected as long as its browser runs.
public final class BrowserExtensionBridge: ObservableObject {
    /// When each browser's extension was last connected, by the browser's bundle identifier.
    @Published public private(set) var seen: [String: Date]
    /// Browsers whose extension is connected now.
    @Published public private(set) var connected: Set<String> = []

    public static let seenKey = "browserExtensionSeen"
    /// How long Settings says a browser has the extension after it was last connected.
    public static let remembered: TimeInterval = 30 * 86_400
    /// How long Enhanced ad blocking still leaves a browser alone after its extension let go: an
    /// app or browser restarting doesn't change what it does, and an extension taken away
    /// gives the browser back to it within the hour.
    public static let grace: TimeInterval = 3_600

    /// What the extension blocked, and in which browser, for the log and the counts.
    public var onBlocked: (([BlockedItem], BrowserInfo?) -> Void)?
    /// The extension asked for the Ads window (`ads`) or just the app (`app`).
    public var onOpen: ((String) -> Void)?

    static let log = Logger(subsystem: "com.kevinabouhanna.NetworkMonitor", category: "browser-extension")

    private let firewall: FirewallRules
    private let defaults: UserDefaults
    private let folder: URL
    private let isPaused: () -> Bool
    private var listener: Int32 = -1
    /// Open connections from hosts, and the browser each said hello from. Main queue only.
    private var connections: [Int32: BrowserInfo?] = [:]
    private var subscriptions: Set<AnyCancellable> = []

    public init(firewall: FirewallRules, defaults: UserDefaults = .standard, folder: URL = BrowserBridge.folder(),
                isPaused: @escaping () -> Bool) {
        self.firewall = firewall
        self.defaults = defaults
        self.folder = folder
        self.isPaused = isPaused
        seen = (defaults.dictionary(forKey: Self.seenKey) as? [String: Date]) ?? [:]
    }

    deinit {
        if listener >= 0 { close(listener) }
    }

    /// Reads what waited, puts the host's manifest where each browser looks, and listens.
    public func start(hostPath: String? = BrowserExtensionBridge.hostInThisBundle) {
        readPending()
        if let hostPath { Self.installManifests(hostPath: hostPath) }
        listen()
        firewall.$adRules.map { _ in () }
            .merge(with: firewall.$hideRules.map { _ in () }, firewall.$listsPausedUntil.map { _ in () },
                   firewall.$listsPausedNetworks.map { _ in () })
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] in self?.broadcast() }
            .store(in: &subscriptions)
        updateEnhanced()
    }

    /// Every connected extension is sent the rules and the pause again: also after the network
    /// changes, as ad blocking may be off on the new one.
    public func broadcast() {
        let message = sync()
        for fd in connections.keys { send(message, to: fd) }
    }

    /// Browsers with the extension, as Settings says: connected now, or in the last month.
    public func hasExtension(_ browser: String, now: Date = Date()) -> Bool {
        connected.contains(browser) || seen[browser].map { now.timeIntervalSince($0) < Self.remembered } == true
    }

    /// Browsers the extension blocks in now, which Enhanced ad blocking leaves alone.
    public func blocksIn(now: Date = Date()) -> Set<String> {
        connected.union(seen.filter { now.timeIntervalSince($0.value) < Self.grace }.keys)
    }

    // MARK: Rules, both ways

    /// Your rules as the extension keeps them: every app's Always Allow and Block, by site, and
    /// what Block Ad Manually hid.
    public static func rules(adRules: [AdRule], hideRules: [HideRule]) -> BridgeRules {
        let everyApp = adRules.filter { $0.appKey == nil }
        return BridgeRules(allow: everyApp.filter { $0.kind == .neverBlock }.compactMap(\.site),
                           block: everyApp.filter { $0.kind == .alwaysBlock }.compactMap(\.site),
                           hide: hideRules)
    }

    /// A change the extension made, as your rules here: the toolbar menu's switch is Always Allow,
    /// a picked ad's picture is Block, and what was picked is a rule of its own.
    public static func apply(_ change: BridgeChange, to firewall: FirewallRules) {
        switch change.kind {
        case .allow, .block:
            guard let site = SiteName.normalized(change.site) else { return }
            let kind: AdRule.Kind = change.kind == .allow ? .neverBlock : .alwaysBlock
            switch change.op {
            case .add:
                firewall.add(AdRule(kind: kind, site: site))
            case .remove:
                if let rule = firewall.adRules.first(where: { $0.kind == kind && $0.site == site && $0.appKey == nil }) {
                    firewall.remove(rule)
                }
            }
        case .hide:
            guard let selector = change.selector else { return }
            let rule = HideRule(site: change.site, selector: selector, blockHost: change.blockHost, created: change.created)
            switch change.op {
            case .add: firewall.add(rule)
            case .remove: firewall.remove(rule)
            }
        }
    }

    private func sync() -> BridgeMessage {
        BridgeMessage(type: "sync", rules: Self.rules(adRules: firewall.adRules, hideRules: firewall.hideRules),
                      paused: isPaused())
    }

    private func handle(_ message: BridgeMessage, from fd: Int32) {
        switch message.type {
        case "hello":
            // What its host kept just before the app could take it.
            readPending()
            if let browser = message.browser {
                connections[fd] = browser
                sawExtension(in: browser.id)
            }
            // Rules made before it reached the app join yours.
            if let local = message.local {
                for site in local.allow { Self.apply(BridgeChange(op: .add, kind: .allow, site: site), to: firewall) }
                for site in local.block { Self.apply(BridgeChange(op: .add, kind: .block, site: site), to: firewall) }
                for rule in local.hide { firewall.add(rule) }
            }
            for change in message.changes ?? [] { Self.apply(change, to: firewall) }
            send(sync(), to: fd)
        case "changes":
            for change in message.changes ?? [] { Self.apply(change, to: firewall) }
        case "blocked":
            onBlocked?(message.items ?? [], connections[fd] ?? nil)
        case "open":
            onOpen?(message.what ?? "app")
        default:
            break
        }
    }

    private func sawExtension(in browser: String, now: Date = Date()) {
        seen[browser] = now
        defaults.set(seen, forKey: Self.seenKey)
        connected = Set(connections.values.compactMap { $0?.id })
        updateEnhanced()
    }

    /// Enhanced ad blocking leaves the browsers the extension blocks in alone; looked at again
    /// once a browser that let go is past its grace.
    private func updateEnhanced(now: Date = Date()) {
        let apps = blocksIn(now: now)
        if firewall.enhancedBlocking.extensionApps != apps { firewall.enhancedBlocking.extensionApps = apps }
        if let next = seen.values.filter({ now.timeIntervalSince($0) < Self.grace }).min() {
            DispatchQueue.main.asyncAfter(deadline: .now() + next.addingTimeInterval(Self.grace + 1).timeIntervalSince(now)) {
                [weak self] in self?.updateEnhanced()
            }
        }
    }

    /// What the extension changed while the app was closed, kept by its host.
    private func readPending() {
        let url = BrowserBridge.pending(in: folder)
        guard let data = try? Data(contentsOf: url) else { return }
        try? FileManager.default.removeItem(at: url)
        var buffer = data
        buffer.append(0x0A)
        for line in LineFraming.messages(from: &buffer) {
            guard let message = BridgeMessage.decode(line) else { continue }
            if let browser = message.browser { sawExtension(in: browser.id) }
            for change in message.changes ?? [] { Self.apply(change, to: firewall) }
        }
    }

    // MARK: The host's manifest

    /// The host in this copy of the app, when it's a bundle that has one.
    public static var hostInThisBundle: String? {
        let path = Bundle.main.bundleURL.appendingPathComponent(BrowserBridge.hostInBundle).path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// Writes the host's manifest into each browser's folder for them, for the browsers this Mac
    /// has run (their folder is there), when it isn't already what it should be. Returns the
    /// manifests written.
    @discardableResult
    public static func installManifests(hostPath: String,
                                        applicationSupport: URL = FileManager.default.urls(
                                            for: .applicationSupportDirectory, in: .userDomainMask)[0]) -> [URL] {
        let manifest = BrowserBridge.manifest(hostPath: hostPath)
        var written: [URL] = []
        for browser in ChromiumBrowser.all {
            let hosts = applicationSupport.appendingPathComponent(browser.hostsFolder, isDirectory: true)
            guard FileManager.default.fileExists(atPath: hosts.deletingLastPathComponent().path) else { continue }
            let file = hosts.appendingPathComponent(BrowserBridge.hostName + ".json")
            guard (try? Data(contentsOf: file)) != manifest else { continue }
            do {
                try FileManager.default.createDirectory(at: hosts, withIntermediateDirectories: true)
                try manifest.write(to: file, options: .atomic)
                written.append(file)
            } catch {
                log.error("host manifest for \(browser.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return written
    }

    // MARK: The socket

    private func listen() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = BrowserBridge.socket(in: folder).path
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            Self.log.error("socket path too long: \(path, privacy: .public)")
            close(fd)
            return
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            for (index, byte) in bytes.enumerated() { raw[index] = byte }
        }
        unlink(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, Darwin.listen(fd, 8) == 0 else {
            Self.log.error("can't listen at \(path, privacy: .public): \(errno)")
            close(fd)
            return
        }
        // Only you can reach it.
        chmod(path, 0o600)
        listener = fd
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(fd, nil, nil)
                guard client >= 0 else { if errno == EINTR { continue } else { return } }
                var on: Int32 = 1
                setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                DispatchQueue.main.async { self?.connections[client] = .some(nil) }
                Thread.detachNewThread { self?.read(client) }
            }
        }
    }

    private func read(_ fd: Int32) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = Darwin.read(fd, &chunk, chunk.count)
            guard count > 0 else { break }
            buffer.append(chunk, count: count)
            for line in LineFraming.messages(from: &buffer) {
                guard let message = BridgeMessage.decode(line) else { continue }
                DispatchQueue.main.async { [weak self] in self?.handle(message, from: fd) }
            }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            close(fd)
            let browser = self.connections.removeValue(forKey: fd) ?? nil
            self.connected = Set(self.connections.values.compactMap { $0?.id })
            // Last seen now: Enhanced ad blocking takes it back after the grace.
            if let browser { self.sawExtension(in: browser.id) }
        }
    }

    private func send(_ message: BridgeMessage, to fd: Int32) {
        let line = LineFraming.frame(message.encoded())
        line.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = write(fd, bytes.baseAddress! + offset, bytes.count - offset)
                if count <= 0 { return }
                offset += count
            }
        }
    }
}
