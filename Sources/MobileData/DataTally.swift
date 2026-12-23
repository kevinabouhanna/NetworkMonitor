import Foundation

/// The data used between readings, though the counters start again with the phone.
public struct DataTally: Equatable {
    /// By interface: `pdp_ip0` is mobile data, `bridge100` the hotspot.
    public var bytes: [String: UInt64] = [:]
    /// The same from `getifaddrs`, to see if they agree.
    public var bytes32: [String: UInt64] = [:]
    /// For each restart, how long before it the last reading was: what was used
    /// in that time is lost.
    public var unreadBeforeRestart: [TimeInterval] = []
    /// Counters that went down from below 2 GB: taken for an interface made again,
    /// though more than 2 GB between two readings looks the same.
    public var unsureDrops = 0
    /// The longest time between two readings.
    public var longestGap: TimeInterval = 0

    public init(_ readings: [DataReading]) {
        guard let first = readings.first else { return }
        var boot = first.boot, date = first.date
        var last: [String: InterfaceCounter] = [:]
        for counter in first.interfaces { last[counter.name] = counter }
        for reading in readings.dropFirst() {
            longestGap = max(longestGap, reading.date.timeIntervalSince(date))
            if !reading.boot.isSameStart(as: boot) {
                last = [:]
                unreadBeforeRestart.append(max(0, reading.boot.time.timeIntervalSince(date)))
            }
            for counter in reading.interfaces {
                let before = last[counter.name]
                bytes[counter.name, default: 0] += added(counter.received, since: before?.received, isFirstSight: before == nil)
                    + added(counter.sent, since: before?.sent, isFirstSight: before == nil)
                bytes32[counter.name, default: 0] += added(counter.received32.map(UInt64.init), since: before?.received32.map(UInt64.init), isFirstSight: before == nil)
                    + added(counter.sent32.map(UInt64.init), since: before?.sent32.map(UInt64.init), isFirstSight: before == nil)
                // A read that failed one way keeps what that way last said.
                last[counter.name] = InterfaceCounter(name: counter.name, received: counter.received ?? before?.received,
                                                      sent: counter.sent ?? before?.sent,
                                                      received32: counter.received32 ?? before?.received32,
                                                      sent32: counter.sent32 ?? before?.sent32)
            }
            boot = reading.boot
            date = reading.date
        }
    }

    public static func isMobile(_ name: String) -> Bool { name.hasPrefix("pdp_ip") }
    public static func isHotspot(_ name: String) -> Bool { name.hasPrefix("bridge") || name.hasPrefix("ap") }

    public var mobile: UInt64 { bytes.filter { Self.isMobile($0.key) }.values.reduce(0, +) }
    public var mobile32: UInt64 { bytes32.filter { Self.isMobile($0.key) }.values.reduce(0, +) }

    /// What a counter gained. One that went down either passed 4 GB, which the
    /// system's 64-bit counters do too for an ordinary app (seen on macOS 27 and
    /// in the simulator), or its interface was made again and it started from 0.
    /// One not read before is new since the last reading, so all of it counts, unless its
    /// interface was there and only this way of reading it had failed.
    /// From the upper half it's taken for the first, otherwise for the second.
    private mutating func added(_ now: UInt64?, since before: UInt64?, isFirstSight: Bool) -> UInt64 {
        guard let now else { return 0 }
        guard let before else { return isFirstSight ? now : 0 }
        if before <= now { return now - before }
        let wrap = UInt64(1) << 32
        if before < wrap, before >= wrap / 2 { return now + wrap - before }
        unsureDrops += 1
        return now
    }
}

/// The count beside what Settings said, from the first time it was typed in to
/// the last.
public struct SettingsComparison: Equatable {
    public var counted: Double
    /// Settings' figure if its GB is 1,000 MB, and if it's 1,024. Apple doesn't say which.
    public var settings1000: Double
    public var settings1024: Double
    /// How far off Settings' own rounding could make it, in percent.
    public var roundingPercent: Double

    public var percent1000: Double { (counted - settings1000) / settings1000 * 100 }
    public var percent1024: Double { (counted - settings1024) / settings1024 * 100 }

    /// nil until Settings has been typed in twice, with some data in between.
    public init?(_ all: [DataReading]) {
        let readings = Self.current(all)
        guard let start = readings.firstIndex(where: { $0.settingsBytes != nil }),
              let end = readings.lastIndex(where: { $0.settingsBytes != nil }), end > start,
              let before = readings[start].settingsBytes, let after = readings[end].settingsBytes, after > before
        else { return nil }
        counted = Double(DataTally(Array(readings[start...end])).mobile)
        settings1000 = after - before
        settings1024 = settings1000 * Self.gigabyteRatio
        roundingPercent = ((readings[start].settingsMargin ?? 0) + (readings[end].settingsMargin ?? 0)) / settings1000 * 100
    }

    /// What's been read since the check was last started again, after a figure typed wrong.
    public static func current(_ readings: [DataReading]) -> [DataReading] {
        guard let again = readings.lastIndex(where: { $0.startsCheckAgain == true }) else { return readings }
        return Array(readings[again...])
    }

    /// Settings writes GB for what's typed; in MB the difference is smaller, so
    /// type both in GB.
    static let gigabyteRatio = 1_073_741_824.0 / 1_000_000_000
}
