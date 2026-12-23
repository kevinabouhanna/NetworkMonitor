import Foundation

/// One look at the counters, and what took it: the app open, the app woken in
/// the background, or the widget.
public struct DataReading: Codable, Equatable {
    public enum Source: String, Codable, CaseIterable { case app, background, widget }

    public var date: Date
    public var source: Source
    public var boot: BootMark
    public var interfaces: [InterfaceCounter]
    /// What the phone's own Settings said at this moment, in bytes at 1,000 to
    /// the kilobyte; only when it was typed in, to compare.
    public var settingsBytes: Double?
    /// Half the last digit Settings shows, in the same bytes.
    public var settingsMargin: Double?
    /// The check against Settings begins anew here.
    public var startsCheckAgain: Bool?

    public init(date: Date, source: Source, boot: BootMark, interfaces: [InterfaceCounter],
                settingsBytes: Double? = nil, settingsMargin: Double? = nil, startsCheckAgain: Bool? = nil) {
        self.date = date
        self.source = source
        self.boot = boot
        self.interfaces = interfaces
        self.settingsBytes = settingsBytes
        self.settingsMargin = settingsMargin
        self.startsCheckAgain = startsCheckAgain
    }

    public static func now(_ source: Source) -> DataReading {
        DataReading(date: Date(), source: source, boot: .current(), interfaces: InterfaceCounters.read())
    }
}

/// The readings, one line of JSON each, only ever added to: the app and its
/// widget are two programs writing the same file.
public struct ReadingLog {
    public let file: URL
    public init(file: URL) { self.file = file }

    /// `take` runs with the file locked, so readings land in the order they were taken:
    /// one written late would look like a counter that went down.
    public func add(_ take: () -> DataReading) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let handle = open(file.path, O_RDWR | O_APPEND | O_CREAT, 0o644)
        guard handle >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(handle) } // and with it the lock
        guard flock(handle, LOCK_EX) == 0 else { throw CocoaError(.fileWriteUnknown) }
        var line = try encoder.encode(take()) + Data("\n".utf8)
        // After a line cut short (a full phone), on a line of its own.
        let size = lseek(handle, 0, SEEK_END)
        var end: UInt8 = 0
        if size > 0, pread(handle, &end, 1, size - 1) == 1, end != UInt8(ascii: "\n") { line.insert(UInt8(ascii: "\n"), at: 0) }
        let written = line.withUnsafeBytes { write(handle, $0.baseAddress, $0.count) }
        guard written == line.count else { throw CocoaError(.fileWriteUnknown) }
    }

    /// In the order they were taken. A line cut short is skipped, not fatal.
    public func readings() -> [DataReading] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(DataReading.self, from: $0) }
    }
}
