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

    public init(date: Date, source: Source, boot: BootMark, interfaces: [InterfaceCounter],
                settingsBytes: Double? = nil, settingsMargin: Double? = nil) {
        self.date = date
        self.source = source
        self.boot = boot
        self.interfaces = interfaces
        self.settingsBytes = settingsBytes
        self.settingsMargin = settingsMargin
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

    public func add(_ reading: DataReading) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let line = try encoder.encode(reading) + Data("\n".utf8)
        let handle = open(file.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard handle >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(handle) }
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
