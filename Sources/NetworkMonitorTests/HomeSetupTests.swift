import FirewallPolicy
import Foundation
import HomeServer
import LowDataMode
import NetworkMonitorCore

/// The home server on this Mac (#1064): what the helper puts in place, and the
/// app's steps around it.
func runHomeSetupTests() {
    Check.suite("The home server on this Mac") {
        programTests()
        setupTests()
        ownServerTests()
        lostPasswordTests()
        filterTests()
    }
}

// MARK: What the helper does

/// A Mac's folders, somewhere else, with launchd written down instead of asked.
private final class PretendMac {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("nm-home-\(UUID().uuidString)").path
    var launchd: [[String]] = []
    var starts = true
    var isPortFree = true
    var given: [String] = []
    var lent: [String] = []
    /// How many starts in a row fail.
    var failingStarts = 0
    let archive: Data

    init() {
        let files = FileManager.default
        try! files.createDirectory(atPath: root + "/Library/LaunchDaemons", withIntermediateDirectories: true)
        // A download like the real one, with a program that isn't.
        let made = root + "/made/AdGuardHome"
        try! files.createDirectory(atPath: made, withIntermediateDirectories: true)
        for (name, text) in [("AdGuardHome", "program"), ("LICENSE.txt", "GPL"), ("README.md", "read me")] {
            try! Data(text.utf8).write(to: URL(fileURLWithPath: made + "/" + name))
        }
        _ = Self.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", made, root + "/made.zip"], Data())
        archive = files.contents(atPath: root + "/made.zip") ?? Data()
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    var program: HomeProgram {
        HomeProgram(root: root, system: .init(
            run: { [unowned self] program, arguments, input in
                guard program == "/bin/launchctl" else { return Self.run(program, arguments, input) }
                if arguments[0] == "print" { return (113, "") }
                launchd.append(arguments)
                if arguments[0] == "bootstrap", failingStarts > 0 { failingStarts -= 1; return (5, "") }
                return (arguments[0] == "bootstrap" && !starts ? 5 : 0, "")
            },
            isLookupPortFree: { [unowned self] in isPortFree },
            freePagePort: { 47053 },
            give: { [unowned self] in given.append($0); return true },
            lend: { [unowned self] in lent.append($0); return true },
            isPublished: { [unowned self] in $0 == archive },
            wait: { _ in }))
    }

    static func run(_ program: String, _ arguments: [String], _ input: Data) -> (status: Int32, output: String) {
        let task = Process(), output = Pipe(), source = Pipe()
        task.executableURL = URL(fileURLWithPath: program)
        task.arguments = arguments
        task.standardOutput = output
        task.standardInput = source
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return (-1, "") }
        try? source.fileHandleForWriting.write(contentsOf: input)
        try? source.fileHandleForWriting.close()
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (task.terminationStatus, String(data: printed, encoding: .utf8) ?? "")
    }

    func text(_ path: String) -> String? { FileManager.default.contents(atPath: root + path).map { String(decoding: $0, as: UTF8.self) } }
    /// Everything there but the folders it started with.
    var left: [String] {
        (FileManager.default.enumerator(atPath: root + "/Library")?.allObjects as? [String] ?? [])
            .filter { !["LaunchDaemons", "Application Support", "Application Support/NetworkMonitor"].contains($0) }.sorted()
    }
}

private func problem(_ body: () throws -> Void) -> HomeProgram.Problem? {
    do { try body(); return nil } catch { return error as? HomeProgram.Problem ?? .failed("\(error)") }
}

private let settingsPath = HomeProgram.folder + "/Data/AdGuardHome.yaml"

