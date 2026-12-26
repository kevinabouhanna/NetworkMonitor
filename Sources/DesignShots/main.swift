import AppKit
import ScreenCaptureKit
import FirewallPolicy
import HomeServer
import NetworkMonitorCore
import ServerDirectory
import SwiftUI

// Pictures of every window the design work compares (#437), drawn from a
// made-up dataset rather than anyone's real connections, sites or rules.
//
// Each window is built in this process, as `AccessibilityTests` builds them,
// with its own history database, its own settings and a content filter that
// says it's on without asking macOS. Nothing is read from or written to the
// installed app's data, and the screen isn't used: windows are drawn out of
// sight and saved at 2x.
//
//   make design-shots OUT=docs/design-overhaul/before
//
// Arguments: `--out <dir>` (required), `--only <name,...>`, `--owners <ip,...>`
// to print who owns addresses (for choosing the dataset's).

let arguments = CommandLine.arguments
func argument(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    return arguments[index + 1]
}

OutOfSight.startApp()

// `--dock-icons <dir>`: the Dock icon that is the speeds (#523), in light and
// in dark, one strip each, on a stand-in for the Dock. Drawn as the Dock gets
// it, one 256 px picture, and shrunk to the Dock's sizes as the Dock does.
// Drawn offscreen, so it needs neither the screen nor the bundle.
if let dockDirectory = argument("--dock-icons") {
    let readouts = [
        SpeedReadout(down: MenuBarTitle.downLine(12_340_000), up: MenuBarTitle.upLine(345_000), tints: .live),
        SpeedReadout(down: MenuBarTitle.downLine(0), up: MenuBarTitle.upLine(0), tints: .live),
        SpeedReadout(down: "↓ \(ByteFormat.menuBarSpeed(948_200_000, unit: .bits))",
                     up: "↑ \(ByteFormat.menuBarSpeed(41_070_000, unit: .bits))", tints: MenuBarTints.testChoices[0]),
        SpeedReadout(down: MenuBarTitle.downLine(2_100), up: MenuBarTitle.upLine(870), tints: .blockingEverything),
    ]
    // What the Dock icon shows when it isn't Live speed (#938, #956).
    let figures: [DockFigure] = [
        .amount(figure: "1.8", caption: "GB · Today", tint: .data, dimmed: false, onHotspot: false),
        .amount(figure: "412", caption: "MB · Hotspot", tint: .data, dimmed: false, onHotspot: true),
        .amount(figure: "1,023.9", caption: "MB · Dec", tint: .data, dimmed: false, onHotspot: false),
        .adBlocking(.on), .adBlocking(.paused), .adBlocking(.off),
        .network(word: "Wi-Fi", symbol: "wifi", onHotspot: false),
        .network(word: "Hotspot", symbol: "personalhotspot", onHotspot: true),
    ]
    let tiles: [(SpeedReadout?, DockFigure?)] = readouts.map { ($0, nil) } + figures.map { (nil, $0) }
    let sides: [CGFloat] = [32, 48, 58, 64, 96, 128]
    let gap: CGFloat = 16
    let width = (sides.reduce(0, +) + gap * CGFloat(sides.count)) * CGFloat(tiles.count) + gap
    let height = sides.max()! + 2 * gap
    try? FileManager.default.createDirectory(atPath: dockDirectory, withIntermediateDirectories: true)
    for dark in [false, true] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: Int(height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: dark ? 0.2 : 0.86, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.current?.imageInterpolation = .high
        var x = gap
        for (readout, figure) in tiles {
            let tile = DockSpeedView.image(readout, figure: figure, side: 128, dark: dark)
            for side in sides {
                tile.draw(in: NSRect(x: x, y: gap, width: side, height: side))
                x += side + gap
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let file = URL(fileURLWithPath: dockDirectory).appendingPathComponent("dock-\(dark ? "dark" : "light").png")
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        print(file.path)
    }
    exit(0)
}
guard arguments.contains("--keyboard") || CGPreflightScreenCaptureAccess() else {
    FileHandle.standardError.write("needs Screen Recording for the terminal it runs in\n".data(using: .utf8)!)
    exit(1)
}

if let owners = argument("--owners") {
    let directory = ServerDirectory.bundled() ?? (try? ServerDirectory(directory: GeoDataUpdater.downloadedDirectory))
    for address in owners.split(separator: ",").map(String.init) {
        let info = directory?.lookup(address)
        print(address, info?.country ?? "-", info?.owner?.company.name ?? "-", "|", info?.owner?.registeredName ?? "-")
    }
    exit(0)
}

guard let outPath = argument("--out") else {
    FileHandle.standardError.write("usage: DesignShots --out <dir> [--only name,...]\n".data(using: .utf8)!)
    exit(2)
}
let out = URL(fileURLWithPath: outPath)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let only = argument("--only").map { Set($0.split(separator: ",").map(String.init)) }

// MARK: The dataset

/// Settings of its own: this bundle's domain, never the app's.
/// A made-up home's day, for Devices.
func homeDay() -> HomeReport {
    var day = HomeDay(containing: Date())
    let start = Int(day.start.timeIntervalSince1970)
    let homes: [(String, Int, Int, [String], [String])] = [
        ("Living room TV", 420, 3, ["video.example", "images.example"], ["ads.tv.example", "metrics.tv.example"]),
        ("Mia's iPhone", 510, 6, ["chat.example", "news.example", "maps.example"], ["tracker.example"]),
        ("PlayStation", 160, 9, ["games.example"], ["telemetry.example"]),
        ("Tablet", 230, 8, ["books.example", "video.example"], ["ads.example"]),
        ("", 40, 40, ["time.example"], []),
    ]
    for (index, home) in homes.enumerated() {
        let (name, count, every, open, blocked) = home
        day.add((0..<count).map { n in
            let isBlocked = !blocked.isEmpty && n % every == 0
            let sites = isBlocked ? blocked : open
            return HomeLookup(time: LogTime(seconds: start + 25_200 + (n * 137) % 50_400), device: "192.168.1.\(30 + index)", name: name,
                              site: sites[n % sites.count], outcome: isBlocked ? .blocked : .opened)
        }, named: [:])
    }
    return day.report
}

/// What was chosen for that home (#1063).
var homeRules: HomeRules {
    var rules = HomeRules()
    rules.set(.block, "images.example", for: .device("192.168.1.30"))
    rules.set(.allow, "metrics.tv.example", for: .everyDevice)
    return rules
}
let homeServices = HomeServices(all: ["Discord", "Netflix", "Roblox", "TikTok", "YouTube"].map { HomeService(id: $0, name: $0) },
                                everywhere: ["TikTok"], own: ["192.168.1.30": ["TikTok", "Roblox"]])

guard Bundle.main.bundleIdentifier == "com.networkmonitor.designshots" else {
    FileHandle.standardError.write("run it from build/DesignShots.app (make design-shots)\n".data(using: .utf8)!)
    exit(2)
}
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("design-shots-\(UUID().uuidString)")
try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: scratch) }

func app(_ name: String, _ path: String) -> AppIdentity {
    AppIdentity(key: path, displayName: name, bundlePath: FileManager.default.fileExists(atPath: path) ? path : nil,
                isSystem: false)
}

/// Who each app talks to: an address, the name it used, and a share of its bytes.
struct Server { let address: String; let name: String; let share: Double }
struct Talker { let app: AppIdentity; let megabytesPerHour: Double; let servers: [Server] }

let safari = app("Safari", "/Applications/Safari.app")
let chrome = app("Google Chrome", "/Applications/Google Chrome.app")
let slack = app("Slack", "/Applications/Slack.app")
let spotify = app("Spotify", "/Applications/Spotify.app")
let teams = app("Microsoft Teams", "/Applications/Microsoft Teams.app")
let mail = app("Mail", "/System/Applications/Mail.app")
/// A long name, to see how rows and headers hold it.
let longApp = app("Northwind Field Operations Companion", "/Applications/Northwind Field Operations Companion.app")

