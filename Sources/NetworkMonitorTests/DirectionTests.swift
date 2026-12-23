import Foundation
import NetworkMonitorCore
import ServerDirectory

/// Download, upload or both, one choice for Usage History and Connections (#955).
func runDirectionTests() {
    let english = Locale(identifier: "en_US")
    let reference = Date(timeIntervalSince1970: 1_800_000_000)

    func connection(_ app: String, _ address: String, down: Int64, up: Int64, _ country: String,
                    _ company: String) -> Connection {
        Connection(usage: ServerUsage(appKey: app, address: address, bytesIn: down, bytesOut: up,
                                      firstSeen: reference, appName: app),
                   country: country,
                   owner: NetworkOwner(asn: 64_512, registeredName: company, company: Company(name: company, isHost: false)))
    }
    let sample = [
        connection("Chrome", "142.250.0.1", down: 900, up: 10, "US", "Google"),
        connection("Teams", "52.112.0.1", down: 100, up: 500, "NL", "Microsoft"),
        connection("Podcasts", "17.0.0.1", down: 300, up: 0, "IE", "Apple"),
    ]

    Check.suite("Download or upload (#955)") {

        Check.test("a figure says which way it is, and the parts add up") {
            Check.expectEqual(DataDirection.both.of(in: 7, out: 3), 10)
            Check.expectEqual(DataDirection.down.of(in: 7, out: 3), 7)
            Check.expectEqual(DataDirection.up.of(total: 10, up: 3), 3)
            Check.expectEqual(DataDirection.down.of(total: 10, up: 3), 7)
            Check.expectEqual(DataDirection.up.format(1_048_576), "↑ " + ByteFormat.bytes(1_048_576))
            Check.expectEqual(DataDirection.both.format(1_048_576), ByteFormat.bytes(1_048_576))
        }

        Check.test("Connections' list is ordered by the direction, without what moved nothing that way") {
            func titles(_ direction: DataDirection) -> [String] {
                ConnectionsReport.groups(sample, direction: direction, locale: english).map(\.item.title)
            }
            Check.expectEqual(titles(.both), ["Google", "Microsoft", "Apple"])
            Check.expectEqual(titles(.down), ["Google", "Apple", "Microsoft"])
            Check.expectEqual(titles(.up), ["Microsoft", "Google"])
        }

        Check.test("the heading keeps every figure and counts only what moved that way") {
            let summary = ConnectionsReport.summary(sample, direction: .up, locale: english)
            Check.expectEqual(summary.bytesIn, 1_300)
            Check.expectEqual(summary.bytesOut, 510)
            Check.expectEqual(summary.companies, 2)
            Check.expectEqual(summary.apps, 2)
            Check.expectEqual(summary.servers, 2)
        }

        Check.test("the map follows the direction, and its card agrees") {
            let up = ConnectionsReport.geography(sample, direction: .up, locale: english)
            Check.expectEqual(up.places.mapValues(\.bytesOut), ["US": 10, "NL": 500])
            Check.expectEqual(up.ranked(.up).map(\.code), ["NL", "US"])
            let down = ConnectionsReport.geography(sample, direction: .down, locale: english)
            Check.expectEqual(down.places.mapValues(\.bytesIn), ["US": 900, "NL": 100, "IE": 300])
            Check.expectEqual(ConnectionsReport.companies(inCountry: "NL", sample, direction: .up, locale: english)
                .map(\.bytes), [500])
            Check.expectEqual(ConnectionsReport.companies(inCountry: "IE", sample, direction: .up, locale: english).count, 0)
        }

        let folder = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("direction-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let history = UsageHistory(databaseURL: folder.appendingPathComponent("history.sqlite"), calendar: calendar)
        let network = NetworkFingerprint(id: "A", kind: .wifi, gatewayMAC: "A", defaultLabel: "Net A",
                                         isExpensive: false, isConstrained: false)
        let now = Date()
        func app(_ name: String) -> AppIdentity {
            AppIdentity(key: "/Applications/\(name).app", displayName: name,
                        bundlePath: "/Applications/\(name).app", isSystem: false)
        }
        history.join(network, label: "Net A", switched: false, now: now)
        history.recordInterface(bytesIn: 1_000, bytesOut: 510, now: now)
        history.recordApps([(app("Chrome"), 900, 10), (app("Teams"), 100, 500)],
                           servers: [app("Chrome").key: ["142.250.0.1": ByteCounts(bytesIn: 900, bytesOut: 10)],
                                     app("Teams").key: ["52.112.0.1": ByteCounts(bytesIn: 100, bytesOut: 500)]],
                           now: now)

        Check.test("each hour keeps what came down apart from what went up") {
            let day = HistoryPeriod(scale: .day, containing: now, calendar: calendar)
            let hours = history.serverHours(from: day.start, to: day.end)
            Check.expectEqual(hours.map(\.bytesIn), [1_000])
            Check.expectEqual(hours.map(\.bytesOut), [510])
            let bins = ConnectionsViewModel.timeline(for: day, hours: hours, calendar: calendar)
            Check.expectEqual(bins.reduce(0) { $0 + $1.value(.up) }, 510)
            Check.expectEqual(bins.reduce(0) { $0 + $1.value(.down) }, 1_000)
        }

        let defaults = Check.defaults("direction")
        let store = UsageStore(storeURL: folder.appendingPathComponent("usage.json"), calendar: calendar, history: history)
        let metering = MeteringController(store: store,
                                          journal: SuppressionJournal(url: folder.appendingPathComponent("journal.json")),
                                          suppressors: [], defaults: defaults)
        let monitor = MonitorViewModel(store: store, metering: metering)
        let connections = ConnectionsViewModel(monitor: monitor, defaults: defaults)
        let usage = HistoryViewModel(monitor: monitor, calendar: calendar, defaults: defaults)

        func waitUntil(_ condition: () -> Bool) {
            let deadline = Date() + 5
            while !condition() && Date() < deadline { RunLoop.main.run(until: Date() + 0.01) }
            Check.expectTrue(condition(), "the window did not refresh")
        }

        Check.test("one choice for both windows, and both reports follow it") {
            usage.windowDidOpen()
            defer { usage.windowDidClose() }
            connections.windowDidOpen()
            defer { connections.windowDidClose() }
            connections.measure = .bytes
            waitUntil { usage.report.total > 0 && !connections.groups.isEmpty }
            Check.expectEqual(usage.shown(usage.report.apps).map(\.displayName), ["Chrome", "Teams"])

            usage.direction = .up
            Check.expectEqual(connections.direction, .up)
            Check.expectEqual(usage.shown(usage.report.apps).map(\.displayName), ["Teams", "Chrome"])
            Check.expectEqual(usage.bytes(of: .wifi), 510)
            // All the companies': GitHub's runner has no data to tell the two apart.
            Check.expectEqual(connections.groups.reduce(0) { $0 + $1.item.value(.up) }, 510)

            connections.direction = .down
            Check.expectEqual(usage.direction, .down)
            Check.expectEqual(usage.shown(usage.report.apps).map(\.displayName), ["Chrome", "Teams"])
        }

        Check.test("a click on the widget shows both directions, as it does") {
            usage.direction = .up
            usage.showFromWidget(day: Date(), app: nil)
            Check.expectEqual(usage.direction, .both)
        }

        Check.test("Escape and Show everything let go of it, and Blocked has none") {
            connections.measure = .bytes
            connections.direction = .up
            Check.expectTrue(connections.canGoBack)
            Check.expectTrue(connections.isNarrowed)
            connections.measure = .blocked
            Check.expectEqual(connections.direction, .both, "times blocked have no direction")
            connections.measure = .bytes
            Check.expectEqual(connections.direction, .up)
            connections.goBack()
            Check.expectEqual(connections.direction, .both)
            Check.expectFalse(connections.canGoBack)

            usage.direction = .down
            Check.expectTrue(usage.canGoBack)
            usage.goBack()
            Check.expectEqual(usage.direction, .both)
            usage.direction = .up
            usage.showEverything()
            Check.expectEqual(usage.direction, .both)
        }
    }
}
