import Foundation
@testable import HomeServer
@testable import NetworkMonitorCore

/// Names for the devices nobody named (#1089), and this Mac's virtual
/// machines in one row (#1085).
func runHomeNamesTests() {
    Check.suite("What the home's devices are called (#1089)") {
        answerTests()
        guessTests()
        neighborTests()
        pageTests()
    }
}

private func label(_ name: String...) -> [UInt8] { name.flatMap { [UInt8($0.utf8.count)] + Array($0.utf8) } + [0] }

/// One answer: records of an owner, a type and what's in it.
private func answer(_ records: [([UInt8], UInt8, [UInt8])]) -> Data {
    var bytes: [UInt8] = [0, 0, 0x84, 0, 0, 0, 0, UInt8(records.count), 0, 0, 0, 0]
    for (owner, type, value) in records { bytes += owner + [0, type, 0, 1, 0, 0, 0, 10, 0, UInt8(value.count)] + value }
    return Data(bytes)
}
private let host = label("109", "1", "168", "192", "in-addr", "arpa")

private func answerTests() {
    Check.test("a device is asked for its address's name and its services, in one packet") {
        guard let packet = HomeNameQuery.packet(for: "192.168.1.109") else { return Check.expectTrue(false, "no packet") }
        Check.expectEqual(Array(packet.prefix(6)), [0, 0, 0, 0, 0, 8])
        Check.expectTrue(packet.range(of: Data(host + [0, 12, 0x80, 1])) != nil)
        Check.expectTrue(HomeNameQuery.packet(for: "fe80::1") == nil)
        Check.expectTrue(HomeNameQuery.packet(for: "somewhere") == nil)
    }
    Check.test("the name its owner gave comes before its host's, and a cast device's is in its text") {
        let plain = answer([(host, 12, label("Mias-iPhone", "local"))])
        Check.expectEqual(HomeNameQuery.name(in: [plain]), "Mias iPhone")
        let airplay = answer([(label("_airplay", "_tcp", "local"), 12, label("Kitchen Speaker", "_airplay", "_tcp", "local"))])
        Check.expectEqual(HomeNameQuery.name(in: [plain, airplay]), "Kitchen Speaker")
        let raop = answer([(label("_raop", "_tcp", "local"), 12, label("CABF4CF7B352@Hall", "_raop", "_tcp", "local"))])
        Check.expectEqual(HomeNameQuery.name(in: [raop]), "Hall")
        let cast = answer([(label("_googlecast", "_tcp", "local"), 12, label("Chromecast-0123456789abcdef", "_googlecast", "_tcp", "local")),
                           (label("Chromecast-0123456789abcdef", "_googlecast", "_tcp", "local"), 16, label("id=0", "fn=Bedroom TV").dropLast())])
        Check.expectEqual(HomeNameQuery.name(in: [cast]), "Bedroom TV")
        let group = answer([(label("x", "_googlecast", "_tcp", "local"), 16, label("md=Google Cast Group", "fn=Whole house").dropLast()),
                            (label("y", "_googlecast", "_tcp", "local"), 16, label("md=Nest", "fn=Kitchen").dropLast())])
        Check.expectEqual(HomeNameQuery.name(in: [group]), "Kitchen", "not the group it leads")
        let shared = answer([(label("_ipp", "_tcp", "local"), 12, label("Printer @ Office", "_ipp", "_tcp", "local"))])
        Check.expectTrue(HomeNameQuery.name(in: [shared]) == nil, "a printer it shares isn't its name")
    }
    Check.test("a name from the network is one plain, short line, or none") {
        Check.expectEqual(HomeNameQuery.clean(" Living\n\u{202E}room\u{7} "), "Living room")
        Check.expectEqual(HomeNameQuery.clean(String(repeating: "z", count: 90))?.count, 60)
        for junk in ["", " ", "localhost", "android-3f2a9c81d0e4b7a6", "1A5951B0-D1AA-4B9A-9E4D-F36EC6040033", "192"] {
            Check.expectTrue(HomeNameQuery.clean(junk) == nil, junk)
        }
        Check.expectEqual(HomeNameQuery.clean("Ada"), "Ada", "short, and all letters a number can have")
    }
    Check.test("a broken answer is nothing, wherever it's cut, and one that points at itself ends") {
        let whole = answer([(host, 12, label("Mias-iPhone", "local")), (label("_hap", "_tcp", "local"), 16, [200, 1])])
        for end in 0..<whole.count { _ = HomeNameQuery.name(in: [Data(whole.prefix(end))]) }
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            var bytes = Array(whole)
            for _ in 0..<4 { bytes[Int.random(in: 0..<bytes.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            _ = HomeNameQuery.name(in: [Data(bytes)])
        }
        Check.expectTrue(HomeNameQuery.records([0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0xC0, 12]).isEmpty)
    }
}

private func guessTests() {
    Check.test("what only one kind of device asks for says what it is") {
        Check.expectEqual(HomeKind.of(["example.com", "a.np.playstation.net"]), .playStation)
        Check.expectTrue(HomeKind.of(["playstation.com", "notplaystation.net"]) == nil)
        Check.expectEqual(HomeKind.of(["captive.apple.com", "a.np.playstation.net"]), .apple, "a phone with the console's app")
        Check.expectTrue(HomeKind.of(["captive.apple.com", "www.msftconnecttest.com"]) == nil, "two answers are none")
    }
    Check.test("only a number that's at home is ever asked") {
        for home in ["10.0.0.4", "172.16.0.4", "192.168.1.4"] { Check.expectTrue(HomeLook.canAsk(home), home) }
        for other in ["203.0.113.7", "172.32.0.1", "127.0.0.1", "fe80::1", "192.168.1", ""] { Check.expectFalse(HomeLook.canAsk(other), other) }
    }
    Check.test("while macOS holds the local network back, asking ends nothing (#1091)") {
        guard let socket = HomeLook.line(to: "127.0.0.1", port: 9) else { return Check.expectTrue(false, "no socket") }
        defer { close(socket) }
        // As macOS leaves it: writing raises SIGPIPE, which ends the suite too.
        shutdown(socket, SHUT_WR)
        Check.expectEqual(send(socket, "x", 1, 0), -1)
        Check.expectEqual(errno, EPIPE)
    }
    Check.test("a maker by the name people know; one of parts, or one made up for privacy, says nothing") {
        Check.expectEqual(HomeMakers.read("Beijing Xiaomi Mobile Software Co., Ltd").maker, "Xiaomi")
        Check.expectEqual(HomeMakers.read("Apple, Inc.").maker, "Apple")
        Check.expectEqual(HomeMakers.read("Hewlett Packard").maker, "HP")
        Check.expectTrue(HomeMakers.read("Hewlett Packard Enterprise").maker == nil)
        Check.expectTrue(HomeMakers.read("Pineapple Networks").maker == nil)
        Check.expectEqual(HomeMakers.read("Espressif Inc.").kind, .smartHome)
        Check.expectTrue(HomeMakers.read("FN-LINK TECHNOLOGY Ltd.").maker == nil)
        Check.expectEqual(HomeMakers.prefix("0:3:93:9:eb:58"), "000393")
        Check.expectTrue(HomeMakers.prefix("ca:d9:9b:b2:c7:a9") == nil)
    }
    Check.test("the list macOS comes with is read, and a Mac without it goes on") {
        let apple = "00:03:93:01:02:03"
        if FileManager.default.fileExists(atPath: HomeMakers.list) {
            Check.expectEqual(HomeMakers.companies(of: [apple])[apple].flatMap { HomeMakers.read($0).maker }, "Apple")
        }
        Check.expectTrue(HomeMakers.companies(of: [apple], list: "/nowhere").isEmpty)
    }
    Check.test("its own name, then a kind, then its maker; and a phone runs what its maker sold") {
        Check.expectEqual(HomeFacts(own: "Hall", kind: .playStation, maker: "Sony").name, .own("Hall"))
        Check.expectEqual(HomeFacts(kind: .playStation, maker: "Sony").name, .kind(.playStation))
        Check.expectEqual(HomeFacts(kind: .android, maker: "Xiaomi").name, .maker("Xiaomi"))
        Check.expectEqual(HomeFacts(kind: .smartHome).name, .kind(.smartHome))
        Check.expectTrue(HomeFacts().name == nil)
    }
    Check.test("asleep, it keeps its name; another device at its address doesn't get it") {
        let phone = HomeFacts(own: "Phone", hardware: "aa")
        Check.expectEqual(phone.updated(with: HomeFacts(kind: .apple)).own, "Phone")
        Check.expectTrue(phone.updated(with: HomeFacts(hardware: "bb")).own == nil)
        let later = Date().addingTimeInterval(20 * 86400)
        Check.expectEqual(phone.updated(with: HomeFacts(hardware: "aa"), now: later).own, "Phone")
        Check.expectTrue(phone.updated(with: HomeFacts(), now: later).own == nil, "it can't be told to be the same")
        let console = HomeFacts(kind: .playStation, maker: "Sony", hardware: "cc")
        Check.expectEqual(console.updated(with: HomeFacts()).name, .kind(.playStation))
        Check.expectTrue(console.updated(with: HomeFacts(), now: later).name == nil, "nor a guess")
    }
}

private let bridge = """
    en0: flags=8863<UP> mtu 1500
    \tinet 192.168.1.5 netmask 0xffffff00 broadcast 192.168.1.255
    bridge0: flags=8863<UP> mtu 1500
    \tmember: en1 flags=3<LEARNING,DISCOVER>
    bridge100: flags=8a63<UP> mtu 1500
    \tinet 192.168.64.1 netmask 0xffffff00 broadcast 192.168.64.255
    \tmember: vmenet0 flags=20803<LEARNING,DISCOVER,PRIVATE,VIRTIO>
    bridge101: flags=8a63<UP> mtu 1500
    \tmember: ap1 flags=3<LEARNING,DISCOVER>
    """

private func neighborTests() {
    Check.test("who is at home, and who is inside this Mac") {
        let around = HomeNeighbors(arp: """
            ? (192.168.1.1) at 0:0:5e:0:53:2a on en0 ifscope [ethernet]
            ? (192.168.1.5) at 0:0:5e:0:53:5 on en0 ifscope permanent [ethernet]
            ? (192.168.1.9) at (incomplete) on en0 ifscope [ethernet]
            ? (192.168.64.3) at fa:5f:d8:b2:7a:e8 on bridge100 ifscope [bridge]
            ? (192.168.2.3) at fa:5f:d8:b2:7a:e9 on bridge101 ifscope [bridge]
            """, ndp: """
            Neighbor                                Linklayer Address  Netif Expire    St Flgs Prbs
            fe80::1%lo0                             (incomplete)         lo0 permanent R
            fe80::cc8:bfaa:928d:5de4%en0            ca:d9:9b:b2:c7:a9    en0 23h57m41s S
            fe80::18bc:6f0:c469:49d9%bridge100      fa:5f:d8:b2:7a:e8 bridge100 23h59m59s S
            """, ifconfig: bridge)
        Check.expectEqual(around.devices.count, 5)
        Check.expectEqual(around.devices["192.168.1.1"]?.hardware, "00:00:5e:00:53:2a")
        Check.expectEqual(around.inside, ["bridge100"])
        Check.expectEqual(around.isOutside("192.168.64.3"), false)
        Check.expectEqual(around.isOutside("192.168.2.3"), true, "a device that shares this Mac's connection")
        Check.expectEqual(around.isOutside("fe80::cc8:bfaa:928d:5de4"), true)
        Check.expectEqual(around.isOutside("fe80::18bc:6f0:c469:49d9"), false)
        Check.expectTrue(around.isOutside("192.168.1.9") == nil)
        Check.expectTrue(around.canSee)
        let hidden = HomeNeighbors(arp: "", ndp: "fe80::842f%bridge100 86:2f:57:f3:95:64 bridge100 permanent R", ifconfig: bridge)
        Check.expectFalse(hidden.canSee, "only this Mac's own")
    }
}

// MARK: The page

private final class Home: HomeControl {
    var devices: [(String, String)] = [], names: [String: [String]] = [:]
    var start = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
    func status() async throws -> HomeStatus { HomeStatus(version: "v0.107.60", isBlocking: true) }
    func namedDevices() async throws -> [String: [String]] { names }
    func keepsLog() async throws -> Bool { true }
    func log(olderThan: String?, limit: Int) async throws -> HomeLogPage {
        HomeLogPage(lookups: devices.enumerated().map { index, device in
            HomeLookup(time: LogTime(seconds: start + index), device: device.0, name: names.first { $0.value.contains(device.0) }?.key ?? "",
                       site: device.1, outcome: index == 0 ? .blocked : .opened)
        }.reversed(), older: nil)
    }
    var written: [String] = []
    func rules() async throws -> [String] { written }
    func setRules(_ rules: [String]) async throws {}
    func isFiltering(_ device: String) async throws -> Bool { true }
    func isBlocked(_ site: String, for address: String) async throws -> Bool { false }
    func pause(for seconds: TimeInterval) async throws {}
    func resume() async throws {}
    func services() async throws -> HomeServices { HomeServices(all: [], everywhere: [], own: [:]) }
    var told: [HomeWho] = []
    func setService(_ id: String, blocked: Bool, for who: HomeWho) async throws { told.append(who) }
    func setName(_ name: String, of device: String, at address: String) async throws { names[name] = [address] }
}

private struct Passwords: HomePasswordStore {
    func password(for account: String) -> String? { "x" }
    func set(_ password: String, for account: String) -> Bool { true }
    func remove(_ account: String) {}
}

private func settle(_ limit: TimeInterval = 8, until isSo: () -> Bool) {
    let end = Date().addingTimeInterval(limit)
    while !isSo(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

private func pageTests() {
    func make(_ defaults: UserDefaults, _ server: Home, own: Bool = true, look: @escaping HomeServerController.Look) -> HomeServerController {
        defaults.set(own ? "http://127.0.0.1:47053" : "http://192.168.1.20:3000", forKey: HomeServerController.addressKey)
        defaults.set("gw:home", forKey: HomeServerController.networkKey)
        if own {
            defaults.set("192.168.1.5", forKey: HomeServerController.toldKey)
            defaults.set("gw:home", forKey: HomeServerController.toldNetworkKey)
        }
        let home = HomeServerController(defaults: defaults, passwords: Passwords(), interval: 0.05, look: look, make: { _, _, _ in server })
        home.network = { "gw:home" }
        home.lan = { ["192.168.1.5"] }
        return home
    }
    func names(_ home: HomeServerController) -> [String: String] {
        Dictionary((home.report?.devices ?? []).map { ($0.address, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    Check.test("every device is named by itself; one renamed keeps the name it was given") {
        let defaults = Check.defaults("home-names"), server = Home()
        server.devices = [("192.168.1.30", "a.example"), ("192.168.1.31", "a.example"), ("192.168.1.32", "x.np.playstation.net"),
                          ("192.168.1.33", "a.example"), ("192.168.1.5", "a.example")]
        var asked: [String] = []
        let home = make(defaults, server) { addresses in
            asked += addresses
            return (["192.168.1.30": HomeFacts(own: "Mias iPhone"), "192.168.1.31": HomeFacts(maker: "Xiaomi")], true)
        }
        home.setShown(true)
        settle { names(home)["192.168.1.30"] == "Mias iPhone" }
        Check.expectEqual(names(home), ["192.168.1.30": "Mias iPhone", "192.168.1.31": "Xiaomi device", "192.168.1.32": "PlayStation",
                                        "192.168.1.33": "192.168.1.33", "192.168.1.5": "This Mac"])
        let origins = Dictionary((home.report?.devices ?? []).map { ($0.address, $0.origin) }, uniquingKeysWith: { a, _ in a })
        Check.expectEqual(origins["192.168.1.30"], .itself)
        Check.expectEqual(origins["192.168.1.31"], .guess)
        Check.expectEqual(origins["192.168.1.33"], HomeDevice.Origin.none)
        Check.expectFalse(asked.contains("192.168.1.5"), "this Mac isn't asked")
        guard let phone = home.report?.devices.first(where: { $0.address == "192.168.1.30" }) else { return }
        settle { home.canChange }
        home.beginNaming(phone)
        Check.expectEqual(home.typedName, "Mias iPhone", "what it's called now is there to change")
        home.typedName = "Mia's phone"
        home.setName(of: phone)
        settle { names(home)["192.168.1.30"] == "Mia's phone" }
        Check.expectEqual(names(home)["192.168.1.30"], "Mia's phone")
        Check.expectEqual(home.report?.devices.first { $0.address == "192.168.1.30" }?.origin, .hand)
        home.setShown(false)

        // Opened again, with every device asleep.
        server.names = [:]
        let again = make(defaults, server) { _ in ([:], true) }
        again.setShown(true)
        settle { again.report != nil }
        Check.expectEqual(names(again)["192.168.1.30"], "Mias iPhone")

        // A guess never becomes the name on the server.
        settle { again.canChange }
        if let guess = again.report?.devices.first(where: { $0.address == "192.168.1.31" }) {
            again.setService(HomeService(id: "video", name: "Video"), blocked: true, for: .device(guess.id), on: guess)
            settle { !server.told.isEmpty }
            Check.expectEqual(server.told, [.device("192.168.1.31")])
            Check.expectEqual(Array(server.names.keys), ["192.168.1.31"])
            settle(0.3) { false }
            Check.expectEqual(names(again)["192.168.1.31"], "Xiaomi device")
        }
        again.disconnect()
        Check.expectTrue(defaults.data(forKey: HomeServerController.namesKey) == nil, "forgotten with the server")
    }
    Check.test("on another network, no device is asked for its name") {
        let server = Home()
        server.devices = [("192.168.1.30", "a.example")]
        var asked = 0
        let home = make(Check.defaults("home-names-away"), server) { _ in asked += 1; return ([:], true) }
        home.network = { "gw:café" }
        home.setShown(true)
        settle { home.report != nil }
        settle(0.4) { false }
        Check.expectEqual(asked, 0)
        home.disconnect()
    }
    Check.test("this Mac's virtual machines are one row, and a phone on IPv6 has its own (#1085)") {
        let server = Home()
        server.devices = [("192.168.64.3", "a.example"), ("192.168.64.9", "a.example"), ("fe80::18bc", "b.example"), ("fe80::gone", "b.example"),
                          ("fe80::cc8", "a.example"), ("192.168.1.30", "a.example")]
        let facts = ["192.168.64.3": HomeFacts(isOutside: false), "fe80::18bc": HomeFacts(isOutside: false),
                     "fe80::cc8": HomeFacts(own: "Phone", isOutside: true)]
        let home = make(Check.defaults("home-machines"), server) { _ in (facts, true) }
        home.setShown(true)
        settle { home.report?.devices.count == 3 }
        Check.expectEqual(home.report?.devices.map(\.name).sorted(), ["192.168.1.30", "Phone", "Virtual machines"])
        guard let row = home.report?.devices.first(where: { $0.origin == .machines }) else { return Check.expectTrue(false, "no row") }
        Check.expectEqual([row.lookups, row.blocked], [4, 1])
        Check.expectEqual(row.sites.map(\.name), ["a.example", "b.example"])
        Check.expectEqual(home.report?.lookups, 6)
        Check.expectFalse(home.others.contains { $0.origin == .machines }, "they aren't a device that tried it")
        home.chosen = "192.168.1.30"
        home.panel = .services
        home.chosen = HomeReport.machines
        Check.expectEqual(home.panel, .day, "they have no services of their own")
        // One with a choice of its own keeps its row, where it can be undone.
        var rules = HomeRules()
        rules.set(.block, "a.example", for: .device("192.168.64.9"))
        server.written = rules.lines
        settle { home.report?.devices.contains { $0.address == "192.168.64.9" } == true }
        Check.expectEqual(home.report?.devices.count, 4)
        server.written = []
        home.disconnect()

        // At home with numbers like theirs, a device is a device.
        let near = make(Check.defaults("home-machines-near"), server) { _ in ([:], false) }
        near.lan = { ["192.168.68.10"] }
        near.setShown(true)
        settle { near.report?.devices.contains { $0.address == "192.168.64.3" } == true }
        Check.expectTrue(near.report?.devices.contains { $0.address == "192.168.64.3" } == true)
        near.disconnect()

        // With a server elsewhere they're devices like any other; where the
        // Mac can't see who's there, one on IPv6 isn't taken for one.
        let far = make(Check.defaults("home-machines-far"), server, own: false) { _ in ([:], true) }
        far.setShown(true)
        settle { far.report != nil }
        settle(0.3) { false }
        Check.expectEqual(far.report?.devices.count, 6)
        far.disconnect()
        let blind = make(Check.defaults("home-machines-blind"), server) { _ in ([:], false) }
        blind.setShown(true)
        settle { blind.report != nil }
        settle(0.3) { false }
        Check.expectEqual(blind.report?.devices.count, 5)
        blind.disconnect()
    }
}
