import Network
import XCTest

/// Each test does one thing and prints what it found on lines starting "DRIVE ", as JSON.
/// Options come in as environment variables (TEST_RUNNER_… to xcodebuild).
final class PhoneDriver: XCTestCase {
    private let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    private let dataTest = XCUIApplication(bundleIdentifier: "com.kevinabouhanna.NetworkMonitor.PhoneTest")

    override func setUp() { continueAfterFailure = false }

    /// The counters now, with nothing opened.
    func testCounters() { say("counters", counters()) }

    /// What Settings › Cellular says for this period.
    func testSettings() throws {
        openCellular()
        say("settings", try usage())
    }

    /// Downloads DRIVE_BYTES over mobile data only (Wi-Fi stays on), with the counters either side.
    func testDownload() throws {
        let bytes = Int(ProcessInfo.processInfo.environment["DRIVE_BYTES"] ?? "") ?? 1_000_000
        try XCTSkipIf(bytes > 300_000_000, "more than one run should use")
        dataTest.activate()
        let before = counters()
        let got = download(bytes)
        sleep(3)
        say("download", ["asked": bytes, "got": got, "before": before, "after": counters()])
        XCTAssertGreaterThanOrEqual(got, bytes)
    }

    /// Whether mobile data answers at all: a few tiny connections, each named and timed.
    func testReach() {
        dataTest.activate()
        let monitor = NWPathMonitor(requiredInterfaceType: .cellular)
        monitor.pathUpdateHandler = { path in
            self.say("path", ["status": "\(path.status)", "why": "\(path.unsatisfiedReason)", "dns": path.supportsDNS,
                              "v4": path.supportsIPv4, "v6": path.supportsIPv6, "constrained": path.isConstrained,
                              "gateways": path.gateways.count])
        }
        monitor.start(queue: .main)
        let started = Date()
        let hosts = ["1.1.1.1", "2606:4700:4700::1111", "speed.cloudflare.com", "www.apple.com"]
        let connections = hosts.map { host -> NWConnection in
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .cellular
            let connection = NWConnection(host: .init(host), port: 443, using: parameters)
            connection.stateUpdateHandler = { state in
                self.say("reach", ["host": host, "state": "\(state)", "after": Date().timeIntervalSince(started)])
            }
            connection.start(queue: .main)
            return connection
        }
        // Plain HTTP too: a carrier that is holding data back answers it with a page of its own.
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .cellular
        let plain = NWConnection(host: "1.1.1.1", port: 80, using: parameters)
        plain.start(queue: .main)
        plain.send(content: Data("GET / HTTP/1.1\r\nHost: one.one.one.one\r\nConnection: close\r\n\r\n".utf8),
                   completion: .contentProcessed { _ in })
        plain.receive(minimumIncompleteLength: 1, maximumLength: 700) { data, _, _, error in
            self.say("plain", ["answer": String(decoding: data ?? Data(), as: UTF8.self), "error": error.map { "\($0)" } ?? ""])
        }
        stayAwake(for: 25) { false }
        plain.cancel()
        connections.forEach { $0.cancel() }
        monitor.cancel()
    }

    /// Opens Data Test, so it takes a reading, and says what it shows.
    func testDataTest() {
        dataTest.activate()
        XCTAssertTrue(dataTest.wait(for: .runningForeground, timeout: 15))
        sleep(3)
        say("dataTest", ["shows": dataTest.staticTexts.allElementsBoundByIndex.map(\.label)])
    }

    // MARK: - The parts

    private func counters() -> [String: Any] {
        var out: [String: Any] = ["at": Date().timeIntervalSince1970]
        for one in InterfaceCounters.read() {
            out[one.name] = ["received": one.received ?? 0, "sent": one.sent ?? 0,
                             "received32": one.received32 ?? 0, "sent32": one.sent32 ?? 0]
        }
        return out
    }

    private func openCellular() {
        settings.terminate()
        settings.open(URL(string: "prefs:root=MOBILE_DATA_SETTINGS_ID")!)
        XCTAssertTrue(settings.navigationBars["Cellular"].waitForExistence(timeout: 15), "Settings didn't open Cellular")
    }

    /// Scrolls to the period's figures. Nothing here is tapped: Reset Statistics is on this page.
    /// Reads the page a snapshot at a time, since the list changes under single lookups.
    private func usage() throws -> [String: Any] {
        let names = ["Current Period Roaming", "Current Period", "Personal Hotspot", "System Services", "Last Reset"]
        let amount = #"[0-9].*(bytes|[KMGT]B)|^Zero|:[0-9]{2}"#
        var found: [String: Any] = [:]
        var last: [String] = []
        for _ in 0..<40 {
            let texts = labels(in: try settings.snapshot())
            for (index, text) in texts.enumerated() {
                guard let name = names.first(where: { text.hasPrefix($0) || ($0 == "Last Reset" && text.contains($0)) }) else { continue }
                let near = [text] + texts[(index + 1)...].prefix(1)
                // The hotspot's switch row near the top has the same name and no amount.
                if near.joined(separator: " ").range(of: amount, options: .regularExpression) != nil { found[name] = near }
            }
            if found["Last Reset"] != nil || texts == last { break }
            last = texts
            settings.swipeUp(velocity: .fast)
        }
        return found
    }

    private func labels(in element: XCUIElementSnapshot) -> [String] {
        let own = [element.label, element.value as? String ?? ""].filter { !$0.isEmpty }
        return own + element.children.flatMap(labels)
    }

    /// A plain HTTPS GET on a connection that may only use mobile data. Returns the bytes received.
    private func download(_ bytes: Int) -> Int {
        let host = "speed.cloudflare.com"
        // By address: with Wi-Fi on, a name looked up over mobile data alone may never be answered.
        let address = ProcessInfo.processInfo.environment["DRIVE_ADDRESS"] ?? host
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, host)
        let parameters = NWParameters(tls: tls)
        parameters.requiredInterfaceType = .cellular
        let connection = NWConnection(host: .init(address), port: 443, using: parameters)
        var got = 0
        var finished = false
        func finish(_ why: String) {
            guard !finished else { return }
            finished = true
            say("connection", ["ended": why, "path": connection.currentPath.map { "\($0)" } ?? ""])
        }
        func next() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, complete, error in
                got += data?.count ?? 0
                if complete || error != nil { finish(error.map { "\($0)" } ?? "complete") } else { next() }
            }
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                let request = "GET /__down?bytes=\(bytes) HTTP/1.1\r\nHost: \(host)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
                next()
            case .waiting(let error): self.say("waiting", ["for": "\(error)", "path": connection.currentPath.map { "\($0)" } ?? ""])
            case .failed(let error): finish("\(error)")
            default: break
            }
        }
        connection.start(queue: .main)
        stayAwake(for: 300) { finished }
        connection.cancel()
        return got
    }

    /// Waits with Data Test in front, scrolling it now and then so the phone doesn't lock itself.
    private func stayAwake(for seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        var lastTouch = Date()
        while Date() < end, !done() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            if Date().timeIntervalSince(lastTouch) > 10 {
                dataTest.swipeDown()
                lastTouch = Date()
            }
        }
    }

    private func say(_ what: String, _ value: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["what": what, "value": value], options: .sortedKeys)
        else { return }
        print("DRIVE " + String(decoding: data, as: UTF8.self))
    }
}
