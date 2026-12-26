import Foundation

/// AdGuard Home as a program of its own on this Mac (#1064): what the helper,
/// as root, puts in place and takes away again.
///
/// Nothing is taken from whoever asks but the download, which counts only if
/// it's the published one. The program itself runs as `nobody`, never as root:
/// macOS lets any program answer lookups on port 53. Its own page answers only
/// on this Mac, behind a password made here.
public struct HomeProgram {
    public static let label = "com.kevinabouhanna.NetworkMonitor.home"
    public static let folder = "/Library/Application Support/NetworkMonitor/Home"
    public static let program = folder + "/AdGuardHome"
    public static let job = "/Library/LaunchDaemons/\(label).plist"
    public static let user = "networkmonitor"
    static let account = "nobody"

    /// Anyone can see whether it's here; only root can put it here.
    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: job) }

    public enum Problem: Error, Equatable {
        /// Not the published download.
        case wrongDownload
        /// Something else on this Mac answers lookups already.
        case portTaken
        case failed(String)

        /// The helper's exit status, which is all that crosses to the app.
        public var status: Int32 {
            switch self {
            case .wrongDownload: return 3
            case .portTaken:     return 4
            case .failed:        return 5
            }
        }
    }

    /// How the app signs in to it.
    public struct Key: Codable, Equatable {
        public let address: String
        public let user: String
        public let password: String

        public init(address: String, user: String, password: String) {
            self.address = address
            self.user = user
            self.password = password
        }
    }

    /// What it does to the Mac, so the steps are tested without one.
    public struct System {
        /// Runs a program with this on its input: its exit status and output.
        public var run: (_ program: String, _ arguments: [String], _ input: Data) -> (status: Int32, output: String)
        public var isLookupPortFree: () -> Bool
        public var freePagePort: () -> Int?
        /// Gives a file or folder to `nobody`.
        public var give: (_ path: String) -> Bool
        /// Keeps a file root's, for `nobody`'s group to run.
        public var lend: (_ path: String) -> Bool
        public var isPublished: (Data) -> Bool
        public var wait: (TimeInterval) -> Void

        public init(run: @escaping (String, [String], Data) -> (status: Int32, output: String), isLookupPortFree: @escaping () -> Bool,
                    freePagePort: @escaping () -> Int?, give: @escaping (String) -> Bool,
                    lend: @escaping (String) -> Bool, isPublished: @escaping (Data) -> Bool,
                    wait: @escaping (TimeInterval) -> Void) {
            self.run = run
            self.isLookupPortFree = isLookupPortFree
            self.freePagePort = freePagePort
            self.give = give
            self.lend = lend
            self.isPublished = isPublished
            self.wait = wait
        }
    }

    private let root: String
    private let system: System
    private let files = FileManager.default

    /// - Parameter root: before every path; empty on a real Mac.
    public init(root: String = "", system: System) {
        self.root = root
        self.system = system
    }

    private var folder: String { root + Self.folder }
    private var staging: String { folder + ".new" }
    private var program: String { root + Self.program }
    private var data: String { folder + "/Data" }
    private var settings: String { data + "/AdGuardHome.yaml" }
    private var job: String { root + Self.job }

    // MARK: Installing

    /// Installs it, or replaces the program and the password of one already
    /// here, keeping its settings, devices and log.
    public func install(_ archive: Data) throws -> Key {
        guard system.isPublished(archive) else { throw Problem.wrongDownload }
        let isNew = !files.fileExists(atPath: job)
        guard !isNew || system.isLookupPortFree() else { throw Problem.portTaken }
        defer { try? files.removeItem(atPath: staging) }
        do {
            try unpack(archive)
            // Made before anything here is touched.
            let password = Self.makePassword()
            let kept = keptSettings()
            guard let port = kept.flatMap(Self.pagePort) ?? system.freePagePort() else { throw Problem.failed("no port for its page") }
            let hash = try hash(password)
            let text = kept.flatMap { Self.settings($0, withHash: hash) } ?? Self.settings(port: port, hash: hash)
            try prepare(text)
            stop()
            do {
                try swap()
                try start()
            } catch {
                // The home goes on with the one it had.
                if !isNew { putBack() }
                throw error
            }
            return Key(address: "http://127.0.0.1:\(port)", user: Self.user, password: password)
        } catch {
            if isNew { try? remove() }
            throw error as? Problem ?? .failed(error.localizedDescription)
        }
    }

    private func unpack(_ archive: Data) throws {
        try? files.removeItem(atPath: staging)
        try files.createDirectory(atPath: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let zip = staging + "/download.zip"
        try archive.write(to: URL(fileURLWithPath: zip))
        guard system.run("/usr/bin/ditto", ["-x", "-k", zip, staging], Data()).status == 0,
              isRegularFile(staging + "/AdGuardHome/AdGuardHome") else { throw Problem.failed("couldn't unpack it") }
    }

    /// What goes where: the new file, its place, and where the old one waits.
    private var moves: [(new: String, place: String, old: String)] {
        [(staging + "/AdGuardHome/AdGuardHome", program, staging + "/old-program"),
         (staging + "/AdGuardHome/LICENSE.txt", folder + "/LICENSE.txt", staging + "/old-license"),
         (staging + "/settings", settings, staging + "/old-settings")]
    }

    /// Everything that's written, while the one before still runs: a full
    /// disk is found out here.
    private func prepare(_ text: String) throws {
        // Only `nobody`'s programs may start it: the content filter lets it
        // through, and that isn't for any app here to borrow.
        try files.setAttributes([.posixPermissions: 0o750], ofItemAtPath: moves[0].new)
        guard system.lend(moves[0].new) else { throw Problem.failed("couldn't lend it to its account") }
        if files.fileExists(atPath: moves[1].new) { try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: moves[1].new) }
        // Written beside, then moved over: `Data` belongs to the program, so
        // what's in it is never written through.
        try Data(text.utf8).write(to: URL(fileURLWithPath: moves[2].new))
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: moves[2].new)
        guard system.give(moves[2].new) else { throw Problem.failed("couldn't give it its settings") }
        try files.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        if !files.fileExists(atPath: data) {
            try files.createDirectory(atPath: data, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            guard system.give(data) else { throw Problem.failed("couldn't give it its folder") }
        }
        let plist = try PropertyListSerialization.data(fromPropertyList: Self.jobSettings, format: .xml, options: 0)
        if files.contents(atPath: job) != plist {
            try plist.write(to: URL(fileURLWithPath: job), options: .atomic)
            try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: job)
        }
    }

    private func swap() throws {
        for move in moves where files.fileExists(atPath: move.new) {
            _ = rename(move.place, move.old)
            guard rename(move.new, move.place) == 0 else { throw Problem.failed("couldn't put it in place") }
        }
    }

    private func putBack() {
        stop()
        for move in moves { _ = rename(move.old, move.place) }
        try? start()
    }

    /// Kept running, and started with the Mac, before anyone signs in. While
    /// it runs and the Mac is plugged in, the Mac doesn't go to sleep by
    /// itself: asleep, it answers nobody.
    static var jobSettings: [String: Any] {
        ["Label": label, "UserName": account, "GroupName": account,
         "ProgramArguments": ["/usr/bin/caffeinate", "-s", program, "--no-check-update", "-c", folder + "/Data/AdGuardHome.yaml",
                              "-w", folder + "/Data"],
         "RunAtLoad": true, "KeepAlive": true,
         // More than launchd's 256, for a whole home's lookups at once.
         "SoftResourceLimits": ["NumberOfFiles": 8192], "HardResourceLimits": ["NumberOfFiles": 8192],
         "AssociatedBundleIdentifiers": ["com.kevinabouhanna.NetworkMonitor"]]
    }

    private func start() throws {
        // launchd refuses while the one before is still going away.
        for attempt in 0..<20 {
            if attempt > 0 { system.wait(0.5) }
            if launchctl("bootstrap", "system", job) == 0 { return }
        }
        throw Problem.failed("launchd didn't start it")
    }

    /// Until it's gone: launchd says so before the program has ended, and it
    /// still holds the port then.
    private func stop() {
        _ = launchctl("bootout", "system/\(Self.label)")
        for _ in 0..<20 where launchctl("print", "system/\(Self.label)") == 0 { system.wait(0.5) }
    }

    private func launchctl(_ arguments: String...) -> Int32 { system.run("/bin/launchctl", arguments, Data()).status }

    // MARK: Removing

    /// Takes away the program, its settings, its log and its job. It's fine if
    /// there's nothing here.
    public func remove() throws {
        stop()
        for path in [job, folder, staging] where files.fileExists(atPath: path) { try files.removeItem(atPath: path) }
    }

    // MARK: Its settings

    private func isRegularFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    /// The settings of the one already here. A link isn't followed: root reads
    /// this, and the folder is the program's own.
    private func keptSettings() -> String? {
        let file = open(settings, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size < 8 * 1024 * 1024,
              let read = try? handle.readToEnd() else { return nil }
        return String(data: read, encoding: .utf8)
    }

    static func makePassword() -> String {
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        return String((0..<24).map { _ in letters.randomElement()! })
    }

    /// As its settings keep it: bcrypt, by the tool macOS has for it. The
    /// password goes in on its input, never among its arguments.
    private func hash(_ password: String) throws -> String {
        let made = system.run("/usr/sbin/htpasswd", ["-niB", Self.user], Data(password.utf8))
        let hash = made.output.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst(Self.user.count + 1)
        guard made.status == 0, hash.range(of: #"^\$2[aby]\$\d\d\$[./A-Za-z0-9]{53}$"#, options: .regularExpression) != nil else {
            throw Problem.failed("couldn't make its password")
        }
        return String(hash)
    }

    /// The port of its page, in settings it has written since.
    static func pagePort(_ settings: String) -> Int? {
        guard let line = settings.range(of: #"(?m)^  address: 127\.0\.0\.1:\d+$"#, options: .regularExpression) else { return nil }
        return settings[line].split(separator: ":").last.flatMap { Int($0) }
    }

    /// Settings it has written since, with our user's password changed; nil
    /// when our user isn't in them.
    static func settings(_ settings: String, withHash hash: String) -> String? {
        guard pagePort(settings) != nil,
              let old = settings.range(of: #"(?m)(?<=^  - name: \#(user)\n    password: ).+$"#, options: .regularExpression) else { return nil }
        return settings.replacingCharacters(in: old, with: hash)
    }

    /// The first settings: what the installer of AdGuard Home would ask,
    /// answered, and what its defaults get wrong for a home: 20 lookups a
    /// second for all devices together, and safe search on. It answers private
    /// addresses only: a Mac with a public one would answer the whole internet.
    public static func settings(port: Int, hash: String) -> String {
        """
        http:
          address: 127.0.0.1:\(port)
        users:
          - name: \(user)
            password: \(hash)
        dns:
          bind_hosts:
            - 0.0.0.0
          port: 53
          ratelimit: 300
          ratelimit_subnet_len_ipv4: 32
          ratelimit_subnet_len_ipv6: 128
          allowed_clients:
            - 127.0.0.0/8
            - 10.0.0.0/8
            - 172.16.0.0/12
            - 192.168.0.0/16
            - 169.254.0.0/16
            - ::1/128
            - fc00::/7
            - fe80::/10
          upstream_dns:
            - https://cloudflare-dns.com/dns-query
          bootstrap_dns:
            - 1.1.1.1
            - 1.0.0.1
          fallback_dns:
            - 1.1.1.1
          cache_size: 4194304
          refuse_any: true
          use_private_ptr_resolvers: true
        querylog:
          enabled: true
          file_enabled: true
          interval: 168h
          size_memory: 1000
        statistics:
          enabled: true
          interval: 24h
        filters:
          - enabled: true
            url: https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt
            name: AdGuard DNS filter
            id: 1
        filtering:
          protection_enabled: true
          filtering_enabled: true
          rewrites_enabled: true
          blocking_mode: default
          filters_update_interval: 24
          blocked_response_ttl: 10
          safe_search:
            enabled: false
        clients:
          runtime_sources:
            whois: false
            arp: true
            rdns: true
            dhcp: true
            hosts: true
        log:
          enabled: true
          file: AdGuardHome.log
          max_size: 5
          max_backups: 1
          max_age: 7
        schema_version: 35

        """
    }
}

// MARK: On a real Mac

public extension HomeProgram.System {
    static func real(run: @escaping (String, [String], Data) -> (status: Int32, output: String)) -> Self {
        Self(run: run,
             isLookupPortFree: {
                 [AF_INET, AF_INET6].allSatisfy { family in [SOCK_DGRAM, SOCK_STREAM].allSatisfy { HomePort.isFree(53, family: family, kind: $0) } }
             },
             freePagePort: { (47053..<47073).first { HomePort.isFree($0, family: AF_INET, kind: SOCK_STREAM) } },
             give: { path in
                 guard let nobody = getpwnam(HomeProgram.account) else { return false }
                 return lchown(path, nobody.pointee.pw_uid, nobody.pointee.pw_gid) == 0
             },
             lend: { path in
                 guard let nobody = getpwnam(HomeProgram.account) else { return false }
                 return lchown(path, 0, nobody.pointee.pw_gid) == 0
             },
             isPublished: { HomeRelease.isPublished($0) },
             wait: { Thread.sleep(forTimeInterval: $0) })
    }
}

enum HomePort {
    /// Whether nothing holds it, on any of this Mac's addresses.
    static func isFree(_ port: Int, family: Int32, kind: Int32) -> Bool {
        let socket = Darwin.socket(family, kind, 0)
        guard socket >= 0 else { return true }
        defer { close(socket) }
        // Connections that ended a moment ago don't count; one that listens does.
        var ended: Int32 = 1
        if kind == SOCK_STREAM { setsockopt(socket, SOL_SOCKET, SO_REUSEADDR, &ended, socklen_t(MemoryLayout<Int32>.size)) }
        if family == AF_INET6 {
            var only: Int32 = 1
            setsockopt(socket, IPPROTO_IPV6, IPV6_V6ONLY, &only, socklen_t(MemoryLayout<Int32>.size))
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = in_port_t(port).bigEndian
            return withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            } == 0
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }
}
