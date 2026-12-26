import Foundation

/// What a device is, from the services only that kind asks for (#1089).
public enum HomeKind: String, Codable, CaseIterable {
    case playStation, nintendo, samsungTV, lgTV, roku, amazon
    case smartHome
    case windows, android, apple

    /// What a phone or a computer runs. It may have the app of a TV or a plug
    /// too, and ask what they ask.
    private var isSystem: Bool { [.windows, .android, .apple].contains(self) }
    /// Its maker says more than these do: a Xiaomi phone is an Android one.
    var isBroad: Bool { isSystem || self == .smartHome }

    /// Names a person's browser doesn't look up by visiting a website.
    private static let signs: [(HomeKind, [String])] = [
        (.playStation, ["playstation.net"]),
        (.nintendo, ["srv.nintendo.net", "cdn.nintendo.net", "nintendowifi.net"]),
        (.samsungTV, ["samsungcloudsolution.com", "samsungcloudsolution.net", "samsungotn.net"]),
        (.lgTV, ["lgtvsdp.com", "lgtvcommon.com", "lgsmartad.com"]),
        (.roku, ["logs.roku.com", "sr.roku.com"]),
        (.amazon, ["fireoscaptiveportal.com"]),
        (.smartHome, ["tuyaeu.com", "tuyaus.com", "tuyacn.com", "iotbing.com", "io.mi.com"]),
        (.windows, ["msftconnecttest.com", "msftncsi.com", "windowsupdate.com"]),
        (.android, ["connectivitycheck.gstatic.com", "connectivitycheck.android.com", "android.apis.google.com"]),
        (.apple, ["captive.apple.com", "gdmf.apple.com", "push.apple.com", "mask.icloud.com"]),
    ]

    /// Nil when nothing says, or when two things do.
    public static func of(_ sites: [String]) -> HomeKind? {
        let found = signs.filter { _, ends in sites.contains { site in ends.contains { site == $0 || site.hasSuffix("." + $0) } } }.map(\.0)
        let systems = found.filter(\.isSystem), candidates = systems.isEmpty ? found : systems
        return candidates.count == 1 ? candidates[0] : nil
    }
}

/// What's known of an address at home besides its lookups. Kept between
/// readings, so that a phone that's asleep keeps its name.
public struct HomeFacts: Codable, Equatable {
    /// What the device calls itself.
    public private(set) var own: String?
    public var kind: HomeKind? { didSet { if kind != nil { kindAt = Date() } } }
    public private(set) var maker: String?
    /// Its hardware address: when it's another one, so is the device.
    public private(set) var hardware: String?
    /// When each was last found out.
    private var ownAt = Date(), kindAt = Date(), hardwareAt = Date()
    /// Whether it was seen on the home's network, or on one inside this Mac.
    public private(set) var isOutside: Bool?

    public init(own: String? = nil, kind: HomeKind? = nil, maker: String? = nil, hardware: String? = nil, isOutside: Bool? = nil) {
        self.own = own
        self.kind = kind
        self.maker = maker
        self.hardware = hardware
        self.isOutside = isOutside
    }

    /// With what was just found out. A device that didn't answer keeps its
    /// name: for good while it's known to be the same one, for two weeks when
    /// that can't be told, as its address can be given to another.
    public func updated(with new: HomeFacts, now: Date = Date()) -> HomeFacts {
        if let was = hardware, let other = new.hardware, was != other { return new }
        let isSame = new.hardware != nil && new.hardware == hardware
        func stays(_ found: Date) -> Bool { isSame || now.timeIntervalSince(found) < 14 * 86400 }
        var facts = new
        if new.own == nil, stays(ownAt) { (facts.own, facts.ownAt) = (own, ownAt) }
        if new.kind == nil, stays(kindAt) { (facts.kind, facts.kindAt) = (kind, kindAt) }
        if new.hardware == nil, stays(hardwareAt) { (facts.hardware, facts.maker, facts.hardwareAt) = (hardware, maker, hardwareAt) }
        facts.isOutside = new.isOutside ?? isOutside
        return facts
    }

    public enum Name: Equatable {
        case own(String)
        case kind(HomeKind)
        case maker(String)
    }

    public var name: Name? {
        if let own { return .own(own) }
        if let kind, !kind.isBroad { return .kind(kind) }
        if let maker { return .maker(maker) }
        return kind.map { .kind($0) }
    }
}

// MARK: Asking a device its name

