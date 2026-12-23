import Foundation

/// One socket on loopback, with its two ports. See `NettopRow.loopback`.
public struct LoopbackSocket: Equatable {
    public let localPort: Int
    public let remotePort: Int
    public let bytesIn: Int64
    public let bytesOut: Int64

    public init(localPort: Int, remotePort: Int, bytesIn: Int64, bytesOut: Int64) {
        self.localPort = localPort
        self.remotePort = remotePort
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

/// The program that carries other apps' traffic: a proxy such as Clash
/// (Mihomo) or sing-box, or a VPN's packet tunnel (#356).
///
/// Every app's traffic goes into it, through its tunnel (`utun`, its "TUN
/// mode") or through its port on loopback (set as the system's proxy), and
/// leaves the Mac as its own. So `nettop -t external` counts all of it as the
/// carrier's.
public enum TunnelCarrier {
    /// Proxies that run as programs of their own rather than as a Network
    /// Extension, by the name of their executable: Mihomo (inside Clash Verge
    /// Rev as `verge-mihomo`, Mihomo Party, FlClash's `FlClashCore`), the older
    /// Clash cores, sing-box, Xray and V2Ray, Hysteria, tun2socks.
    static let proxyNames = ["mihomo", "verge-mihomo", "clash", "flclashcore", "sing-box",
                             "xray", "v2ray", "hysteria", "tun2socks"]

    /// Whether the process carries other apps' traffic: a proxy by name, or
    /// any Network Extension packet tunnel (WireGuard, Tailscale, Surge…).
    public static func isCarrier(processName: String, path: String?) -> Bool {
        let names = [processName, path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""]
            .map { $0.lowercased() }
        if names.contains(where: { name in proxyNames.contains { name.hasPrefix($0) } }) { return true }
        guard let path else { return false }
        return isPacketTunnelProvider(executablePath: path)
    }

    /// An executable inside an app extension or a system extension that
    /// declares a packet tunnel in its Info.plist.
    ///
    /// A Mac bundle keeps it in `Contents`; an iPhone or iPad app installed
    /// on an Apple silicon Mac keeps the iOS layout, inside the app's
    /// `Wrapper` folder, with the Info.plist beside the executable. VPN apps
    /// such as Shadowrocket ship that way too (#838), and missed, their
    /// tunnel's traffic was counted twice: as the apps' on the tunnel and as
    /// the extension's on Wi-Fi.
    public static func isPacketTunnelProvider(executablePath: String) -> Bool {
        var url = URL(fileURLWithPath: executablePath)
        while url.pathComponents.count > 1 {
            if ["appex", "systemextension"].contains(url.pathExtension) {
                return ["Contents/Info.plist", "Info.plist"].contains {
                    declaresPacketTunnel(infoPlist: url.appendingPathComponent($0))
                }
            }
            url.deleteLastPathComponent()
        }
        return false
    }

    static let packetTunnel = "com.apple.networkextension.packet-tunnel"

    public static func declaresPacketTunnel(infoPlist: URL) -> Bool {
        guard let data = try? Data(contentsOf: infoPlist),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return false }
        if let ext = plist["NSExtension"] as? [String: Any],
           (ext["NSExtensionPointIdentifier"] as? String)?.hasPrefix(packetTunnel) == true {
            return true
        }
        if let ne = plist["NetworkExtension"] as? [String: Any],
           let classes = ne["NEProviderClasses"] as? [String: Any],
           classes.keys.contains(where: { $0.hasPrefix(packetTunnel) }) {
            return true
        }
        return false
    }
}

/// Traffic through a proxy or a VPN, credited to the apps that sent it (#356).
///
/// With Clash in TUN mode, `nettop -t external` sees one app on the internet,
/// the proxy: the apps' own sockets are on its tunnel (`utun`), which has no
/// interface type `-t external` takes. Measured in a VM with Mihomo 1.19, both
/// stacks: a 30 MB download by `curl` showed as 30 MB by `mihomo` and nothing
/// by `curl`. Without `-t`, `curl`'s socket is there, on `utun4`, with its
/// bytes. Set as the system's proxy instead, the apps' sockets go to its port
/// on loopback, which `-t external` leaves out too.
///
/// So while a carrier moves traffic (`TunnelCarrier`), a second `nettop`
/// with no `-t` reads only those rows: each app's bytes into a tunnel the
/// main stream can't see, and to a port the carrier listens on over
/// loopback. They're added to the app, and taken off the carrier, never more
/// than the carrier moved in the same sample, so the apps add up to what they
/// did before. What's left on the carrier is its own traffic and its overhead.
/// A tunnel the main stream already shows is counted once: its bytes are
/// already the apps', so they only come off the carrier. That's a Network
/// Extension's tunnel, such as Shadowrocket's (#838): its utun has the Wi-Fi
/// interface as its delegate, so `-t external` takes it. The two sides of
/// such a tunnel don't always land in the same sample, so what isn't matched
/// is remembered (`Ledger`), each way in its own order: an upload the tunnel
/// hasn't sent on yet comes off its next traffic, for up to `owedFor`; what
/// the tunnel received and no app read yet is held off it a sample, and what
/// an app reads of it then stays the app's. And an app's bytes no socket row
/// explains (a connection that opened and closed between two samples) are the
/// tunnel's in the share its sockets were.
///
/// Not used for: Connections and the firewall, which see the apps' own
/// connections already (the content filter is below the tunnel); and the
/// servers in Usage History, which stay the carrier's for its share.
public enum TunnelCredit {