let talkers: [Talker] = [
    Talker(app: safari, megabytesPerHour: 46, servers: [
        Server(address: "17.253.144.10", name: "www.apple.com", share: 0.25),
        Server(address: "151.101.1.140", name: "www.theguardian.com", share: 0.3),
        Server(address: "104.16.132.229", name: "news.ycombinator.com", share: 0.15),
        Server(address: "142.250.181.238", name: "www.google.com", share: 0.2),
        Server(address: "157.240.22.35", name: "www.instagram.com", share: 0.1),
    ]),
    Talker(app: chrome, megabytesPerHour: 120, servers: [
        Server(address: "142.250.181.238", name: "www.youtube.com", share: 0.7),
        Server(address: "52.94.236.248", name: "www.amazon.com", share: 0.2),
        Server(address: "104.16.132.229", name: "github.com", share: 0.1),
    ]),
    Talker(app: slack, megabytesPerHour: 9, servers: [
        Server(address: "3.120.0.10", name: "app.slack.com", share: 1),
    ]),
    Talker(app: spotify, megabytesPerHour: 38, servers: [
        Server(address: "35.186.224.25", name: "audio-ak.spotifycdn.com", share: 0.8),
        Server(address: "23.32.0.1", name: "i.scdn.co", share: 0.2),
    ]),
    Talker(app: teams, megabytesPerHour: 22, servers: [
        Server(address: "52.112.0.1", name: "teams.microsoft.com", share: 1),
    ]),
    Talker(app: mail, megabytesPerHour: 3, servers: [
        Server(address: "17.42.251.41", name: "imap.mail.me.com", share: 1),
    ]),
    Talker(app: longApp, megabytesPerHour: 5, servers: [
        Server(address: "193.0.6.139", name: "sync.northwind-field-operations.example", share: 1),
    ]),
]

/// Usage History's rows that open (#593): commands run from Terminal, under
/// it, and macOS's own daemons, under System. Only in Usage History: they
/// reach no server in the dataset.
let terminalPath = "/System/Applications/Utilities/Terminal.app"
let terminalParent = ParentApp(key: terminalPath, displayName: "Terminal", bundlePath: terminalPath)
let parts: [(app: AppIdentity, megabytesPerHour: Double)] = [
    (AppIdentity(key: "/usr/bin/git", displayName: "git", bundlePath: nil, isSystem: false, parent: terminalParent), 7),
    (AppIdentity(key: "/usr/bin/curl", displayName: "curl", bundlePath: nil, isSystem: false, parent: terminalParent), 3),
    (AppIdentity(key: "/usr/libexec/nsurlsessiond", displayName: "nsurlsessiond", bundlePath: nil, isSystem: true), 4),
    (AppIdentity(key: "/usr/sbin/mDNSResponder", displayName: "mDNSResponder", bundlePath: nil, isSystem: true), 1.5),
    (AppIdentity(key: "/usr/libexec/softwareupdated", displayName: "softwareupdated", bundlePath: nil, isSystem: true), 1),
]

/// What the lists stopped, by app.
let listed: [(app: AppIdentity, name: String, list: String, perHour: Int)] = [
    (chrome, "pagead2.googlesyndication.com", "ads", 40),
    (chrome, "securepubads.g.doubleclick.net", "ads", 26),
    (safari, "connect.facebook.net", "ads", 12),
    (safari, "static.criteo.net", "ads", 9),
    (chrome, "bat.bing.com", "ads", 7),
    (spotify, "spclient.wg.spotify.com", "ads", 5),
    (safari, "analytics.tiktok.com", "ads", 4),
    (chrome, "login-verify-account.example", "malware", 1),
]

var calendar = Calendar.current
let now = Date()
let today = calendar.startOfDay(for: now)

/// The hour now reads as late afternoon, so today's chart has a working
/// day in it whenever this runs.
let shift = 17 - calendar.component(.hour, from: now)

/// Busier in the working day, quiet at night, the same every run.
func activity(_ hourOfDay: Int, _ day: Int) -> Double {
    let hour = ((hourOfDay + shift) % 24 + 24) % 24
    let curve: [Double] = [0.05, 0.03, 0.02, 0.02, 0.02, 0.04, 0.1, 0.3, 0.6, 0.9, 1, 0.95,
                           0.8, 0.9, 1, 0.95, 0.85, 0.7, 0.6, 0.65, 0.7, 0.55, 0.3, 0.1]
    let weekday = [1.0, 0.9, 1.1, 0.8, 1.0, 0.5, 0.4][(day % 7 + 7) % 7]
    return curve[hour] * weekday
}

/// What other devices opened to this Mac (#955): a phone playing to it, a
/// Mac watching its screen, and one from the internet.
func cameIn(_ level: Double) -> [SampleSummary.Incoming] {
    let control = AppIdentity(key: "/System/Library/CoreServices/ControlCenter.app", displayName: "Control Center",
                              bundlePath: "/System/Library/CoreServices/ControlCenter.app", isSystem: true)
    let sharing = AppIdentity(key: "/System/Library/CoreServices/RemoteManagement/screensharingd", displayName: "screensharingd",
                              bundlePath: nil, isSystem: true)
    func item(_ app: AppIdentity, _ address: String, _ port: Int, _ place: IncomingPlace, _ down: Double, _ up: Double)
        -> SampleSummary.Incoming {
        SampleSummary.Incoming(identity: app, address: address, port: port, place: place,
                               bytes: ByteCounts(bytesIn: Int64(down * level * 1_000_000), bytesOut: Int64(up * level * 1_000_000)))
    }
    return [item(control, "192.168.1.31", 7000, .ownNetwork, 28, 0.4),
            item(sharing, "192.168.1.40", 5900, .ownNetwork, 0.3, 9),
            item(chrome, "81.2.69.142", 8080, .internet, 0.2, 2)]
}

enum Scenario { case full, empty }

/// What the lists stopped today, for the counter Settings shows.
var blockedToday = 0

func makeHistory(_ scenario: Scenario, at url: URL) -> UsageHistory {
    let history = UsageHistory(databaseURL: url, calendar: calendar)
    guard scenario == .full else { return history }
    let home = NetworkFingerprint(id: "design-home", kind: .wifi, gatewayMAC: "design-home",
                                  defaultLabel: "Home Wi-Fi", isExpensive: false, isConstrained: false)
    let phone = NetworkFingerprint(id: "design-phone", kind: .hotspot, gatewayMAC: "design-phone",
                                   defaultLabel: "iPhone", isExpensive: true, isConstrained: false)
    for day in (0..<14).reversed() {
        guard let start = calendar.date(byAdding: .day, value: -day, to: today) else { continue }
        // One afternoon a week on the phone's hotspot.
        let onHotspot = day % 7 == 3
        for hour in 0..<24 {
            guard let at = calendar.date(byAdding: .hour, value: hour, to: start)?.addingTimeInterval(600),
                  at < now else { continue }
            let network = onHotspot && (13...16).contains(hour) ? phone : home
            history.join(network, label: network.defaultLabel, switched: false, now: at)
            let level = activity(hour, day)
            var entries: [(identity: AppIdentity, bytesIn: Int64, bytesOut: Int64)] = []
            var servers: [String: [String: ByteCounts]] = [:]
            var sightings: [UsageHistory.NameSighting] = []
            for talker in talkers {
                let bytes = talker.megabytesPerHour * level * 1_000_000
                let down = Int64(bytes * 0.92), up = Int64(bytes * 0.08)
                guard down > 0 else { continue }
                entries.append((talker.app, down, up))
                for server in talker.servers {
                    servers[talker.app.key, default: [:]][server.address] =
                        ByteCounts(bytesIn: Int64(Double(down) * server.share), bytesOut: Int64(Double(up) * server.share))
                    sightings.append(UsageHistory.NameSighting(identity: talker.app, address: server.address,
                                                               name: server.name, blocked: false))
                }
            }
            for part in parts {
                let bytes = part.megabytesPerHour * level * 1_000_000
                if bytes >= 1 { entries.append((part.app, Int64(bytes * 0.9), Int64(bytes * 0.1))) }
            }
            let total = entries.reduce(Int64(0)) { $0 + $1.bytesIn + $1.bytesOut }
            history.recordInterface(bytesIn: Int64(Double(total) * 0.95), bytesOut: Int64(Double(total) * 0.08), now: at)
            history.recordApps(entries, servers: servers, now: at)
            history.recordServerNames(sightings, now: at)
            if day == 0 { history.recordIncoming(cameIn(level), now: at) }
            var blocks: [(identity: AppIdentity, name: String, list: String)] = []
            for item in listed {
                let count = Int((Double(item.perHour) * level).rounded())
                blocks += Array(repeating: (item.app, item.name, item.list), count: count)
            }
            history.recordListBlocks(blocks, now: at)
            if day == 0 { blockedToday += blocks.count }
            // Meta, blocked by a rule below.
            let metaTries = Int((6 * level).rounded())
            history.recordBlocked(Array(repeating: (safari, "157.240.22.36"), count: metaTries), now: at)
        }
    }
    history.flush(now: now)
    return history
}

