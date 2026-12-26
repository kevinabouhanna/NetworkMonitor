import Foundation
import HomeServer
import NetworkMonitorCore
import Security

/// The home server on a Linux PC (#1065): the code its script makes, and
/// pairing with it. The script itself runs in a VM (docs/development.md).
func runHomeCodeTests() {
    Check.suite("The home server on a Linux PC") {
        codeTests()
        scriptTests()
        pairingTests()
    }
}

/// Made outside the app, as the script makes one: 192.168.1.20, and a secret
/// of 00 11 22 … 99.
private let code = "YCUA-CFAA-CERD-GRCV-MZ3Y-RGKG"
private let certificate = "MIIB2zCCAYGgAwIBAgIUHnlklonOU4vYgpBX3OrIOtmTJiMwCgYIKoZIzj0EAwIwSzFJMEcGA1UEAwxANjdjZWEzOTdjMTI4NTM4MDg3ZjNiMWRjMWJkNzMyZTkwZDEzZTU2N2JlNzI5YWVlZThlOGYyYTQyYTQ1OGE1YTAeFw0yNjEyMjUyMTU1MjRaFw00NjEyMjAyMTU1MjRaMEsxSTBHBgNVBAMMQDY3Y2VhMzk3YzEyODUzODA4N2YzYjFkYzFiZDczMmU5MGQxM2U1NjdiZTcyOWFlZWU4ZThmMmE0MmE0NThhNWEwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQLfVDvjJXMOdKDfNuEzOpskXgw3M10zLdrNPZoAHJfZCDf/fhWI9SNLmpPyKIoJ72HGGtxkOzRHFJQ8xEGcFS6o0MwQTAdBgNVHQ4EFgQULzXoMaOkei9VCJBiRtQQ3Fr/iY4wDwYDVR0TAQH/BAUwAwEB/zAPBgNVHREECDAGhwTAqAEUMAoGCCqGSM49BAMCA0gAMEUCIQDT3qmqviZBNsj1tR8MTW5kplaJSciuICZZuOw3VyagcAIgKLnQ2yj9nKO9m/ZZWD5iLnHJm/rv/HlF9EEgCtjyMzo="

private func codeTests() {
    Check.test("a code gives the PC's address and a password, however it's typed") {
        guard let read = HomeCode(code) else { return Check.expectTrue(false, "not read") }
        Check.expectEqual(read.host, "192.168.1.20")
        Check.expectEqual(read.address.url.absoluteString, "https://192.168.1.20:47053")
        Check.expectEqual(read.password, "bce8bcd5819c56a7c3e200cdf8d55009")
        Check.expectEqual(read.text, code)
        for typed in [code.lowercased(), code.replacingOccurrences(of: "-", with: ""), "  " + code.replacingOccurrences(of: "-", with: " ") + "\n"] {
            Check.expectEqual(HomeCode(typed), read, typed)
        }
    }
    Check.test("a wrong letter, a missing one or an address outside the home isn't a code") {
        // Every other letter in every place: one check byte lets 1 in 256 by.
        let letters = Array(code.replacingOccurrences(of: "-", with: ""))
        var passed = 0, tried = 0
        for index in letters.indices {
            for other in "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567" where other != letters[index] {
                var typed = letters
                typed[index] = other
                tried += 1
                if HomeCode(String(typed)) != nil { passed += 1 }
            }
        }
        Check.expectTrue(passed * 60 < tried, "\(passed) of \(tried) wrong ones passed")
        for typed in ["", "YCUA", String(code.dropLast()), code + "A", "https://192.168.1.20", "8888-8888-8888-8888-8888-8888"] {
            Check.expectTrue(HomeCode(typed) == nil, typed)
        }
    }
    Check.test("only the certificate made with the code's secret is the PC's") {
        guard let data = Data(base64Encoded: certificate), let own = SecCertificateCreateWithData(nil, data as CFData),
              let read = HomeCode(code) else { return Check.expectTrue(false, "not read") }
        Check.expectTrue(read.made(own))
        // The same PC's address with another secret: what an impostor would have.
        guard let other = HomeCode("YCUA-CFH7-7777-7777-7777-775Y") else { return Check.expectTrue(false, "not read") }
        Check.expectFalse(other.made(own))
    }
}

private func scriptTests() {
    let path = Check.repositoryRoot().appendingPathComponent("Linux/home-server.sh").path
    let script = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    Check.test("the PC gets the same AdGuard Home as a Mac, with the same first settings") {
        Check.expectTrue(script.contains("\nVERSION=\(HomeRelease.version)\n"), "the script's version isn't the app's: change its checksums too")
        func lines(_ text: String) -> [String] { text.split(separator: "\n").map(String.init) }
        let yaml = script.components(separatedBy: "<<YAML\n").last?.components(separatedBy: "\nYAML\n").first ?? ""
        let mac = Set(lines(HomeProgram.settings(port: 1, hash: "x"))), pc = Set(lines(yaml))
        Check.expectEqual(mac.subtracting(pc), ["  address: 127.0.0.1:1", "    password: x", "    - 0.0.0.0"])
        Check.expectEqual(Set(pc.subtracting(mac).filter { !$0.contains("$") }),
                          ["tls:", "  force_https: true", "  port_dns_over_tls: 0", "  port_dns_over_quic: 0"])
    }
    Check.test("only an older AdGuard Home is to be updated: a PC's can be newer than the app's") {
        Check.expectTrue(HomeRelease.isNewer(than: "v0.107.60") && HomeRelease.isNewer(than: "1.0.2"))
        Check.expectFalse(HomeRelease.isNewer(than: "v" + HomeRelease.version) || HomeRelease.isNewer(than: "v1.0.10") || HomeRelease.isNewer(than: "v2.0.0"))
    }
    Check.test("the command the app shows fetches this script, and a download cut short does nothing") {
        Check.expectTrue(HomePCCommand.install.contains("/NetworkMonitor/main/Linux/home-server.sh | sudo bash"))
        Check.expectTrue(HomePCCommand.remove.hasSuffix("sudo bash -s remove"))
        let last = script.split(separator: "\n").last
        Check.expectEqual(last, "main \"$@\"")
        // Nothing but settings and functions before it.
        let loose = script.components(separatedBy: "\n").filter { line in
            guard let first = line.first, !" #}".contains(first), !line.hasPrefix("set -"), !line.hasPrefix("umask "), line != "export LC_ALL=C" else { return false }
            return line.range(of: "^[A-Za-z_0-9]+(=|\\(\\) \\{)", options: .regularExpression) == nil
        }.filter { !script.components(separatedBy: "<<YAML\n").last!.components(separatedBy: "\nYAML").first!.contains($0)
            && !script.components(separatedBy: "<<UNIT\n").last!.components(separatedBy: "\nUNIT").first!.contains($0) }
        Check.expectEqual(loose, ["YAML", "UNIT", "main \"$@\""])
    }
}

