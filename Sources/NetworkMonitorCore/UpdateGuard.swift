import Darwin
import Foundation
import Network

/// Watches the network for two minutes after an update has brought in a new
/// filter (#278). Twice, swapping a running filter for the new one left
/// macOS dropping every packet, even pings to the router, while the filter
/// itself was up and reporting, so the watchdog (#272) had nothing to see.
///
/// The app asks the router for an answer before the swap and every few
/// seconds after it. If it answered before and stops answering after,
/// `FilterController` switches the filter off and on.
///
/// Pure, so it's tested on its own.
public struct UpdateGuard: Equatable {

    public enum Action: Equatable {
        case keepChecking
        /// Two minutes without a cut-off.
        case done
        /// The router stopped answering: switch the filter off and on.
        case restart
    }

    /// How often it asks the router.
    public static let interval: TimeInterval = 5
    /// How long it watches.
    public static let watchFor: TimeInterval = 120
    /// Unanswered in a row before it acts: a second or two without network
    /// is expected while the filter comes back on.
    public static let misses = 3

    private let started: Date
    private var missed = 0

    public init(now: Date = Date()) {
        started = now
    }

    /// What the router did: answered, didn't, or there was no router to ask
    /// (no network), which counts for nothing either way.
    public mutating func checked(_ answered: Bool?, at now: Date = Date()) -> Action {
        switch answered {
        case true?:
            missed = 0
        case false?:
            missed += 1
            if missed >= Self.misses { return .restart }
        case nil:
            break
        }
        return now.timeIntervalSince(started) >= Self.watchFor ? .done : .keepChecking
    }

    // MARK: Asking the router

    /// Public resolvers' addresses, asked by number so no name has to be
    /// looked up: a connection to any says the network carries traffic
    /// (#871). Four operators, so a network that blocks one or two (many
    /// offices; Cloudflare, Quad9 and Google in some countries, hence AliDNS)
    /// still answers. Only a connection is opened and closed: nothing is sent.
    public static let probes: [(address: String, port: UInt16)] = [
        ("1.1.1.1", 443), ("9.9.9.9", 443), ("8.8.8.8", 443), ("223.5.5.5", 443),
    ]

    /// Whether `address`:`port` from this process is one of the probes, to
    /// keep it out of the app's own lists, as the watchdog's (#871).
    public static func isProbe(address: String, port: Int, pid: Int32) -> Bool {
        pid == getpid() && probes.contains { $0.address == address && Int($0.port) == port }
    }

    /// Whether the internet answers, off the main queue: a TCP connection to
    /// a public address, the first that opens within `timeout`. It replaces
    /// pinging the router (#871), which macOS counts as using the local
    /// network, asks about, and once told no fails silently, so broken
    /// lookups were never told apart from no network.
    public static func internetAnswers(timeout: TimeInterval = 3, _ completion: @escaping (Bool) -> Void) {
        let queue = DispatchQueue(label: "com.kevinabouhanna.NetworkMonitor.internet-check") // untranslated
        var finished = false
        var failed = Set<Int>()
        var connections: [NWConnection] = []
        func finish(_ answer: Bool) {
            guard !finished else { return }
            finished = true
            connections.forEach { $0.cancel() }
            DispatchQueue.global(qos: .utility).async { completion(answer) }
        }
        queue.async {
            for (index, probe) in probes.enumerated() {
                guard let address = Network.IPv4Address(probe.address),
                      let port = NWEndpoint.Port(rawValue: probe.port) else { failed.insert(index); continue }
                let connection = NWConnection(host: .ipv4(address), port: port, using: .tcp)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        finish(true)
                    case .failed:
                        // Each connection once; waiting may still turn ready,
                        // and the timeout decides.
                        failed.insert(index)
                        if failed.count == probes.count { finish(false) }
                    default:
                        break
                    }
                }
                connections.append(connection)
                connection.start(queue: queue)
            }
            if failed.count == probes.count { finish(false) }
            queue.asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
    }

    /// `net.necp.drop_all_level`, for the log: what macOS's drop-all is set
    /// to around a swap. It read 12 with the network working.
    public static var dropAllLevel: Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("net.necp.drop_all_level", &value, &size, nil, 0) == 0 ? value : nil
    }
}