/// Bonjour's question, sent to one device and nobody else: what's the name of
/// this address, and of what you offer? Phones, Macs, speakers and TVs answer.
public enum HomeNameQuery {
    /// Where a name given by its owner is likeliest, the best first.
    static let services = ["_googlecast", "_airplay", "_companion-link", "_androidtvremote2", "_raop", "_hap", "_ipp"]
    private static let pointer = 12, text = 16

    public static func packet(for address: String) -> Data? {
        var four = in_addr()
        guard inet_pton(AF_INET, address, &four) == 1 else { return nil }
        let reversed = address.split(separator: ".").reversed().map(String.init) + ["in-addr", "arpa"]
        let names = [reversed] + services.map { [$0, "_tcp", "local"] }
        var bytes: [UInt8] = [0, 0, 0, 0, 0, UInt8(names.count), 0, 0, 0, 0, 0, 0]
        for name in names {
            for label in name { bytes.append(UInt8(label.utf8.count)); bytes += Array(label.utf8) }
            // A pointer, in the internet class, answered to whoever asks.
            bytes += [0, 0, UInt8(pointer), 0x80, 1]
        }
        return Data(bytes)
    }

    /// The best name in what it answered.
    public static func name(in answers: [Data]) -> String? {
        var found: [(rank: Int, name: String)] = []
        for (owner, type, value) in answers.flatMap({ records(Array($0)) }) {
            switch (type, value) {
            case (pointer, .name(let labels)):
                guard let first = labels.first else { continue }
                if owner.suffix(2) == ["in-addr", "arpa"] {
                    // A host's name has no spaces: they're dashes there.
                    found.append((services.count, first.replacingOccurrences(of: "-", with: " ")))
                } else if let service = owner.first, let rank = services.firstIndex(of: service) {
                    // Cast has a number there, and its name in the text below.
                    if service == "_googlecast" { continue }
                    // A printer another computer shares isn't that computer.
                    if service == "_ipp", first.contains(" @ ") { continue }
                    found.append((rank, service == "_raop" ? first.split(separator: "@", maxSplits: 1).last.map(String.init) ?? "" : first))
                }
            case (text, .texts(let texts)) where owner.dropFirst().first == "_googlecast":
                // The speaker that leads a group answers for the group too.
                guard !texts.contains("md=Google Cast Group") else { continue }
                if let name = texts.first(where: { $0.hasPrefix("fn=") }) { found.append((0, String(name.dropFirst(3)))) }
            default: continue
            }
        }
        return found.sorted { $0.rank < $1.rank }.lazy.compactMap { clean($0.name) }.first
    }

    /// The name comes from the device: a line of plain text, not too long, and
    /// one a person could have given it.
    static func clean(_ name: String) -> String? {
        let hidden: Set<Unicode.GeneralCategory> = [.control, .format, .privateUse, .surrogate, .unassigned, .lineSeparator, .paragraphSeparator]
        let shown = String(String.UnicodeScalarView(name.unicodeScalars.map { $0.properties.isWhitespace ? " " : $0 }
            .filter { !hidden.contains($0.properties.generalCategory) }))
        let words = shown.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let short = String(words.prefix(60)).trimmingCharacters(in: .whitespaces)
        let joined = short.lowercased().replacingOccurrences(of: "android", with: "").filter { $0 != " " && $0 != "-" }
        let isNumber = joined.allSatisfy(\.isHexDigit) && (joined.count >= 8 || joined.allSatisfy(\.isNumber))
        return short.isEmpty || isNumber || short.lowercased() == "localhost" ? nil : short
    }

    // MARK: Reading an answer

    enum Value { case name([String]), texts([String]) }