// MARK: The windows

/// Windows drawn as the one in front: blue selection, coloured window
/// buttons. Out of sight, none of them is ever really key, and this process
/// never takes the focus from whatever is in front.
extension NSWindow {
    @objc var designShotsIsKey: Bool { true }
}
if let original = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isKeyWindow)),
   let replacement = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.designShotsIsKey)) {
    method_exchangeImplementations(original, replacement)
}
if let original = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.isMainWindow)),
   let replacement = class_getInstanceMethod(NSWindow.self, #selector(getter: NSWindow.designShotsIsKey)) {
    method_setImplementation(original, method_getImplementation(replacement))
}
extension NSApplication {
    @objc var designShotsIsActive: Bool { true }
}
if let original = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)),
   let replacement = class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.designShotsIsActive)) {
    method_setImplementation(original, method_getImplementation(replacement))
}

struct World {
    let model: MonitorViewModel
    let store: UsageStore
    let connections: ConnectionsViewModel
    let historyModel: HistoryViewModel
    let ads: AdsViewModel
}

func makeWorld(_ scenario: Scenario, filter: FilterController.State) -> World {
    // Each world starts from no settings at all.
    if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
    let dir = scratch.appendingPathComponent("\(scenario)-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let defaults = UserDefaults.standard
    let history = makeHistory(scenario, at: dir.appendingPathComponent("history.sqlite"))
    let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"), calendar: calendar, history: history)
    let metering = MeteringController(store: store,
                                      journal: SuppressionJournal(url: dir.appendingPathComponent("journal.json")),
                                      suppressors: [], defaults: defaults)
    let model = MonitorViewModel(store: store, metering: metering, features: FeatureSwitches(defaults: defaults))
    model.filter.showForPictures(filter)
    // The pictures' Wi-Fi networks have no names: the notice that says so
    // (#868) is taken on its own, as notice-history-wifi.
    defaults.set(true, forKey: HistoryViewModel.wifiNoticeClosedKey)
    if scenario == .full {
        // Stopping updates on hotspots is on, as for most people who set it up.
        metering.isEnabled = true
        // Today's apps, for the popover's list.
        // One more hour's worth, so the store's own hour doesn't stand out
        // in History's chart.
        let level = activity(calendar.component(.hour, from: now), 0)
        let entries = talkers.map { talker -> (identity: AppIdentity, bytesIn: Int64, bytesOut: Int64) in
            let bytes = talker.megabytesPerHour * level * 1_000_000
            return (talker.app, Int64(bytes * 0.92), Int64(bytes * 0.08))
        }
        store.recordApps(entries, now: now)
        let total = entries.reduce(Int64(0)) { $0 + $1.bytesIn + $1.bytesOut }
        store.recordInterface(bytesIn: Int64(Double(total) * 0.92), bytesOut: Int64(Double(total) * 0.08), now: now)
    }
    let connections = ConnectionsViewModel(monitor: model, defaults: defaults)

    if scenario == .full, filter == .on {
        model.listBlocks.seed(blockedToday)
        connections.setLists(Set(BlocklistTopic.allCases))
        model.firewall.add(FirewallRule(subject: .company, key: "Meta", title: "Meta", action: .block))
        model.firewall.add(FirewallRule(subject: .app, key: spotify.key, title: "Spotify", action: .blockOnHotspots))
        model.firewall.add(FirewallRule(subject: .company, key: "Apple", title: "Apple", action: .allow))
        model.firewall.add(AdRule(kind: .neverBlock, site: "theguardian.com"))
        model.firewall.add(AdRule(kind: .alwaysBlock, site: "tracker.example"))
        var log: [(time: Date, appKey: String?, appName: String, bundlePath: String?, address: String,
                   port: Int, name: String?, blockedBy: String?, lists: [String])] = []
        for (index, item) in listed.enumerated() {
            log.append((now.addingTimeInterval(Double(-90 * (listed.count - index))), item.app.key,
                        item.app.displayName, item.app.bundlePath, "203.0.113.\(index + 10)", 443,
                        item.name, item.list, [item.list]))
        }
        log.append((now.addingTimeInterval(-30), safari.key, "Safari", safari.bundlePath, "151.101.1.140", 443,
                    "www.theguardian.com", nil, []))
        model.adsLog.append(log)
    }
    model.glance.refresh()
    return World(model: model, store: store, connections: connections, historyModel: HistoryViewModel(monitor: model, calendar: calendar),
                 ads: AdsViewModel(monitor: model, calendar: calendar))
}

/// The whole window, title bar and toolbar included, at 2x, as the window
/// server composites it: drawing the views alone leaves the toolbar's glass
/// blank.
@available(macOS 14.0, *)
func save(_ window: NSWindow, _ name: String, appearance: NSAppearance.Name) {
    var image: CGImage?
    var failure: Error?
    var done = false
    let windowID = CGWindowID(window.windowNumber)
    Task {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let target = content.windows.first(where: { $0.windowID == windowID }) else {
                throw NSError(domain: "DesignShots", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "window \(windowID) isn't shareable"])
            }
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let config = SCStreamConfiguration()
            config.width = Int(target.frame.width * 2)
            config.height = Int(target.frame.height * 2)
            config.ignoreShadowsSingleWindow = true
            config.showsCursor = false
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch { failure = error }
        done = true
    }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    guard let image else {
        FileHandle.standardError.write("\(name): \(failure?.localizedDescription ?? "no image")\n".data(using: .utf8)!)
        return
    }
    let rep = NSBitmapImageRep(cgImage: image)
    rep.size = window.frame.size
    let suffix = appearance == .darkAqua ? "dark" : "light"
    let url = out.appendingPathComponent("\(name)-\(suffix).png")
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
    print("\(url.path)  \(Int(window.frame.width))×\(Int(window.frame.height)) pt")
}

func show(_ window: NSWindow, appearance: NSAppearance.Name, settle: TimeInterval = 1.2) {
    window.appearance = NSAppearance(named: appearance)
    // Clicks go through it to whatever is underneath (#553).
    window.ignoresMouseEvents = true
    // Out of sight but for its top-left corner's single point, which is
    // rounded off and so transparent, just inside the sharpest screen's
    // bottom-right corner: a window wholly off every screen is drawn at 1x.
    if let screen = NSScreen.screens.max(by: { $0.backingScaleFactor < $1.backingScaleFactor }) {
        window.setFrameOrigin(NSPoint(x: screen.frame.maxX - 1, y: screen.frame.minY - window.frame.height + 1))
    }
    window.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(settle))
}

/// So many gigabytes used of 10 (#1012).
func limitUsage(_ gigabytes: Double) -> DataLimitUsage {
    let limit = DataLimit(gigabytes: 10)
    return DataLimitUsage(limit: limit, used: Int64(gigabytes * DataLimit.bytesPerGigabyte), period: limit.period(containing: Date()))
}

func wanted(_ name: String) -> Bool { only.map { $0.contains(name) } ?? true }

