import Combine
import Foundation
import HomeServer
import Network
import NetworkMonitorCore

/// Devices (#1062), against a stand-in for AdGuard Home that answers as its
/// own documentation says (openapi/openapi.yaml).
func runHomeServerTests() {
    Check.suite("The home server") {
        addressTests()
        clientTests()
        ruleTests()
        changeTests()
        readerTests()
        controllerTests()
    }
}

private let user = "home", password = "correct horse: ünïcode"

// MARK: The address

private func addressTests() {
    Check.test("an address at home is taken as it's typed, and shown back so") {
        for (typed, whole, shown) in [
            ("192.168.1.20", "http://192.168.1.20", "192.168.1.20"),
            (" 192.168.1.20:3000 ", "http://192.168.1.20:3000", "192.168.1.20:3000"),
            ("http://10.0.0.5:80/login.html?x#y", "http://10.0.0.5:80", "10.0.0.5:80"),
            ("172.31.0.2", "http://172.31.0.2", "172.31.0.2"),
            ("Server.local:3000", "http://server.local:3000", "server.local:3000"),
            ("localhost:3000", "http://localhost:3000", "localhost:3000"),
            ("https://dns.example.com", "https://dns.example.com", "https://dns.example.com"),
            ("https://server.lan", "https://server.lan", "https://server.lan"),
            // A name and password in the address aren't kept with it.
            ("http://me:secret@192.168.1.20", "http://192.168.1.20", "192.168.1.20"),
        ] {
            guard case .success(let address) = HomeAddress.read(typed) else {
                Check.expectTrue(false, "\(typed) wasn't taken")
                continue
            }
            Check.expectEqual(address.url.absoluteString, whole)
            Check.expectEqual(address.shown, shown)
        }
    }
    Check.test("without https, a password goes nowhere but home") {
        for typed in ["8.8.8.8", "http://dns.example.com", "172.32.0.1", "192.169.1.1", "11.0.0.1", "http://[2001:db8::1]"] {
            Check.expectEqual(HomeAddress.read(typed), .failure(.needsEncryption), typed)
        }
        Check.expectEqual(HomeAddress.read("server.lan"), .failure(.useNumber))
        for typed in ["", "two words", "ftp://192.168.1.20", "192.168.1.20:99999", "3232235796", "0xC0A80114", "192.168.300.1", "http://"] {
            Check.expectEqual(HomeAddress.read(typed), .failure(.notAnAddress), typed)
        }
    }
}

// MARK: What it's asked

private func clientTests() {
    Check.test("signing in, and what it says about itself") {
        let server = StandIn()
        Check.expectEqual(result { try await server.client().status() }, .success(HomeStatus(version: "v1.0.3", isBlocking: true)))
        server.change { $0.isBlocking = false }
        Check.expectEqual(result { try await server.client().status().isBlocking }, .success(false))
        Check.expectEqual(result { try await server.client().keepsLog() }, .success(true))
        Check.expectEqual(result { try await server.client().namedDevices() }, .success(["Kitchen TV": ["192.168.1.40", "aa:bb:cc:dd:ee:ff"]]))
    }
    Check.test("a wrong password, too many of them, and no answer are each told apart") {
        let server = StandIn()
        Check.expectEqual(result { try await server.client(password: "wrong").status() }, .failure(.wrongPassword))
        server.change { $0.fixed = Reply(429) }
        Check.expectEqual(result { try await server.client().status() }, .failure(.tooManyTries))
        server.change { $0.fixed = Reply(502) }
        Check.expectEqual(result { try await server.client().status() }, .failure(.noAnswer))
        server.stop()
        Check.expectEqual(result { try await server.client().status() }, .failure(.noAnswer))
        let silent = StandIn()
        silent.change { $0.isSilent = true }
        Check.expectEqual(result { try await silent.client(timeout: 0.5).status() }, .failure(.noAnswer))
    }
    Check.test("an older version is read by the name it has for its log's settings; one without either isn't") {
        let server = StandIn()
        server.change { $0.missing = ["/control/querylog/config"] }
        Check.expectEqual(result { try await server.client().keepsLog() }, .success(true))
        server.change { $0.missing = ["/control/querylog/config", "/control/querylog_info", "/control/clients"] }
        Check.expectEqual(result { try await server.client().keepsLog() }, .failure(.unreadable))
        Check.expectEqual(result { try await server.client().namedDevices() }, .failure(.unreadable))
    }
    Check.test("something else at that address isn't taken for it") {
        let server = StandIn()
        for reply in [Reply(200, "<html>Router</html>"), Reply(200, "{\"version\":\"1\"}"), Reply(404), Reply(204)] {
            server.change { $0.fixed = reply }
            Check.expectEqual(result { try await server.client().status() }, .failure(.notABlocker), reply.body)
        }
    }
    Check.test("sent on elsewhere, it doesn't follow, and the password goes no further") {
        let other = StandIn(), server = StandIn()
        server.change { $0.fixed = Reply(302, headers: ["Location": "http://127.0.0.1:\(other.port)/control/status"]) }
        Check.expectEqual(result { try await server.client().status() }, .failure(.notABlocker))
        Check.expectEqual(other.asked.count, 0)
        server.change { $0.fixed = Reply(307, headers: ["Location": "https://192.168.1.20/"]) }
        Check.expectEqual(result { try await server.client().status() }, .failure(.movedToHTTPS))
    }
    Check.test("the log: who asked, for what, and whether it was blocked") {
        let server = StandIn()
        let at = "2026-12-24T14:02:41.123456789+02:00"
        func line(_ reason: String, _ site: String) -> String {
            "{\"time\":\"\(at)\",\"client\":\"192.168.1.40\",\"client_info\":{\"name\":\"Kitchen TV\"},\"question\":{\"name\":\"\(site)\"},\"reason\":\"\(reason)\",\"new\":[1]}"
        }
        let reasons = ["NotFilteredNotFound", "NotFilteredWhiteList", "FilteredBlackList", "FilteredBlockedService",
                       "FilteredSafeBrowsing", "FilteredParental", "FilteredSafeSearch", "Rewrite"]
        server.change { $0.fixed = Reply(200, "{\"oldest\":\"\",\"data\":[\(reasons.map { line($0, "Site.Example") }.joined(separator: ","))]}") }
        guard case .success(let page) = result({ try await server.client().log(olderThan: nil, limit: 10) }) else {
            return Check.expectTrue(false, "not read")
        }
        Check.expectEqual(page.lookups.map { $0.outcome == .blocked }, [false, false, true, true, true, true, false, false])
        Check.expectEqual(page.lookups.first?.name, "Kitchen TV")
        Check.expectEqual(page.lookups.first?.site, "site.example")
        Check.expectEqual(page.lookups.first?.time, LogTime(seconds: 1_798_113_761, nanoseconds: 123_456_789))
        Check.expectEqual(page.older, nil)
        // Lines written in a way the app doesn't know are said to be so, and
        // never shown as a quiet day.
        for body in ["{\"data\":[{\"when\":1}]}", "{\"data\":[{\"time\":\"yesterday\",\"client\":\"a\"}]}", "[]"] {
            server.change { $0.fixed = Reply(200, body) }
            Check.expectEqual(result { try await server.client().log(olderThan: nil, limit: 10) }, .failure(.unreadable), body)
        }
    }
}