// MARK: Pairing

private final class PC: HomeBlocker {
    var error: HomeError?
    func status() async throws -> HomeStatus {
        if let error { throw error }
        return HomeStatus(version: "v1.0.3", isBlocking: true)
    }
    func namedDevices() async throws -> [String: [String]] { [:] }
    func keepsLog() async throws -> Bool { true }
    func log(olderThan: String?, limit: Int) async throws -> HomeLogPage { HomeLogPage(lookups: [], older: nil) }
}

private final class Kept: HomePasswordStore {
    var passwords: [String: String] = [:]
    var isLocked = false
    func password(for account: String) -> String? { passwords[account] }
    func set(_ password: String, for account: String) -> Bool {
        if !isLocked { passwords[account] = password }
        return !isLocked
    }
    func remove(_ account: String) { passwords[account] = nil }
}

private func settle(_ limit: TimeInterval = 8, until isSo: () -> Bool) {
    let end = Date().addingTimeInterval(limit)
    while !isSo(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

private func pairingTests() {
    Check.test("a code pairs, shows the steps, and is what's kept; a wrong one or an impostor changes nothing") {
        let pc = PC(), kept = Kept(), defaults = Check.defaults("home-pair")
        var asked: [String] = []
        let home = HomeServerController(defaults: defaults, passwords: kept, interval: 0.1) { address, user, password in
            asked.append("\(address.url.absoluteString) \(user) \(password)")
            return pc
        }
        home.network = { "home" }
        home.first = .linux
        home.pair(with: "not a code")
        Check.expectEqual(home.refusal, .code)
        Check.expectTrue(asked.isEmpty)
        pc.error = .untrustedCertificate
        home.pair(with: code)
        settle { home.refusal == .server(.untrustedCertificate) }
        Check.expectFalse(home.isSetUp)
        Check.expectTrue(kept.passwords.isEmpty)
        pc.error = nil
        home.pair(with: code.lowercased())
        settle { home.isSetUp }
        Check.expectTrue(home.isPaired && home.showsGuide && !home.isOwn)
        Check.expectEqual(home.toldAddress, "192.168.1.20")
        Check.expectEqual(kept.passwords, ["https://192.168.1.20:47053": code])
        Check.expectEqual(asked.last, "https://192.168.1.20:47053 networkmonitor \(code)")
        // Away from home, that's what's said, and not that the server stopped.
        home.setShown(true)
        settle { home.state == .connected }
        home.network = { "a café" }
        pc.error = .noAnswer
        settle { home.state == .away }
        Check.expectEqual(home.state, .away)
        home.network = { "home" }
        settle { if case .failing(.noAnswer, _) = home.state { return true } else { return false } }
        // A new router at home: where it answers is home from then on.
        home.network = { "a new router" }
        pc.error = nil
        settle { home.state == .connected }
        settle { defaults.string(forKey: "homeServerNetwork") == "a new router" }
        pc.error = .noAnswer
        settle { if case .failing(.noAnswer, _) = home.state { return true } else { return false } }
        if case .failing = home.state {} else { Check.expectTrue(false, "an outage at home was taken for being away") }
        // A new code that doesn't work leaves the server there was.
        home.pairAgain()
        home.pair(with: code)
        settle { home.refusal != nil }
        Check.expectTrue(home.isPaired && kept.passwords.count == 1)
        home.stopPairing()
        Check.expectEqual(home.first, .choice)
        pc.error = nil
        settle { home.state == .connected }
        Check.expectEqual(home.state, .connected)
        home.setShown(false)
        let again = HomeServerController(defaults: defaults, passwords: kept, interval: 0.1) { _, _, _ in pc }
        Check.expectTrue(again.isPaired && again.showsGuide)
        again.disconnect()
        Check.expectTrue(kept.passwords.isEmpty && !again.isPaired)
    }
    Check.test("a locked keychain is said, and nothing half paired is left") {
        let kept = Kept()
        kept.isLocked = true
        let home = HomeServerController(defaults: Check.defaults("home-pair-locked"), passwords: kept, interval: 0.1) { _, _, _ in PC() }
        home.network = { "home" }
        home.pair(with: code)
        settle { home.refusal != nil }
        Check.expectEqual(home.refusal, .keychain)
        Check.expectTrue(!home.isSetUp && home.state == .notConnected)
    }
}
