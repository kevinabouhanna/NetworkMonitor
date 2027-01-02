import Darwin
import FilterProtocol
import Foundation
import NetworkExtension
import os

/// This process's starts and stops of the filter, for the app to ask about
/// (#1097), and in the log.
final class FilterRun {

    static let shared = FilterRun()
    static let log = Logger(subsystem: FilterIdentity.extensionIdentifier, category: "run")

    private let runs = OSAllocatedUnfairLock(initialState: FilterRuns(process: getpid()))

    var status: FilterStatus { runs.withLock { $0.status } }

    func started() -> Int {
        let number = runs.withLock { $0.started() }
        Self.log.notice("starting: \(self.status.run, privacy: .public)")
        return number
    }

    func settled(_ number: Int, error: Error?) {
        runs.withLock { $0.settled(number, failed: error != nil) }
        if let error {
            Self.log.error("settings refused: \(error.localizedDescription, privacy: .public)")
        } else {
            Self.log.notice("settings applied: \(getpid(), privacy: .public).\(number, privacy: .public)")
        }
    }

    func stopped(_ number: Int, _ reason: NEProviderStopReason) {
        Self.log.notice("stopped: \(getpid(), privacy: .public).\(number, privacy: .public), reason \(reason.rawValue, privacy: .public): \(self.status.summary(), privacy: .public)")
        runs.withLock { $0.stopped(number) }
    }

    func flow() { runs.withLock { $0.flow() } }

    func reported() { runs.withLock { $0.reported() } }
}