    /// What one app sent into a tunnel or to a carrier's port, by pid.
    public struct Hidden: Equatable {
        public var processName: String
        public var bytes: ByteCounts

        public init(processName: String, bytes: ByteCounts) {
            self.processName = processName
            self.bytes = bytes
        }
    }

    /// The traffic the main stream can't see in a sample of the second
    /// stream: each app's bytes on a tunnel not in `visibleTunnels`, and over
    /// loopback to a port a carrier is listening on in the same sample.
    public static func hidden(in sample: [NettopRow], visibleTunnels: Set<String>,
                              isCarrier: (NettopRow) -> Bool) -> [Int32: Hidden] {
        var carrierPorts = Set<Int>()
        var carrierPIDs = Set<Int32>()
        for row in sample where isCarrier(row) {
            carrierPIDs.insert(row.pid)
            // The ports it listens on; not the ephemeral ones it connects from
            // (macOS hands those out from 49152 up), whose far end is a
            // server, not an app using the proxy.
            for socket in row.loopback where socket.localPort < 49152 { carrierPorts.insert(socket.localPort) }
        }
        guard !carrierPIDs.isEmpty else { return [:] }
        var hidden: [Int32: Hidden] = [:]
        for row in sample where !carrierPIDs.contains(row.pid) {
            var bytes = ByteCounts(bytesIn: 0, bytesOut: 0)
            for (interface, counts) in row.tunnels where !visibleTunnels.contains(interface) { bytes += counts }
            for socket in row.loopback where carrierPorts.contains(socket.remotePort) {
                bytes += ByteCounts(bytesIn: socket.bytesIn, bytesOut: socket.bytesOut)
            }
            guard bytes.bytesIn > 0 || bytes.bytesOut > 0 else { continue }
            hidden[row.pid, default: Hidden(processName: row.processName, bytes: ByteCounts(bytesIn: 0, bytesOut: 0))]
                .bytes += bytes
        }
        return hidden
    }

    public struct Result {
        public var rows: [NettopRow]
        /// The carriers that had traffic taken off them, by pid.
        public var carriers: Set<Int32>
        /// Of `hidden`, what wasn't credited, for the next sample.
        public var left: [Int32: Hidden]
        /// What the next sample is to match, from this one and before.
        public var ledger = Ledger()
    }