// MARK: Blocking (#1063)

private let theirs = ["! years of rules", "", "||x.example^$important", "  ||odd.example^ ", "@@||bank.example^", "# hash"]

private func ruleTests() {
    Check.test("the server's own rules are the same after the app adds and removes one, wherever they stand") {
        var rules = HomeRules(theirs)
        Check.expectEqual(rules.lines, theirs)
        Check.expectTrue(rules.sites.isEmpty, "none of theirs is taken for ours")
        rules.set(.block, "a.example", for: .everyDevice)
        Check.expectEqual(rules.lines, theirs + [HomeRules.first, "||a.example^$important", HomeRules.last])
        // Someone writes more on the server's own page, even between ours.
        var later = HomeRules(["||new.example^"] + rules.lines.flatMap { $0 == HomeRules.last ? ["||mine.example^", $0] : [$0] } + ["||after.example^"])
        Check.expectEqual(later.sites, rules.sites)
        later.set(nil, "a.example", for: .everyDevice)
        Check.expectEqual(later.lines, ["||new.example^"] + theirs + ["||mine.example^", "||after.example^"])
    }
    Check.test("choices are read back as they were written, whatever a device is called") {
        var rules = HomeRules()
        for name in ["Kid's TV, \"big\" | one", "Kid$ TV", "192.168.1.40", "2001:db8::1", "厨房电视", "back\\slash", "~tilde"] {
            rules.set(.block, "a.example", for: .device(name))
            rules.set(.allow, "b.example", for: .device(name))
        }
        Check.expectEqual(HomeRules(rules.lines).sites, rules.sites)
        rules.set(.allow, "a.example", for: .everyDevice)
        Check.expectEqual(rules.sites["a.example"], [.everyDevice: .allow], "every device's choice replaces each one's")
        rules.set(.block, "a.example", for: .device("Kid's TV, | one"))
        rules.set(.block, "a.example", for: .device("192.168.1.40"))
        Check.expectEqual(HomeRules(rules.lines), rules)
    }
    Check.test("a device's choice comes before the home's, a site's before a wider one's") {
        var rules = HomeRules()
        rules.set(.block, "video.example", for: .everyDevice)
        rules.set(.allow, "video.example", for: .device("TV"))
        Check.expectTrue(rules.choice("www.video.example", on: "TV")?.choice == .allow)
        // The server lets a wider allow win over a narrower block, so the page says so too.
        var wide = HomeRules()
        wide.set(.block, "www.video.example", for: .device("Tablet"))
        wide.set(.allow, "video.example", for: .everyDevice)
        Check.expectTrue(wide.choice("www.video.example", on: "Tablet")?.choice == .allow)
        Check.expectTrue(rules.choice("www.video.example", on: "Tablet")?.who == .everyDevice)
        Check.expectTrue(rules.choice("othervideo.example", on: "TV") == nil)
        rules.rename("TV", to: "Kitchen TV")
        Check.expectTrue(rules.choice("video.example", on: "Kitchen TV")?.choice == .allow)
        Check.expectTrue(rules.choice("video.example", on: "TV")?.who == .everyDevice)
        rules = HomeRules()
        rules.set(.allow, "a.example", for: .everyDevice)
        rules.set(.block, "a.example", for: .device("TV"))
        Check.expectTrue(rules.lines.contains("@@||a.example^$important,client=~'TV'"), "allowed for all but the one blocked")
    }
    Check.test("nothing but a site's name goes into a rule") {
        for name in ["a.example", "_tcp.local", "xn--e1afmkfd.example"] { Check.expectTrue(HomeRules.isSite(name), name) }
        for name in ["", "localhost", "a.example^$dnsrewrite=1.2.3.4", "a.example\n||b.example", "*.example", "a b.example", ".example", "A.example"] {
            Check.expectFalse(HomeRules.isSite(name), name)
        }
    }
}