    /// Anyone on the network can have sent it: every length is checked.
    static func records(_ bytes: [UInt8]) -> [(owner: [String], type: Int, value: Value)] {
        func number(_ at: Int) -> Int? { at + 1 < bytes.count ? Int(bytes[at]) << 8 | Int(bytes[at + 1]) : nil }
        func name(_ start: Int) -> (labels: [String], end: Int)? {
            var at = start, end: Int?, labels: [String] = [], jumps = 0
            while at < bytes.count {
                let length = Int(bytes[at])
                if length == 0 { return (labels, end ?? at + 1) }
                if length >= 0xC0 {
                    guard let to = number(at), jumps < 16 else { return nil }
                    end = end ?? at + 2
                    jumps += 1
                    at = to & 0x3FFF
                } else {
                    guard length < 64, at + 1 + length <= bytes.count, labels.count < 128 else { return nil }
                    labels.append(String(decoding: bytes[(at + 1)..<(at + 1 + length)], as: UTF8.self))
                    at += 1 + length
                }
            }
            return nil
        }
        guard let questions = number(4), let a = number(6), let b = number(8), let c = number(10) else { return [] }
        var at = 12
        for _ in 0..<questions {
            guard let end = name(at)?.end else { return [] }
            at = end + 4
        }
        var found: [(owner: [String], type: Int, value: Value)] = []
        for _ in 0..<min(a + b + c, 200) {
            guard let (owner, end) = name(at), let type = number(end), let length = number(end + 8) else { break }
            let start = end + 10
            guard start + length <= bytes.count else { break }
            if type == pointer, let (labels, _) = name(start) { found.append((owner, type, .name(labels))) }
            if type == text {
                var texts: [String] = [], next = start
                while next < start + length {
                    let size = Int(bytes[next])
                    guard next + 1 + size <= start + length else { break }
                    texts.append(String(decoding: bytes[(next + 1)..<(next + 1 + size)], as: UTF8.self))
                    next += 1 + size
                }
                found.append((owner, type, .texts(texts)))
            }
            at = start + length
        }
        return found
    }
}

// MARK: Its maker

/// The maker of a device, from its hardware address. macOS comes with the
/// public list of who has which numbers, so the app carries none.
public enum HomeMakers {
    static let list = "/System/Library/Frameworks/AudioVideoBridging.framework/Versions/A/Resources/oui.plist"

    /// The companies people know, by the name on the device. A maker of parts,
    /// found inside anything, says nothing.
    private static let known: [(String, String)] = [
        ("apple", "Apple"), ("samsung electronics", "Samsung"), ("huawei", "Huawei"), ("honor device", "Honor"), ("xiaomi", "Xiaomi"),
        ("oppo", "OPPO"), ("vivo mobile", "vivo"), ("oneplus", "OnePlus"), ("realme", "realme"), ("google", "Google"), ("nest labs", "Google"),
        ("amazon technologies", "Amazon"), ("microsoft", "Microsoft"), ("sony interactive", "PlayStation"), ("sony", "Sony"),
        ("lg electronics", "LG"), ("motorola mobility", "Motorola"), ("hmd global", "Nokia"), ("htc", "HTC"), ("asustek", "ASUS"),
        ("dell inc", "Dell"), ("hewlett packard enterprise", ""), ("hewlett packard", "HP"), ("hp inc", "HP"), ("lenovo", "Lenovo"),
        ("acer", "Acer"), ("micro-star", "MSI"), ("canon", "Canon"), ("seiko epson", "Epson"), ("brother", "Brother"), ("kyocera", "Kyocera"),
        ("tp-link", "TP-Link"), ("tenda", "Tenda"), ("netgear", "NETGEAR"), ("d-link", "D-Link"), ("ubiquiti", "Ubiquiti"),
        ("avm", "FRITZ!"), ("eero", "eero"), ("zyxel", "Zyxel"), ("roku", "Roku"), ("sonos", "Sonos"), ("bose", "Bose"),
        ("signify", "Philips Hue"), ("philips lighting", "Philips Hue"), ("philips", "Philips"), ("hangzhou hikvision", "Hikvision"),
        ("zhejiang dahua", "Dahua"), ("ring llc", "Ring"), ("arlo", "Arlo"), ("wyze", "Wyze"), ("ecobee", "ecobee"), ("synology", "Synology"),
        ("qnap", "QNAP"), ("western digital", "Western Digital"), ("raspberry pi", "Raspberry Pi"), ("nintendo", "Nintendo"),
        ("valve", "Valve"), ("panasonic", "Panasonic"), ("tcl", "TCL"), ("hisense", "Hisense"), ("shenzhen skyworth", "Skyworth"),
        ("vizio", "VIZIO"), ("sharp", "Sharp"), ("harman", "Harman"), ("yamaha", "Yamaha"), ("garmin", "Garmin"), ("fitbit", "Fitbit"),
        ("withings", "Withings"), ("irobot", "iRobot"), ("beijing roborock", "Roborock"), ("ecovacs", "Ecovacs"), ("dyson", "Dyson"),
        ("gd midea", "Midea"), ("miele", "Miele"), ("tecno mobile", "TECNO"), ("infinix", "Infinix"), ("itel mobile", "itel"),
        ("zte", "ZTE"), ("shelly", "Shelly"), ("allterco", "Shelly"), ("belkin", "Belkin"), ("logitech", "Logitech"), ("nvidia", "NVIDIA"),
    ]
    /// What's in plugs, bulbs and sensors, whoever sold them.
    private static let smart = ["espressif", "tuya", "beken", "bouffalo"]

