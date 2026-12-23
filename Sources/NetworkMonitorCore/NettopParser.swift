import Foundation

/// One process's byte movement within a single `nettop` sample.
public struct NettopRow: Equatable {
    public let pid: Int32
    /// Process name as `nettop` reports it — truncated to the kernel's 15-char
    /// `p_comm` limit, e.g. "Google Chrome H". Only a display fallback; real
    /// identity comes from `proc_pidpath`.
    public let processName: String
    /// Everything the process moved, local and internet together.
    public let bytesIn: Int64
    public let bytesOut: Int64
    /// The part of the above that never left the LAN, summed from the process's
    /// connection rows. Kept out of every displayed figure. See `RemoteEndpoint`.
    public internal(set) var localBytesIn: Int64
    public internal(set) var localBytesOut: Int64
    /// The subset of the local bytes trustworthy enough to subtract from the
    /// kernel's interface total: unicast LAN peers only, never multicast, and
    /// only on an interface the total counts (#855).
    public internal(set) var subtractableLocalIn: Int64
    public internal(set) var subtractableLocalOut: Int64

    /// What the app reports: bytes that actually crossed the internet.
    ///
    /// Clamped at zero because the two figures come from different rows of the
    /// same sample, and a process whose connections churn mid-sample can report
    /// slightly more local bytes than its parent row totals.
    public var internetBytesIn: Int64 { max(bytesIn - localBytesIn, 0) }
    public var internetBytesOut: Int64 { max(bytesOut - localBytesOut, 0) }

    /// The internet bytes again, by the address of the server at the far end,
    /// summed from the process's connection rows. What Usage History records as
    /// the servers each app talked to.
    ///
    /// Can add up to a little less than `internetBytesIn`/`Out`: a socket that
    /// opened and closed between two samples leaves no connection row, while its
    /// bytes still reach the process row.
    public internal(set) var servers: [String: ByteCounts]

    /// What moved over connections another device opened to this Mac, by who
    /// and which port (#955). Those from the internet are in `servers` too;
    /// those from the Mac's own network only here, as they're in no figure.
    /// TCP only, and only over what the total counts and a VPN: a virtual
    /// machine on this Mac, or AirDrop, isn't another device reaching it.
    public internal(set) var incoming: [IncomingPeer: ByteCounts] = [:]

    /// Internet bytes on a tunnel (`utun`, `ipsec`…), by interface: what the
    /// process sent into a proxy's or a VPN's tunnel (#356). Only filled when
    /// the stream has an `interface` column. See `TunnelCredit`.
    public internal(set) var tunnels: [String: ByteCounts]

    public var tunnelBytes: ByteCounts {
        tunnels.values.reduce(ByteCounts(bytesIn: 0, bytesOut: 0)) { var sum = $0; sum += $1; return sum }
    }

    /// The process's sockets on loopback, by port: how an app reaches a proxy
    /// set as the system's (`127.0.0.1:7890`), and how the proxy answers. Only
    /// filled when the stream has an `interface` column, which `-t external`
    /// never shows loopback in. See `TunnelCredit`.
    public internal(set) var loopback: [LoopbackSocket]

    /// What its connection rows showed in this sample, for `UnlistedTraffic`
    /// (#855): all of it, and of that, what went to the internet and what went
    /// to a LAN peer on an interface the total doesn't count (a virtual
    /// machine's bridge, AirDrop's). Short of `bytesIn`/`bytesOut` by what
    /// sockets that closed between two samples moved. Loopback is in `listed`
    /// too: the all-interfaces stream's process rows count it.
    var listed = ByteCounts(bytesIn: 0, bytesOut: 0)
    var listedUncounted = ByteCounts(bytesIn: 0, bytesOut: 0)
    var listedInternet = ByteCounts(bytesIn: 0, bytesOut: 0)

    /// Its UDP sockets, by port, for `UDPUsageCredit` (#753).
    var udpSockets: [NettopUDPSocket] = []
    var backgroundSockets: [BackgroundSocket] = []
    /// What its internet socket rows add up to, a wildcard peer's included
    /// (`servers` leaves those out): what the rows explain of the process
    /// row, for `TunnelCredit`.
    var internetSocketBytes = ByteCounts(bytesIn: 0, bytesOut: 0)