private func programTests() {
    Check.test("a download that isn't the published one is never installed") {
        Check.expectFalse(HomeRelease.isPublished(Data("something else".utf8)))
        Check.expectFalse(HomeRelease.isPublished(Data()))
        for isAppleSilicon in [true, false] {
            Check.expectTrue(HomeRelease.url(isAppleSilicon: isAppleSilicon).absoluteString
                .hasPrefix("https://github.com/AdguardTeam/AdGuardHome/releases/download/v\(HomeRelease.version)/"))
        }
        let mac = PretendMac()
        Check.expectEqual(problem { _ = try mac.program.install(mac.archive + Data([0])) }, .wrongDownload)
        Check.expectEqual(mac.left, [])
        Check.expectEqual(mac.launchd, [])
    }
    Check.test("it's put in place, run as nobody, with its page on this Mac only and behind a password") {
        let mac = PretendMac()
        guard let key = try? mac.program.install(mac.archive) else { return Check.expectTrue(false, "not installed") }
        Check.expectEqual(key.address, "http://127.0.0.1:47053")
        Check.expectEqual(key.password.count, 24)
        Check.expectEqual(mac.text(HomeProgram.program), "program")
        Check.expectEqual(mac.text(HomeProgram.folder + "/LICENSE.txt"), "GPL")
        Check.expectEqual(mac.launchd.last, ["bootstrap", "system", mac.root + HomeProgram.job])
        let job = NSDictionary(contentsOfFile: mac.root + HomeProgram.job) as? [String: Any]
        Check.expectEqual(job?["UserName"] as? String, "nobody")
        Check.expectEqual(job?["KeepAlive"] as? Bool, true)
        Check.expectEqual(job?["RunAtLoad"] as? Bool, true)
        let settings = mac.text(settingsPath) ?? ""
        Check.expectTrue(settings.contains("  address: 127.0.0.1:47053\n"))
        Check.expectTrue(settings.contains("password: $2"))
        Check.expectFalse(settings.contains(key.password), "the password itself is in its settings")
        // What its own defaults get wrong for a home.
        Check.expectTrue(settings.contains("  ratelimit_subnet_len_ipv4: 32\n") && settings.contains("    - 192.168.0.0/16\n") && settings.contains("  safe_search:\n    enabled: false\n"))
        // Its folder is its own; the program isn't, so it can't change itself.
        Check.expectTrue(mac.given.contains { $0.hasSuffix("/Home/Data") })
        Check.expectFalse(mac.given.contains { $0.hasSuffix("/AdGuardHome") })
        Check.expectTrue(mac.lent.contains { $0.hasSuffix("/AdGuardHome") })
        // And no app here can start it: the filter lets it through.
        let mode = (try? FileManager.default.attributesOfItem(atPath: mac.root + HomeProgram.program))?[.posixPermissions] as? Int
        Check.expectEqual(mode, 0o750)
        Check.expectFalse(mac.left.contains { $0.contains("Home.new") }, "\(mac.left)")
    }
    Check.test("installed again, it keeps what it knows and gets a new password") {
        let mac = PretendMac()
        guard let first = try? mac.program.install(mac.archive), let before = mac.text(settingsPath) else { return Check.expectTrue(false, "not installed") }
        let theirs = before.replacingOccurrences(of: ":47053", with: ":47060") + "user_rules:\n  - '||bank.example^'\n"
        try? Data(theirs.utf8).write(to: URL(fileURLWithPath: mac.root + settingsPath))
        // Its own server holds the port by now.
        mac.isPortFree = false
        guard let second = try? mac.program.install(mac.archive), let after = mac.text(settingsPath) else { return Check.expectTrue(false, "not again") }
        Check.expectEqual(second.address, "http://127.0.0.1:47060")
        Check.expectTrue(second.password != first.password)
        let changed = zip(theirs.split(separator: "\n"), after.split(separator: "\n")).filter { $0 != $1 }
        Check.expectEqual(changed.count, 1)
        Check.expectTrue(changed.first.map { $0.1.hasPrefix("    password: $2") } ?? false, "\(changed)")
        Check.expectTrue(after.hasSuffix("||bank.example^'\n"))
    }
    Check.test("an update that doesn't start puts the one before back, settings and all, and starts it") {
        let mac = PretendMac()
        _ = try? mac.program.install(mac.archive)
        let before = mac.text(settingsPath)
        try? Data("the one before".utf8).write(to: URL(fileURLWithPath: mac.root + HomeProgram.program))
        mac.failingStarts = 20
        Check.expectTrue(problem { _ = try mac.program.install(mac.archive) } != nil)
        Check.expectEqual(mac.text(HomeProgram.program), "the one before")
        Check.expectEqual(mac.text(settingsPath), before)
        Check.expectEqual(mac.launchd.last?.first, "bootstrap")
        Check.expectFalse(mac.left.contains { $0.contains("Home.new") })
    }
    Check.test("a link where its settings were is never read or written through") {
        let mac = PretendMac()
        _ = try? mac.program.install(mac.archive)
        let secret = mac.root + "/secret", path = mac.root + settingsPath
        try? Data("  address: 127.0.0.1:1\n  - name: networkmonitor\n    password: x\n".utf8).write(to: URL(fileURLWithPath: secret))
        try? FileManager.default.removeItem(atPath: path)
        try? FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: secret)
        Check.expectEqual(try? mac.program.install(mac.archive).address, "http://127.0.0.1:47053")
        Check.expectTrue(mac.text("/secret")?.hasPrefix("  address: 127.0.0.1:1\n") ?? false)
        Check.expectTrue(mac.text(settingsPath)?.hasPrefix("http:") ?? false)
    }
    Check.test("when it can't be, nothing stays; removed, nothing stays either") {
        let mac = PretendMac()
        mac.isPortFree = false
        Check.expectEqual(problem { _ = try mac.program.install(mac.archive) }, .portTaken)
        Check.expectEqual(mac.left, [])
        mac.isPortFree = true
        mac.starts = false
        Check.expectTrue(problem { _ = try mac.program.install(mac.archive) } != nil)
        Check.expectEqual(mac.left, [])
        mac.starts = true
        Check.expectTrue(problem { _ = try mac.program.install(mac.archive) } == nil)
        Check.expectTrue(problem { try mac.program.remove() } == nil)
        Check.expectEqual(mac.left, [])
        Check.expectTrue(problem { try mac.program.remove() } == nil, "nothing there is fine")
    }
}