    public static func read(_ company: String) -> (maker: String?, kind: HomeKind?) {
        let company = company.lowercased()
        func names(_ part: String) -> Bool {
            company.range(of: #"(^|[^a-z])"# + NSRegularExpression.escapedPattern(for: part) + "([^a-z]|$)", options: .regularExpression) != nil
        }
        if smart.contains(where: names) { return (nil, .smartHome) }
        let maker = known.first { names($0.0) }?.1
        return (maker?.isEmpty == true ? nil : maker, nil)
    }

    /// The first half of an address; nil for one made up for privacy, as
    /// phones do, which is nobody's.
    static func prefix(_ hardware: String) -> String? {
        let parts = hardware.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard parts.count == 6, parts[0] & 0b11 == 0 else { return nil }
        return parts.prefix(3).map { String(format: "%02X", $0) }.joined()
    }

    /// The companies of these addresses. The list is read, then let go.
    static func companies(of hardware: Set<String>, list: String = list) -> [String: String] {
        let wanted = hardware.compactMap { address in prefix(address).map { (address, $0) } }
        guard !wanted.isEmpty, let data = FileManager.default.contents(atPath: list),
              let all = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] else { return [:] }
        return Dictionary(wanted.compactMap { address, prefix in all[prefix].map { (address, $0) } }, uniquingKeysWith: { a, _ in a })
    }
}

// MARK: What's around this Mac

/// The devices this Mac has spoken to, and the networks inside it.
public struct HomeNeighbors: Equatable {
    public struct Neighbor: Equatable { public let hardware: String; public let interface: String }
    /// By address, without the interface macOS adds to it.
    public private(set) var devices: [String: Neighbor] = [:]
    /// Interfaces only virtual machines are on.
    public private(set) var inside: Set<String> = []

    /// From what `arp -an`, `ndp -an` and `ifconfig` print.
    public init(arp: String, ndp: String, ifconfig: String) {
        for line in arp.split(separator: "\n") {
            // ? (192.168.1.1) at 0:0:5e:0:53:2a on en0 ifscope [ethernet]
            let words = line.split(separator: " ").map(String.init)
            // This Mac's own are permanent, and shown even when the rest is hidden.
            guard words.count > 5, words[2] == "at", words[4] == "on", !words.contains("permanent") else { continue }
            add(words[1].trimmingCharacters(in: CharacterSet(charactersIn: "()")), words[3], words[5])
        }
        for line in ndp.split(separator: "\n") {
            // fe80::1%en0   0:0:5e:0:53:2a   en0 23h57m41s S
            let words = line.split(separator: " ").map(String.init)
            guard words.count > 3, words[3] != "permanent" else { continue }
            add(words[0].split(separator: "%").first.map(String.init) ?? "", words[1], words[2])
        }
        var name = "", members: [String: [String]] = [:]
        for line in ifconfig.split(separator: "\n") {
            if line.first?.isWhitespace == false { name = line.split(separator: ":").first.map(String.init) ?? "" }
            let words = line.split(whereSeparator: \.isWhitespace)
            if words.first == "member:", words.count > 1 { members[name, default: []].append(String(words[1])) }
        }
        // Internet Sharing makes the same kind of bridge, for real devices.
        inside = Set(members.filter { $0.value.allSatisfy { $0.hasPrefix("vmenet") } }.keys)
    }

    private mutating func add(_ address: String, _ hardware: String, _ interface: String) {
        let parts = hardware.split(separator: ":")
        guard parts.count == 6 else { return }
        devices[address] = Neighbor(hardware: parts.map { $0.count == 1 ? "0\($0)" : String($0) }.joined(separator: ":").lowercased(), interface: interface)
    }

    /// Whether macOS showed any device at home: it hides them from apps.
    var canSee: Bool { devices.values.contains { !inside.contains($0.interface) } }

    /// Nil when it isn't known.
    func isOutside(_ address: String) -> Bool? { devices[address].map { !inside.contains($0.interface) } }
}

