import BrowserBridge
import Darwin
import FirewallPolicy
import Foundation
import NetworkMonitorCore

/// The browser extension and the app (#298): the messages and their framing, your rules both
/// ways, the host's manifest, and the app's socket, as the host reaches it.
func runBrowserExtensionTests() {
    Check.suite("Browser extension — one set of rules with the app (#298)") {

        Check.test("Chrome's framing: a length in four bytes, then the JSON, whole messages only") {
            let one = Data(#"{"type":"hello"}"#.utf8)
            let two = Data(#"{"type":"changes"}"#.utf8)
            var buffer = ChromeFraming.frame(one) + ChromeFraming.frame(two)
            let partial = buffer.suffix(3)
            buffer = buffer.dropLast(3)
            Check.expectEqual(ChromeFraming.frame(one).prefix(4), Data([UInt8(one.count), 0, 0, 0]))
            Check.expectEqual(ChromeFraming.messages(from: &buffer), [one], "the second isn't whole yet")
            buffer.append(partial)
            Check.expectEqual(ChromeFraming.messages(from: &buffer), [two])
            Check.expectEqual(buffer, Data())
        }

        Check.test("between the host and the app: a line each") {
            var buffer = LineFraming.frame(Data("a".utf8)) + Data("b".utf8)
            Check.expectEqual(LineFraming.messages(from: &buffer), [Data("a".utf8)])
            Check.expectEqual(buffer, Data("b".utf8))
        }

        Check.test("a message leaves out what it doesn't say, and reads back the same") {
            let change = BridgeChange(op: .add, kind: .hide, site: "news.example", selector: ".promo", blockHost: "cdn.example")
            let message = BridgeMessage(type: "changes", changes: [change])
            let text = String(decoding: message.encoded(), as: UTF8.self)
            Check.expectEqual(text, #"{"changes":[{"blockHost":"cdn.example","kind":"hide","op":"add","selector":".promo","site":"news.example"}],"type":"changes"}"#)
            Check.expectEqual(BridgeMessage.decode(message.encoded()), message)
            Check.expectNil(BridgeMessage.decode(Data("not json".utf8)))
        }

        Check.test("your rules for every app go to the extension; one app's stay in the app") {
            let rules = BrowserExtensionBridge.rules(adRules: [
                AdRule(kind: .neverBlock, site: "bank.example"),
                AdRule(kind: .alwaysBlock, site: "ads.example"),
                AdRule(kind: .alwaysBlock, site: "only-safari.example", appKey: "/Applications/Safari.app"),
            ], hideRules: [HideRule(site: "news.example", selector: ".promo")])
            Check.expectEqual(rules.allow, ["bank.example"])
            Check.expectEqual(rules.block, ["ads.example"])
            Check.expectEqual(rules.hide.map(\.text), ["news.example##.promo"])
        }

        Check.test("the extension's changes become your rules, once, and come away again") {
            let suite = Check.suite("browser-extension-rules")
            let firewall = FirewallRules(defaults: UserDefaults(suiteName: suite)!)
            let allow = BridgeChange(op: .add, kind: .allow, site: "Bank.Example")
            BrowserExtensionBridge.apply(allow, to: firewall)
            BrowserExtensionBridge.apply(allow, to: firewall)
            Check.expectEqual(firewall.adRules.map { [$0.site ?? "", $0.kind == .neverBlock ? "allow" : "block"] },
                              [["bank.example", "allow"]])
            BrowserExtensionBridge.apply(BridgeChange(op: .add, kind: .block, site: "ads.example"), to: firewall)
            let hide = BridgeChange(op: .add, kind: .hide, site: "news.example", selector: ".promo", blockHost: "cdn.example")
            BrowserExtensionBridge.apply(hide, to: firewall)
            BrowserExtensionBridge.apply(hide, to: firewall)
            Check.expectEqual(firewall.hideRules, [HideRule(site: "news.example", selector: ".promo", blockHost: "cdn.example")])
            BrowserExtensionBridge.apply(BridgeChange(op: .remove, kind: .allow, site: "bank.example"), to: firewall)
            BrowserExtensionBridge.apply(BridgeChange(op: .remove, kind: .hide, site: "news.example", selector: ".promo"),
                                         to: firewall)
            Check.expectEqual(firewall.adRules.compactMap(\.site), ["ads.example"])
            Check.expectEqual(firewall.hideRules, [])
            // Kept as the rest are.
            BrowserExtensionBridge.apply(hide, to: firewall)
            let again = FirewallRules(defaults: UserDefaults(suiteName: suite)!)
            Check.expectEqual(again.hideRules.map(\.id), ["news.example##.promo"])
        }

        Check.test("Enhanced ad blocking leaves the browsers with the extension, their helpers too") {
            let policy = EnhancedBlocking(isOn: true, extensionApps: ["com.google.Chrome"])
            Check.expectEqual(policy.decide(app: "com.google.Chrome.helper", host: "news.example", port: 443, isUDP: false),
                              .leave(.browserExtension))
            Check.expectEqual(policy.decide(app: "com.google.Chrome", host: "news.example", port: 443, isUDP: true),
                              .leave(.browserExtension), "its QUIC isn't refused either")
            Check.expectEqual(policy.decide(app: "com.apple.Safari", host: "news.example", port: 443, isUDP: false), .open)
            let saved = try! JSONDecoder().decode(EnhancedBlocking.self, from: JSONEncoder().encode(policy))
            Check.expectEqual(saved.extensionApps, ["com.google.Chrome"])
        }

        Check.test("the host's manifest goes to the browsers this Mac has run, and only when it changed") {
            let support = FileManager.default.temporaryDirectory.appendingPathComponent("nm-hosts-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: support) }
            try? FileManager.default.createDirectory(at: support.appendingPathComponent("Google/Chrome"),
                                                     withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: support.appendingPathComponent("BraveSoftware/Brave-Browser"),
                                                     withIntermediateDirectories: true)
            let written = BrowserExtensionBridge.installManifests(hostPath: "/Applications/NetworkMonitor.app/Contents/Helpers/NetworkMonitorBrowserHost",
                                                                  applicationSupport: support)
            Check.expectEqual(written.map { $0.path.replacingOccurrences(of: support.path + "/", with: "") }.sorted(), [
                "BraveSoftware/Brave-Browser/NativeMessagingHosts/com.kevinabouhanna.networkmonitor.json",
                "Google/Chrome/NativeMessagingHosts/com.kevinabouhanna.networkmonitor.json",
            ])
            let manifest = try? JSONSerialization.jsonObject(with: Data(contentsOf: written[0])) as? [String: Any]
            Check.expectEqual(manifest?["type"] as? String, "stdio")
            Check.expectEqual(manifest?["allowed_origins"] as? [String], [
                "chrome-extension://fnecfkmdgjnhklbdkilkmokbfeffndad/",
                "chrome-extension://eehpffelcmeeaoghjlmodcpmgpbmoile/",
            ])
            Check.expectEqual(BrowserExtensionBridge.installManifests(hostPath: "/Applications/NetworkMonitor.app/Contents/Helpers/NetworkMonitorBrowserHost",
                                                                      applicationSupport: support), [])
        }

        Check.test("Add to… opens the store's page of the extension the app talks to") {
            Check.expectEqual(BrowserBridge.storePage.absoluteString,
                              "https://chromewebstore.google.com/detail/fnecfkmdgjnhklbdkilkmokbfeffndad")
        }

        Check.test("the app's socket: hello brings your rules, a change is kept, a browser is remembered") {
            let folder = URL(fileURLWithPath: "/tmp/nm-\(getpid())-\(Int.random(in: 0..<10_000))")
            defer { try? FileManager.default.removeItem(at: folder) }
            let defaults = Check.defaults("browser-extension-socket")
            let firewall = FirewallRules(defaults: defaults)
            firewall.add(AdRule(kind: .alwaysBlock, site: "ads.example"))
            // What the host kept while the app was closed.
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let kept = BridgeMessage(type: "changes", browser: BrowserInfo(id: "com.brave.Browser", path: "/b"),
                                     changes: [BridgeChange(op: .add, kind: .allow, site: "kept.example")])
            try? LineFraming.frame(kept.encoded()).write(to: BrowserBridge.pending(in: folder))
            var paused = false
            let bridge = BrowserExtensionBridge(firewall: firewall, defaults: defaults, folder: folder, isPaused: { paused })
            bridge.start(hostPath: nil)
            Check.expectTrue(firewall.adRules.contains { $0.site == "kept.example" && $0.kind == .neverBlock })
            Check.expectFalse(FileManager.default.fileExists(atPath: BrowserBridge.pending(in: folder).path))
            Check.expectTrue(bridge.hasExtension("com.brave.Browser"))

            let client = BridgeClient(path: BrowserBridge.socket(in: folder).path)
            Check.expectTrue(client.connected)
            client.send(BridgeMessage(type: "hello", version: "0.2.0", browser: BrowserInfo(id: "com.google.Chrome", path: "/c"),
                                      local: BridgeRules(hide: [HideRule(site: "news.example", selector: ".promo")])))
            let sync = client.next()
            Check.expectEqual(sync?.type, "sync")
            Check.expectEqual(sync?.rules?.block, ["ads.example"])
            Check.expectEqual(sync?.rules?.allow, ["kept.example"])
            Check.expectEqual(sync?.rules?.hide.map(\.text), ["news.example##.promo"], "the extension's own, made before")
            Check.expectEqual(sync?.paused, false)
            Check.expectTrue(bridge.connected.contains("com.google.Chrome"))
            Check.expectEqual(firewall.enhancedBlocking.extensionApps, ["com.brave.Browser", "com.google.Chrome"])

            // Paused in the app: every extension hears.
            paused = true
            bridge.broadcast()
            Check.expectEqual(client.next()?.paused, true)

            var reported: [BlockedItem] = []
            var opened: [String] = []
            bridge.onBlocked = { items, _ in reported += items }
            bridge.onOpen = { opened.append($0) }
            client.send(BridgeMessage(type: "blocked", items: [BlockedItem(host: "ads.example", page: "news.example",
                                                                           list: "own", time: 1)]))
            client.send(BridgeMessage(type: "open", what: "ads"))
            let end = Date().addingTimeInterval(5)
            while (reported.isEmpty || opened.isEmpty) && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            Check.expectEqual(reported.map(\.host), ["ads.example"])
            Check.expectEqual(opened, ["ads"])
            client.close()
        }
    }
}

/// The host's side of the socket, for the test.
private final class BridgeClient {
    private let fd: Int32
    private var buffer = Data()
    private(set) var connected = false

    init(path: String) {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in for (i, b) in bytes.enumerated() { raw[i] = b } }
        connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        } == 0
        var timeout = timeval(tv_sec: 0, tv_usec: 50_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    func send(_ message: BridgeMessage) {
        let line = LineFraming.frame(message.encoded())
        _ = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    }

    /// The app's next message: the main queue runs while it's waited for.
    func next(timeout: TimeInterval = 5) -> BridgeMessage? {
        let end = Date().addingTimeInterval(timeout)
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while Date() < end {
            if let line = LineFraming.messages(from: &buffer).first {
                return BridgeMessage.decode(line)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            let count = read(fd, &chunk, chunk.count)
            if count > 0 { buffer.append(chunk, count: count) }
        }
        return nil
    }

    func close() { Darwin.close(fd) }
}