/// Today, by apps, companies and sites: what the popover shows until someone
/// changes it, whatever the last run left remembered (#449).
func resetPopoverChoices(_ glance: TodayGlance) {
    glance.period = .today
    glance.dataGrouping = .apps
    glance.adsGrouping = .sites
}

@available(macOS 14.0, *)
func capture(_ world: World, prefix: String, appearance: NSAppearance.Name) {
    // The popover, each of its four views (#436), in a plain window of its width.
    let popover = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
                           styleMask: [.borderless], backing: .buffered, defer: false)
    popover.backgroundColor = .windowBackgroundColor
    let host = NSHostingController(rootView: MenuBarPopoverView(model: world.model, onSettings: {}, onHistory: {},
                                                                onConnections: {}, onAds: {}))
    host.sizingOptions = [.preferredContentSize]
    popover.contentViewController = host
    resetPopoverChoices(world.model.glance)
    world.model.setPopoverOpen(true)
    // On a home Wi-Fi network, named as the popover names it.
    let home = NetworkFingerprint(id: "design-home", kind: .wifi, gatewayMAC: "design-home",
                                  defaultLabel: "Home Wi-Fi", isExpensive: false, isConstrained: false)
    world.model.showConnectionForPictures(ConnectionStatus.make(network: home, verdict: .unmetered, name: "Home Wi-Fi"))
    seedLive(world.model.live)
    // Documentation addresses, never this Mac's (#803).
    world.model.addresses.showForPictures(
        local: "192.168.1.20",
        state: .found(.init(address: "203.0.113.42", country: "DE", provider: "Deutsche Telekom", isTheMacs: false)))
    for section in PopoverSection.allCases where wanted(prefix + "popover-\(section.rawValue)") {
        world.model.popoverSection = section
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "popover-\(section.rawValue)", appearance: appearance)
    }
    // Ad blocking on a network, on, paused and off (#991): nothing in it moves.
    for state in ["on", "paused", "off", "here"] where wanted(prefix + "popover-blocked-\(state)") {
        let firewall = world.model.firewall, lists = firewall.lists
        world.model.popoverSection = .blocked
        // Joined, so This Network is among the pauses.
        world.store.setCurrentNetwork(home)
        switch state {
        case "paused": firewall.pause(.hour, on: world.model.currentNetwork)
        case "here":   firewall.pause(.network, on: world.model.currentNetwork)
        case "off":    firewall.lists = []
        default:       break
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "popover-blocked-\(state)", appearance: appearance)
        firewall.lists = lists
        firewall.setAdBlocking(true, network: world.model.currentNetwork)
    }

    // A film of the moves between views (#886): each frame's top, from the
    // header down (#892), one under another, to see what moves while they change. Only
    // when asked for: `make design-shots ONLY=popover-film`.
    if only?.contains(prefix + "popover-film") == true {
        world.model.popoverSection = .today
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        let view = host.view
        // With the switch at the top of each view (#892).
        let band = NSRect(x: 0, y: view.isFlipped ? 0 : view.bounds.height - 200, width: view.bounds.width, height: 200)
        for (from, to) in [(PopoverSection.today, PopoverSection.companies), (.companies, .blocked),
                           (.blocked, .connection), (.connection, .live), (.live, .today), (.today, .live),
                           (.live, .companies), (.blocked, .live), (.today, .blocked)] {
            world.model.popoverSection = from
            RunLoop.main.run(until: Date().addingTimeInterval(0.8))
            var frames: [NSBitmapImageRep] = []
            withAnimation(.smooth(duration: 0.26)) { world.model.popoverSection = to }
            if to == .companies || to == .blocked { world.model.glance.refresh() }
            for _ in 0..<14 {
                guard let rep = view.bitmapImageRepForCachingDisplay(in: band) else { break }
                view.cacheDisplay(in: band, to: rep)
                frames.append(rep)
                RunLoop.main.run(until: Date().addingTimeInterval(1.0 / 30))
            }
            let strip = NSImage(size: NSSize(width: band.width, height: band.height * CGFloat(frames.count)))
            strip.lockFocus()
            for (i, rep) in frames.enumerated() {
                let y = band.height * CGFloat(frames.count - 1 - i)
                rep.draw(in: NSRect(x: 0, y: y, width: band.width, height: band.height))
                NSColor.red.setFill()
                NSRect(x: 0, y: y, width: band.width, height: 1).fill()
            }
            strip.unlockFocus()
            if let data = strip.tiffRepresentation,
               let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
                try? png.write(to: out.appendingPathComponent("\(prefix)popover-film-\(from.rawValue)-\(to.rawValue).png"))
            }
        }
    }
    // The notice that the total may include your own network (#848).
    if wanted(prefix + "popover-helper-notice") {
        world.model.popoverSection = .today
        world.model.previewHelperNotice(.allow)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "popover-helper-notice", appearance: appearance)
        world.model.previewHelperNotice(nil)
    }
    // Block Everything with the filter off, and Hotspot mode without the
    // helper (#868): each line says so, with its button.
    if wanted(prefix + "notice-popover-block-everything") {
        let state = world.model.filter.state
        world.model.popoverSection = .today
        world.model.firewall.blocksEverything = true
        world.model.filter.showForPictures(.off)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "notice-popover-block-everything", appearance: appearance)
        world.model.firewall.blocksEverything = false
        world.model.filter.showForPictures(state)
    }
    if wanted(prefix + "notice-popover-hotspot-helper"), world.model.metering.isEnabled {
        world.model.popoverSection = .connection
        world.model.metering.previewHelper(.missing)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "notice-popover-hotspot-helper", appearance: appearance)
        // The tightest: Live hidden, so the speed test row is here too.
        world.model.popoverLayout.setShown(.live, false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "notice-popover-hotspot-helper-no-live", appearance: appearance)
        world.model.popoverLayout.setShown(.live, true)
        world.model.metering.previewHelper(nil)
        world.model.popoverSection = .today
    }
    // Network with a data limit (#1012), and past it with everything else the
    // view can hold: the helper's line and the speed test.
    if wanted(prefix + "popover-connection-limit") {
        let limits = world.model.limits
        world.model.popoverSection = .connection
        for (name, used) in [("popover-connection-limit", 5.7), ("popover-connection-limit-over", 11.2)] {
            limits.preview(limitUsage(used))
            if used > 10 {
                world.model.metering.previewHelper(.missing)
                world.model.popoverLayout.setShown(.live, false)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            popover.setContentSize(host.view.fittingSize)
            show(popover, appearance: appearance, settle: 0.8)
            save(popover, prefix + name, appearance: appearance)
        }
        world.model.popoverLayout.setShown(.live, true)
        world.model.metering.previewHelper(nil)
        limits.preview(nil)
        world.model.popoverSection = .today
    }
    // Live and Data in another pair of speed colours (#812): the line's
    // highlight and graphs follow the colours chosen, never a fixed green.
    for (name, section) in [("popover-live-gold", PopoverSection.live), ("popover-today-gold", .today)]
    where wanted(prefix + name) {
        let colors = world.model.menuBarColors
        let before = colors.live
        let followed = colors.followsBar
        if let gold = MenuBarColors.presets.first(where: { $0.id == "gold" }) { colors.choose(gold) }
        world.model.popoverSection = section
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + name, appearance: appearance)
        colors.download = before.down
        colors.upload = before.up
        colors.followsBar = followed
    }
    // Each view on top (#994), with Data's view open under it.
    for top in PopoverSection.allCases where wanted(prefix + "popover-top-\(top.rawValue)") {
        let layout = world.model.popoverLayout
        layout.setTop(top)
        world.model.popoverSection = top == .today ? .companies : .today
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "popover-top-\(top.rawValue)", appearance: appearance)
        layout.restoreArrangement()
    }
    // Companies and Ads blocked with their first row open (#436).
    let glance = world.model.glance
    for (section, id) in [(PopoverSection.companies, glance.groups.first?.item.id),
                          (.blocked, glance.ads.sites.first.map { "site:" + $0.id })]
    where wanted(prefix + "popover-\(section.rawValue)-open") {
        guard let id else { continue }
        world.model.popoverSection = section
        glance.expanded = [id]
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "popover-\(section.rawValue)-open", appearance: appearance)
    }
    glance.expanded = []
    // The other periods and groupings (#449).
    for (name, section, period, set) in [
        ("popover-today-networks-week", PopoverSection.today, PopoverPeriod.week,
         { glance.dataGrouping = .networks } as () -> Void),
        ("popover-companies-month", .companies, .month, {}),
    ] where wanted(prefix + name) {
        world.model.popoverSection = section
        glance.period = period
        set()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + name, appearance: appearance)
        resetPopoverChoices(glance)
    }
    world.model.popoverSection = .today
    popover.orderOut(nil)


    // The popover with two features switched off (#1045).
    if wanted(prefix + "popover-features-off") {
        for feature in [Feature.history, .ads] { world.model.setFeature(feature, false, asks: false) }
        world.model.popoverSection = .live
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "popover-features-off", appearance: appearance)
        for feature in [Feature.history, .ads] { world.model.setFeature(feature, true, asks: false) }
        world.model.popoverSection = .today
        popover.orderOut(nil)
    }

    // The welcome window (#870): every row, the helper's with it, and
    // waiting for System Settings.
    // Its first two steps (#940, #1045) before them, and what it ends on.
    for (name, helper, step) in [("welcome-features", HelperInstaller.State?.none, OnboardingStep.features),
                                 ("welcome-placement", nil, .placement), ("welcome-finish", nil, .finish),
                                 ("welcome", nil, .permissions), ("welcome-helper", .missing, .permissions),
                                 ("welcome-helper-waiting", .waitingForApproval, .permissions)]
    where wanted(prefix + name) {
        world.model.metering.previewHelper(helper)
        let welcome = WelcomeWindowController(filter: world.model.filter, wifiNames: world.model.wifiNames,
                                              updates: world.model.updates, metering: world.model.metering,
                                              model: world.model,
                                              defaults: UserDefaults(suiteName: "design-shots-welcome") ?? .standard)
        welcome.onboarding.step = step
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        show(welcome.window, appearance: appearance)
        save(welcome.window, prefix + name, appearance: appearance)
        welcome.window.orderOut(nil)
        world.model.metering.previewHelper(nil)
    }

    // The main window (#436): each section, and each section's settings in place.
    let main = MainWindowController(model: world.model, history: world.historyModel,
                                    connections: world.connections, ads: world.ads)
    // The size a first opening has, whatever an earlier run left remembered.
    main.window.setContentSize(NSSize(width: 1300, height: 800))
    func shoot(_ name: String, settle: TimeInterval = 1.2) {
        guard wanted(prefix + name) else { return }
        show(main.window, appearance: appearance)
        main.windowDidShow()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        save(main.window, prefix + name, appearance: appearance)
    }
    /// The same, at the narrowest and shortest the window can be for the
    /// section shown, then back to the size it had.
    func shootAtMinimum(_ name: String, settle: TimeInterval = 1.2) {
        guard wanted(prefix + name) else { return }
        let frame = main.window.frame
        main.window.setContentSize(main.window.contentMinSize)
        shoot(name, settle: settle)
        main.window.setFrame(frame, display: false)
    }
    main.show(.history)
    shoot("history", settle: 1.5)
    if wanted(prefix + "notice-history-wifi") {
        UserDefaults.standard.removeObject(forKey: HistoryViewModel.wifiNoticeClosedKey)
        world.historyModel.objectWillChange.send()
        shoot("notice-history-wifi", settle: 1.5)
        world.historyModel.closeWiFiNamesNotice()
    }
    // Only what went up (#955): the heading's figures are the switch.
    world.historyModel.direction = .up
    shoot("history-uploads", settle: 1.0)
    world.historyModel.direction = .both
    // The View's layouts (#524), at the window's default size and its least.
    for layout in ChartLayout.allCases {
        world.historyModel.layout = layout
        if layout != .both { shoot("history-\(layout.rawValue)") }
        shootAtMinimum("history-\(layout.rawValue)-min")
    }
    world.historyModel.layout = .both
    // Search open, holding a search (#436).
    world.historyModel.search = "Sa"
    shoot("history-search", settle: 1.0)
    world.historyModel.search = ""
    // Opening and filtering rows, as each list does it (#593): an app with
    // parts open and System open, then the first app filtered to with its
    // Filter button. Read first, so the rows are there to open.
    if wanted(prefix + "lists-history-open") || wanted(prefix + "lists-history-filtered") {
        show(main.window, appearance: appearance)
        main.windowDidShow()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    }
    if let app = world.historyModel.report.apps.first(where: \.hasChildren) {
        world.historyModel.toggleExpanded(app.id)
        world.historyModel.setExpanded(HistoryViewModel.systemID, true)
        shoot("lists-history-open", settle: 1.5)
        world.historyModel.toggleExpanded(app.id)
        world.historyModel.setExpanded(HistoryViewModel.systemID, false)
    }
    if let first = world.historyModel.report.apps.first {
        world.historyModel.toggleApp(first.id)
        shoot("lists-history-filtered", settle: 1.5)
        world.historyModel.toggleApp(first.id)
    }
    main.show(.connections)
    for layout in ConnectionsViewModel.Layout.allCases {
        world.connections.layout = layout
        shoot("connections-\(layout.rawValue)", settle: 1.5)
    }
    // One direction (#955), at the default size and the least.
    world.connections.layout = .both
    world.connections.direction = .up
    shoot("connections-uploads", settle: 1.0)
    world.connections.direction = .down
    shootAtMinimum("connections-downloads-min", settle: 1.0)
    world.connections.direction = .both
    // Who started them (#955): only what other devices did, by device and by
    // app, at both sizes, and the line when one is new.
    world.model.incoming.preview([IncomingArrival(address: "192.168.1.31", place: .ownNetwork,
                                                  country: nil, appKey: "airplay", reached: L("AirPlay Receiver"))])
    shoot("connections-new-device", settle: 1.0)
    shootAtMinimum("connections-new-device-min", settle: 1.0)
    if wanted(prefix + "popover-new-device") {
        world.model.popoverSection = .companies
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        popover.setContentSize(host.view.fittingSize)
        show(popover, appearance: appearance, settle: 0.8)
        save(popover, prefix + "popover-new-device", appearance: appearance)
    }
    world.connections.startedBy = .others
    shoot("connections-others", settle: 1.0)
    shootAtMinimum("connections-others-min", settle: 1.0)
    world.connections.startedBy = .anyone
    // The chart in the map's place, in Both and Map (#798).
    world.connections.pane = .chart
    for layout in [ConnectionsViewModel.Layout.both, .map] {
        world.connections.layout = layout
        shoot("connections-\(layout.rawValue)-chart", settle: 1.5)
    }
    world.connections.pane = .map
    // Both at the window's least, beside Usage History's and Ads and
    // Trackers', which share its split (#534).
    world.connections.layout = .both
    shootAtMinimum("connections-both-min", settle: 1.5)
    // The first company opened; then filtered to, which leaves it alone and
    // still open; then a row inside it filtered to as well (#593).
    let connectionShots = ["lists-connections-open", "lists-connections-filtered", "lists-connections-narrowed"]
    if connectionShots.contains(where: { wanted(prefix + $0) }) {
        show(main.window, appearance: appearance)
        main.windowDidShow()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    }
    if connectionShots.contains(where: { wanted(prefix + $0) }), let group = world.connections.groups.first {
        world.connections.setExpanded(group.id, true)
        shoot("lists-connections-open", settle: 1.5)
        world.connections.toggleFilter(group.item)
        shoot("lists-connections-filtered", settle: 1.5)
        if let item = group.sections.first(where: { !$0.items.isEmpty })?.items.first {
            world.connections.narrow(to: item)
            shoot("lists-connections-narrowed", settle: 1.5)
            world.connections.clear(item.dimension)
        }
        world.connections.clear(group.item.dimension)
        world.connections.setExpanded(group.id, false)
    }
    main.show(.ads)
    for tab in AdsViewModel.Tab.allCases {
        main.ads.select(tab)
        shoot("ads-\(tab.rawValue)")
    }
    main.ads.select(.overview)
    // The View's layouts and Sites or Apps (#524), at the window's default
    // size and its least.
    for layout in ChartLayout.allCases {
        world.ads.layout = layout
        for grouping in PopoverAdsGrouping.allCases where layout.showsList || grouping == .sites {
            world.ads.grouping = grouping
            let name = "ads-\(layout.rawValue)" + (grouping == .apps ? "-apps" : "")
            if name != "ads-both" { shoot(name) }
            shootAtMinimum(name + "-min")
        }
    }
    world.ads.layout = .both
    world.ads.grouping = .sites
    // Ad blocking and rules on, the filter off (#868): the notice above the
    // overview, and above Connections' list, then back as it was.
    if world.model.filter.state == .on,
       wanted(prefix + "notice-ads") || wanted(prefix + "notice-connections") {
        world.model.filter.showForPictures(.off)
        shoot("notice-ads")
        main.show(.connections)
        shoot("notice-connections", settle: 1.5)
        world.model.filter.showForPictures(.waitingForApproval)
        main.show(.ads)
        shoot("notice-ads-waiting")
        world.model.filter.showForPictures(.on)
    }
    // The list and the chart you can use (#536): the busiest site open and
    // chosen, its share on the chart; a bar hovered; then picked, with both
    // chips, at the window's least too; and an app's site chosen in Apps.
    if let site = world.ads.report.sites.first {
        world.ads.setExpanded(site.id, true)
        world.ads.select(.init(grouping: .sites, parent: site.id, title: site.title))
        shoot("ads-chosen")
        if let busiest = world.ads.bins.max(by: { $0.count < $1.count }) {
            world.ads.hover(busiest.interval.start)
            shoot("ads-hover")
            world.ads.hover(nil)
            world.ads.pick(binStarting: busiest.interval.start)
            shoot("ads-picked")
            shootAtMinimum("ads-picked-min")
            world.ads.clearSpan()
        }
        world.ads.clearSelection()
        world.ads.setExpanded(site.id, false)
    }
    // What VoiceOver reads off real rows, open and chosen (#536): the test
    // suite's Ads window has none. In a window of its own, as the suite
    // checks its sections, and printed rather than saved.
    if wanted(prefix + "ads-audit") { world.ads.reload() }
    if wanted(prefix + "ads-audit"), let site = world.ads.report.sites.first {
        world.ads.setExpanded(site.id, true)
        world.ads.select(.init(grouping: .sites, parent: site.id, title: site.title))
        let controller = AdsWindowController(model: world.ads)
        show(controller.window, appearance: appearance)
        let problems = AccessibilityAudit.auditOwnWindow(titled: controller.window.title)
        var report = "ads-audit: " + (problems.map { $0.isEmpty ? "no problems" : $0.map(\.description).joined(separator: "\n") }
                                          ?? "couldn't read the window") + "\n"
        for line in AccessibilityAudit.outlineOwnWindow(titled: controller.window.title) { report += "  " + line + "\n" }
        FileHandle.standardError.write(report.data(using: .utf8)!)
        controller.window.orderOut(nil)
        world.ads.clearSelection()
        world.ads.setExpanded(site.id, false)
    }
    world.ads.grouping = .apps
    if let app = world.ads.report.apps.first, let child = app.children.first {
        world.ads.setExpanded(app.id, true)
        world.ads.select(.init(grouping: .apps, parent: app.id, child: child.id,
                               title: "\(child.title) in \(app.title)"))
        shoot("ads-apps-chosen")
        world.ads.clearSelection()
        world.ads.setExpanded(app.id, false)
    }
    world.ads.grouping = .sites
    world.connections.search = "Goo"
    main.show(.connections)
    shoot("connections-search", settle: 1.5)
    world.connections.search = ""
    // Your rules, beside Traffic and Blocked, and beside Overview and the
    // Log, made of the same parts (#592).
    world.connections.showsRules = true
    shoot("connections-rules", settle: 2)
    world.connections.showsRules = false
    main.show(.ads)
    world.ads.tab = .rules
    shoot("ads-rules", settle: 2)
    world.ads.tab = .overview
    // Live, first in the sidebar (#812).
    main.show(.live)
    shoot("live", settle: 1.5)
    // Live, Network and Settings across a full screen and at their
    // narrowest (#825).
    let before825 = main.window.frame
    main.window.setContentSize(NSSize(width: 1400, height: 880))
    shoot("live-full", settle: 1.5)
    main.show(.network)
    shoot("network-full")
    main.show(.settings)
    shoot("settings-full")
    // Appearance's picture with each kind of part chosen (#936).
    for (name, pick) in [("live", AppearancePick.part(.live)), ("data", .part(.data)), ("ads", .part(.ads)),
                         ("popover", .popover(.today)), ("dock", .dock)] {
        main.appearance.choose(pick, in: world.model)
        shoot("settings-appearance-\(name)")
    }
    main.appearance.pick = .part(.live)
    // The settings in the picture on a big screen and a 13-inch one, and
    // the tour (#974).
    for (name, size) in [("1920", NSSize(width: 1920, height: 1080)), ("1280", NSSize(width: 1280, height: 800))] {
        main.window.setContentSize(size)
        shoot("settings-appearance-\(name)", settle: 1)
    }
    main.appearance.tour.start()
    shoot("settings-appearance-tour", settle: 1)
    main.appearance.tour.next(among: AppearanceTourStop.allCases)
    main.appearance.tour.next(among: AppearanceTourStop.allCases)
    shoot("settings-appearance-tour-settings", settle: 1)
    main.appearance.tour.finish()
    main.window.setFrame(before825, display: false)
    main.show(.live)
    shootAtMinimum("live-min", settle: 1.5)
    main.show(.settings)
    shootAtMinimum("settings-min")
    // Devices (#1062): before it's connected, connected, and with the server off.
    main.show(.devices)
    shoot("devices-first")
    // On this Mac (#1064): before, while the helper waits, after, and its settings.
    if case .success(let own) = HomeAddress.read("http://127.0.0.1:47053") {
        let server = HomeStatus(version: "v0.9.0", isBlocking: true)
        world.model.homeServer.showForPictures(.notConnected, first: .setUp, setup: .waitingForHelper)
        shoot("devices-setup")
        world.model.homeServer.showForPictures(.connected, report: homeDay(), address: own, status: server, told: "192.168.1.5", guide: true)
        shoot("devices-steps")
        world.model.homeServer.showForPictures(.connected, report: homeDay(), address: own, rules: homeRules, status: server,
                                              told: "192.168.1.5", movedTo: "192.168.1.77")
        shoot("devices-moved")
        world.model.homeServer.asksToRemove = true
        main.showSettings()
        shoot("devices-own-settings")
        main.show(.devices)
        // On a Linux PC (#1065).
        world.model.homeServer.showForPictures(.notConnected, refusal: .code, first: .linux)
        shoot("devices-linux")
        if case .success(let pc) = HomeAddress.read("https://192.168.1.20:47053") {
            world.model.homeServer.showForPictures(.connected, report: homeDay(), address: pc, status: server, told: "192.168.1.20", guide: true)
            shoot("devices-linux-steps")
            main.showSettings()
            shoot("devices-linux-settings")
            main.show(.devices)
            world.model.homeServer.showForPictures(.away, address: pc, told: "192.168.1.20")
            shoot("devices-linux-away")
        }
        world.model.homeServer.showForPictures(.notConnected)
    }
    for (name, state) in [("connected", HomeServerController.State.connected),
                          ("stopped", .failing(.noAnswer, since: Date().addingTimeInterval(-720)))] {
        guard case .success(let address) = HomeAddress.read("192.168.1.20:3000") else { break }
        world.model.homeServer.showForPictures(state, report: homeDay(), address: address, rules: homeRules,
                                              status: HomeStatus(version: "v1.0.3", isBlocking: true))
        shoot("devices-\(name)")
        if name == "connected" {
            shootAtMinimum("devices-min")
            // Names found for devices nobody named (#1089), and this Mac's virtual machines (#1085).
            let found: [(String, HomeDevice.Origin)] = [("Kevins iPhone", .itself), ("Xiaomi device", .guess), ("PlayStation", .guess), ("Xiaomi device", .guess)]
            let day = homeDay()
            let named = day.with(zip(day.devices, found + [("", .none)]).map { device, name in
                var device = device
                if name.1 != .none { (device.name, device.origin) = name }
                return device
            }).gathering([day.devices.last?.address ?? ""], as: "Virtual machines on this Mac")
            world.model.homeServer.showForPictures(state, report: named, address: address, rules: homeRules)
            shoot("devices-names")
            world.model.homeServer.chosen = named.devices.first { $0.origin == .guess }?.id
            shoot("devices-names-guess")
            world.model.homeServer.chosen = HomeReport.machines
            shoot("devices-names-machines")
            world.model.homeServer.showForPictures(state, report: homeDay(), address: address, rules: homeRules,
                                                  services: homeServices, panel: .services)
            shoot("devices-services")
            world.model.homeServer.showForPictures(state, report: homeDay(), address: address, rules: homeRules, panel: .naming,
                                                  status: HomeStatus(version: "v1.0.3", isBlocking: false, pausedUntil: Date().addingTimeInterval(500)),
                                                  changeError: .noEffect)
            shoot("devices-paused")
            main.showSettings()
            shoot("devices-settings")
            main.show(.devices)
        }
    }
    world.model.homeServer.showForPictures(.notConnected)
    main.show(.network)
    shoot("network")
    // With a data limit (#1012).
    world.model.limits.preview(limitUsage(5.7))
    shoot("network-limit")
    world.model.limits.preview(nil)
    // The helper's own section, with Hotspot mode off (#848).
    let hotspotMode = world.model.metering.isEnabled
    world.model.metering.isEnabled = false
    world.model.metering.previewHelper(.missing)
    shoot("network-helper")
    world.model.metering.previewHelper(.waitingForApproval)
    shoot("network-helper-waiting")
    world.model.metering.previewHelper(nil)
    world.model.metering.isEnabled = hotspotMode
    main.show(.settings)
    world.model.updates.previewsSettings = true
    main.appearance.page = .general
    shoot("settings-general")
    main.appearance.page = .appearance
    // Features switched off (#1045): gray in the sidebar, the page of one,
    // its settings, General's switches, and Network without the history.
    for feature in [Feature.history, .ads] { world.model.setFeature(feature, false, asks: false) }
    main.show(.ads)
    shoot("off-ads")
    main.showSettings()
    shoot("off-ads-settings")
    main.show(.network)
    shoot("off-network")
    main.show(.settings)
    main.appearance.page = .general
    shoot("off-general")
    main.appearance.page = .appearance
    shoot("off-appearance")
    for feature in [Feature.history, .ads] { world.model.setFeature(feature, true, asks: false) }
    // A new version waiting on its card, above Settings (#520).
    main.show(.history)
    world.model.updates.preview(.available("9.9.9"))
    shoot("update-card")
    // Waiting to install by itself, and installed (#710).
    world.model.updates.preview(.ready("9.9.9"))
    shoot("update-ready")
    world.model.updates.preview(.updated("9.9.9"))
    shoot("update-installed")
    world.model.updates.preview(nil)
    main.show(.settings)
    for section in MainSection.features {
        main.show(section)
        main.showSettings()
        shoot("main-\(section.rawValue)-settings")
    }
    // Website names refused, and waiting with Cancel, in Connections'
    // settings (#869); and Ads and Trackers' notice after Don't Allow.
    if world.model.filter.state == .on {
        let shown = world.model.filter.state
        main.show(.connections)
        main.showSettings()
        world.model.filter.showForPictures(.refused)
        shoot("notice-connections-settings-refused")
        world.model.filter.showForPictures(.waitingForApproval)
        shoot("notice-connections-settings-waiting")
        world.model.filter.showForPictures(.failed("The operation couldn't be completed. (OSSystemExtensionErrorDomain error 8.)"))
        shoot("notice-connections-settings-failed")
        main.show(.ads)
        main.ads.select(.overview)
        world.model.filter.showForPictures(.refused)
        shoot("notice-ads-refused")
        world.model.filter.showForPictures(shown)
    }
    main.windowWillClose()
    main.window.orderOut(nil)
}

