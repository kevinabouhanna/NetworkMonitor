import Darwin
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

    private var lastHeard: Date
    private var step: Step?

    public init(now: Date = Date()) {
        lastHeard = now
    }

    /// The filter reported something.
    public mutating func heard(at now: Date = Date()) {
        lastHeard = now
        step = nil
    }

    /// A test connection that couldn't start, with no network to make it on,
    /// proves nothing either way: wait another quiet spell.
    public mutating func probeCouldNotStart(at now: Date = Date()) {
        heard(at: now)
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
            heard(at: now)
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