private func changeTests() {
    let tv = "192.168.1.40", tablet = "192.168.1.41"
    Check.test("a site blocked for one device is refused for it alone, then allowed again with nothing left behind") {
        let server = StandIn()
        server.change { $0.rules = theirs }
        let client = server.client(), editor = HomeEditor(blocker: client, pause: 0.01)
        _ = result { try await editor.choose(.block, "a.example", for: .device("Kitchen TV"), on: "Kitchen TV", at: tv, canCheck: true) }
        Check.expectEqual(result { try await client.isBlocked("a.example", for: tv) }, .success(true))
        Check.expectEqual(result { try await client.isBlocked("a.example", for: tablet) }, .success(false))
        _ = result { try await editor.choose(.allow, "a.example", for: .device("Kitchen TV"), on: "Kitchen TV", at: tv, canCheck: true) }
        Check.expectEqual(result { try await client.isBlocked("a.example", for: tv) }, .success(false))
        Check.expectEqual(result { try await client.rules() }, .success(theirs))
        // On one of the server's lists, taking ours back isn't enough.
        server.change { $0.rules = theirs + ["||b.example^"] }
        _ = result { try await editor.choose(.allow, "b.example", for: .everyDevice, on: "Kitchen TV", at: tv, canCheck: true) }
        Check.expectEqual(result { try await client.isBlocked("b.example", for: tablet) }, .success(false))
    }
    Check.test("a change that makes no difference is said to, and put back") {
        let server = StandIn()
        server.change { $0.rules = theirs; $0.filters = false }
        let client = server.client(), editor = HomeEditor(blocker: client, pause: 0.01, tries: 3)
        let answer = result { try await editor.choose(.block, "a.example", for: .everyDevice, on: "Kitchen TV", at: tv, canCheck: true); return true }
        Check.expectEqual(answer, .failure(.noEffect))
        Check.expectEqual(result { try await client.rules() }, .success(theirs))
        // An older one can't be asked about a device: the choice is made all the same.
        server.change { $0.filters = true; $0.isDeaf = true }
        _ = result { try await editor.choose(.block, "a.example", for: .device("Kitchen TV"), on: "Kitchen TV", at: tv, canCheck: false) }
        Check.expectEqual(result { HomeRules(try await client.rules()).sites.count }, .success(1))
        for (version, answers) in [("v0.107.57", false), ("v0.107.58", true), ("v0.108.0-b.70", true), ("v1.0.3", true), ("dev", true)] {
            Check.expectEqual(HomeStatus(version: version, isBlocking: true).answersForDevices, answers, version)
        }
    }
    Check.test("while it's paused a change is still checked; every device's is made though this one has it already") {
        let server = StandIn()
        server.change { $0.rules = ["@@||bank.example^$important"]; $0.isBlocking = false }
        let client = server.client(), editor = HomeEditor(blocker: client, pause: 0.01, tries: 3)
        Check.expectEqual(result { try await editor.choose(.block, "bank.example", for: .everyDevice, on: tablet, at: tablet, canCheck: true); return true },
                          .failure(.noEffect))
        // Allowed everywhere from here, and refused to the TV by a rule of the server's own.
        server.change { $0.rules = ["||a.example^$important,client='Kitchen TV'"] }
        _ = result { try await editor.choose(.block, "a.example", for: .everyDevice, on: "Kitchen TV", at: tv, canCheck: true) }
        Check.expectEqual(result { try await client.isBlocked("a.example", for: tablet) }, .success(true))
    }
    Check.test("a change cut off halfway leaves things as they were") {
        let server = StandIn()
        let client = server.client(), editor = HomeEditor(blocker: client, pause: 0.01, tries: 3)
        var own = HomeRules(theirs)
        own.set(.block, "a.example", for: .device("Kitchen TV"))
        server.change { $0.rules = own.lines; $0.missing = ["/control/filtering/check_host"] }
        Check.expectEqual(result { try await editor.choose(.allow, "a.example", for: .device("Kitchen TV"), on: "Kitchen TV", at: tv, canCheck: true); return true },
                          .failure(.unreadable))
        Check.expectEqual(result { try await client.rules() }, .success(own.lines))
        // A rename that's refused keeps the device's choices under its name.
        server.change { $0.missing = ["/control/clients/update"] }
        Check.expectEqual(result { try await editor.setName("TV", of: "Kitchen TV", at: tv); return true }, .failure(.unreadable))
        Check.expectEqual(result { try await client.rules() }, .success(own.lines))
        // A service for every device: all of the home, or none of it.
        server.change { $0.clients[0]["use_global_blocked_services"] = false }
        Check.expectEqual(result { try await client.setService("video", blocked: true, for: .everyDevice); return true }, .failure(.unreadable))
        Check.expectEqual(result { try await client.services().everywhere }, .success([]))
    }
    Check.test("rules that can't be read are never written over") {
        let server = StandIn()
        for body in ["{\"enabled\":true}", "{\"user_rules\":[1]}", "<html>"] {
            server.change { $0.status = body }
            let client = server.client()
            let answer = result { try await HomeEditor(blocker: client).choose(.block, "a.example", for: .everyDevice, on: "Kitchen TV", at: tv, canCheck: true); return true }
            Check.expectEqual(answer, .failure(.unreadable), body)
        }
        Check.expectFalse(server.asked.contains("/control/filtering/set_rules"))
    }
    Check.test("a service goes on the server's own list, for a device or the home, and the rest of the device stays") {
        let server = StandIn()
        let client = server.client()
        _ = result { try await client.setService("video", blocked: true, for: .device("Kitchen TV")) }
        guard case .success(let one) = result({ try await client.services() }) else { return Check.expectTrue(false, "not read") }
        Check.expectTrue(one.isBlocked("video", on: "Kitchen TV") && !one.isBlocked("video", on: "Tablet"))
        Check.expectEqual(one.all.map(\.name), ["Games", "Video"])
        // The home's choice reaches a device with a list of its own.
        _ = result { try await client.setService("games", blocked: true, for: .everyDevice) }
        guard case .success(let two) = result({ try await client.services() }) else { return Check.expectTrue(false, "not read") }
        Check.expectEqual(two.own["Kitchen TV"], ["video", "games"])
        Check.expectEqual(two.everywhere, ["games"])
        // The same as the home's again, it follows the home's again.
        _ = result { try await client.setService("video", blocked: false, for: .device("Kitchen TV")) }
        let device = server.clients[0]
        Check.expectEqual(device["use_global_blocked_services"] as? Bool, true)
        Check.expectEqual(device["something_new"] as? String, "kept")
        Check.expectEqual(result { try await client.setService("video", blocked: true, for: .device("Nobody")); return true }, .failure(.refused))
    }
    Check.test("a device named keeps what was chosen for it; a name that's taken is refused") {
        let server = StandIn()
        let client = server.client(), editor = HomeEditor(blocker: client, pause: 0.01)
        _ = result { try await editor.choose(.block, "a.example", for: .device(tablet), on: tablet, at: tablet, canCheck: true) }
        _ = result { try await editor.setName("Tablet", of: tablet, at: tablet) }
        Check.expectEqual(result { try await client.namedDevices()["Tablet"] }, .success([tablet]))
        Check.expectTrue((try? result { HomeRules(try await client.rules()).choice("a.example", on: "Tablet") != nil }.get()) == true)
        Check.expectEqual(result { try await editor.setName("Kitchen TV", of: "Tablet", at: tablet); return true }, .failure(.refused))
        _ = result { try await editor.setName("Living room", of: "Kitchen TV", at: tv) }
        Check.expectEqual(server.clients.first?["something_new"] as? String, "kept")
    }
    Check.test("pausing gives the server a time to end it by, and it can end early") {
        let server = StandIn()
        let client = server.client()
        _ = result { try await client.pause(for: 600) }
        guard case .success(let paused) = result({ try await client.status() }) else { return Check.expectTrue(false, "not read") }
        Check.expectFalse(paused.isBlocking)
        Check.expectTrue(abs((paused.pausedUntil?.timeIntervalSinceNow ?? 0) - 600) < 5)
        _ = result { try await client.resume() }
        Check.expectEqual(result { try await client.status() }, .success(HomeStatus(version: "v1.0.3", isBlocking: true)))
    }
    Check.test("from the page: blocked, named, paused, and nothing sent on another network") {
        let server = StandIn()
        let home = HomeServerController(defaults: Check.defaults("home-change"), passwords: MemoryPasswords(), interval: 0.2)
        home.connect(to: "localhost:\(server.port)", user: user, password: password)
        home.setShown(true)
        settle { home.state == .connected && home.rules != nil }
        guard let device = home.report?.devices.first, let site = device.sites.first(where: { !$0.isBlockedNow }) else {
            return Check.expectTrue(false, "no device: \(home.state)")
        }
        Check.expectFalse(home.isBlocked(site, on: device))
        home.choose(.block, site.name, for: .device(device.id), on: device)
        Check.expectEqual(home.changing, .site(site.name))
        settle { home.changing == nil }
        Check.expectTrue(home.isBlocked(site, on: device))
        home.choose(.allow, site.name, for: .device(device.id), on: device)
        settle { home.changing == nil && home.canChange }
        Check.expectFalse(home.isBlocked(site, on: device))
        Check.expectTrue(home.rules?.sites.isEmpty == true)
        home.beginNaming(device)
        Check.expectEqual(home.panel, .naming)
        home.chosen = "another"
        Check.expectEqual(home.panel, .day, "a name typed for one device never goes to another")
        settle { home.canChange }
        home.setPaused(true)
        settle { home.changing == nil }
        Check.expectEqual(home.status?.isBlocking, false)
        Check.expectTrue(home.changeError == nil)
        // Rules that can't be read take the buttons away, never the day.
        server.change { $0.status = "{}" }
        settle { home.rules == nil }
        Check.expectTrue(home.rules == nil && home.state == .connected && home.report != nil)
        server.change { $0.status = nil }
        settle { home.canChange }
        // Disconnected in the middle of a change, nothing of it comes back.
        home.panel = .services
        home.setService(HomeService(id: "video", name: "Video"), blocked: true, for: .everyDevice, on: device)
        home.disconnect()
        settle(0.5) { false }
        Check.expectTrue(home.rules == nil && home.services == nil && home.changing == nil && home.changeError == nil)
        home.setShown(false)
    }
}