// MARK: The app's steps

private func settle(_ limit: TimeInterval = 8, until isSo: () -> Bool) {
    let end = Date().addingTimeInterval(limit)
    while !isSo(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

private final class Steps {
    var helper = HelperService.Status.enabled
    var outcome = HelperInstaller.Outcome.waitingForApproval
    var archive: Data? = Data("good".utf8)
    var answer: (status: Int32, text: String)? = (0, #"{"address":"http://127.0.0.1:47053","user":"networkmonitor","password":"made here"}"#)
    var installs = 0
    var isInstalled = false
    var removes = true
    var isLaptop = false

    var tools: HomeSetup.Tools {
        .init(helper: { self.helper }, allowHelper: { self.outcome },
              download: { guard let archive = self.archive else { throw URLError(.notConnectedToInternet) }; return archive },
              isPublished: { $0 == Data("good".utf8) },
              install: { _ in self.installs += 1; return self.answer },
              remove: { self.removes }, isInstalled: { self.isInstalled }, isLaptop: { self.isLaptop })
    }
}

private final class QuietServer: HomeBlocker {
    var version = "v" + HomeRelease.version
    var error: HomeError?
    func status() async throws -> HomeStatus {
        if let error { throw error }
        return HomeStatus(version: version, isBlocking: true)
    }
    func namedDevices() async throws -> [String: [String]] { [:] }
    func keepsLog() async throws -> Bool { true }
    func log(olderThan: String?, limit: Int) async throws -> HomeLogPage { HomeLogPage(lookups: [], older: nil) }
}

private final class Kept: HomePasswordStore {
    var passwords: [String: String] = [:]
    var isLocked = false
    func password(for account: String) -> String? { passwords[account] }
    func set(_ password: String, for account: String) -> Bool {
        if isLocked { return false }
        passwords[account] = password
        return true
    }
    func remove(_ account: String) { passwords[account] = nil }
}

private func setupTests() {
    Check.test("what goes wrong is said, and a wrong download never reaches the helper") {
        for (change, failure, installs) in [
            ({ $0.helper = .unavailable }, .notThisCopy, 0),
            ({ $0.helper = .notRegistered; $0.outcome = .failed("no") }, .helper("no"), 0),
            ({ $0.archive = nil }, .noDownload, 0),
            ({ $0.archive = Data("bad".utf8) }, .wrongDownload, 0),
            ({ $0.answer = (HomeProgram.Problem.wrongDownload.status, "") }, .wrongDownload, 1),
            ({ $0.answer = (HomeProgram.Problem.portTaken.status, "") }, .portTaken, 1),
            ({ $0.answer = (1, "") }, .notInstalled, 1),
            ({ $0.answer = nil }, .notInstalled, 1),
        ] as [((Steps) -> Void, HomeSetup.Failure, Int)] {
            let steps = Steps()
            change(steps)
            let setup = HomeSetup(tools: steps.tools, pause: 0.02)
            setup.install()
            settle { !setup.isBusy }
            Check.expectEqual(setup.state, .failed(failure))
            Check.expectEqual(steps.installs, installs, "\(failure)")
        }
    }
    Check.test("a laptop is warned about, never held back (#1082)") {
        let steps = Steps()
        steps.isLaptop = true
        let setup = HomeSetup(tools: steps.tools, pause: 0.02)
        Check.expectTrue(setup.isLaptop)
        setup.install()
        settle { steps.installs == 1 && !setup.isBusy }
        Check.expectEqual(steps.installs, 1)
        Check.expectEqual(setup.state, .ready)
    }
    Check.test("it waits for the helper to be switched on, then goes on by itself; Cancel stops it") {
        let steps = Steps()
        steps.helper = .notRegistered
        let setup = HomeSetup(tools: steps.tools, pause: 0.02)
        setup.install()
        settle(0.2) { false }
        Check.expectEqual(setup.state, .waitingForHelper)
        setup.cancel()
        steps.helper = .enabled
        settle(0.2) { false }
        Check.expectEqual(setup.state, .ready)
        Check.expectEqual(steps.installs, 0)
        steps.helper = .waitingForApproval
        setup.install()
        settle(0.1) { false }
        steps.helper = .enabled
        settle { steps.installs == 1 && !setup.isBusy }
        Check.expectEqual(steps.installs, 1)
        Check.expectEqual(setup.state, .ready)
    }
}

private func ownServerTests() {
    Check.test("installed, it's connected to and the steps show; a new address is said, only at home; removed, nothing stays") {
        let steps = Steps(), passwords = Kept(), defaults = Check.defaults("home-own"), server = QuietServer()
        let setup = HomeSetup(tools: steps.tools, pause: 0.02)
        let home = HomeServerController(defaults: defaults, passwords: passwords, interval: 0.05, setup: setup, make: { _, _, _ in server })
        var address = "192.168.1.5", network = "gw:home"
        home.lan = { [address] }
        home.network = { network }
        setup.install()
        settle { home.isSetUp && !setup.isBusy }
        Check.expectTrue(home.isOwn && home.showsGuide)
        Check.expectEqual(home.toldAddress, "192.168.1.5")
        Check.expectEqual(passwords.passwords, ["http://127.0.0.1:47053": "made here"])
        Check.expectFalse("\(defaults.dictionaryRepresentation())".contains("made here"), "the password is in the preferences")
        home.showGuide(false)
        home.setShown(true)
        // Taken to a café: that's another network's number, not a move.
        address = "10.0.0.9"; network = "gw:cafe"
        settle(0.3) { home.movedTo != nil }
        Check.expectTrue(home.movedTo == nil)
        address = "192.168.1.77"; network = "gw:home"
        settle { home.movedTo != nil }
        Check.expectEqual(home.movedTo, "192.168.1.77")
        // The steps then name the new one.
        home.showGuide(true)
        Check.expectEqual(home.toldAddress, "192.168.1.77")
        Check.expectTrue(home.movedTo == nil)
        // The app opened again knows it's its own.
        let again = HomeServerController(defaults: defaults, passwords: passwords, interval: 0.05, setup: HomeSetup(tools: steps.tools), make: { _, _, _ in server })
        Check.expectTrue(again.isOwn && again.showsGuide)
        // An update keeps the address and brings no steps back.
        home.showGuide(false)
        Check.expectFalse(home.canUpdate)
        server.version = "v0.9.0"
        settle { home.canUpdate }
        Check.expectTrue(home.canUpdate)
        setup.install()
        settle { !setup.isBusy }
        Check.expectFalse(home.showsGuide)
        // One that can't be removed stays connected.
        steps.removes = false
        setup.remove()
        settle { !setup.isBusy }
        Check.expectEqual(setup.state, .failed(.notRemoved))
        Check.expectTrue(home.isSetUp)
        steps.removes = true
        setup.remove()
        settle { !home.isSetUp }
        Check.expectFalse(home.isSetUp)
        Check.expectEqual(passwords.passwords, [:])
        Check.expectTrue(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("homeServer") })
        home.setShown(false)
    }
}

private func lostPasswordTests() {
    func make(_ name: String, _ steps: Steps, _ passwords: Kept, _ server: QuietServer) -> (HomeServerController, HomeSetup) {
        let setup = HomeSetup(tools: steps.tools, pause: 0.02)
        let home = HomeServerController(defaults: Check.defaults(name), passwords: passwords, interval: 0.02, setup: setup, make: { _, _, _ in server })
        home.lan = { ["192.168.1.5"] }
        home.network = { "gw:home" }
        return (home, setup)
    }
    Check.test("one that's slow to answer keeps its new password, and stays this Mac's own") {
        let steps = Steps(), passwords = Kept(), server = QuietServer()
        let (home, setup) = make("home-slow", steps, passwords, server)
        server.error = .noAnswer
        setup.install()
        settle { if case .failed = setup.state { return true } else { return false } }
        Check.expectEqual(setup.state, .failed(.noAnswer))
        Check.expectEqual(passwords.passwords, ["http://127.0.0.1:47053": "made here"])
        Check.expectTrue(home.isOwn && home.showsGuide)
        // Its password refused later: it can be made again, here.
        server.error = .wrongPassword
        home.setShown(true)
        settle { home.canSetUpAgain }
        Check.expectTrue(home.canSetUpAgain)
        server.error = nil
        setup.install()
        settle { !setup.isBusy && !home.canSetUpAgain }
        Check.expectEqual(setup.state, .ready)
        Check.expectFalse(home.canSetUpAgain)
        home.setShown(false)
    }
    Check.test("a locked keychain is said, and it can still be removed") {
        let steps = Steps(), passwords = Kept()
        passwords.isLocked = true
        let (home, setup) = make("home-locked", steps, passwords, QuietServer())
        setup.install()
        settle { if case .failed = setup.state { return true } else { return false } }
        Check.expectEqual(setup.state, .failed(.keychain))
        Check.expectTrue(home.isOwn)
        setup.remove()
        settle { !home.isSetUp }
        Check.expectFalse(home.isSetUp)
    }
    Check.test("on this Mac but not connected to: it can be set up again or removed, and another server stays connected") {
        let steps = Steps()
        steps.isInstalled = true
        let (home, setup) = make("home-found", steps, Kept(), QuietServer())
        Check.expectTrue(home.isInstalledHere && home.canSetUpAgain && !home.isOwn)
        home.connect(to: "https://dns.example.com", user: "me", password: "mine")
        settle { home.isSetUp }
        Check.expectFalse(home.canSetUpAgain)
        setup.remove()
        settle { !setup.isBusy }
        Check.expectTrue(home.isSetUp, "removing this Mac's own forgot the other one")
    }
    Check.test("a new router: the steps offer this network, and take it only when told") {
        let steps = Steps()
        let (home, setup) = make("home-router", steps, Kept(), QuietServer())
        setup.install()
        settle { home.isSetUp && !setup.isBusy }
        home.lan = { ["192.168.0.12"] }
        home.network = { "gw:new" }
        home.setShown(true)
        settle { home.elsewhere != nil }
        Check.expectEqual(home.elsewhere?.address, "192.168.0.12")
        Check.expectTrue(home.movedTo == nil)
        Check.expectEqual(home.toldAddress, "192.168.1.5")
        home.useThisNetwork()
        Check.expectEqual(home.toldAddress, "192.168.0.12")
        settle(0.2) { false }
        Check.expectTrue(home.elsewhere == nil && home.movedTo == nil)
        home.setShown(false)
    }
}

// MARK: The filter

private func filterTests() {
    Check.test("the filter never holds back the home server's own lookups, whatever its settings") {
        Check.expectEqual(FirewallPolicy.homeServerPath, HomeProgram.program)
        let company = FirewallRule(subject: .country, key: "US", title: "United States", action: .block)
        func flow(_ path: String) -> FlowFacts {
            FlowFacts(appKeys: [path], companyKey: "cloudflare", country: "US", address: "104.16.248.249", port: 443,
                      isApple: false, executablePaths: [path], hostname: "cloudflare-dns.com")
        }
        for policy in [FirewallPolicy(mode: .ask), FirewallPolicy(mode: .onlyAllowed), FirewallPolicy(rules: [company]),
                       FirewallPolicy(blocksEverything: true)] {
            Check.expectEqual(policy.decide(flow(HomeProgram.program)), .allow(.homeServer))
            // Only that one: a copy anywhere else is an app like any other.
            Check.expectFalse(policy.decide(flow("/Users/someone/AdGuardHome")).allows)
        }
    }
}