    public init(pid: Int32, processName: String, bytesIn: Int64, bytesOut: Int64,
                localBytesIn: Int64 = 0, localBytesOut: Int64 = 0,
                subtractableLocalIn: Int64 = 0, subtractableLocalOut: Int64 = 0,
                servers: [String: ByteCounts] = [:], tunnels: [String: ByteCounts] = [:],
                loopback: [LoopbackSocket] = []) {
        self.tunnels = tunnels
        self.loopback = loopback
        self.pid = pid
        self.processName = processName
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
        self.localBytesIn = localBytesIn
        self.localBytesOut = localBytesOut
        self.subtractableLocalIn = subtractableLocalIn
        self.subtractableLocalOut = subtractableLocalOut
        self.servers = servers
    }
}

/// Bytes each way.
public struct ByteCounts: Equatable {
    public var bytesIn: Int64
    public var bytesOut: Int64

    public init(bytesIn: Int64, bytesOut: Int64) {
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }

    public static func += (lhs: inout ByteCounts, rhs: ByteCounts) {
        lhs.bytesIn += rhs.bytesIn
        lhs.bytesOut += rhs.bytesOut
    }
}

/// Parses the CSV stream produced by
/// `nettop -n -x -d -L 0 -s <N> -t external -J time,interface,bytes_in,bytes_out`, or the
/// same with no `-t` for `TunnelCredit`'s stream; and the older layout with no `interface`
/// (see `NettopStream`).
///
/// Two findings drove this design, both verified against `nettop` on macOS 26:
///
/// 1. **Delta mode is mandatory.** In cumulative mode a process total is the sum
///    over its *currently live* sockets, so it goes **down** when a socket
///    closes — Google Chrome Helper was observed at
///    `4529465 → 4529330 → 4523833 → 4518819`. Diffing those snapshots
///    under-counts every app that opens and closes connections. With `-d`, the
///    first sample is a cumulative baseline and every later sample is a true
///    per-interval delta.
///
/// 2. **The first sample must be discarded.** It carries lifetime totals, not a
///    delta. Adding it would credit every process with all traffic since boot.
public struct NettopParser {

    /// Discards the priming sample, whose values are cumulative rather than deltas.
    private var sawFirstSample = false
    private var pending: [NettopRow] = []
    private var buffer = ""
    /// Whether rows carry an `interface` column before their counters, as the
    /// header says (`time,,interface,bytes_in,bytes_out,`).
    private var interfaceColumn = false
    /// Who opened each connection; nil in a stream that needn't know (#955).
    private let origins: IncomingConnections?

    public init(origins: IncomingConnections? = nil) { self.origins = origins }

    /// Feeds raw stdout text and returns any samples completed by it.
    ///
    /// A header closes the sample before it — the only boundary the stream itself
    /// marks. On its own that is a whole sample interval of latency, because the
    /// rows for the second just gone sit here until the *next* second's header
    /// arrives; `NettopStream` closes them early instead and this path is the
    /// fallback. See `closeOnQuiet` for why the early close is safe.
    public mutating func consume(_ text: String) -> [[NettopRow]] {
        buffer += text
        var samples: [[NettopRow]] = []

        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[buffer.startIndex..<newline])
            buffer = String(buffer[buffer.index(after: newline)...])

