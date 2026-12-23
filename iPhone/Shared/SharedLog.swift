import Foundation

/// The one file the app and its widget both write their readings to.
enum SharedLog {
    static let group = "group.com.kevinabouhanna.NetworkMonitor.PhoneTest"
    static let log: ReadingLog? = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: group)
        .map { ReadingLog(file: $0.appendingPathComponent("readings.jsonl")) }

    /// Takes a reading, and returns everything read so far.
    @discardableResult
    static func read(_ source: DataReading.Source, settingsBytes: Double? = nil, margin: Double? = nil,
                     startsCheckAgain: Bool? = nil) throws -> [DataReading] {
        guard let log else { throw CocoaError(.fileNoSuchFile) }
        try log.add {
            var reading = DataReading.now(source)
            reading.settingsBytes = settingsBytes
            reading.settingsMargin = margin
            reading.startsCheckAgain = startsCheckAgain
            return reading
        }
        return log.readings()
    }
}