/// The devices' hardware addresses, as macOS prints them. It shows them to the
/// helper, not to the app.
public struct HomeTables: Codable {
    let arp: String
    let ndp: String

    public static func read() -> HomeTables {
        HomeTables(arp: HomeLook.run("/usr/sbin/arp", "-an"), ndp: HomeLook.run("/usr/sbin/ndp", "-an"))
    }
}

/// Finds out what it can about addresses at home.
public enum HomeLook {
    /// Whether the devices' hardware addresses could be seen at all.
    public typealias Found = (facts: [String: HomeFacts], canSee: Bool)

    /// Takes two seconds, on whatever thread it's called.
    public static func around(_ addresses: [String], tables: () -> HomeTables?) -> Found {
        let names = ask(addresses)
        // After asking: macOS finds a device's hardware address to send to it.
        let shown = tables()
        let around = HomeNeighbors(arp: shown?.arp ?? "", ndp: shown?.ndp ?? "", ifconfig: run("/sbin/ifconfig", "-a"))
        let companies = HomeMakers.companies(of: Set(addresses.compactMap { around.devices[$0]?.hardware }))
        var facts: [String: HomeFacts] = [:]
        for address in addresses {
            let hardware = around.devices[address]?.hardware
            let made = hardware.flatMap { companies[$0] }.map(HomeMakers.read)
            facts[address] = HomeFacts(own: names[address], kind: made?.kind, maker: made?.maker, hardware: hardware,
                                       isOutside: around.isOutside(address))
        }
        return (facts, around.canSee)
    }

    public static let most = 100

    /// Whether it's a number only a network at home has, never one out on the internet.
    public static func canAsk(_ address: String) -> Bool {
        let parts = address.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4 else { return false }
        return parts[0] == 10 || parts[0] == 172 && (16..<32).contains(parts[1]) || parts[0] == 192 && parts[1] == 168
    }

    /// A socket to one device: only that device's answer is taken.
    static func line(to address: String, port: UInt16) -> Int32? {
        var to = sockaddr_in(), yes: Int32 = 1
        to.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        to.sin_family = sa_family_t(AF_INET)
        to.sin_port = port.bigEndian
        inet_pton(AF_INET, address, &to.sin_addr)
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard socket >= 0 else { return nil }
        _ = fcntl(socket, F_SETFL, O_NONBLOCK)
        // macOS closes it for sending until it's told the app may use the local
        // network, and a write then would end the app (#1091).
        guard setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0,
              withUnsafePointer(to: &to, {
                  $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
              }) == 0 else {
            close(socket)
            return nil
        }
        return socket
    }

    /// One small question to each, twice, in case one is lost.
    static func ask(_ addresses: [String], port: UInt16 = 5353, for seconds: TimeInterval = 2) -> [String: String] {
        var sockets: [Int32: (address: String, packet: Data)] = [:]
        defer { sockets.keys.forEach { close($0) } }
        for address in addresses.filter(canAsk).prefix(most) {
            guard let packet = HomeNameQuery.packet(for: address) else { continue }
            if let socket = line(to: address, port: port) { sockets[socket] = (address, packet) }
        }
        guard !sockets.isEmpty else { return [:] }
        var answers: [String: [Data]] = [:], sent = 0
        let start = Date()
        var buffer = [UInt8](repeating: 0, count: 9000)
        while Date().timeIntervalSince(start) < seconds {
            if sent < 2, Date().timeIntervalSince(start) >= Double(sent) * seconds / 3 {
                sent += 1
                for (socket, to) in sockets where answers[to.address] == nil {
                    _ = to.packet.withUnsafeBytes { send(socket, $0.baseAddress, $0.count, 0) }
                }
            }
            var waiting = sockets.keys.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            guard poll(&waiting, nfds_t(waiting.count), 100) > 0 else { continue }
            var gotOne = false
            for one in waiting where one.revents != 0 {
                let count = recv(one.fd, &buffer, buffer.count, 0)
                guard count > 0, let address = sockets[one.fd]?.address, answers[address, default: []].count < 20 else { continue }
                answers[address, default: []].append(Data(buffer[0..<count]))
                gotOne = true
            }
            // One that keeps saying it has nothing at that port.
            if !gotOne { Thread.sleep(forTimeInterval: 0.02) }
        }
        return answers.compactMapValues(HomeNameQuery.name)
    }

    fileprivate static func run(_ path: String, _ argument: String) -> String {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = [argument]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