    /// What a tunnel the main stream shows left unmatched, for the samples
    /// after (#838). Each way has its own order: an upload reaches the
    /// tunnel before it leaves the Mac, and a download reaches the tunnel
    /// before the app.
    public struct Ledger: Equatable {
        /// Uploads: apps' bytes out on the tunnel that the carriers hadn't
        /// sent yet, by when. They come off the carriers' next traffic.
        public var owed: [Owed] = []
        /// Downloads: what each carrier received in the last sample that no
        /// app had read yet, held off its row for one sample. What an app
        /// reads of it then stays the app's alone; the rest goes back to the
        /// carrier.
        public var held: [Int32: Hidden] = [:]
        /// Each app's share, each way, of its internet bytes on the tunnel,
        /// from its last sample with sockets to read, for one with none.
        public var shares: [ShareKey: Share] = [:]

        public init() {}
    }

    public struct Owed: Equatable {
        public var bytesOut: Int64
        public var at: Date

        public init(bytesOut: Int64, at: Date) {
            self.bytesOut = bytesOut
            self.at = at
        }
    }

    /// A process by pid and name, so a pid used again isn't taken for it.
    public struct ShareKey: Hashable {
        public var pid: Int32
        public var processName: String
    }

    public struct Share: Equatable {
        public var bytesIn: Double
        public var bytesOut: Double
        public var at: Date
    }

    /// How long an app's upload on a shown tunnel waits for the carrier to
    /// send it, and an app's share is remembered. A proxy holds an upload for
    /// a second or two; what's still owed after this was never the carrier's
    /// to send (a request it refused itself, or another VPN's tunnel).
    public static let owedFor: TimeInterval = 10

    /// An app's bytes on a tunnel the main stream shows, with the tunnel's
    /// share of the bytes its socket rows don't explain: a socket that opened
    /// and closed between two samples leaves no row, while its bytes reach the
    /// process row. The share, each way, is that of its sockets in this
    /// sample, or with none, `recent`. Also returns this sample's share, when
    /// it has sockets to read.
    static func shownTunnelBytes(of row: NettopRow, recent: Share?, now: Date) -> (bytes: ByteCounts, share: Share?) {
        let tunnel = row.tunnelBytes
        let sockets = row.internetSocketBytes
        let socketTotal = sockets.bytesIn + sockets.bytesOut
        let both: Double? = socketTotal > 0
            ? min(1, Double(tunnel.bytesIn + tunnel.bytesOut) / Double(socketTotal)) : nil
        func fraction(_ way: KeyPath<ByteCounts, Int64>, _ remembered: Double?) -> Double {
            sockets[keyPath: way] > 0
                ? min(1, Double(tunnel[keyPath: way]) / Double(sockets[keyPath: way])) : both ?? remembered ?? 0
        }
        let inShare = fraction(\.bytesIn, recent?.bytesIn), outShare = fraction(\.bytesOut, recent?.bytesOut)
        func part(_ way: KeyPath<ByteCounts, Int64>, _ internet: Int64, _ share: Double) -> Int64 {
            let onSockets = max(sockets[keyPath: way], tunnel[keyPath: way])
            let extra = Int64((Double(max(internet - onSockets, 0)) * share).rounded(.down))
            return min(tunnel[keyPath: way] + extra, max(internet, tunnel[keyPath: way]))
        }
        let bytes = ByteCounts(bytesIn: part(\.bytesIn, row.internetBytesIn, inShare),
                               bytesOut: part(\.bytesOut, row.internetBytesOut, outShare))
        return (bytes, both == nil ? nil : Share(bytesIn: inShare, bytesOut: outShare, at: now))
    }

