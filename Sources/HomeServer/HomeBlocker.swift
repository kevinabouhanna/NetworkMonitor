import Foundation

/// Why the home's blocker couldn't be read.
public enum HomeError: Error, Equatable {
    case noAnswer
    case wrongPassword
    /// Too many wrong passwords: it wants a wait.
    case tooManyTries
    /// Something answered, but not a blocker the app knows.
    case notABlocker
    /// It answers http only by sending on to https.
    case movedToHTTPS
    case untrustedCertificate
    /// It is one, and said something the app can't read.
    case unreadable
    /// The kept password couldn't be read, so nothing was asked.
    case passwordNotRead
    /// It said no to a change.
    case refused
    /// It took a change, and goes on as before: a stronger rule of its own.
    case noEffect
}

/// What it says about itself.
public struct HomeStatus: Equatable {
    public let version: String
    /// Whether it's blocking, or paused from its own page.
    public let isBlocking: Bool
    /// When a pause ends by itself.
    public let pausedUntil: Date?

    public init(version: String, isBlocking: Bool, pausedUntil: Date? = nil) {
        self.version = version
        self.isBlocking = isBlocking
        self.pausedUntil = pausedUntil
    }

    /// Whether it can be asked what it does for one device: since 0.107.58.
    /// A version that isn't a number, a build of someone's own, is taken as new.
    public var answersForDevices: Bool {
        let parts = (version.drop { $0 == "v" }.split(separator: "-").first ?? "").split(separator: ".").map { Int($0) }
        guard parts.count == 3, let major = parts[0], let minor = parts[1], let patch = parts[2] else { return true }
        return (major, minor, patch) >= (0, 107, 58)
    }
}

/// One question a device asked: where is this site?
public struct HomeLookup: Equatable {
    public enum Outcome: Equatable {
        case opened
        case blocked
    }

    public let time: LogTime
    /// The device's address on the network.
    public let device: String
    /// What the server calls it, if anything.
    public let name: String
    public let site: String
    public let outcome: Outcome

    public init(time: LogTime, device: String, name: String, site: String, outcome: Outcome) {
        self.time = time
        self.device = device
        self.name = name
        self.site = site
        self.outcome = outcome
    }
}

/// A moment in a server's log, to the nanosecond as it writes it: two lookups
/// often share a millisecond, and a `Date` can't tell them apart.
public struct LogTime: Comparable, Hashable {
    public let seconds: Int
    public let nanoseconds: Int

    public init(seconds: Int, nanoseconds: Int = 0) {
        self.seconds = seconds
        self.nanoseconds = nanoseconds
    }

    public var date: Date { Date(timeIntervalSince1970: Double(seconds) + Double(nanoseconds) / 1e9) }

    public static func < (a: LogTime, b: LogTime) -> Bool {
        (a.seconds, a.nanoseconds) < (b.seconds, b.nanoseconds)
    }

    /// `2026-12-24T14:02:41.123456789+02:00`, or nil.
    public init?(_ text: String) {
        var whole = text, nanos = 0
        if let dot = text.firstIndex(of: ".") {
            let digits = text[text.index(after: dot)...].prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty else { return nil }
            nanos = Int(String(digits.prefix(9)).padding(toLength: 9, withPad: "0", startingAt: 0)) ?? 0
            whole = String(text[..<dot]) + text[digits.endIndex...]
        }
        guard let date = Self.formatter.date(from: whole) else { return nil }
        self.init(seconds: Int(date.timeIntervalSince1970), nanoseconds: nanos)
    }

    /// Safe from any thread, as Foundation documents it.
    private static let formatter = ISO8601DateFormatter()
}

/// A page of the log, newest first.
public struct HomeLogPage: Equatable {
    public let lookups: [HomeLookup]
    /// What to ask for the page before it; nil at the end of the log.
    public let older: String?

    public init(lookups: [HomeLookup], older: String?) {
        self.lookups = lookups
        self.older = older
    }
}

/// A blocker at home the app can read (#1062): AdGuard Home today.
public protocol HomeBlocker {
    func status() async throws -> HomeStatus
    /// The names given to devices by hand, each with the addresses it's under.
    func namedDevices() async throws -> [String: [String]]
    func log(olderThan: String?, limit: Int) async throws -> HomeLogPage
    /// Whether it writes its lookups down at all.
    func keepsLog() async throws -> Bool
}
