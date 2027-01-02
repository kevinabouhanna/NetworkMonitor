import Foundation

/// What the filter says about itself (#1097). A saved setting doesn't say
/// whether the filter runs; only the filter does, and needs no internet for it.
public struct FilterStatus: Codable, Equatable, Sendable {

    public enum Phase: String, Codable, Sendable {
        /// macOS hasn't started it in this process, or has stopped it.
        case stopped
        /// Started, its settings not yet taken by macOS.
        case starting
        /// Its settings are applied: macOS hands it connections.
        case running
        /// macOS refused its settings.
        case failed
    }

    /// Which start of the filter this is, its process and a count: another
    /// start, in the same process or a new one, is never the same.
    public let run: String
    public let phase: Phase
    /// When macOS last handed it a connection, and how many since this start:
    /// with these, a silence is macOS's, or the way to the app's.
    public let lastFlow: Date?
    public let flows: Int
    /// When it last sent the app a report (#1106): later than any the app got,
    /// they're lost on the way. Not every connection is reported.
    public let lastReport: Date?

    public init(run: String, phase: Phase, lastFlow: Date? = nil, flows: Int = 0, lastReport: Date? = nil) {
        self.run = run
        self.phase = phase
        self.lastFlow = lastFlow
        self.flows = flows
        self.lastReport = lastReport
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data) -> FilterStatus? {
        try? JSONDecoder().decode(FilterStatus.self, from: data)
    }

    /// For the log: nothing in it says where a connection went.
    public func summary(now: Date = Date()) -> String {
        let last = lastFlow.map { "the last \(Int(now.timeIntervalSince($0))) s ago" } ?? "none yet"
        return "start \(run), \(phase.rawValue), \(flows) connections from macOS, \(last)"
    }
}

/// Keeps the count of starts for `FilterStatus`, in the filter.
public struct FilterRuns {
    private let process: Int32
    private var count = 0
    private var phase = FilterStatus.Phase.stopped
    private var lastFlow: Date?
    private var flows = 0
    private var lastReport: Date?

    public init(process: Int32) { self.process = process }

    public var status: FilterStatus {
        FilterStatus(run: "\(process).\(count)", phase: phase, lastFlow: lastFlow, flows: flows,
                     lastReport: lastReport)
    }

    /// The number of the start, for `settled` to say which one it's about.
    public mutating func started() -> Int {
        count += 1
        phase = .starting
        lastFlow = nil
        flows = 0
        lastReport = nil
        return count
    }

    /// macOS took the settings of start `number`, or didn't. About an earlier
    /// start, or one stopped meanwhile, it changes nothing.
    public mutating func settled(_ number: Int, failed: Bool) {
        guard number == count, phase == .starting else { return }
        phase = failed ? .failed : .running
    }

    /// Start `number` was stopped. One that's over already changes nothing.
    public mutating func stopped(_ number: Int) {
        guard number == count else { return }
        phase = .stopped
    }

    public mutating func flow(at now: Date = Date()) {
        lastFlow = now
        flows += 1
    }

    public mutating func reported(at now: Date = Date()) {
        lastReport = now
    }
}
