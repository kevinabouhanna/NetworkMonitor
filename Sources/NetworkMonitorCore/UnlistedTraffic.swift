import Foundation

/// A process's bytes that no connection row explains, kept out of its internet
/// in the share its connection rows went to your own network (#855).
///
/// nettop's process row counts every socket the process had during the sample,
/// while a connection row only shows a socket still open when the sample is
/// taken. A socket that opened and closed between two samples leaves its bytes
/// in the process row alone, and they used to count as internet. Between this
/// Mac and a virtual machine on it that's most of a copy: the VM is next door
/// and fast, so `mac-vm ssh` moved 100 MB from a VM in a second, on a `lume`
/// socket to `192.168.64.2` that no connection row showed, and `lume`'s row
/// gained 100 MB of internet.
///
/// So those bytes are placed as the process's own connection rows were, over
/// the last `memory` (this sample's included): the share that went to a LAN
/// peer is local. Only unicast peers count, as multicast's figures are
/// inflated (`TrafficScope.localMulticast`), and not lookups through the
/// router (port 53), which name internet servers. A process whose rows went to
/// the internet keeps its bytes as internet in the same share. Replayed over
/// 15 minutes of this Mac's own nettop, 0.14% of the rows' internet moved:
/// `lume` and `ssh` to the VMs, and an app talking to devices at home.
///
/// They only leave the app's row. An estimate never comes off the total, which
/// stays what the interfaces counted: what can't be told apart is still
/// counted, never left out.
public struct UnlistedTraffic {
    /// How long a process's connection rows are remembered: a copy that
    /// started with its handshake a few samples earlier is still placed.
    public static let memory: TimeInterval = 30

    private struct Seen {
        var at: Date
        var lan: Int64
        var internet: Int64
    }

    private struct Process: Hashable {
        let pid: Int32
        /// By name too: a process number is used again.
        let name: String
    }

    private var seen: [Process: [Seen]] = [:]

    public init() {}

    /// The sample with each process's unexplained bytes placed.
    public mutating func apply(to sample: [NettopRow], now: Date = Date()) -> [NettopRow] {
        for key in Array(seen.keys) {
            seen[key]?.removeAll { now.timeIntervalSince($0.at) >= Self.memory || $0.at > now }
            if seen[key]?.isEmpty == true { seen[key] = nil }
        }
        var placed = sample
        for index in placed.indices {
            let row = placed[index]
            let key = Process(pid: row.pid, name: row.processName)
            let lan = row.listedLAN.bytesIn + row.listedLAN.bytesOut
            let internet = row.listedInternet.bytesIn + row.listedInternet.bytesOut
            if lan > 0 || internet > 0 { seen[key, default: []].append(Seen(at: now, lan: lan, internet: internet)) }
            guard let history = seen[key] else { continue }
            let lanSeen = history.reduce(Int64(0)) { $0 + $1.lan }
            let internetSeen = history.reduce(Int64(0)) { $0 + $1.internet }
            guard lanSeen > 0 else { continue }
            let share = Double(lanSeen) / Double(lanSeen + internetSeen)
            let unlistedIn = max(row.bytesIn - row.listed.bytesIn, 0)
            let unlistedOut = max(row.bytesOut - row.listed.bytesOut, 0)
            let localIn = min(Int64((Double(unlistedIn) * share).rounded(.down)), row.internetBytesIn)
            let localOut = min(Int64((Double(unlistedOut) * share).rounded(.down)), row.internetBytesOut)
            // Local, but not `subtractable`: the total keeps them.
            placed[index].localBytesIn += localIn
            placed[index].localBytesOut += localOut
        }
        return placed
    }
}