// MARK: The day

/// A log that's read as AdGuard Home's is, without a server.
private final class FakeLog: HomeBlocker {
    /// Oldest first.
    var lookups: [HomeLookup] = []
    var pagesRead = 0
    var named = ["Kitchen TV": ["aa:bb:cc:dd:ee:ff"]]
    /// AdGuard Home says there's more until it has shown an empty page.
    var alwaysSaysMore = false
    func status() async throws -> HomeStatus { HomeStatus(version: "v1", isBlocking: true) }
    func namedDevices() async throws -> [String: [String]] { named }
    func keepsLog() async throws -> Bool { true }
    func log(olderThan: String?, limit: Int) async throws -> HomeLogPage {
        pagesRead += 1
        let end = olderThan.flatMap(Int.init) ?? lookups.count
        let start = max(0, end - limit)
        return HomeLogPage(lookups: lookups[start..<end].reversed(), older: start == 0 && (end == 0 || !alwaysSaysMore) ? nil : String(start))
    }
}

private func readerTests() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let midnight = 1_798_070_400   // 24 Dec 2026, 00:00 UTC
    let now = Date(timeIntervalSince1970: Double(midnight + 15 * 3600))
    func lookup(_ second: Int, _ device: String = "192.168.1.30", _ name: String = "", _ site: String = "a.example",
                blocked: Bool = false) -> HomeLookup {
        HomeLookup(time: LogTime(seconds: midnight + second), device: device, name: name, site: site,
                   outcome: blocked ? .blocked : .opened)
    }

    Check.test("a day is read back to midnight, page by page, then only what's new") {
        let log = FakeLog()
        log.lookups = (-50..<250).map { lookup($0) }
        let reader = HomeReader(blocker: log, pageSize: 100, mostPages: 10)
        Check.expectEqual(result { try await reader.read(now: now, calendar: calendar).lookups }, .success(250), "none of yesterday's")
        Check.expectEqual(log.pagesRead, 3)
        log.lookups += [lookup(300, blocked: true), lookup(301)]
        guard case .success(let report) = result({ try await reader.read(now: now, calendar: calendar) }) else {
            return Check.expectTrue(false, "not read")
        }
        Check.expectEqual(log.pagesRead, 4)
        Check.expectEqual(report.lookups, 252, "each counted once")
        Check.expectEqual(report.blocked, 1)
        Check.expectTrue(report.since == nil)
        let tomorrow = now.addingTimeInterval(86_400)
        Check.expectEqual(result { try await reader.read(now: tomorrow, calendar: calendar).lookups }, .success(0), "a new day starts over")
    }
    Check.test("a log too long to read whole says since when it counts") {
        let log = FakeLog()
        log.lookups = (0..<1000).map { lookup($0) }
        let reader = HomeReader(blocker: log, pageSize: 100, mostPages: 3)
        guard case .success(let report) = result({ try await reader.read(now: now, calendar: calendar) }) else {
            return Check.expectTrue(false, "not read")
        }
        Check.expectEqual(report.lookups, 300)
        Check.expectEqual(report.since, Date(timeIntervalSince1970: Double(midnight + 700)))
    }
    Check.test("a log that begins after midnight says since when, though it says there's more until its end") {
        for saysMore in [false, true] {
            let log = FakeLog()
            log.alwaysSaysMore = saysMore
            log.lookups = (0..<200).map { lookup(36_000 + $0) }
            let reader = HomeReader(blocker: log, pageSize: 100)
            Check.expectEqual(result { try await reader.read(now: now, calendar: calendar).since },
                              .success(Date(timeIntervalSince1970: Double(midnight + 36_000))), "\(saysMore)")
            log.lookups.append(lookup(37_000))
            Check.expectEqual(result { try await reader.read(now: now, calendar: calendar).lookups }, .success(201))
        }
    }
    Check.test("a device just named keeps its whole day, and one that only calls itself the same stays apart") {
        let log = FakeLog()
        log.named = [:]
        log.lookups = [lookup(-5)] + (0..<5).map { lookup($0, "192.168.1.40") } + [lookup(6, "192.168.1.51", "iPhone")]
        let reader = HomeReader(blocker: log)
        Check.expectEqual(result { try await reader.read(now: now, calendar: calendar).devices.count }, .success(2))
        log.named = ["iPhone": ["192.168.1.40"]]
        log.lookups = log.lookups.map {
            $0.device == "192.168.1.40" ? HomeLookup(time: $0.time, device: $0.device, name: "iPhone", site: $0.site, outcome: $0.outcome) : $0
        } + [lookup(7, "192.168.1.40", "iPhone")]
        guard case .success(let report) = result({ try await reader.read(now: now, calendar: calendar) }) else {
            return Check.expectTrue(false, "not read")
        }
        Check.expectEqual(report.devices.map(\.id), ["iPhone", "192.168.1.51"])
        Check.expectEqual(report.devices.map(\.lookups), [6, 1])
    }
    Check.test("each device's day: named by hand it's one at any address, and two iPhones stay two") {
        let log = FakeLog()
        log.lookups = [
            lookup(10, "192.168.1.40", "Kitchen TV", "tracker.example", blocked: true),
            lookup(20, "192.168.1.41", "Kitchen TV", "tracker.example", blocked: true),
            lookup(3600, "192.168.1.41", "Kitchen TV", "tracker.example"),
            lookup(30, "192.168.1.50", "iPhone"), lookup(31, "192.168.1.51", "iPhone"),
            lookup(32, "192.168.1.60"),
        ].sorted { $0.time < $1.time }
        guard case .success(let report) = result({ try await HomeReader(blocker: log).read(now: now, calendar: calendar) }) else {
            return Check.expectTrue(false, "not read")
        }
        Check.expectEqual(report.devices.map(\.name).sorted(), ["192.168.1.60", "Kitchen TV", "iPhone", "iPhone"])
        guard let tv = report.devices.first else { return }
        Check.expectEqual(tv.name, "Kitchen TV", "the most blocked is first")
        Check.expectEqual(tv.address, "192.168.1.41")
        Check.expectEqual([tv.opened, tv.blocked], [1, 2])
        Check.expectEqual(tv.hours[0], HomeHour(opened: 0, blocked: 2))
        Check.expectEqual(tv.hours[1], HomeHour(opened: 1, blocked: 0))
        Check.expectEqual(tv.sites.first?.lookups, 3)
        Check.expectEqual(tv.sites.first?.isBlockedNow, false, "its latest lookup opened")
    }
}