/// The narrowest each window can be with every toolbar item showing (#315):
/// shrunk a point at a time until AppKit starts moving items into the »
/// overflow. `--measure` prints them; the windows' minimum widths must be
/// at least these.
func measureToolbars(_ world: World) {
    let main = MainWindowController(model: world.model, history: world.historyModel,
                                    connections: world.connections, ads: world.ads)
    let window = main.window
    // Measured with search open, as wide as it gets while it's used.
    for search in [main.history.search, main.connections.search, main.ads.search] { search.show("x") }
    for (pass, section) in ([MainSection.allCases[0]] + MainSection.allCases).enumerated() {
        main.show(section)
        window.contentMinSize = NSSize(width: 300, height: 300)
        show(window, appearance: .darkAqua, settle: 0.6)
        var width: CGFloat = 1600
        var fits = width
        var first = ""
        while width >= 300 {
            window.setContentSize(NSSize(width: width, height: 700))
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            let skip: Set<NSToolbarItem.Identifier> = [.flexibleSpace, .space, .sidebarTrackingSeparator]
            let items = window.toolbar?.items.filter { !skip.contains($0.itemIdentifier) } ?? []
            let visible = window.toolbar?.visibleItems?.filter { !skip.contains($0.itemIdentifier) } ?? []
            if visible.count < items.count {
                let shown = Set(visible.map(\.itemIdentifier))
                first = items.filter { !shown.contains($0.itemIdentifier) }.map(\.itemIdentifier.rawValue)
                    .joined(separator: ", ")
                break
            }
            fits = width
            width -= 2
        }
        // The first pass only warms the window up: measured first, a section
        // read 200 pt wider than it needs.
        if pass == 0 { continue }
        print("\(section.rawValue): toolbar fits from \(Int(fits)) pt" + (first.isEmpty ? "" : "; narrower, \(first) goes first"))
    }
    window.orderOut(nil)
}





