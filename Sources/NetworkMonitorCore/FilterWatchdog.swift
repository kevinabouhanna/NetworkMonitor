import Darwin
import FilterProtocol
import Foundation

/// Notices a filter that's on but has gone quiet (#272). After an update
/// macOS once handed the filter no connections for 35 minutes, while holding
/// every new one back: nothing got out, and nothing was reported.
///
/// Pure, so it's tested on its own: `FilterController` ticks it, tells it
/// when the filter was heard from, and does what it says.
public struct FilterWatchdog: Equatable {

    public enum Action: Equatable {
        case none
        /// Make a test connection, which the filter reports when it's working.
        case probe
        /// Nothing came back: reconnect to the filter, and test again.
        case reconnect
        /// Still nothing: say so. Never switched off and on (#1096): "on"
        /// reached macOS while it was still stopping the filter, was skipped,
        /// and macOS went on dropping every packet, on a network that worked.
        case warn
    }

    private enum Step: Equatable {
        case probing(since: Date)
        case reconnected(since: Date)
    }

    /// Silence this long, and it tests.
    public static let quiet: TimeInterval = 120
    /// A working filter reports within a second; this allows for a busy one.
    public static let wait: TimeInterval = 10

    /// Refused this many times in a row, it's said (#1106): about six minutes.
    public static let refusalsToSay = 3

    /// When the wait for the next test began.
    private var lastHeard: Date
    /// When the filter last reported something; only a report moves it (#1106).
    private var lastReport: Date
    private var step: Step?
    /// A test connection of this round got out, and no report came of it.
    private var gotOut = false
    private var refusals = 0
    private var lastRefusal: (run: String, at: Date)?

    public init(now: Date = Date()) {
        lastHeard = now
        lastReport = now
    }

    public static func == (a: FilterWatchdog, b: FilterWatchdog) -> Bool {
        a.lastHeard == b.lastHeard && a.lastReport == b.lastReport && a.step == b.step && a.gotOut == b.gotOut && a.refusals == b.refusals
            && a.lastRefusal?.run == b.lastRefusal?.run && a.lastRefusal?.at == b.lastRefusal?.at
    }

    /// The filter reported something.
    public mutating func heard(at now: Date = Date()) {
        lastReport = now
        startOver(at: now)
        forgetRefusals()
    }

    private mutating func startOver(at now: Date) {
        lastHeard = now
        step = nil
        gotOut = false
    }

    private mutating func forgetRefusals() {
        refusals = 0
        lastRefusal = nil
    }

    /// A test connection that couldn't start, with no network to make it on,
    /// proves nothing either way: wait another quiet spell.
    public mutating func probeCouldNotStart(at now: Date = Date()) {
        startOver(at: now)
        forgetRefusals()
    }

    /// The test connection could start. Only the filter's report of it says it
    /// got anywhere: with none, a retry macOS refuses doesn't put off the warning.
    public mutating func probeStarted() {
        gotOut = true
    }

    // MARK: Refused, though the filter runs (#1106)

    /// The test under way, for an answer about it to say which one it's for.
    public var test: Date? {
        switch step {
        case nil:                     return nil
        case .probing(let since)?:    return since
        case .reconnected(let since)?: return since
        }
    }

    /// Refused again and again while the filter says it runs. In #1096 macOS
    /// dropped every packet; a router that's down looks the same from here.
    public var isRefused: Bool { refusals >= Self.refusalsToSay }

    /// macOS refused the connection of `test`, and this is what the filter
    /// says of itself. Running, it isn't silent, so the wait starts over and
    /// the refusal is counted. Anything else leaves the test to go on to
    /// reconnecting and a warning, as do reports the filter sent that the app
    /// never got.
    public mutating func refused(_ test: Date?, status: FilterStatus?, at now: Date = Date()) {
        // About an earlier test: it says nothing of this one.
        guard let test, test == self.test else { return }
        guard let status, status.phase == .running else { return }
        if gotOut { return }
        if let sent = status.lastReport, sent.timeIntervalSince(lastReport) > Self.wait { return }
        // In a row: the same start of the filter, with no sleep in between.
        if let last = lastRefusal, last.run == status.run, now.timeIntervalSince(last.at) < 2 * Self.quiet {
            refusals += 1
        } else {
            refusals = 1
        }
        lastRefusal = (status.run, now)
        startOver(at: now)
    }

    public mutating func tick(at now: Date = Date()) -> Action {
        switch step {
        case nil:
            guard now.timeIntervalSince(lastHeard) >= Self.quiet else { return .none }
            step = .probing(since: now)
            return .probe
        case .probing(let since)?:
            guard now.timeIntervalSince(since) >= Self.wait else { return .none }
            step = .reconnected(since: now)
            return .reconnect
        case .reconnected(let since)?:
            guard now.timeIntervalSince(since) >= Self.wait else { return .none }
            // Start over: the next quiet spell tests again.
            startOver(at: now)
            forgetRefusals()
            return .warn
        }
    }

    // MARK: The test connection

    /// RFC 5737's documentation-only address: nothing answers, and nothing
    /// is sent but the attempt.
    public static let probeAddress = "192.0.2.1"
    public static let probePort: UInt16 = 9

    /// Whether a report is the app's own test connection, which isn't one of
    /// the person's.
    public static func isProbe(address: String, port: Int, pid: Int32) -> Bool {
        address == probeAddress && port == Int(probePort) && pid == getpid()
    }

    public enum Probe: Equatable {
        case started
        case noNetwork
        /// macOS refused it on a Mac that has an address (#1097).
        case refused
    }

    /// What a connection that couldn't start says. Only "no route to host"
    /// (65) is what dropping every packet looks like.
    static func failed(_ code: Int32, hasAddress: Bool) -> Probe {
        code == EHOSTUNREACH && hasAddress ? .refused : .noNetwork
    }

    /// Whether the Mac has an address on a network, other than its own and
    /// the ones it gives itself when nobody does (169.254).
    static var hasAddress: Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
        defer { freeifaddrs(list) }
        var next = list
        while let item = next {
            next = item.pointee.ifa_next
            let flags = Int32(bitPattern: item.pointee.ifa_flags)
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let number = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            if number >> 16 != 0xA9FE { return true }
        }
        return false
    }

    /// Starts a connection to the probe address and closes it a few seconds
    /// later.
    public static func startProbe() -> Probe {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return .noNetwork }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = probePort.bigEndian
        inet_pton(AF_INET, probeAddress, &address.sin_addr)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        let code = errno
        guard result == 0 || code == EINPROGRESS else {
            close(fd)
            return failed(code, hasAddress: hasAddress)
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + wait) { close(fd) }
        return .started
    }
}