// MARK: The controller

private final class MemoryPasswords: HomePasswordStore {
    var kept: [String: String] = [:]
    var isLocked = false
    func password(for account: String) -> String? { kept[account] }
    func set(_ password: String, for account: String) -> Bool {
        if isLocked { return false }
        kept[account] = password
        return true
    }
    func remove(_ account: String) { kept[account] = nil }
}

private func controllerTests() {
    func make(_ name: String, _ passwords: MemoryPasswords) -> (HomeServerController, UserDefaults) {
        let defaults = Check.defaults(name)
        return (HomeServerController(defaults: defaults, passwords: passwords, interval: 0.05), defaults)
    }
    Check.test("connecting keeps the address and the name, and the password in the keychain only") {
        let server = StandIn(), passwords = MemoryPasswords()
        let (home, defaults) = make("home-connect", passwords)
        home.network = { "gw:home" }
        Check.expectEqual(home.state, .notConnected)
        home.connect(to: "localhost:\(server.port)", user: user, password: password)
        settle { home.isSetUp }
        Check.expectTrue(home.isSetUp)
        Check.expectEqual(passwords.kept, ["http://localhost:\(server.port)": password])
        let saved = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("homeServer") }
        Check.expectEqual(Set(saved.keys), ["homeServerAddress", "homeServerUser", "homeServerNetwork"])
        Check.expectFalse("\(defaults.dictionaryRepresentation())".contains(password), "the password is in the preferences")

        // Opened again: it reads with what was kept, and only while shown.
        let again = HomeServerController(defaults: defaults, passwords: passwords, interval: 0.05)
        Check.expectEqual(again.state, .reading)
        let before = server.asked.count
        settle(0.3) { false }
        Check.expectEqual(server.asked.count, before, "asked with nobody looking")
        again.setShown(true)
        settle { again.state == .connected }
        Check.expectEqual(again.state, .connected)
        Check.expectEqual(again.report?.lookups, 2)
        Check.expectEqual(again.chosen, again.report?.devices.first?.id)
        again.setShown(false)
        settle(0.2) { false }
        let after = server.asked.count
        settle(0.3) { false }
        Check.expectEqual(server.asked.count, after, "still asking once hidden")

        // Forgotten: nothing of it stays.
        again.disconnect()
        Check.expectEqual(again.state, .notConnected)
        Check.expectEqual(passwords.kept, [:])
        Check.expectTrue(defaults.dictionaryRepresentation().keys.allSatisfy { !$0.hasPrefix("homeServer") })
    }
    Check.test("what's wrong is said, and nothing is kept") {
        let server = StandIn(), passwords = MemoryPasswords()
        let (home, _) = make("home-refused", passwords)
        home.connect(to: "8.8.8.8", user: user, password: password)
        Check.expectEqual(home.refusal, .address(.needsEncryption))
        home.connect(to: "localhost:\(server.port)", user: user, password: "wrong")
        settle { home.refusal != nil }
        Check.expectEqual(home.refusal, .server(.wrongPassword))
        Check.expectEqual(home.state, .notConnected)
        passwords.isLocked = true
        home.connect(to: "localhost:\(server.port)", user: user, password: password)
        settle { home.refusal != nil }
        Check.expectEqual(home.refusal, .keychain)
        Check.expectFalse(home.isSetUp)
        Check.expectEqual(passwords.kept, [:])
    }
    Check.test("a server that stops says since when and keeps the day; it's read again once it's back") {
        let server = StandIn()
        let (home, _) = make("home-stops", MemoryPasswords())
        home.connect(to: "localhost:\(server.port)", user: user, password: password)
        home.setShown(true)
        settle { home.state == .connected }
        server.change { $0.fixed = Reply(502) }
        settle { if case .failing = home.state { return true } else { return false } }
        guard case .failing(.noAnswer, let since) = home.state else { return Check.expectTrue(false, "\(home.state)") }
        settle(0.3) { false }
        Check.expectEqual(home.state, .failing(.noAnswer, since: since), "the start doesn't move")
        Check.expectEqual(home.report?.lookups, 2)
        server.change { $0.fixed = nil }
        settle { home.state == .connected }
        Check.expectEqual(home.state, .connected)
        // A password it no longer takes is asked once, not every few seconds:
        // the server would lock everyone out.
        server.change { $0.fixed = Reply(401) }
        settle { if case .failing(.wrongPassword, _) = home.state { return true } else { return false } }
        let asked = server.asked.count
        settle(0.4) { false }
        // Nor each time the window is covered and shown again.
        for shown in [false, true, false, true] {
            home.setShown(shown)
            settle(0.1) { false }
        }
        Check.expectEqual(server.asked.count, asked)
        server.change { $0.fixed = nil; $0.keepsLog = false }
        home.tryAgain()
        settle { home.logIsOff }
        Check.expectTrue(home.logIsOff)
        home.setShown(false)
    }
    Check.test("on another network, the password isn't sent to whatever has that address there") {
        final class Counting: HomeBlocker {
            nonisolated(unsafe) static var asked = 0
            func status() async throws -> HomeStatus { Self.asked += 1; return HomeStatus(version: "v1", isBlocking: true) }
            func namedDevices() async throws -> [String: [String]] { [:] }
            func keepsLog() async throws -> Bool { true }
            func log(olderThan: String?, limit: Int) async throws -> HomeLogPage { HomeLogPage(lookups: [], older: nil) }
        }
        var network: String? = "gw:home"
        let home = HomeServerController(defaults: Check.defaults("home-away"), passwords: MemoryPasswords(), interval: 0.05,
                                        make: { _, _, _ in Counting() })
        home.network = { network }
        home.connect(to: "192.168.1.20", user: user, password: password)
        home.setShown(true)
        settle { home.state == .connected }
        Check.expectEqual(home.state, .connected)
        for elsewhere in ["gw:cafe", nil] {
            network = elsewhere
            settle { home.state == .away }
            Check.expectEqual(home.state, .away)
            let asked = Counting.asked
            settle(0.3) { false }
            Check.expectEqual(Counting.asked, asked)
        }
        network = "gw:home"
        settle { home.state == .connected }
        Check.expectEqual(home.state, .connected)
        home.setShown(false)
    }
    Check.test("where the network can't be told, a password over http isn't sent at all") {
        let home = HomeServerController(defaults: Check.defaults("home-unknown"), passwords: MemoryPasswords(),
                                        make: { _, _, _ in FakeLog() })
        home.network = { nil }
        home.connect(to: "192.168.1.20", user: user, password: password)
        settle { home.refusal != nil }
        Check.expectEqual(home.refusal, .unknownNetwork)
        Check.expectFalse(home.isSetUp)
        home.connect(to: "https://dns.example.com", user: user, password: password)
        settle { home.isSetUp }
        Check.expectTrue(home.isSetUp, "https goes anywhere")
    }
    Check.test("one missed answer raises no alarm, a password that can't be read isn't called wrong") {
        final class Missing: HomeBlocker {
            var misses = 0
            func status() async throws -> HomeStatus {
                if misses > 0 { misses -= 1; throw HomeError.noAnswer }
                return HomeStatus(version: "v1", isBlocking: true)
            }
            func namedDevices() async throws -> [String: [String]] { [:] }
            func keepsLog() async throws -> Bool { true }
            func log(olderThan: String?, limit: Int) async throws -> HomeLogPage { HomeLogPage(lookups: [], older: nil) }
        }
        let blocker = Missing(), passwords = MemoryPasswords(), defaults = Check.defaults("home-miss")
        let home = HomeServerController(defaults: defaults, passwords: passwords, interval: 0.05, make: { _, _, _ in blocker })
        var alarms = 0
        let watch = home.$state.sink { if case .failing = $0 { alarms += 1 } }
        home.connect(to: "localhost", user: user, password: password)
        settle { home.isSetUp }
        blocker.misses = 1
        home.setShown(true)
        settle { home.state == .connected }
        blocker.misses = 1
        settle(0.4) { false }
        Check.expectEqual(home.state, .connected)
        Check.expectEqual(alarms, 0)
        blocker.misses = 100
        settle { alarms > 0 }
        Check.expectEqual(alarms, 1)
        home.setShown(false)
        watch.cancel()

        passwords.kept = [:]
        let again = HomeServerController(defaults: defaults, passwords: passwords, interval: 0.05, make: { _, _, _ in blocker })
        again.setShown(true)
        settle { if case .failing = again.state { return true } else { return false } }
        guard case .failing(.passwordNotRead, _) = again.state else { return Check.expectTrue(false, "\(again.state)") }
        again.setShown(false)
    }
    Check.test("yesterday's figures don't stay under today") {
        guard case .success(let address) = HomeAddress.read("192.168.1.20") else { return }
        let home = HomeServerController(defaults: Check.defaults("home-yesterday"), passwords: MemoryPasswords(), interval: 0.05,
                                        make: { _, _, _ in FakeLog() })
        home.network = { nil }
        home.showForPictures(.away, report: HomeDay(containing: Date().addingTimeInterval(-86_400)).report, address: address)
        Check.expectTrue(home.report != nil)
        home.setShown(true)
        settle { home.report == nil }
        Check.expectTrue(home.report == nil)
        home.setShown(false)
    }
    Check.test("the keychain keeps a password, changes it and forgets it") {
        guard !Check.skipsLiveTests else { return }
        let keychain = HomeKeychain(service: "NetworkMonitor tests \(UUID().uuidString)")
        defer { keychain.remove("a") }
        Check.expectTrue(keychain.password(for: "a") == nil)
        Check.expectTrue(keychain.set("one", for: "a") && keychain.set(password, for: "a"))
        Check.expectEqual(keychain.password(for: "a"), password)
        keychain.remove("a")
        Check.expectTrue(keychain.password(for: "a") == nil)
    }
}