    /// The main stream's sample with `hidden` credited to its apps and taken
    /// off the carriers, and the bytes on a tunnel it shows taken off the
    /// carriers, with `ledger`'s from the samples before.
    public static func apply(to sample: [NettopRow], hidden: [Int32: Hidden],
                             isCarrier: (NettopRow) -> Bool,
                             ledger previous: Ledger = Ledger(), now: Date = Date()) -> Result {
        var ledger = previous
        ledger.owed.removeAll { now.timeIntervalSince($0.at) >= owedFor }
        ledger.shares = ledger.shares.filter { now.timeIntervalSince($0.value.at) < owedFor }
        let carriers = sample.filter(isCarrier)
        let carrierPIDs = Set(carriers.map(\.pid))

        // Each app's bytes on a tunnel the main stream shows: already the app's.
        var shown = ByteCounts(bytesIn: 0, bytesOut: 0)
        for row in sample where !carrierPIDs.contains(row.pid) {
            let key = ShareKey(pid: row.pid, processName: row.processName)
            let found = shownTunnelBytes(of: row, recent: ledger.shares[key], now: now)
            if let share = found.share {
                ledger.shares[key] = share.bytesIn > 0 || share.bytesOut > 0 ? share : nil
            }
            shown += found.bytes
        }

        // What the carriers moved, each way: the most that can be someone else's.
        let moved = ByteCounts(bytesIn: carriers.reduce(Int64(0)) { $0 + $1.internetBytesIn },
                               bytesOut: carriers.reduce(Int64(0)) { $0 + $1.internetBytesOut })
        var budget = moved
        // A tunnel the main stream shows is already the apps': only the
        // carrier's copy goes, of this sample's first.
        let same = ByteCounts(bytesIn: min(shown.bytesIn, moved.bytesIn), bytesOut: min(shown.bytesOut, moved.bytesOut))
        budget.bytesIn -= same.bytesIn
        budget.bytesOut -= same.bytesOut
        var taken = same
        // A download the apps read beyond that is what the carriers received
        // a sample ago, held: it stays the apps'. Beyond that, it isn't a
        // carrier's (an upload is what's owed).
        let heldTotal = ledger.held.values.reduce(Int64(0)) { $0 + $1.bytes.bytesIn }
        let claimed = min(shown.bytesIn - same.bytesIn, heldTotal)
        let owedNow = shown.bytesOut - same.bytesOut

        // The rest, each way in the same proportion to every app.
        let hiddenIn = hidden.values.reduce(Int64(0)) { $0 + $1.bytes.bytesIn }
        let hiddenOut = hidden.values.reduce(Int64(0)) { $0 + $1.bytes.bytesOut }
        let shareIn = hiddenIn > 0 ? min(1, Double(budget.bytesIn) / Double(hiddenIn)) : 0
        let shareOut = hiddenOut > 0 ? min(1, Double(budget.bytesOut) / Double(hiddenOut)) : 0
        var credit: [Int32: ByteCounts] = [:]
        var left: [Int32: Hidden] = [:]
        for (pid, entry) in hidden where !carrierPIDs.contains(pid) {
            let given = ByteCounts(bytesIn: Int64((Double(entry.bytes.bytesIn) * shareIn).rounded(.down)),
                                   bytesOut: Int64((Double(entry.bytes.bytesOut) * shareOut).rounded(.down)))
            credit[pid] = given
            taken += given
            budget.bytesIn -= given.bytesIn
            budget.bytesOut -= given.bytesOut
            let rest = ByteCounts(bytesIn: entry.bytes.bytesIn - given.bytesIn, bytesOut: entry.bytes.bytesOut - given.bytesOut)
            if rest.bytesIn > 0 || rest.bytesOut > 0 { left[pid] = Hidden(processName: entry.processName, bytes: rest) }
        }

        // Then the uploads owed from before, oldest first, from what's left.
        for index in ledger.owed.indices where budget.bytesOut > 0 {
            let paid = min(ledger.owed[index].bytesOut, budget.bytesOut)
            ledger.owed[index].bytesOut -= paid
            budget.bytesOut -= paid
            taken.bytesOut += paid
        }
        ledger.owed.removeAll { $0.bytesOut <= 0 }
        if owedNow > 0, !carriers.isEmpty || !ledger.held.isEmpty {
            ledger.owed.append(Owed(bytesOut: owedNow, at: now))
        }

        // What was held and no app read goes back to its carrier.
        var released: [Int32: Int64] = [:]
        for (pid, entry) in ledger.held where heldTotal > 0 {
            let back = entry.bytes.bytesIn
                - Int64((Double(claimed) * Double(entry.bytes.bytesIn) / Double(heldTotal)).rounded())
            if back > 0 { released[pid] = back }
        }
        let previousHeld = ledger.held
        ledger.held = [:]
        // While an app is on a shown tunnel, what the carriers received and
        // no app read yet is held a sample.
        let holding = !ledger.shares.isEmpty || shown.bytesIn > 0
        let changed = taken.bytesIn > 0 || taken.bytesOut > 0 || !previousHeld.isEmpty || (holding && budget.bytesIn > 0)
        guard changed else { return Result(rows: sample, carriers: [], left: left, ledger: ledger) }

        // Off the carriers, each in proportion to what it moved.
        var rows: [NettopRow] = []
        var seen = Set<Int32>()
        for row in sample {
            seen.insert(row.pid)
            if carrierPIDs.contains(row.pid) {
                let offIn = moved.bytesIn > 0
                    ? min(Int64((Double(taken.bytesIn) * Double(row.internetBytesIn) / Double(moved.bytesIn)).rounded()),
                          row.internetBytesIn) : 0
                let offOut = moved.bytesOut > 0
                    ? min(Int64((Double(taken.bytesOut) * Double(row.internetBytesOut) / Double(moved.bytesOut)).rounded()),
                          row.internetBytesOut) : 0
                let hold = holding ? row.internetBytesIn - offIn : 0
                if hold > 0 { ledger.held[row.pid] = Hidden(processName: row.processName,
                                                           bytes: ByteCounts(bytesIn: hold, bytesOut: 0)) }
                rows.append(row.adding(ByteCounts(bytesIn: released[row.pid, default: 0] - offIn - hold,
                                                  bytesOut: -offOut)))
            } else if let given = credit[row.pid] {
                rows.append(row.adding(given))
            } else {
                rows.append(row)
            }
        }
        // An app with nothing outside the tunnel has no row in the main
        // stream, nor a carrier that's quiet now.
        for (pid, given) in credit.sorted(by: { $0.key < $1.key })
        where !seen.contains(pid) && (given.bytesIn > 0 || given.bytesOut > 0) {
            rows.append(NettopRow(pid: pid, processName: hidden[pid]?.processName ?? "",
                                  bytesIn: given.bytesIn, bytesOut: given.bytesOut))
        }
        for (pid, back) in released.sorted(by: { $0.key < $1.key }) where !seen.contains(pid) {
            rows.append(NettopRow(pid: pid, processName: previousHeld[pid]?.processName ?? "", bytesIn: back, bytesOut: 0))
        }
        return Result(rows: rows, carriers: Set(carriers.filter { $0.internetBytesIn > 0 || $0.internetBytesOut > 0 }.map(\.pid)),
                      left: left, ledger: ledger)
    }
}

extension NettopRow {
    /// The same row with internet bytes added (or, negative, taken off).
    func adding(_ bytes: ByteCounts) -> NettopRow {
        var row = NettopRow(pid: pid, processName: processName,
                  bytesIn: bytesIn + bytes.bytesIn, bytesOut: bytesOut + bytes.bytesOut,
                  localBytesIn: localBytesIn, localBytesOut: localBytesOut,
                  subtractableLocalIn: subtractableLocalIn, subtractableLocalOut: subtractableLocalOut,
                  servers: servers, tunnels: tunnels, loopback: loopback)
        row.incoming = incoming
        return row
    }
}

/// Runs `TunnelCredit` for `MonitorViewModel`: the second `nettop`, only
/// while a carrier moves traffic, and what it saw since the last sample. On
/// the main thread.
public final class TunnelCreditor {
    /// The carrier whose traffic went to the apps in the last minute, by pid,
    /// for Network to name it.
    public private(set) var activeCarrier: Int32?
    public var onActiveCarrierChange: ((Int32?) -> Void)?

