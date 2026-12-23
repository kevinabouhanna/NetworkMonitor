import Darwin
import Foundation

/// What one network interface has carried since the phone started, as the
/// system counts it. Read two ways, since Apple promises neither (#958): the
/// routing table's 64-bit counters, and `getifaddrs`' 32-bit ones. Both start again
/// from 0 every 4 GB for an ordinary app, whatever their size.
public struct InterfaceCounter: Codable, Equatable {
    public var name: String
    public var received: UInt64?
    public var sent: UInt64?
    public var received32: UInt32?
    public var sent32: UInt32?

    public init(name: String, received: UInt64? = nil, sent: UInt64? = nil,
                received32: UInt32? = nil, sent32: UInt32? = nil) {
        self.name = name
        self.received = received
        self.sent = sent
        self.received32 = received32
        self.sent32 = sent32
    }
}

public enum InterfaceCounters {
    /// Every interface that has carried something, by name. Loopback is left out.
    public static func read() -> [InterfaceCounter] {
        var found: [String: InterfaceCounter] = [:]
        for (name, received, sent) in routingTable() {
            found[name, default: InterfaceCounter(name: name)].received = received
            found[name]?.sent = sent
        }
        for (name, received, sent) in addressList() {
            found[name, default: InterfaceCounter(name: name)].received32 = received
            found[name]?.sent32 = sent
        }
        return found.values
            .filter { !$0.name.hasPrefix("lo") }
            .filter { ($0.received ?? 0) + ($0.sent ?? 0) > 0 || ($0.received32 ?? 0) > 0 || ($0.sent32 ?? 0) > 0 }
            .sorted { $0.name < $1.name }
    }

    /// RTM_IFINFO2, which the iPhone's headers leave out though they declare its message.
    private static let interfaceInfo2: UInt8 = 0x12

    private static func routingTable() -> [(String, UInt64, UInt64)] {
        var path: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&path, UInt32(path.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        size += 4096 // an interface can appear between the two calls
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&path, UInt32(path.count), &buffer, &size, nil, 0) == 0 else { return [] }
        var out: [(String, UInt64, UInt64)] = []
        buffer.withUnsafeBytes { bytes in
            var offset = 0
            while offset + 4 <= size {
                let length = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard length >= 4, offset + length <= size else { return }
                if bytes[offset + 3] == interfaceInfo2, length >= MemoryLayout<if_msghdr2>.size {
                    let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil {
                        out.append((String(cString: name), message.ifm_data.ifi_ibytes, message.ifm_data.ifi_obytes))
                    }
                }
                offset += length
            }
        }
        return out
    }

    private static func addressList() -> [(String, UInt32, UInt32)] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var out: [(String, UInt32, UInt32)] = []
        var next = first
        while let entry = next {
            next = entry.pointee.ifa_next
            guard entry.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let data = entry.pointee.ifa_data else { continue }
            let counts = data.assumingMemoryBound(to: if_data.self).pointee
            out.append((String(cString: entry.pointee.ifa_name), counts.ifi_ibytes, counts.ifi_obytes))
        }
        return out
    }
}

/// Which start of the phone this is: counters go back to 0 at each one.
public struct BootMark: Codable, Equatable {
    public var session: String?
    public var time: Date

    public init(session: String? = nil, time: Date) {
        self.session = session
        self.time = time
    }

    public static func current() -> BootMark {
        var value = timeval()
        var size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &value, &size, nil, 0)
        let time = Date(timeIntervalSince1970: TimeInterval(value.tv_sec))
        var text = [CChar](repeating: 0, count: 64)
        var length = text.count
        let known = sysctlbyname("kern.bootsessionuuid", &text, &length, nil, 0) == 0
        let session = String(cString: text)
        return BootMark(session: known && !session.isEmpty ? session : nil, time: time)
    }

    /// The boot time moves a little whenever the clock is corrected, so without
    /// a session to compare, two minutes apart is still the same start.
    public func isSameStart(as other: BootMark) -> Bool {
        if let session, let theirs = other.session { return session == theirs }
        return abs(time.timeIntervalSince(other.time)) < 120
    }
}