// MARK: The stand-in

private struct Reply {
    let status: Int
    let body: String
    let headers: [String: String]
    init(_ status: Int, _ body: String = "", headers: [String: String] = [:]) {
        self.status = status; self.body = body; self.headers = headers
    }
}

/// Answers on this Mac as AdGuard Home does, or as it's told to.
private final class StandIn {
    struct Behaviour {
        var isBlocking = true
        var keepsLog = true
        var isSilent = false
        var fixed: Reply?
        var missing: Set<String> = []
        var rules: [String] = []
        /// Whether its filtering is on: off, no rule does anything.
        var filters = true
        /// What it says its filtering is, instead of what it is.
        var status: String?
        var pause = 0
        /// Too old to be asked about one device: it leaves it out of its answer.
        var isDeaf = false
        var services: [String] = []
        var clients: [[String: Any]] = [["name": "Kitchen TV", "ids": ["192.168.1.40", "aa:bb:cc:dd:ee:ff"],
                                        "use_global_blocked_services": true, "something_new": "kept"]]
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "home.stand-in")
    private var behaviour = Behaviour()
    private var paths: [String] = []
    private var connections: [NWConnection] = []
    let port: UInt16

    init() {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try! NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        var accept: ((NWConnection) -> Void)?
        listener.newConnectionHandler = { accept?($0) }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
        queue.sync {
            accept = { [weak self] connection in
                guard let self else { return }
                self.connections.append(connection)
                connection.start(queue: self.queue)
                self.read(connection, Data())
            }
        }
    }