            if Self.isHeader(line) {
                interfaceColumn = line.contains(",interface,")
                if let sample = closeSample() { samples.append(sample) }
                continue
            }
            // A connection row belongs to the process row above it — nettop emits
            // each process followed by its own sockets — so it is folded into the
            // row already pending rather than becoming a row of its own.
            if let connection = Self.parseConnection(line, interfaceColumn: interfaceColumn,
                                                     captureBackground: pending.last?.processName == "nsurlsessiond") {
                foldConnection(connection)
                continue
            }
            if let row = Self.parseRow(line, interfaceColumn: interfaceColumn) { pending.append(row) }
        }
        return samples
    }

    /// Adds a connection's bytes to its parent process: to its local figures if
    /// they stayed on the LAN, and to its servers if they crossed the internet.
    private mutating func foldConnection(_ connection: Connection) {
        guard let index = pending.indices.last else { return }
        let counts = ByteCounts(bytesIn: max(connection.bytesIn, 0), bytesOut: max(connection.bytesOut, 0))
        pending[index].listed += counts
        if let udp = connection.udp {
            pending[index].udpSockets.append(NettopUDPSocket(port: udp.port, hasWildcardPeer: udp.wildcard,
                                                             bytesIn: connection.bytesIn, bytesOut: connection.bytesOut))
        }
        if let interface = connection.interface {
            if Self.isTunnel(interface), !connection.scope.isLocal {
                pending[index].tunnels[interface, default: ByteCounts(bytesIn: 0, bytesOut: 0)]
                    += ByteCounts(bytesIn: connection.bytesIn, bytesOut: connection.bytesOut)
            } else if interface.hasPrefix("lo"), let ports = connection.ports,
                      connection.bytesIn > 0 || connection.bytesOut > 0 {
                pending[index].loopback.append(LoopbackSocket(localPort: ports.local, remotePort: ports.remote,
                                                              bytesIn: connection.bytesIn, bytesOut: connection.bytesOut))
                // Never anyone's LAN traffic: it doesn't leave the Mac.
                return
            }
        }
        let counted = connection.interface.map { InterfaceCounters.mayCount(interfaceNamed: $0) } ?? true
        if let origins, let ends = connection.tcp, counted || Self.isTunnel(connection.interface ?? ""),
           connection.scope != .localMulticast,
           origins.cameIn(ends.label, pid: pending[index].pid, localPort: ends.localPort, remotePort: ends.remotePort),
           counts.bytesIn > 0 || counts.bytesOut > 0,
           let address = RemoteEndpoint.remoteHost(connectionLabel: ends.label) {
            pending[index].incoming[IncomingPeer(address: address, port: ends.localPort,
                                                 isLocal: connection.scope.isLocal),
                                    default: ByteCounts(bytesIn: 0, bytesOut: 0)] += counts
        }
        switch connection.scope {
        case .internet:
            pending[index].listedInternet += counts
        // Only off the counted interfaces, and not through a tunnel (a VPN's
        // private addresses are its apps' internet). A LAN peer on Wi-Fi is no
        // evidence: an app casting to a TV or keeping a router's port open
        // also makes short internet connections, which would look local.
        case .localUnicast where !counted && !Self.isTunnel(connection.interface ?? ""):
            pending[index].listedUncounted += counts
        case .localUnicast, .localMulticast:
            break
        }
        guard connection.scope.isLocal else {
            pending[index].internetSocketBytes += ByteCounts(bytesIn: connection.bytesIn, bytesOut: connection.bytesOut)
            if let socket = connection.background,
               let interface = connection.interface, let ports = connection.ports {
                let key = BackgroundSocket.Key(pid: pending[index].pid, interface: interface,
                                               transport: socket.transport, local: socket.local,
                                               localPort: ports.local, remotePort: ports.remote)
                pending[index].backgroundSockets.append(BackgroundSocket(
                    key: key, peer: socket.peer, counts: ByteCounts(bytesIn: max(connection.bytesIn, 0),
                                                           bytesOut: max(connection.bytesOut, 0))))
            }
            // A wildcard peer has no address to record. Its bytes still count,
            // through the process row.
            if let server = connection.remoteHost,
               connection.bytesIn > 0 || connection.bytesOut > 0 {
                pending[index].servers[server, default: ByteCounts(bytesIn: 0, bytesOut: 0)]
                    += ByteCounts(bytesIn: connection.bytesIn, bytesOut: connection.bytesOut)
            }
            return
        }
        pending[index].localBytesIn += connection.bytesIn
        pending[index].localBytesOut += connection.bytesOut
        // The total is the counted interfaces' bytes, so only what crossed one
        // comes off it. Between this Mac and a virtual machine on it the bytes
        // cross the VM's bridge, which the total leaves out (#855): taking them
        // off lowered Today's total by 40 MB for a 150 MB copy. A socket nettop
        // names no interface for is taken as before.
        if connection.scope.isSubtractable, counted {
            pending[index].subtractableLocalIn += connection.bytesIn
            pending[index].subtractableLocalOut += connection.bytesOut
        }
    }

    struct Connection {
        let scope: TrafficScope
        let bytesIn: Int64
        let bytesOut: Int64
        /// The far end's address, without its port. Nil for a wildcard peer.
        var remoteHost: String? = nil
        /// The interface the socket is on, when the stream has the column.
        var interface: String? = nil
        /// Its two ports, when the stream has the column (for loopback).
        var ports: (local: Int, remote: Int)? = nil
        /// Its local port, and whether nettop leaves its other end out.
        var udp: (port: Int, wildcard: Bool)? = nil
        var background: (local: BackgroundSocket.Address, peer: BackgroundSocket.Address,
                         transport: BackgroundSocket.Transport)? = nil
        /// A TCP connection's label, which names it, and its ports.
        var tcp: (label: String, localPort: Int, remotePort: Int)? = nil
    }

    /// A tunnel's interface: a VPN's or a proxy's (`utun4`), never a link the
    /// bytes physically cross.
    public static func isTunnel(_ interface: String) -> Bool {
        ["utun", "ipsec", "ppp", "tun", "tap"].contains { interface.hasPrefix($0) }
    }

    /// Parses a per-socket row such as
    /// `02:21:32,tcp4 192.168.1.107:60282<->192.168.1.1:445,263,287,`
    ///
    /// These exist only because the stream does not pass `-P`. They carry the one
    /// thing the process rows cannot: where the bytes were going.
    static func parseConnection(_ line: String, interfaceColumn: Bool = false,
                                captureBackground: Bool = false) -> Connection? {
        guard line.contains("<->") else { return nil }
        var fields = line.components(separatedBy: ",")
        if fields.last?.isEmpty == true { fields.removeLast() }
        guard fields.count >= (interfaceColumn ? 5 : 4) else { return nil }

        let bytesOut = Int64(fields.removeLast().trimmingCharacters(in: .whitespaces)) ?? 0
        let bytesIn = Int64(fields.removeLast().trimmingCharacters(in: .whitespaces)) ?? 0
        let interface = interfaceColumn ? fields.removeLast().trimmingCharacters(in: .whitespaces) : nil
        let label = fields.dropFirst().joined(separator: ",")
            .trimmingCharacters(in: .whitespaces)
        let scope = RemoteEndpoint.scope(connectionLabel: label)
        // Only internet peers are kept by address, so only they are parsed again.
        var ports: (local: Int, remote: Int)?
        var udp: (port: Int, wildcard: Bool)?
        var background: (BackgroundSocket.Address, BackgroundSocket.Address, BackgroundSocket.Transport)?
        if interfaceColumn, let separator = label.range(of: "<->") {
            let isIPv6 = RemoteEndpoint.isIPv6Label(label)
            let local = String(label[..<separator.lowerBound])
            let remote = String(label[separator.upperBound...])
            if let localPort = RemoteEndpoint.port(of: local, isIPv6: isIPv6) {
                if let remotePort = RemoteEndpoint.port(of: remote, isIPv6: isIPv6) {
                    ports = (localPort, remotePort)
                }
                if label.hasPrefix("udp4 ") || label.hasPrefix("udp6 ") {
                    udp = (localPort, scope == .internet && remote.hasPrefix("*"))
                }
            }
            if captureBackground, !scope.isLocal, let interface, !interface.isEmpty,
               !interface.hasPrefix("lo"), !Self.isTunnel(interface), let ports,
               (1...65535).contains(ports.local), (1...65535).contains(ports.remote),
               let localAddress = RemoteEndpoint.host(of: local, isIPv6: isIPv6).flatMap(BackgroundSocket.Address.init),
               let peerAddress = RemoteEndpoint.host(of: remote, isIPv6: isIPv6).flatMap(BackgroundSocket.Address.init) {
                switch label.prefix { $0 != " " } {
                case "tcp4", "tcp6": background = (localAddress, peerAddress, .tcp)
                case "quic4", "quic6": background = (localAddress, peerAddress, .quic)
                default: break
                }
            }
        }
        return Connection(scope: scope, bytesIn: bytesIn, bytesOut: bytesOut,
                          remoteHost: scope.isLocal ? nil : RemoteEndpoint.remoteHost(connectionLabel: label),
                          interface: interface?.isEmpty == false ? interface : nil, ports: ports, udp: udp,
                          background: background,
                          tcp: label.hasPrefix("tcp") ? ports.map { (label, $0.local, $0.remote) } : nil)
    }

    /// Emits whatever is buffered, for use when the stream ends.
    public mutating func flush() -> [NettopRow]? { closeSample() }

    /// Closes the pending sample early, once the stream has fallen quiet.
    ///
    /// Safe because a sample is written as one burst: measured against nettop on
    /// macOS 26, every row of a sample lands within the same millisecond and the
    /// next sample is a full second behind it. So silence *is* the boundary, and
    /// waiting for the next header only serves to publish figures a second after
    /// they were true.
    ///
    /// Refuses while a line is half-delivered. Closing there would strand the
    /// connection rows that follow — `foldConnection` attaches them to the
    /// process row above, and with nothing pending they would be dropped, which
    /// silently counts a LAN transfer as internet traffic. The caller falls back
    /// to the header boundary in that case, which costs latency and nothing else.
    public mutating func closeOnQuiet() -> [NettopRow]? {
        guard !hasPartialLine else { return nil }
        return closeSample()
    }

    /// True when the last chunk ended mid-line, so more of this sample is still
    /// in flight.
    public var hasPartialLine: Bool { !buffer.isEmpty }

    private mutating func closeSample() -> [NettopRow]? {
        defer { pending = [] }
        guard !pending.isEmpty else { return nil }
        origins?.sampleEnded()
        guard sawFirstSample else {
            sawFirstSample = true   // priming sample: cumulative, not a delta
            return nil
        }
        return pending
    }

    /// Call when the `nettop` process restarts — the next sample is cumulative again.
    public mutating func resetForRestart() {
        sawFirstSample = false
        pending = []
        buffer = ""
    }

    public static func isHeader(_ line: String) -> Bool {
        line.hasPrefix("time,") || line.hasPrefix(",bytes_in")
    }

    /// Parses one data row, e.g. `02:21:32.760799,mDNSResponder.501,7845,6862,`
    ///
    /// Fields are read from the **right**, not the left. A process name may
    /// contain a comma (nettop does not quote it), which would break
    /// left-to-right field indexing; the trailing numeric columns are always the
    /// last two populated fields regardless.
    public static func parseRow(_ line: String, interfaceColumn: Bool = false) -> NettopRow? {
        guard !line.isEmpty else { return nil }

        var fields = line.components(separatedBy: ",")
        // The row ends with a delimiter, leaving a trailing empty field.
        if fields.last?.isEmpty == true { fields.removeLast() }
        // time + name (+ an empty interface) + 2 counters
        guard fields.count >= (interfaceColumn ? 5 : 4) else { return nil }

        let bytesOut = Int64(fields.removeLast().trimmingCharacters(in: .whitespaces)) ?? 0
        let bytesIn = Int64(fields.removeLast().trimmingCharacters(in: .whitespaces)) ?? 0
        // A process row's interface is empty: its sockets each have their own.
        if interfaceColumn { fields.removeLast() }

        // Whatever sits between the timestamp and the counters is the name,
        // rejoined so embedded commas survive.
        let identifier = fields.dropFirst().joined(separator: ",")
            .trimmingCharacters(in: .whitespaces)
        guard !identifier.isEmpty else { return nil }

        // Per-connection sub-rows appear if `-P` is ever dropped. They carry no
        // pid and would otherwise double-count their parent process.
        guard !identifier.contains("<->") else { return nil }

        // `name.pid` — split on the LAST dot, because names contain dots
        // (`com.apple.WebKit`, `launchd.develop`).
        guard let dot = identifier.lastIndex(of: "."),
              let pid = Int32(identifier[identifier.index(after: dot)...])
        else { return nil }

        return NettopRow(pid: pid,
                         processName: String(identifier[identifier.startIndex..<dot]),
                         bytesIn: bytesIn,
                         bytesOut: bytesOut)
    }
}
