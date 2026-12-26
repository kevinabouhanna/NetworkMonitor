import Foundation

// What NetworkMonitor's browser extension (#257) and the app say to each other (#298). The
// extension talks to a native messaging host Chrome starts (NetworkMonitorBrowserHost, in the
// app's bundle), in Chrome's framing; the host passes each message on to the app over a socket
// in the app's folder, one JSON object a line, and the app's answers back. When the app isn't
// open, the host keeps the extension's changes in a file the app reads when it opens. Pure
// Foundation, for the host, the app and the tests.

/// Your own rules as the extension keeps them: sites always allowed (the toolbar menu's switch,
/// the app's Always Allow), sites blocked (the app's Block, or where a picked ad's picture came
/// from), and what Block Ad Manually hides.
public struct BridgeRules: Codable, Equatable {
    public var allow: [String]
    public var block: [String]
    public var hide: [HideRule]

    public init(allow: [String] = [], block: [String] = [], hide: [HideRule] = []) {
        self.allow = allow
        self.block = block
        self.hide = hide
    }
}

/// A rule Block Ad Manually made (#296): `site##selector`, with the site its picture came from
/// when that was blocked with it.
public struct HideRule: Codable, Hashable, Identifiable {
    public var site: String
    public var selector: String
    public var blockHost: String?
    /// When it was made, in milliseconds since 1970, as JavaScript counts.
    public var created: Double?

    public init(site: String, selector: String, blockHost: String? = nil, created: Double? = nil) {
        self.site = site
        self.selector = selector
        self.blockHost = blockHost
        self.created = created
    }

    public var id: String { "\(site)##\(selector)" }
    /// As a list would write it.
    public var text: String { id }
}

/// One change the extension made to your rules.
public struct BridgeChange: Codable, Equatable {
    public enum Op: String, Codable { case add, remove }
    public enum Kind: String, Codable { case allow, block, hide }

    public var op: Op
    public var kind: Kind
    public var site: String
    public var selector: String?
    public var blockHost: String?
    public var created: Double?

    public init(op: Op, kind: Kind, site: String, selector: String? = nil, blockHost: String? = nil,
                created: Double? = nil) {
        self.op = op
        self.kind = kind
        self.site = site
        self.selector = selector
        self.blockHost = blockHost
        self.created = created
    }
}

/// What the extension blocked in a page: the site asked for, the page's site, and which of its
/// lists blocked it (`easylist`, `easyprivacy`, or `own` for your own rules).
public struct BlockedItem: Codable, Equatable {
    public var host: String
    public var page: String?
    public var list: String
    /// In milliseconds since 1970.
    public var time: Double

    public init(host: String, page: String?, list: String, time: Double) {
        self.host = host
        self.page = page
        self.list = list
        self.time = time
    }
}

/// The browser the extension runs in, as the host finds it: its parent process.
public struct BrowserInfo: Codable, Equatable {
    /// Its bundle identifier, `com.google.Chrome`.
    public var id: String
    /// Its executable's path, which the app files what it blocked under.
    public var path: String

    public init(id: String, path: String) {
        self.id = id
        self.path = path
    }
}

/// Every message, by `type`, with the fields that type uses:
///
/// - `hello`, extension → app: `version`, the `browser` (the host adds it), its `changes` not yet
///   sent, and the first time, its `local` rules, made before it reached the app.
/// - `changes`, extension → app: `changes`.
/// - `blocked`, extension → app: `items`.
/// - `open`, extension → app: `what` (`ads`, or `app` just to open it).
/// - `sync`, app → extension: the `rules` and whether ad blocking is `paused`.
/// - `app`, host → extension: whether the app is `open`.
public struct BridgeMessage: Codable, Equatable {
    public var type: String
    public var version: String?
    public var browser: BrowserInfo?
    public var local: BridgeRules?
    public var changes: [BridgeChange]?
    public var items: [BlockedItem]?
    public var what: String?
    public var rules: BridgeRules?
    public var paused: Bool?
    public var open: Bool?

    public init(type: String, version: String? = nil, browser: BrowserInfo? = nil, local: BridgeRules? = nil,
                changes: [BridgeChange]? = nil, items: [BlockedItem]? = nil, what: String? = nil,
                rules: BridgeRules? = nil, paused: Bool? = nil, open: Bool? = nil) {
        self.type = type
        self.version = version
        self.browser = browser
        self.local = local
        self.changes = changes
        self.items = items
        self.what = what
        self.rules = rules
        self.paused = paused
        self.open = open
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }

    public static func decode(_ data: Data) -> BridgeMessage? {
        try? JSONDecoder().decode(BridgeMessage.self, from: data)
    }
}

// MARK: Framing

/// Chrome's native messaging: each message is its length, four bytes in this Mac's order, then
/// its JSON. A message to Chrome may be at most 1 MB.
public enum ChromeFraming {
    public static let maxToChrome = 1 << 20

