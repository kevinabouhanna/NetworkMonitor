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

    /// Stops with the period's figures and the first apps on screen, for a picture.
    func testSettingsShown() {
        openCellular()
        let period = settings.staticTexts["System Services"].firstMatch
        for _ in 0..<30 where !(period.exists && period.isHittable) { settings.swipeUp(velocity: 600) }
        say("shown", [:])
        sleep(8)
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

    /// Shares a file of DRIVE_BYTES to Kevin's own WhatsApp chat ("… (You)"), as far as choosing it.
    /// Never prints another chat's name, and stops unless exactly one row is his own.
    func testWhatsAppDryRun() throws {
        try chooseOwnChat(bytes: 1000)
        say("whatsapp", ["chosen": true, "send": sendButton().exists, "buttons": driver.buttons.allElementsBoundByIndex.map(\.label)])
        sleep(8)
    }

    /// Sends that file to his own chat with Wi-Fi off, so it goes over mobile data, with the counters
    /// either side. Wi-Fi goes back on however this ends.
    func testWhatsApp() throws {
        let bytes = Int(ProcessInfo.processInfo.environment["DRIVE_BYTES"] ?? "") ?? 5_000_000
        try XCTSkipIf(bytes > 50_000_000, "more than one run should use")
        // Opened once while there's internet, or the phone won't open it later.
        driver.launch()
        addTeardownBlock { self.setWiFi(true) }
        setWiFi(false)
        try send(bytes: bytes, within: 240)
    }

    private func send(bytes: Int, within limit: TimeInterval) throws {
        let start = counters()
        try chooseOwnChat(bytes: bytes)
        let chips = driver.buttons.matching(NSPredicate(format: "label ENDSWITH 'You'")).count
        XCTAssertEqual(chips, 1, "the last screen doesn't name only him")
        sendButton().tap()
        sleep(4)
        XCUIApplication(bundleIdentifier: "net.whatsapp.WhatsApp").activate()
        let from = mobile(start), began = Date()
        var last = mobile(counters()), quietSince = Date()
        while Date().timeIntervalSince(began) < limit {
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            let now = mobile(counters())
            if now - last > 20_000 { quietSince = Date() }
            last = now
            if now - from > bytes, Date().timeIntervalSince(quietSince) > 10 { break }
        }
        say("sent", ["bytes": bytes, "counted": last - from, "before": start, "after": counters(),
                     "seconds": Date().timeIntervalSince(began)])
        XCTAssertGreaterThan(last - from, bytes, "it didn't all go over mobile data")
    }

    /// What Settings says of the VPN: its rows, found without changing anything.
    func testVPN() throws {
        settings.terminate()
        settings.launch()
        for _ in 0..<4 {
            let rows = settings.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'VPN'"))
                .allElementsBoundByIndex.map { "\($0.elementType.rawValue) \($0.label) = \($0.value ?? "") \($0.frame)" }
            if !rows.isEmpty {
                settings.buttons.matching(NSPredicate(format: "label BEGINSWITH 'VPN'")).firstMatch.tap()
                sleep(2)
                say("vpn", ["rows": rows, "page": labels(in: try settings.snapshot()),
                            "switches": settings.switches.allElementsBoundByIndex.map { "\($0.label) = \($0.value ?? "") \($0.frame)" }])
                break
            }
            settings.swipeUp(velocity: 600)
        }
        sleep(8)
    }

    /// Puts Wi-Fi back on, should a run have stopped before it could.
    func testWiFiOn() { setWiFi(true) }

    /// What pdp_ip0, the mobile data interface, has carried both ways.
    private func mobile(_ counters: [String: Any]) -> Int {
        let one = counters["pdp_ip0"] as? [String: Any] ?? [:]
        return Int(one["received"] as? UInt64 ?? 0) + Int(one["sent"] as? UInt64 ?? 0)
    }

    private func setWiFi(_ on: Bool) {
        // A new copy of the driver can't be checked without the internet; that notice covers everything.
        let notice = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts["Unable to Verify App"]
        if notice.exists { notice.buttons["Cancel"].tap() }
        settings.terminate()
        settings.open(URL(string: "prefs:root=WIFI")!)
        let toggle = settings.switches.matching(NSPredicate(format: "label BEGINSWITH 'Wi'")).firstMatch
        guard toggle.waitForExistence(timeout: 15) else { return XCTFail("no Wi-Fi switch") }
        for _ in 0..<3 where (toggle.value as? String == "1") != on {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            sleep(3)
        }
        say("wifi", ["asked": on, "is": toggle.value as? String ?? ""])
        XCTAssertEqual(toggle.value as? String, on ? "1" : "0", "Wi-Fi didn't change")
    }

    /// Turns the VPN off or back on, on its page in Settings, and says whether it still connects by itself.
    private func setVPN(_ on: Bool) {
        settings.terminate()
        settings.launch()
        let row = settings.buttons.matching(NSPredicate(format: "label BEGINSWITH 'VPN'")).firstMatch
        guard row.waitForExistence(timeout: 15) else { return XCTFail("no VPN row") }
        row.tap()
        let toggle = settings.switches.matching(NSPredicate(format: "label BEGINSWITH 'VPN Status'")).firstMatch
        guard toggle.waitForExistence(timeout: 15) else { return XCTFail("no VPN switch") }
        for _ in 0..<3 where (toggle.value as? String == "1") != on {
            toggle.tap()
            sleep(8)
        }
        let demand = settings.staticTexts.matching(NSPredicate(format: "label CONTAINS 'on demand'")).count
        say("vpnSwitch", ["asked": on, "is": toggle.value as? String ?? "", "label": toggle.label, "onDemand": demand])
        XCTAssertEqual(toggle.value as? String, on ? "1" : "0", "the VPN didn't change")
    }

    /// Puts the VPN back on, should a run have stopped before it could.
    func testVPNOn() { setVPN(true) }

    /// The counting test with the VPN out of the way: both figures before and after one file.
    func testWithoutVPN() throws {
        let bytes = Int(ProcessInfo.processInfo.environment["DRIVE_BYTES"] ?? "") ?? 5_000_000
        try XCTSkipIf(bytes > 50_000_000, "more than one run should use")
        driver.launch()
        addTeardownBlock { self.setVPN(true) }
        setVPN(false)
        addTeardownBlock { self.setWiFi(true) }
        setWiFi(false)
        sleep(20)
        let begin = counters()
        openCellular()
        say("before", ["counter": begin["pdp_ip0"] ?? 0, "settings": try usage()])
        try send(bytes: bytes, within: 420)
        for wait in [5, 45] {
            sleep(UInt32(wait))
            openCellular()
            let shown = try usage(), now = counters()
            say("after", ["counted": mobile(now) - mobile(begin), "counter": now["pdp_ip0"] ?? 0, "settings": shown])
        }
    }

    private let driver = XCUIApplication(bundleIdentifier: "com.kevinabouhanna.NetworkMonitor.PhoneDriver.App")

    private func chooseOwnChat(bytes: Int) throws {
        driver.launchArguments = ["-bytes", "\(bytes)"]
        driver.launch()
        driver.buttons["Share the file"].tap()
        // The row of apps, below the row of people: matched by its exact name, never a person's.
        // WhatsApp's name starts with an invisible left-to-right mark.
        let whatsApp = driver.cells.matching(NSPredicate(format: "label IN {'WhatsApp', '\u{200E}WhatsApp'}")).firstMatch
        let row = driver.cells.matching(NSPredicate(format: "label == 'Messages'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "no share sheet")
        let y = row.frame.midY, width = driver.frame.width
        for _ in 0..<8 where !(whatsApp.exists && whatsApp.isHittable) {
            let from = driver.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: width * 0.8, dy: y))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -width * 0.35, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
            usleep(700_000)
        }
        XCTAssertTrue(whatsApp.exists && whatsApp.isHittable, "no WhatsApp in the share sheet")
        XCTAssertEqual(whatsApp.frame.midY, y, accuracy: 30, "that WhatsApp isn't in the row of apps")
        whatsApp.tap()
        let own = driver.cells.containing(NSPredicate(format: "label CONTAINS '(You)'"))
        let there = own.firstMatch.waitForExistence(timeout: 15)
        say("ownChat", ["rows": own.count, "cells": driver.cells.count, "inDriver": there])
        XCTAssertEqual(own.count, 1, "not exactly one chat of his own")
        own.firstMatch.tap()
        sleep(1)
        // The bar at the bottom names everyone chosen: it must be him, and nobody else.
        // WhatsApp wraps names in invisible direction marks.
        let bar = driver.scrollViews.matching(NSPredicate(format: "label CONTAINS '(You)'")).allElementsBoundByIndex
            .map { $0.label.filter { $0.isASCII } }
        XCTAssertEqual(bar, ["Kevin (You)"], "the bar doesn't name only his own chat")
        let checked = driver.cells.matching(NSPredicate(format: "value ENDSWITH 'Checked'")).count
        XCTAssertEqual(checked, 1, "more than one chat is ticked")
        driver.buttons.matching(NSPredicate(format: "label ENDSWITH 'Next'")).firstMatch.tap()
        sleep(3)
    }

    private func sendButton() -> XCUIElement {
        driver.buttons.matching(NSPredicate(format: "label ENDSWITH 'Send'")).firstMatch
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
        let names = ["WhatsApp", "PhoneDriver", "Data Test", "Personal Hotspot", "Tailscale", "Uninstalled Apps", "Current Period Roaming", "Current Period", "Personal Hotspot", "System Services", "Last Reset"]
        let amount = #"[0-9].*(bytes|[KMGT]B)|^Zero|:[0-9]{2}"#
        var found: [String: Any] = [:]
        var last: [String] = []
        for _ in 0..<40 {
            let texts = labels(in: try settings.snapshot())
            for (index, text) in texts.enumerated() {
                guard let name = names.first(where: { text.drop(while: { !$0.isASCII }).hasPrefix($0) || ($0 == "Last Reset" && text.contains($0)) }) else { continue }
                let near = [text] + texts[(index + 1)...].prefix(1)
                // The hotspot's switch row near the top has the same name and no amount.
                if near.joined(separator: " ").range(of: amount, options: .regularExpression) != nil { found[name] = near }
            }
            // Every row that used 0.1 MB or more, by its own words.
            for text in texts where text.range(of: #"[0-9] [MG]B$"#, options: .regularExpression) != nil && text.count > 9 {
                found["row: " + text] = 1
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