    private let stream: NettopStream
    private let isCarrierProcess: (Int32, String) -> Bool
    private var carrierCache: [Int32: Bool] = [:]
    /// What the second stream saw since the last main sample, and what of
    /// the one before wasn't credited yet.
    private var fresh: [Int32: TunnelCredit.Hidden] = [:]
    private var carried: [Int32: TunnelCredit.Hidden] = [:]
    /// What a tunnel the main stream shows left unmatched (#838).
    private var ledger = TunnelCredit.Ledger()
    private var visibleTunnels: [String: Date] = [:]
    private var lastCarrierTraffic: Date?
    private var lastCredit: Date?
    private var running = false

    /// The second stream stops this long after the last carrier traffic.
    static let idleStop: TimeInterval = 120
    /// A tunnel the main stream showed is taken as shown for this long.
    static let visibleFor: TimeInterval = 300

    public init(stream: NettopStream = NettopStream(interfaces: .all),
                isCarrier: @escaping (Int32, String) -> Bool = { pid, name in
                    TunnelCarrier.isCarrier(processName: name, path: AppIdentityResolver.executablePath(pid: pid))
                }) {
        self.stream = stream
        self.isCarrierProcess = isCarrier
        stream.onSample = { [weak self] sample in
            DispatchQueue.main.async { self?.record(sample) }
        }
    }