    public static func frame(_ json: Data) -> Data {
        var length = UInt32(json.count).littleEndian
        var data = Data(bytes: &length, count: 4)
        data.append(json)
        return data
    }

    /// The whole messages at the start of `buffer`, taken out of it; a partial one stays.
    public static func messages(from buffer: inout Data) -> [Data] {
        var out: [Data] = []
        while buffer.count >= 4 {
            let bytes = [UInt8](buffer.prefix(4))
            let length = Int(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
            guard buffer.count >= 4 + length else { break }
            out.append(Data(buffer.dropFirst(4).prefix(length)))
            buffer = Data(buffer.dropFirst(4 + length))
        }
        return out
    }
}

/// Between the host and the app: one JSON object a line (JSON escapes a newline in a string).
public enum LineFraming {
    public static func frame(_ json: Data) -> Data {
        var data = json
        data.append(0x0A)
        return data
    }

    public static func messages(from buffer: inout Data) -> [Data] {
        var out: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer = Data(buffer[buffer.index(after: newline)...])
            if !line.isEmpty { out.append(line) }
        }
        return out
    }
}

// MARK: Where things are

public enum BrowserBridge {
    /// The host's name, as the extension asks Chrome for it.
    public static let hostName = "com.kevinabouhanna.networkmonitor"
    /// The extension's IDs: the Chrome Web Store's (#299), which a copy loaded from
    /// `Extension/Chrome` has too (its manifest's `key`), then the one such a copy had before the store.
    public static let extensionIDs = ["fnecfkmdgjnhklbdkilkmokbfeffndad", "eehpffelcmeeaoghjlmodcpmgpbmoile"]
    /// The extension's page in the Chrome Web Store (#299).
    public static let storePage = URL(string: "https://chromewebstore.google.com/detail/\(extensionIDs[0])")!
    /// Where it sits in the app's bundle.
    public static let hostInBundle = "Contents/Helpers/NetworkMonitorBrowserHost"
    /// Tests point the host and the app somewhere else.
    public static let socketVariable = "NM_BROWSER_BRIDGE_FOLDER"

    /// `~/Library/Application Support/NetworkMonitor`, where the app listens and keeps what the
    /// extension changed while it was closed.
    public static func folder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment[socketVariable], !override.isEmpty { return URL(fileURLWithPath: override) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NetworkMonitor", isDirectory: true)
    }

    public static func socket(in folder: URL) -> URL { folder.appendingPathComponent("browser.sock") }
    public static func pending(in folder: URL) -> URL { folder.appendingPathComponent("browser-pending.jsonl") }

    /// The host's manifest, which tells a browser where the host is and which extension may start it.
    public static func manifest(hostPath: String) -> Data {
        let manifest: [String: Any] = [
            "name": hostName,
            "description": "NetworkMonitor",
            "path": hostPath,
            "type": "stdio",
            "allowed_origins": extensionIDs.map { "chrome-extension://\($0)/" },
        ]
        return (try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys,
                                                                             .withoutEscapingSlashes])) ?? Data()
    }
}

/// A browser built on Chrome, which the extension can be added to.
public struct ChromiumBrowser: Equatable, Identifiable {
    /// Its bundle identifier.
    public let id: String
    public let name: String
    /// Where it looks for native messaging hosts, under `~/Library/Application Support`.
    public let hostsFolder: String

    public static let all: [ChromiumBrowser] = [
        ChromiumBrowser(id: "com.google.Chrome", name: "Google Chrome", hostsFolder: "Google/Chrome/NativeMessagingHosts"),
        ChromiumBrowser(id: "com.google.Chrome.canary", name: "Google Chrome Canary",
                        hostsFolder: "Google/Chrome Canary/NativeMessagingHosts"),
        ChromiumBrowser(id: "com.microsoft.edgemac", name: "Microsoft Edge", hostsFolder: "Microsoft Edge/NativeMessagingHosts"),
        ChromiumBrowser(id: "com.brave.Browser", name: "Brave", hostsFolder: "BraveSoftware/Brave-Browser/NativeMessagingHosts"),
        ChromiumBrowser(id: "company.thebrowser.Browser", name: "Arc", hostsFolder: "Arc/User Data/NativeMessagingHosts"),
        ChromiumBrowser(id: "com.vivaldi.Vivaldi", name: "Vivaldi", hostsFolder: "Vivaldi/NativeMessagingHosts"),
        ChromiumBrowser(id: "com.operasoftware.Opera", name: "Opera", hostsFolder: "com.operasoftware.Opera/NativeMessagingHosts"),
        ChromiumBrowser(id: "org.chromium.Chromium", name: "Chromium", hostsFolder: "Chromium/NativeMessagingHosts"),
    ]

    /// The browser a bundle identifier names, its helpers' included (`com.google.Chrome.helper`).
    public static func named(_ bundleID: String) -> ChromiumBrowser? {
        let id = bundleID.lowercased()
        return all.first { id == $0.id.lowercased() || id.hasPrefix($0.id.lowercased() + ".helper") }
    }
}
