import Foundation
import NetworkMonitorCore
import ServerDirectory

private final class RecordingNotifier: IncomingNotifier {
    var posted: [(title: String, body: String)] = []
    var refused = false
    func post(title: String, body: String) { posted.append((title, body)) }
    func isRefused(_ answer: @escaping (Bool) -> Void) { answer(refused) }
}

/// Connections other devices opened to this Mac (#955).
func runIncomingTests() {
    let english = Locale(identifier: "en_US")
    func app(_ name: String, system: Bool = false) -> AppIdentity {
        AppIdentity(key: "/Applications/\(name).app", displayName: name,
                    bundlePath: "/Applications/\(name).app", isSystem: system)
    }
    let control = app("Control Center", system: true), transmission = app("Transmission"), chrome = app("Chrome")

    Check.suite("Who opened a connection (#955)") {

        Check.test("the two ports say, and the app's own open port where both are high") {
            var asked: [Int] = []
            let origins = IncomingConnections { _, port in asked.append(port); return port == 51_413 }
            Check.expectFalse(origins.cameIn("a", pid: 1, localPort: 54_000, remotePort: 443), "a web page")
            Check.expectTrue(origins.cameIn("b", pid: 1, localPort: 7_000, remotePort: 50_000), "AirPlay")
            Check.expectTrue(origins.cameIn("c", pid: 1, localPort: 22, remotePort: 40_000), "from Linux")
            Check.expectTrue(origins.cameIn("n", pid: 1, localPort: 22, remotePort: 14_023), "through a router that gave it a low port")
            Check.expectEqual(asked, [], "nothing to ask: the ports say")
            Check.expectTrue(origins.cameIn("d", pid: 1, localPort: 51_413, remotePort: 60_000))
            Check.expectFalse(origins.cameIn("e", pid: 1, localPort: 55_000, remotePort: 60_000), "a guess is never incoming")
            _ = origins.cameIn("d", pid: 1, localPort: 51_413, remotePort: 60_000)
            Check.expectEqual(asked, [51_413, 55_000], "asked once for each connection")
            origins.sampleEnded()
            origins.sampleEnded()
            _ = origins.cameIn("d", pid: 1, localPort: 51_413, remotePort: 60_000)
            Check.expectEqual(asked.count, 3, "forgotten once it closed")
        }

        Check.test("a sample keeps what came in, from home and from the internet, and nothing this Mac opened") {
            var parser = NettopParser(origins: IncomingConnections { _, _ in false })
            let samples = parser.consume("""
            time,,interface,bytes_in,bytes_out,
            02:21:32,Mixed.700,,1,1,
            time,,interface,bytes_in,bytes_out,
            02:21:33,Mixed.700,,9010,900,
            02:21:33,tcp4 192.168.1.107:7000<->192.168.1.42:51000,en0,4000,200,
            02:21:33,tcp4 192.168.1.107:6881<->52.112.0.1:51000,en0,3000,300,
            02:21:33,tcp4 192.168.1.107:51002<->52.112.0.2:443,en0,1000,100,
            02:21:33,tcp4 192.168.64.1:8099<->192.168.64.3:51000,bridge100,10,0,
            time,,interface,bytes_in,bytes_out,

            """)
            guard let row = samples.first?.first else { return Check.expectTrue(false, "no row parsed") }
            Check.expectEqual(row.incoming, [
                IncomingPeer(address: "192.168.1.42", port: 7000, isLocal: true): ByteCounts(bytesIn: 4000, bytesOut: 200),
                IncomingPeer(address: "52.112.0.1", port: 6881, isLocal: false): ByteCounts(bytesIn: 3000, bytesOut: 300),
            ])
            Check.expectEqual(row.internetBytesIn, 5000, "the app's figure is unchanged")
            Check.expectEqual(row.servers.count, 2)

            let summary = SampleSummary([row]) { _ in transmission }
            Check.expectEqual(Set(summary.incoming.map(\.place)), [.ownNetwork, .internet])
        }

        Check.test("a public IPv6 address is at home when it shares the Mac's own first half") {
            let own = OwnNetwork(read: { [IPAddress("2a02:a03f:1:2::10")!] })
            Check.expectTrue(own.contains("2a02:a03f:1:2:9999::1"))
            Check.expectFalse(own.contains("2a02:a03f:1:3::1"))
            Check.expectFalse(own.contains("52.112.0.1"))
            // A VPN's tunnel can be primary: the Wi-Fi's own still counts.
            let read = MacAddresses.publicIPv6(in: [
                "State:/Network/Interface/en0/IPv6": ["Addresses": ["fe80::1", "2a02:a03f:1:2::10"]],
                "State:/Network/Interface/utun4/IPv6": ["Addresses": ["2a09:bac0::5"]],
            ])
            Check.expectEqual(read, [IPAddress("2a02:a03f:1:2::10")!])
        }

        Check.test("what was reached goes by its name in System Settings") {
            Check.expectEqual(IncomingService.name(app: "Control Center", isSystem: true, port: 7000), L("AirPlay Receiver"))
            Check.expectEqual(IncomingService.name(app: "sshd-session", isSystem: true, port: 22), L("Remote Login"))
            Check.expectEqual(IncomingService.name(app: "Transmission", isSystem: false, port: 5000), "Transmission")
        }
    }

    // One Mac's day: Chrome opened a page; an iPhone played to it; a stranger
    // reached Transmission, which had also opened one of its own there.
    func usage(_ identity: AppIdentity, _ address: String, _ down: Int64, _ up: Int64) -> ServerUsage {
        ServerUsage(appKey: identity.key, address: address, bytesIn: down, bytesOut: up, firstSeen: Date(),
                    appName: identity.displayName)
    }
    func came(_ identity: AppIdentity, _ address: String, port: Int, _ place: IncomingPlace, _ down: Int64, _ up: Int64) -> IncomingUsage {
        IncomingUsage(appKey: identity.key, appName: identity.displayName, isSystem: identity.isSystem, address: address,
                      port: port, place: place, bytesIn: down, bytesOut: up)
    }
    let servers = [usage(chrome, "142.250.0.1", 900, 100), usage(transmission, "52.112.0.1", 300, 60)]
    let incoming = [came(control, "192.168.1.42", port: 7000, .ownNetwork, 5_000, 50),
                    came(transmission, "52.112.0.1", port: 51_413, .internet, 200, 60)]
    let own = StartedBy.split(servers, incoming: incoming).map { Connection($0, directory: nil) }
    let theirs = incoming.map { Connection($0, directory: nil) }

    Check.suite("Started by: Anyone, This Mac, Others (#955)") {

        Check.test("what came from the internet is counted once") {
            Check.expectEqual(own.map(\.usage.bytesIn), [900, 100])
            Check.expectEqual(own.map(\.usage.bytesOut), [100, 0])
            let all = ConnectionsReport.summary(own + theirs, locale: english)
            Check.expectEqual(all.total, 1_360, "what the servers add up to, and no more")
            Check.expectEqual(all.ownNetworkIn, 5_000, "home is apart")
            Check.expectEqual(all.devices, 2)
        }

        Check.test("one past the hourly limit is taken from the app's other servers") {
            let left = StartedBy.split([usage(transmission, UsageHistory.otherServers, 500, 100)], incoming: [incoming[1]])
            Check.expectEqual(left.map(\.bytesIn), [300])
            // Under its own address in one hour and with the others in another.
            let both = StartedBy.split([usage(transmission, "52.112.0.1", 50, 60), usage(transmission, UsageHistory.otherServers, 500, 100)],
                                       incoming: [incoming[1]])
            Check.expectEqual(both.map(\.bytesIn), [350], "150 of the 200 were with the others")
        }

        Check.test("under Others the total holds your own network too") {
            let summary = ConnectionsReport.summary(theirs, startedBy: .others, locale: english)
            Check.expectEqual(summary.bytesIn, 5_200)
            Check.expectEqual(summary.companies, 0)
            Check.expectEqual(summary.devices, 2)
            Check.expectEqual(summary.apps, 2)
        }

        Check.test("each device is a row that says what it reached and from where") {
            let rows = ConnectionsReport.groups(own + theirs, by: .companies, locale: english).map(\.item)
            guard let phone = rows.first(where: { $0.title == "192.168.1.42" }) else {
                return Check.expectTrue(false, "no device in \(rows.map(\.title))")
            }
            Check.expectTrue(phone.cameIn)
            Check.expectEqual(phone.subtitle, L("Reached %@ · your own network", L("AirPlay Receiver")))
            Check.expectFalse(FirewallRules.canHaveRule(phone), "a rule can't stop what another device opens")
            Check.expectTrue(rows.contains { $0.title == "52.112.0.1" && $0.cameIn })
            Check.expectEqual(rows.filter { !$0.cameIn }.count, 1)
        }

        Check.test("by app it says who reached it, by country your own network has a row") {
            let apps = ConnectionsReport.groups(theirs, by: .apps, locale: english).map(\.item)
            Check.expectEqual(apps.first?.title, L("AirPlay Receiver"))
            Check.expectEqual(apps.first?.subtitle, L("Reached by %@, on your own network", "192.168.1.42"))
            let countries = ConnectionsReport.groups(theirs, by: .countries, locale: english).map(\.item)
            Check.expectEqual(countries.first?.title, L("Your own network"))
        }

        Check.test("your own network isn't on the map, which says so") {
            let map = ConnectionsReport.geography(theirs, locale: english)
            Check.expectEqual(map.ownNetworkDevices, 1)
            Check.expectEqual(map.countries, [:])
        }
    }

    let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("incoming-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let database = folder.appendingPathComponent("history.sqlite")
    let network = NetworkFingerprint(id: "A", kind: .wifi, gatewayMAC: "A", defaultLabel: "Net A",
                                     isExpensive: false, isConstrained: false)

    func waitUntil(_ what: String = "the window did not refresh", _ condition: () -> Bool) {
        let deadline = Date() + 5
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date() + 0.01) }
        Check.expectTrue(condition(), what)
    }
    func seen(_ identity: AppIdentity, _ address: String, port: Int, _ place: IncomingPlace, _ down: Int64 = 200,
              _ up: Int64 = 60) -> SampleSummary.Incoming {
        SampleSummary.Incoming(identity: identity, address: address, port: port, place: place,
                               bytes: ByteCounts(bytesIn: down, bytesOut: up))
    }

    Check.suite("The record of what came in (#955)") {
        let history = UsageHistory(databaseURL: database)
        let now = Date()
        history.join(network, label: "Net A", switched: false, now: now)
        history.recordInterface(bytesIn: 1_200, bytesOut: 160, now: now)
        history.recordApps([(chrome, 900, 100), (transmission, 300, 60)],
                           servers: [chrome.key: ["142.250.0.1": ByteCounts(bytesIn: 900, bytesOut: 100)],
                                     transmission.key: ["52.112.0.1": ByteCounts(bytesIn: 300, bytesOut: 60)]], now: now)
        history.recordIncoming([seen(control, "192.168.1.42", port: 7000, .ownNetwork, 5_000, 50),
                                seen(transmission, "52.112.0.1", port: 51_413, .internet)], now: now)

        let defaults = Check.defaults("incoming")
        let store = UsageStore(storeURL: folder.appendingPathComponent("usage.json"), history: history)
        let metering = MeteringController(store: store,
                                          journal: SuppressionJournal(url: folder.appendingPathComponent("journal.json")),
                                          suppressors: [], defaults: defaults)
        let monitor = MonitorViewModel(store: store, metering: metering)
        let window = ConnectionsViewModel(monitor: monitor, defaults: defaults)
        window.windowDidOpen()
        defer { window.windowDidClose() }
        window.measure = .bytes
        waitUntil { window.deviceCount == 2 }

        func chart() -> Int64 { window.bins.reduce(0) { $0 + $1.bytes } }

        Check.test("the switch's three choices each show their part, and the chart follows") {
            Check.expectEqual(window.summary.total, 1_360)
            Check.expectEqual(chart(), 1_360)
            window.startedBy = .thisMac
            Check.expectEqual(window.summary.total, 1_100)
            Check.expectEqual(chart(), 1_100)
            Check.expectFalse(window.groups.contains { $0.item.cameIn })
            window.startedBy = .others
            Check.expectEqual(window.summary.total, 5_310)
            Check.expectEqual(chart(), 5_310)
            Check.expectEqual(window.groups.first?.item.title, "192.168.1.42")
            window.startedBy = .anyone
        }

        Check.test("Escape and Show everything let go of it, reopening too, and Blocked has none") {
            window.startedBy = .others
            Check.expectTrue(window.canGoBack && window.isNarrowed)
            window.goBack()
            Check.expectEqual(window.startedBy, .anyone)
            Check.expectFalse(window.canGoBack)
            window.startedBy = .thisMac
            window.showEverything()
            Check.expectEqual(window.startedBy, .anyone)
            window.startedBy = .others
            window.measure = .blocked
            Check.expectEqual(window.startedBy, .anyone)
            window.windowDidOpen()
            window.measure = .bytes
            Check.expectEqual(window.startedBy, .anyone)
            waitUntil { window.deviceCount == 2 }
        }

        Check.test("a day before it was recorded says so") {
            Check.expectNotNil(window.incomingSince)
            Check.expectFalse(window.isBeforeIncoming)
            window.step(-1)
            window.startedBy = .others
            waitUntil { window.isBeforeIncoming }
            waitUntil { window.groups.isEmpty }
            window.startedBy = .thisMac
            Check.expectNotNil(window.startedByNote)
            window.showEverything()
            Check.expectNil(window.startedByNote)
            window.goToPresent()
            waitUntil { window.deviceCount == 2 }
        }

        Check.test("the line's Show opens today, on Others, and clears the line") {
            monitor.incoming.preview([IncomingArrival(address: "192.168.1.42", place: .ownNetwork,
                                                      country: nil, appKey: control.key, reached: L("AirPlay Receiver"))])
            window.direction = .up
            window.setKind(.hotspot)
            window.showsRules = true
            // Came in since the window last read.
            history.recordIncoming([seen(control, "192.168.1.77", port: 7000, .ownNetwork)], now: now)
            window.showIncoming()
            Check.expectEqual(window.startedBy, .others)
            Check.expectEqual(window.direction, .both)
            Check.expectFalse(window.showsRules)
            Check.expectTrue(monitor.incoming.arrivals.isEmpty)
            Check.expectNil(window.kind)
            waitUntil("the new device isn't in the list") { window.groups.contains { $0.item.title == "192.168.1.77" } }
            window.showEverything()
        }

        Check.test("clearing the history clears it, and it records on from then") {
            _ = history.knownIncoming()
            history.clear()
            window.reload()
            waitUntil { window.deviceCount == 0 }
            Check.expectNotNil(window.incomingSince)
            Check.expectEqual(history.knownIncoming(), [])
        }
    }

    Check.suite("A device new to this Mac (#955)") {
        let history = UsageHistory(databaseURL: folder.appendingPathComponent("watch.sqlite"))
        let defaults = Check.defaults("incoming-watch")
        let counted = UsageHistory(databaseURL: folder.appendingPathComponent("glance.sqlite"))
        counted.join(network, label: "Net A", switched: false, now: Date())
        counted.recordInterface(bytesIn: 1_200, bytesOut: 160, now: Date())
        counted.recordApps([(chrome, 900, 100), (transmission, 300, 60)],
                           servers: [chrome.key: ["142.250.0.1": ByteCounts(bytesIn: 900, bytesOut: 100)],
                                     transmission.key: ["52.112.0.1": ByteCounts(bytesIn: 300, bytesOut: 60)]], now: Date())
        counted.recordIncoming([seen(transmission, "52.112.0.1", port: 51_413, .internet)], now: Date())
        func watch(_ notifier: RecordingNotifier) -> IncomingWatch {
            let watch = IncomingWatch(history: history, defaults: defaults, gather: 0.05,
                                      country: { _, answer in answer("FR") })
            watch.notifier = notifier
            return watch
        }
        let notifier = RecordingNotifier()
        let first = watch(notifier)

        Check.test("it's said once, in the line and in a notification") {
            let phone = seen(control, "192.168.1.42", port: 7000, .ownNetwork)
            first.saw([phone], on: "home")
            first.saw([phone], on: "home")
            Check.expectEqual(first.arrivals.count, 1)
            waitUntil("no notification") { !notifier.posted.isEmpty }
            Check.expectEqual(notifier.posted.map(\.title), [L("%@ reached %@", "192.168.1.42", L("AirPlay Receiver"))])
            first.dismiss()
            Check.expectTrue(first.arrivals.isEmpty)
        }

        Check.test("from the internet it's once for each app, however many strangers") {
            first.saw((1...50).map { seen(transmission, "52.112.0.\($0)", port: 51_413, .internet) }, on: "home")
            Check.expectEqual(first.arrivals.count, 1)
            Check.expectEqual(first.arrivals.first?.who, L("A device in %@", ConnectionsReport.countryName("FR")))
            first.dismiss()
        }

        Check.test("a device's IPv6 address, another each day, is new once for each app") {
            first.saw([seen(chrome, "2a02:a03f:1:2::5", port: 8000, .ownNetworkCounted)], on: "home")
            first.saw([seen(chrome, "2a02:a03f:1:2::6", port: 8000, .ownNetworkCounted)], on: "home")
            Check.expectEqual(first.arrivals.map(\.who), [L("A device")])
            first.dismiss()
        }

        Check.test("the same address on another network is another device") {
            let phone = seen(chrome, "192.168.1.60", port: 8000, .ownNetwork)
            first.saw([phone], on: "home")
            first.saw([phone], on: "café")
            Check.expectEqual(first.arrivals.count, 2)
            first.dismiss()
        }

        Check.test("nothing is said until the network is known, then once") {
            let phone = seen(chrome, "192.168.1.61", port: 8000, .ownNetwork)
            first.saw([phone], on: NetworkFingerprint.offline.id)
            Check.expectTrue(first.arrivals.isEmpty)
            first.saw([phone], on: "home")
            Check.expectEqual(first.arrivals.count, 1)
            first.dismiss()
        }

        Check.test("the popover counts no device as a company") {
            let glance = TodayGlance(history: { counted })
            glance.refresh()
            waitUntil { glance.hasLoaded }
            Check.expectEqual(glance.summary.total, 1_360, "all of it, as in the window")
            glance.connectionsGrouping = .companies
            Check.expectFalse(glance.groups.contains { $0.item.cameIn })
        }

        Check.test("two at once are one notification") {
            let before = notifier.posted.count
            waitUntil("the last one's notification") { notifier.posted.count >= before }
            RunLoop.main.run(until: Date() + 0.1)
            let count = notifier.posted.count
            first.saw([seen(chrome, "192.168.1.50", port: 8000, .ownNetwork), seen(chrome, "192.168.1.51", port: 8000, .ownNetwork)], on: "home")
            waitUntil("no notification") { notifier.posted.count > count }
            Check.expectEqual(notifier.posted.count, count + 1)
            Check.expectEqual(notifier.posted.last?.title, L("%@ new devices reached your Mac", "2"))
        }

        Check.test("turned off, only the line says it, and what's known is known after a relaunch") {
            _ = history.knownIncoming()
            let quiet = RecordingNotifier()
            let second = watch(quiet)
            second.saw([seen(control, "192.168.1.42", port: 7000, .ownNetwork)], on: "home")
            Check.expectTrue(second.arrivals.isEmpty)
            second.notifies = false
            second.saw([seen(chrome, "192.168.1.42", port: 8000, .ownNetwork)], on: "home")
            Check.expectEqual(second.arrivals.count, 1)
            RunLoop.main.run(until: Date() + 0.2)
            Check.expectEqual(quiet.posted.count, 0)
            Check.expectFalse(watch(quiet).notifies, "kept")
        }

        Check.test("macOS refusing notifications is told apart") {
            notifier.refused = true
            first.refreshRefusal()
            Check.expectTrue(first.isRefused)
        }
    }
}
