import Darwin
import Foundation

/// Says of each TCP connection `nettop` lists whether the other side opened it
/// (#955). `nettop` doesn't say, and the content filter would have to be asked
/// about every one that comes in, so a mistake there could cut one off.
///
/// The two ports tell nearly always. The end that opens a connection takes a
/// high port its system picks, and the other end is a server's, usually low.
/// When both are high (AirPlay's helpers, a file-sharing app), the app holding
/// the connection is looked at: it's a server's if the app listens on that
/// port. macOS answers that for the user's own apps and for nobody else's
/// (the kernel's whole list of ports is withheld from apps), and one it won't
/// answer for counts as this Mac's own: never called incoming on a guess.
///
/// Decided once, when a connection is first seen, and kept while it lasts, so
/// a server that stops listening doesn't turn its open connections round.
public final class IncomingConnections {

    private let isListening: (_ pid: Int32, _ port: Int) -> Bool
    private var cameIn: [String: Bool] = [:]
    private var seen = Set<String>()

    public init(isListening: @escaping (_ pid: Int32, _ port: Int) -> Bool = IncomingConnections.listens) {
        self.isListening = isListening
    }

    /// The first port macOS gives a connection this Mac opens.
    static let firstOwnPort = 49_152
    /// Below what any system picks for the end that opens a connection: Linux
    /// starts at 32768, Windows, iPhones and Macs at 49152.
    static let firstClientPort = 32_768

    /// What macOS itself serves: a web server, sharing files, screens, printers
    /// and media, Remote Login, Remote Management and AirPlay. An app never
    /// opens a connection from one of these, so one here came in even when a
    /// router on the way gave the far end a low port. macOS's own processes
    /// can't be asked whether they listen.
    static let servicePorts: Set<Int> = [22, 80, 88, 139, 443, 445, 548, 631, 3283, 3689, 5000, 5900, 7000]

    /// `connection` is the whole label, both ends and their ports.
    public func cameIn(_ connection: String, pid: Int32, localPort: Int, remotePort: Int) -> Bool {
        seen.insert(connection)
        if let known = cameIn[connection] { return known }
        let answer: Bool
        if localPort >= Self.firstOwnPort, remotePort < Self.firstClientPort {
            answer = false
        } else if localPort < Self.firstClientPort, remotePort >= Self.firstClientPort {
            answer = true
        } else if Self.servicePorts.contains(localPort), remotePort >= 1_024, !Self.servicePorts.contains(remotePort) {
            answer = true
        } else {
            answer = isListening(pid, localPort)
        }
        cameIn[connection] = answer
        return answer
    }

    /// A sample ended: what it didn't list has closed.
    public func sampleEnded() {
        cameIn = cameIn.filter { seen.contains($0.key) }
        seen.removeAll(keepingCapacity: true)
    }

    /// Whether the process has a TCP socket waiting for connections on `port`.
    /// False for a process macOS won't show, one that isn't the user's.
    public static func listens(pid: Int32, port: Int) -> Bool {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return false }
        // Room for a few opened between the two calls.
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        guard filled > 0 else { return false }
        for file in files.prefix(Int(filled) / stride) where file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let length = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDSOCKETINFO, &info, length) == length,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let tcp = info.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
            if Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport))) == port { return true }
        }
        return false
    }
}

/// The far end of connections other devices opened, and the port they reached.
public struct IncomingPeer: Hashable {
    public let address: String
    public let port: Int
    /// On this Mac's own network, by its address.
    public let isLocal: Bool

    public init(address: String, port: Int, isLocal: Bool) {
        self.address = address
        self.port = port
        self.isLocal = isLocal
    }
}