/// Every window toured with Tab, as with Keyboard navigation on, with rows
/// in its lists (#455): each stop and what VoiceOver says there, and what
/// someone moving with the keyboard would trip on. `--keyboard`; the test
/// suite tours the same windows empty. Exits 1 on a problem.
func tourKeyboard(_ world: World) -> Int32 {
    KeyboardTour.start()
    defer { KeyboardTour.stop() }
    var failed = 0
    func tour(_ name: String, _ window: NSWindow) {
        guard wanted(name) else { return }
        let tour = KeyboardTour.walk(window)
        print("\n\(name)\n" + tour.description.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n"))
        for problem in KeyboardTour.problems(in: window, tour) {
            print("  ✗ \(problem)")
            failed += 1
        }
    }
    func place(_ window: NSWindow) {
        window.placeOutOfSight()
    }
    func settle(_ seconds: TimeInterval = 0.8) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    let popover = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
                           styleMask: [.titled], backing: .buffered, defer: false)
    popover.title = "Popover"
    let host = NSHostingController(rootView: MenuBarPopoverView(model: world.model, onSettings: {}, onHistory: {},
                                                                onConnections: {}, onAds: {}))
    host.sizingOptions = [.preferredContentSize]
    popover.contentViewController = host
    resetPopoverChoices(world.model.glance)
    world.model.setPopoverOpen(true)
    place(popover)
    for section in PopoverSection.allCases {
        world.model.popoverSection = section
        settle(0.4)
        popover.setContentSize(host.view.fittingSize)
        settle(0.4)
        tour("popover-\(section.rawValue)", popover)
    }
    world.model.popoverSection = .today
    popover.orderOut(nil)

    let main = MainWindowController(model: world.model, history: world.historyModel,
                                    connections: world.connections, ads: world.ads)
    main.window.setContentSize(NSSize(width: 1300, height: 800))
    place(main.window)
    main.windowDidShow()
    for section in MainSection.allCases {
        main.show(section)
        settle(1.2)
        tour(section.rawValue, main.window)
        guard section != .settings else { continue }
        main.showSettings()
        settle()
        tour("\(section.rawValue)-settings", main.window)
    }

    // The lists' keys (#546): Tab to the list, ↓ to the first row, → opens
    // it, ↓ goes in, ← back up to it, ← closes it. VoiceOver hears each row
    // as the list's value.
    func expect(_ ok: Bool, _ what: String) {
        print("  " + (ok ? "✓ " : "✗ ") + what)
        if !ok { failed += 1 }
    }
    func canGoBack(_ section: MainSection) -> Bool {
        switch section {
        case .history:     return world.historyModel.canGoBack
        case .connections: return world.connections.canGoBack
        case .ads:         return world.ads.canGoBack
        default:           return false
        }
    }
    for (name, section, list, firstOpenable) in [
        ("history-keys", MainSection.history, L("Apps"), { world.historyModel.report.apps.first { $0.hasChildren }?.displayName }),
        ("connections-keys", .connections, ConnectionsDimension.company.plural(world.connections.startedBy), { world.connections.groups.first?.item.title }),
        // The countries under its map (#979): nothing in them opens.
        ("map-keys", .connections, L("Countries on the map"), { nil }),
        // The same keys in all three lists (#593).
        ("ads-keys", .ads, world.ads.grouping.label, { world.ads.report.sites.first { !$0.children.isEmpty }?.title }),
    ] as [(String, MainSection, String, () -> String?)] where wanted(name) {
        main.show(section)
        settle(1.2)
        print("\n\(name)")
        let stops = KeyboardTour.walk(main.window).stops
        guard let index = stops.firstIndex(where: { $0.role == "AXScrollArea" && $0.name == list }) else {
            expect(false, "Tab reaches the list \(list)")
            continue
        }
        main.window.makeFirstResponder(nil)
        for _ in 0...index { KeyboardTour.press(.tab, in: main.window, settle: 0.05) }
        guard let target = firstOpenable() else {
            // Nothing in this list opens: ↓ and ↑ alone.
            KeyboardTour.press(.down, in: main.window)
            let first = KeyboardTour.focused(in: main.window)?.value ?? ""
            KeyboardTour.press(.down, in: main.window)
            let second = KeyboardTour.focused(in: main.window)?.value ?? ""
            KeyboardTour.press(.up, in: main.window)
            let back = KeyboardTour.focused(in: main.window)?.value ?? ""
            expect(!first.isEmpty && second != first && back == first,
                   "↓ and ↑ move from row to row, and VoiceOver hears each (\(first); \(second))")
            continue
        }
        // Down to the first row that opens.
        var value = ""
        for _ in 0..<40 {
            KeyboardTour.press(.down, in: main.window)
            value = KeyboardTour.focused(in: main.window)?.value ?? ""
            if value.hasPrefix(target) { break }
        }
        expect(value.hasPrefix(target), "↓ reaches \(target), and VoiceOver hears it (\(value))")
        KeyboardTour.press(.right, in: main.window, settle: 0.6)
        KeyboardTour.press(.down, in: main.window)
        let inside = KeyboardTour.focused(in: main.window)?.value ?? ""
        expect(!inside.isEmpty && inside != value, "→ opens it and ↓ goes in (\(inside))")
        KeyboardTour.press(.left, in: main.window)
        expect(KeyboardTour.focused(in: main.window)?.value?.hasPrefix(target) == true, "← goes back up to it")
        KeyboardTour.press(.left, in: main.window, settle: 0.6)
        KeyboardTour.press(.down, in: main.window)
        let next = KeyboardTour.focused(in: main.window)?.value ?? ""
        expect(next != inside, "← closes it: ↓ goes to the next row (\(next))")
        // Space does what a click does: opens and closes, never filters.
        // Return does what Filter does; Escape lets go (#593). ↑ ↓ alone
        // never filter.
        let filteredBefore = canGoBack(section)
        KeyboardTour.press(.up, in: main.window)
        let opener = KeyboardTour.focused(in: main.window)?.value ?? ""
        KeyboardTour.press(.space, in: main.window, settle: 0.6)
        KeyboardTour.press(.down, in: main.window)
        let opened = KeyboardTour.focused(in: main.window)?.value ?? ""
        expect(opener.hasPrefix(target) && opened != next && !canGoBack(section),
               "Space opens it, and filters nothing (\(opened))")
        KeyboardTour.press(.up, in: main.window)
        KeyboardTour.press(.space, in: main.window, settle: 0.6)
        KeyboardTour.press(.down, in: main.window)
        expect(KeyboardTour.focused(in: main.window)?.value == next, "Space closes it again")
        KeyboardTour.press(.return, in: main.window, settle: 0.8)
        expect(!filteredBefore && canGoBack(section), "↑ ↓ filter nothing; Return filters to the row")
        KeyboardTour.press(.escape, in: main.window, settle: 0.8)
        expect(!canGoBack(section), "Escape lets go of it")
    }
    main.windowWillClose()
    main.window.orderOut(nil)
    print(failed == 0 ? "\nNo problems." : "\n\(failed) problem(s).")
    return failed == 0 ? 0 : 1
}

