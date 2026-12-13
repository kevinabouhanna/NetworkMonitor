import Foundation

/// What the Data Today widget shows (#108), as the app took it from Usage
/// History. The app writes it; the widget only reads it, from a file, since a
/// widget runs in a sandbox of its own and can't open the history itself.
///
/// Figures are internet bytes, the popover's and Usage History's: the same day
/// reads the same everywhere.
public struct DataTodayFigures: Codable, Equatable {
    /// One hour of today. `bytes` is nil for an hour that hasn't come yet, or
    /// that passed before NetworkMonitor started counting: a dot, not a bar.
    public struct Hour: Codable, Equatable {
        public var start: Date
        public var bytes: Int64?
        public init(start: Date, bytes: Int64?) { self.start = start; self.bytes = bytes }
    }

    /// The hour that used the most today, and the app behind most of it.
    public struct Busiest: Codable, Equatable {
        public var start: Date
        public var bytes: Int64
        public var app: String?
        public init(start: Date, bytes: Int64, app: String?) {
            self.start = start; self.bytes = bytes; self.app = app
        }
    }

    /// An app among today's biggest. `link` opens it in Usage History; `icon`
    /// is the file name of its icon beside this file, when there is one.
    public struct App: Codable, Equatable {
        public var key: String
        public var name: String
        public var bytes: Int64
        public var icon: String?
        public init(key: String, name: String, bytes: Int64, icon: String? = nil) {
            self.key = key; self.name = name; self.bytes = bytes; self.icon = icon
        }
    }

    /// One of the last seven days.
    public struct Day: Codable, Equatable {
        public var start: Date
        public var bytes: Int64
        public init(start: Date, bytes: Int64) { self.start = start; self.bytes = bytes }
    }

    /// Changes when what's written changes shape, so an older widget can tell.
    public static let version = 1
    public var version = Self.version
    /// The app's language, so the widget reads in it too.
    public var language: String
    /// When the app took the figures: "Updated 14:30".
    public var taken: Date
    /// Midnight at the start of the day they're for.
    public var day: Date
    public var down: Int64
    public var up: Int64
    public var hours: [Hour]
    /// When counting began, if that was today: the first day's "Counting since".
    public var countingSince: Date?
    public var busiest: Busiest?
    public var apps: [App]
    /// The last seven days, today last.
    public var week: [Day]
    /// What the same weekday used by this hour, on average over the last four,
    /// once there are four weeks of history.
    public var usual: Int64?
    /// Yesterday's total, which the small size shows in the early hours.
    public var yesterday: Int64?
    /// What ad blocking stopped today; nil while ad blocking is off.
    public var blocked: Int64?

    public init(language: String, taken: Date, day: Date, down: Int64, up: Int64, hours: [Hour],
                countingSince: Date? = nil, busiest: Busiest? = nil, apps: [App] = [], week: [Day] = [],
                usual: Int64? = nil, yesterday: Int64? = nil, blocked: Int64? = nil) {
        self.language = language; self.taken = taken; self.day = day
        self.down = down; self.up = up; self.hours = hours
        self.countingSince = countingSince; self.busiest = busiest; self.apps = apps; self.week = week
        self.usual = usual; self.yesterday = yesterday; self.blocked = blocked
    }

    public var total: Int64 { down + up }
}

// MARK: - The file

extension DataTodayFigures {
    /// The folder the app writes to and the widget reads from:
    /// `~/Library/Application Support/NetworkMonitor/Widgets`. The widget's
    /// sandbox lets it read this folder and nothing else of the app's.
    ///
    /// The real home, not the sandbox's: inside the widget's sandbox
    /// `NSHomeDirectory()` is its container.
    public static var folder: URL {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir.map { String(cString: $0) } }
            ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/NetworkMonitor/Widgets", isDirectory: true)
    }

    public static let fileName = "today.json"

    /// The figures last written, or nil before the app has written any, or
    /// when they're from a version the widget can't read.
    public static func read(from folder: URL = Self.folder) -> DataTodayFigures? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let figures = try? decoder.decode(DataTodayFigures.self, from: data),
              figures.version == Self.version else { return nil }
        return figures
    }

    /// Writes the figures in one step, so the widget never reads half a file.
    public func write(to folder: URL = Self.folder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }
}