    public func setSampleInterval(_ seconds: Int) { stream.setSampleInterval(seconds) }

    public func stop() {
        if running { stream.stop() }
        running = false
        fresh = [:]
        carried = [:]
        ledger = TunnelCredit.Ledger()
    }

    private func isCarrier(_ row: NettopRow) -> Bool {
        if let known = carrierCache[row.pid] { return known }
        let answer = isCarrierProcess(row.pid, row.processName)
        if carrierCache.count > 1024 { carrierCache = [:] }
        carrierCache[row.pid] = answer
        return answer
    }

    /// A sample of the second stream: kept until the next main sample.
    public func record(_ sample: [NettopRow]) {
        guard running else { return }
        let found = TunnelCredit.hidden(in: sample, visibleTunnels: Set(visibleTunnels.keys), isCarrier: isCarrier)
        Self.merge(found, into: &fresh)
    }

    public var isRunning: Bool { running }

    private static func merge(_ entries: [Int32: TunnelCredit.Hidden], into pool: inout [Int32: TunnelCredit.Hidden]) {
        for (pid, entry) in entries {
            pool[pid, default: TunnelCredit.Hidden(processName: entry.processName,
                                                   bytes: ByteCounts(bytesIn: 0, bytesOut: 0))].bytes += entry.bytes
        }
    }

    /// The main stream's sample, with what the second one saw credited.
    public func credit(_ sample: [NettopRow], now: Date = Date()) -> [NettopRow] {
        for row in sample { for interface in row.tunnels.keys { visibleTunnels[interface] = now } }
        visibleTunnels = visibleTunnels.filter { now.timeIntervalSince($0.value) < Self.visibleFor }

        let carriers = sample.filter { isCarrier($0) && ($0.internetBytesIn > 0 || $0.internetBytesOut > 0) }
        if !carriers.isEmpty {
            lastCarrierTraffic = now
            if !running { running = true; stream.start() }
        } else if running, let last = lastCarrierTraffic, now.timeIntervalSince(last) > Self.idleStop {
            stop()
        }

        var pool = carried
        Self.merge(fresh, into: &pool)
        let result = TunnelCredit.apply(to: sample, hidden: pool, isCarrier: isCarrier, ledger: ledger, now: now)
        ledger = result.ledger
        // What wasn't credited waits one more sample, the two streams' samples
        // being a moment apart; never more than one sample's worth.
        carried = [:]
        for (pid, rest) in result.left {
            guard let recent = fresh[pid] else { continue }
            carried[pid] = TunnelCredit.Hidden(processName: rest.processName,
                                               bytes: ByteCounts(bytesIn: min(rest.bytes.bytesIn, recent.bytes.bytesIn),
                                                                 bytesOut: min(rest.bytes.bytesOut, recent.bytes.bytesOut)))
        }
        fresh = [:]
        if let carrier = result.carriers.first {
            lastCredit = now
            setActive(carrier)
        } else if let last = lastCredit, now.timeIntervalSince(last) > 60 {
            lastCredit = nil
            setActive(nil)
        }
        return result.rows
    }

    private func setActive(_ pid: Int32?) {
        guard activeCarrier != pid else { return }
        activeCarrier = pid
        onActiveCarrierChange?(pid)
    }
}