if arguments.contains("--keyboard") {
    exit(tourKeyboard(makeWorld(.full, filter: .on)))
}

if arguments.contains("--measure") {
    measureToolbars(makeWorld(.full, filter: .on))
    exit(0)
}

if #available(macOS 14.0, *) {
    let full = makeWorld(.full, filter: .on)
    for appearance in [NSAppearance.Name.darkAqua, .aqua] { capture(full, prefix: "", appearance: appearance) }
    // No data yet, the filter on: every list's empty state.
    capture(makeWorld(.empty, filter: .on), prefix: "empty-", appearance: .darkAqua)
    // A first launch: no data, and the filter not set up.
    capture(makeWorld(.empty, filter: .off), prefix: "first-", appearance: .darkAqua)
    exit(0)
} else {
    FileHandle.standardError.write("needs macOS 14 or later, for ScreenCaptureKit's screenshots\n".data(using: .utf8)!)
    exit(1)
}

/// The Live line and view's pictures (#802): a quarter of an hour of speeds,
/// with a download a minute ago, and the apps moving data now. The same every
/// time, so a picture only changes when the view does.
func seedLive(_ live: LiveSpeed) {
    var seed: UInt64 = 7
    func next() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 33) / Double(1 << 31)
    }
    let mb = 1_048_576.0
    for second in 0...900 {
        let t = Double(second)
        let download = second > 850 && second < 885 ? 4.2 + next() * 1.6 : 0
        let upload = second > 700 && second < 760 ? 0.9 + next() * 0.6 : 0
        live.record(down: (0.12 + next() * 0.35 + download) * mb, up: (0.03 + next() * 0.06 + upload) * mb, at: t)
    }
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let apps: [(id: String, name: String, bundlePath: String?, bytesIn: Int64, bytesOut: Int64)] = [
        ("com.apple.Safari", "Safari", "/Applications/Safari.app", 5_033_164, 98_304),
        ("com.apple.Music", "Music", "/System/Applications/Music.app", 319_488, 4_096),
        ("com.apple.Photos", "Photos", "/System/Applications/Photos.app", 215_040, 163_840),
        ("com.apple.mail", "Mail", "/System/Applications/Mail.app", 38_912, 12_288),
        ("com.apple.SoftwareUpdate", "Software Update", nil, 22_528, 1_024),
    ]
    live.recordApps(apps, at: start)
    live.recordApps(apps, at: start + 1)
}