    deinit { listener.cancel() }

    func stop() {
        listener.cancel()
        queue.sync { connections.forEach { $0.cancel() } }
    }
    func change(_ change: (inout Behaviour) -> Void) { queue.sync { change(&behaviour) } }
    var asked: [String] { queue.sync { paths } }
    var clients: [[String: Any]] { queue.sync { behaviour.clients } }

    func client(password given: String = password, timeout: TimeInterval = 5) -> AdGuardHome {
        guard case .success(let address) = HomeAddress.read("localhost:\(port)") else { fatalError("no address") }
        return AdGuardHome(address: address, user: user, password: given, timeout: timeout)
    }

    private func read(_ connection: NWConnection, _ sofar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isDone, _ in
            guard let self, let data else { return }
            let all = sofar + data
            guard let request = String(data: all, encoding: .utf8), let split = request.range(of: "\r\n\r\n"),
                  request[split.upperBound...].utf8.count >= Self.length(request[..<split.lowerBound]) else {
                if !isDone { self.read(connection, all) }
                return
            }
            let path = String(request.split(separator: " ")[1])
            self.paths.append(path)
            if self.behaviour.isSilent { return }
            let reply = self.behaviour.fixed ?? self.answer(path, request)
            var head = "HTTP/1.1 \(reply.status) Stand-in\r\nContent-Length: \(reply.body.utf8.count)\r\nConnection: close\r\n"
            for (name, value) in reply.headers { head += "\(name): \(value)\r\n" }
            connection.send(content: Data((head + "\r\n" + reply.body).utf8),
                            completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private static func length(_ head: Substring) -> Int {
        head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
    }

    private func json(_ object: Any) -> Reply {
        Reply(200, String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)!)
    }

    /// As a real one was seen to (v1.0.3): any rule that allows wins.
    private func refuses(_ site: String, _ address: String) -> Bool {
        let name = behaviour.clients.first { ($0["ids"] as? [String])?.contains(address) == true }?["name"] as? String ?? address
        func applies(_ rule: String) -> Bool {
            guard let end = rule.firstIndex(of: "^"), site == rule[..<end].drop(while: { "@|".contains($0) }) else { return false }
            guard let clients = rule.range(of: "client=") else { return true }
            let all = rule[clients.upperBound...].split(separator: "|").map { $0.replacingOccurrences(of: "'", with: "") }
            return all[0].hasPrefix("~") ? !all.contains("~" + name) && !all.contains("~" + address) : all.contains(name) || all.contains(address)
        }
        let rules = behaviour.rules.filter(applies)
        return !rules.isEmpty && !rules.contains { $0.hasPrefix("@@") }
    }

    private func answer(_ path: String, _ request: String) -> Reply {
        let right = "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
        guard request.contains(right) else { return Reply(401) }
        let page = path.split(separator: "?").first.map(String.init)
        if let page, behaviour.missing.contains(page) { return Reply(404) }
        let sent = request.range(of: "\r\n\r\n").flatMap {
            try? JSONSerialization.jsonObject(with: Data(request[$0.upperBound...].utf8)) as? [String: Any]
        } ?? [:]
        let query = URLComponents(string: path)?.queryItems ?? []
        switch page {
        case "/control/filtering/status": return behaviour.status.map { Reply(200, $0) } ?? json(["user_rules": behaviour.rules, "enabled": behaviour.filters])
        case "/control/filtering/set_rules": behaviour.rules = sent["rules"] as? [String] ?? []; return Reply(200)
        case "/control/filtering/check_host":
            // Seen on a real one: a pause, or its filtering off, isn't in this answer.
            let isRefused = refuses(query.first { $0.name == "name" }?.value ?? "",
                                    behaviour.isDeaf ? "" : query.first { $0.name == "client" }?.value ?? "")
            return json(["reason": isRefused ? "FilteredBlackList" : "NotFilteredNotFound"])
        case "/control/protection":
            behaviour.isBlocking = sent["enabled"] as? Bool ?? true
            behaviour.pause = sent["duration"] as? Int ?? 0
            return Reply(200, "OK")
        case "/control/blocked_services/all":
            return json(["blocked_services": [["id": "video", "name": "Video"], ["id": "games", "name": "Games"]]])
        case "/control/blocked_services/get": return json(["ids": behaviour.services, "schedule": ["time_zone": "Local"]])
        case "/control/blocked_services/update":
            guard request.hasPrefix("PUT ") else { return Reply(405) }
            behaviour.services = sent["ids"] as? [String] ?? []
            return Reply(200)
        case "/control/clients/add":
            guard !behaviour.clients.contains(where: { $0["name"] as? String == sent["name"] as? String }) else { return Reply(400) }
            behaviour.clients.append(sent)
            return Reply(200)
        case "/control/clients/update":
            guard let data = sent["data"] as? [String: Any], let old = sent["name"] as? String,
                  let index = behaviour.clients.firstIndex(where: { $0["name"] as? String == old }),
                  !behaviour.clients.contains(where: { $0["name"] as? String != old && $0["name"] as? String == data["name"] as? String })
            else { return Reply(400) }
            behaviour.clients[index] = data
            return Reply(200)
        case "/control/status":
            return Reply(200, "{\"version\":\"v1.0.3\",\"dns_port\":53,\"protection_enabled\":\(behaviour.isBlocking),\"protection_disabled_duration\":\(behaviour.isBlocking ? 0 : behaviour.pause),\"running\":true}")
        case "/control/querylog/config", "/control/querylog_info":
            return Reply(200, "{\"enabled\":\(behaviour.keepsLog),\"interval\":86400000}")
        case "/control/clients":
            return json(["clients": behaviour.clients, "auto_clients": NSNull()])
        case "/control/querylog":
            // Both just now, so they're today's at any hour but midnight's first second.
            let time = ISO8601DateFormatter().string(from: Date())
            let lines = ["FilteredBlackList", "NotFilteredNotFound"].map {
                "{\"time\":\"\(time)\",\"client\":\"192.168.1.40\",\"client_info\":{\"name\":\"Kitchen TV\"},\"question\":{\"name\":\"\($0.lowercased()).example\"},\"reason\":\"\($0)\"}"
            }
            return Reply(200, "{\"oldest\":\"\",\"data\":[\(lines.joined(separator: ","))]}")
        default: return Reply(404)
        }
    }
}

// MARK: For the windows' tests

/// A home of three devices, one of them with sites blocked, and every way the
/// page can be: what the VoiceOver and keyboard tests go through.
func homePreviews() -> [(name: String, show: (HomeServerController) -> Void)] {
    var day = HomeDay(containing: Date())
    let start = Int(day.start.timeIntervalSince1970)
    for (index, device) in ["Kitchen TV", "Tablet", ""].enumerated() {
        day.add((0..<12).map {
            HomeLookup(time: LogTime(seconds: start + $0 * 60), device: "192.168.1.\(40 + index)", name: device,
                       site: "site\($0 % 4).example", outcome: index == 0 && $0 % 4 == 0 ? .blocked : .opened)
        }, named: [:])
    }
    let report = day.report
    // Named here (#1089): two of a kind, by a guess, and this Mac's virtual machines (#1085).
    var guessed = report.with(report.devices.map { device in
        var device = device
        (device.name, device.origin) = (L("%@ device", "Xiaomi"), .guess)
        return device
    })
    let inside = report.gathering(["192.168.1.42"], as: L("Virtual machines on this Mac"))
    guessed = guessed.gathering([guessed.devices.last?.address ?? ""], as: L("Virtual machines on this Mac"))
    guard case .success(let address) = HomeAddress.read("192.168.1.20:3000") else { return [] }
    guard case .success(let own) = HomeAddress.read("http://127.0.0.1:47053") else { return [] }
    guard case .success(let paired) = HomeAddress.read("https://192.168.1.20:47053") else { return [] }
    var rules = HomeRules()
    rules.set(.block, "site1.example", for: .device("192.168.1.40"))
    let services = HomeServices(all: [HomeService(id: "games", name: "Games"), HomeService(id: "video", name: "Video")],
                                everywhere: ["games"], own: [:])
    return [
        ("connected", { $0.showForPictures(.connected, report: report, address: address, rules: rules) }),
        ("names found", { $0.showForPictures(.connected, report: guessed, address: address, rules: rules) }),
        ("virtual machines", { $0.showForPictures(.connected, report: inside, address: address, rules: rules); $0.chosen = HomeReport.machines }),
        ("read only", { $0.showForPictures(.connected, report: report, address: address) }),
        ("naming", { $0.showForPictures(.connected, report: report, address: address, rules: rules, panel: .naming) }),
        ("services", { $0.showForPictures(.connected, report: report, address: address, rules: rules, services: services, panel: .services) }),
        ("paused, a change refused", { $0.showForPictures(.connected, report: report, address: address, rules: rules,
                                                          status: HomeStatus(version: "v1", isBlocking: false, pausedUntil: Date().addingTimeInterval(500)),
                                                          changeError: .noEffect) }),
        ("stopped", { $0.showForPictures(.failing(.noAnswer, since: Date()), report: report, address: address); $0.showsWayBack = true }),
        ("away", { $0.showForPictures(.away, address: address) }),
        ("nobody yet", { $0.showForPictures(.connected, report: .empty, address: address) }),
        ("refused", { $0.showForPictures(.notConnected, refusal: .server(.wrongPassword), first: .connect) }),
        // On this Mac (#1064).
        ("choosing", { $0.showForPictures(.notConnected) }),
        ("setting up", { $0.showForPictures(.notConnected, first: .setUp) }),
        ("waiting for the helper", { $0.showForPictures(.notConnected, first: .setUp, setup: .waitingForHelper) }),
        ("not set up", { $0.showForPictures(.notConnected, first: .setUp, setup: .failed(.portTaken)) }),
        ("its steps", { $0.showForPictures(.connected, report: report, address: own, told: "192.168.1.5", guide: true) }),
        ("another network", { $0.showForPictures(.connected, report: report, address: own, told: "192.168.1.5", guide: true, elsewhere: "192.168.0.12") }),
        ("its password lost", { $0.showForPictures(.failing(.wrongPassword, since: Date()), report: report, address: own, told: "192.168.1.5") }),
        // On a Linux PC (#1065).
        ("pairing", { $0.showForPictures(.notConnected, first: .linux) }),
        ("pairing refused", { $0.showForPictures(.notConnected, refusal: .code, first: .linux) }),
        ("pairing under way", { $0.showForPictures(.connecting, first: .linux) }),
        ("the PC's steps", { $0.showForPictures(.connected, report: report, address: paired, told: "192.168.1.20", guide: true) }),
        ("the PC on another network", { $0.showForPictures(.away, address: paired, told: "192.168.1.20") }),
        ("the PC stopped", { $0.showForPictures(.failing(.noAnswer, since: Date()), report: report, address: paired, told: "192.168.1.20") }),
        ("moved", { $0.showForPictures(.connected, report: report, address: own, rules: rules, told: "192.168.1.5", movedTo: "192.168.1.77") }),
    ]
}

// MARK: Waiting

private final class Box<T> { var value: Result<T, HomeError>? }

/// Runs it off the main thread, and waits: the suite isn't async.
private func result<T>(_ body: @escaping () async throws -> T) -> Result<T, HomeError> {
    let box = Box<T>(), done = DispatchSemaphore(value: 0)
    Task.detached {
        do { box.value = .success(try await body()) }
        catch { box.value = .failure(error as? HomeError ?? .unreadable) }
        done.signal()
    }
    guard done.wait(timeout: .now() + 20) == .success, let value = box.value else {
        Check.expectTrue(false, "no answer in 20 seconds")
        return .failure(.unreadable)
    }
    return value
}

/// Lets the main thread run until it's so, or for `limit` seconds.
private func settle(_ limit: TimeInterval = 8, until isSo: () -> Bool) {
    let end = Date().addingTimeInterval(limit)
    while !isSo(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}
