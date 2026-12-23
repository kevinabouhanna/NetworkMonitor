import Foundation
import NetworkMonitorCore
import ServerDirectory

/// The main window's three lists open, close and filter alike (#593, revised
/// option B): a click on a row opens or closes it, its Filter button alone
/// filters, filtering opens and closes nothing, Escape lets go, and what
/// search opens it closes again.
func runListBehaviourTests() {
    let reference = Date(timeIntervalSince1970: 1_792_573_800)

    Check.suite("Lists — what opens by itself (#593)") {
        Check.test("closes what it opened, and leaves what the person opened or closed") {
            var open: Set<String> = ["mine"]
            var opened = OpenedByItself()
            opened.open("mine", in: &open)
            opened.open("chosen", in: &open)
            opened.open("other", in: &open)
            Check.expectEqual(open, ["mine", "chosen", "other"])
            opened.handOver("other")          // closed and opened again by hand
            opened.close(in: &open)
            Check.expectEqual(open, ["mine", "other"], "only what it opened itself closes")
        }

        // The list is read again every 30 s: a row the person closed must
        // stay closed.
        Check.test("opens a row once, until it's closed again") {
            var open: Set<String> = []
            var opened = OpenedByItself()
            opened.openOnce("Teams", in: &open)
            opened.handOver("Teams")
            open.remove("Teams")
            opened.openOnce("Teams", in: &open)
            Check.expectEqual(open, [], "opened again after the person closed it")
            opened.close(in: &open)
            opened.openOnce("Teams", in: &open)
            Check.expectEqual(open, ["Teams"], "a new search opens it again")
        }

        Check.test("search opens a row found by what's inside it, not by its own name") {
            Check.expectTrue(OpenedByItself.matchesInside("Terminal", parts: ["git", "curl"], query: "gi"))
            Check.expectFalse(OpenedByItself.matchesInside("Terminal", parts: ["git"], query: "term"),
                              "its own name matches: nothing to show inside")
            Check.expectFalse(OpenedByItself.matchesInside("Terminal", parts: ["git"], query: "  "))
            let site = AdsItem(id: "doubleclick.net", title: "doubleclick.net", detail: "securepubads.g.doubleclick.net",
                               count: 9, lists: ["ads"],
                               children: [AdsItem(id: "/Applications/Safari.app", title: "Safari", detail: nil,
                                                  count: 9, lists: ["ads"])])
            Check.expectTrue(AdsViewModel.matchesInside(site, "safari"))
            Check.expectFalse(AdsViewModel.matchesInside(site, "securepubads"), "a name under the site is its own")
        }

        Check.test("a row chosen inside another keeps only it") {
            let app = AdsItem(id: "chrome", title: "Google Chrome", detail: nil, count: 30, lists: ["ads"], children: [
                AdsItem(id: "doubleclick.net", title: "doubleclick.net", detail: nil, count: 20, lists: ["ads"]),
                AdsItem(id: "bing.com", title: "bing.com", detail: nil, count: 10, lists: ["ads"]),
            ])
            let kept = app.keeping("bing.com")
            Check.expectEqual(kept.children.map(\.id), ["bing.com"])
            Check.expectEqual(kept.count, 30, "the row's own count stays")
        }
    }

    func owner(_ company: String) -> NetworkOwner {
        NetworkOwner(asn: 64_512, registeredName: "\(company) Inc.", company: Company(name: company, isHost: false))
    }
    func connection(_ app: String, _ address: String, _ bytes: Int64, country: String, owner: NetworkOwner) -> Connection {
        Connection(usage: ServerUsage(appKey: app, address: address, bytesIn: bytes, bytesOut: 0,
                                      firstSeen: reference, appName: app, parentName: nil),
                   country: country, owner: owner)
    }
    let sample = [
        connection("Teams", "52.112.0.1", 500, country: "NL", owner: owner("Microsoft")),
        connection("Teams", "52.113.0.1", 300, country: "IE", owner: owner("Microsoft")),
        connection("Chrome", "142.250.0.1", 450, country: "US", owner: owner("Google")),
        connection("Safari", "142.250.0.2", 100, country: "US", owner: owner("Google")),
    ]

    Check.suite("Lists — Connections (#593)") {
        let defaults = Check.defaults("connections-lists")
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("lists-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"))
        let metering = MeteringController(store: store,
                                          journal: SuppressionJournal(url: dir.appendingPathComponent("journal.json")),
                                          suppressors: [], defaults: defaults)
        let monitor = MonitorViewModel(store: store, metering: metering)
        // A list of its own for each test, read from the sample rather than a
        // record, with nothing chosen or open.
        var model = ConnectionsViewModel(monitor: monitor, defaults: defaults)
        func reset() {
            model = ConnectionsViewModel(monitor: monitor, defaults: defaults)
            model.showConnections(sample)
        }

        Check.test("Filter on a company shows only it, marked and still closed; again lets it go") {
            reset()
            guard let microsoft = model.groups.first(where: { $0.item.title == "Microsoft" })?.item else {
                return Check.expectTrue(false, "no Microsoft in \(model.groups.map(\.item.title))")
            }
            model.toggleFilter(microsoft)
            Check.expectEqual(model.groups.map(\.item.title), ["Microsoft"])
            Check.expectTrue(model.isChosen(microsoft))
            Check.expectFalse(model.expanded.contains(microsoft.id), "filtering opened it")
            Check.expectTrue(model.canGoBack)
            model.toggleFilter(microsoft)
            Check.expectEqual(model.groups.count, 2)
            Check.expectFalse(model.canGoBack)
        }

        Check.test("filtering leaves an open company open, on and off") {
            reset()
            guard let google = model.groups.first(where: { $0.item.title == "Google" })?.item else {
                return Check.expectTrue(false, "no Google")
            }
            model.setExpanded(google.id, true)
            model.toggleFilter(google)
            Check.expectTrue(model.expanded.contains(google.id), "filtering closed it")
            model.toggleFilter(google)
            Check.expectTrue(model.expanded.contains(google.id), "letting go closed it")
        }

        Check.test("a row inside chosen twice lets go of it and keeps the company") {
            reset()
            guard let group = model.groups.first(where: { $0.item.title == "Microsoft" }),
                  let ireland = group.sections.first(where: { $0.dimension == .country })?.items
                      .first(where: { $0.key == "IE" }) else {
                return Check.expectTrue(false, "no Ireland under Microsoft")
            }
            model.toggleFilter(group.item)
            model.narrow(to: ireland)
            Check.expectEqual(model.chips.map(\.title), ["Microsoft", ireland.title])
            Check.expectTrue(model.isChosen(ireland))
            model.narrow(to: ireland)
            Check.expectEqual(model.chips.map(\.title), ["Microsoft"])
        }

        Check.test("Escape lets go of the narrowest chip first") {
            reset()
            guard let group = model.groups.first(where: { $0.item.title == "Microsoft" }),
                  let teams = group.sections.first(where: { $0.dimension == .app })?.items.first else {
                return Check.expectTrue(false, "no Teams under Microsoft")
            }
            model.toggleFilter(group.item)
            model.narrow(to: teams)
            model.goBack()
            Check.expectEqual(model.chips.map(\.title), ["Microsoft"])
            model.goBack()
            Check.expectEqual(model.chips.count, 0)
            Check.expectFalse(model.canGoBack, "Escape would be taken from search with nothing to let go")
        }

        Check.test("a company filtered to, alone in the list, doesn't open as the list is read again") {
            reset()
            guard let google = model.groups.first(where: { $0.item.title == "Google" })?.item else {
                return Check.expectTrue(false, "no Google")
            }
            model.toggleFilter(google)
            model.showConnections(sample)      // read again, as every 30 s
            Check.expectFalse(model.expanded.contains(google.id), "it opened by itself")
        }

        // What Group by Apps and Countries were for (#978): Google's row in
        // the United States shows all of it, not only Google's.
        Check.test("an app or a country inside a company filters to all of it, not only there") {
            reset()
            model.showConnections(sample + [
                connection("Teams", "17.0.0.1", 60, country: "US", owner: owner("Apple"))])
            guard let google = model.groups.first(where: { $0.item.title == "Google" }),
                  let states = google.sections.first(where: { $0.dimension == .country })?.items.first,
                  let teams = model.groups.first(where: { $0.item.title == "Microsoft" })?
                      .sections.first(where: { $0.dimension == .app })?.items.first else {
                return Check.expectTrue(false, "no United States or Teams")
            }
            model.narrow(to: states)
            Check.expectEqual(model.groups.map(\.item.title), ["Google", "Apple"])
            model.narrow(to: states)
            model.narrow(to: teams)
            Check.expectEqual(model.groups.map(\.item.title), ["Microsoft", "Apple"])
        }

        Check.test("a country chosen under the map, and your own network, narrow the list (#979)") {
            reset()
            let phone = IncomingUsage(appKey: "Chrome", appName: "Chrome", address: "192.168.1.42", port: 7000,
                                      place: .ownNetwork, bytesIn: 40, bytesOut: 2)
            model.showConnections(sample + [Connection(phone, directory: nil)])
            guard let states = model.countryItem("US"), let home = model.countryItem(ConnectionsReport.ownNetworkKey) else {
                return Check.expectTrue(false, "no United States or own network to choose")
            }
            model.narrow(to: states)
            Check.expectEqual(model.groups.map(\.item.title), ["Google"])
            model.narrow(to: states)
            model.narrow(to: home)
            Check.expectEqual(model.groups.map(\.item.title), ["192.168.1.42"])
            Check.expectEqual(model.summary.total, 42, "the total says 0 over a row with data")
            Check.expectNil(model.countryItem("FR"))
        }

        Check.test("Show everything lets go of the search and every item at once (#798)") {
            reset()
            guard let group = model.groups.first(where: { $0.item.title == "Microsoft" }),
                  let teams = group.sections.first(where: { $0.dimension == .app })?.items.first else {
                return Check.expectTrue(false, "no Teams under Microsoft")
            }
            model.toggleFilter(group.item)
            model.narrow(to: teams)
            model.search = "Tea"
            Check.expectTrue(model.isNarrowed)
            model.showEverything()
            Check.expectEqual(model.chips.count, 0)
            Check.expectEqual(model.search, "")
            Check.expectFalse(model.isNarrowed)
            Check.expectEqual(model.groups.count, 2, "the list isn't whole again")
        }

        Check.test("a click on the chart before its bars load picks nothing (#833)") {
            reset()
            if model.bins.isEmpty {
                model.pick(0...0)
                Check.expectFalse(model.canGoBack, "an unseen span took Escape")
            } else {
                model.pick(model.bins.count...model.bins.count)
                Check.expectFalse(model.canGoBack, "a span past the bars took Escape")
            }
        }

        Check.test("Map or Chart is the map at first, and remembered after that (#798)") {
            defaults.removeObject(forKey: ConnectionsViewModel.paneKey)
            Check.expectEqual(ConnectionsViewModel(monitor: monitor, defaults: defaults).pane, .map)
            reset()
            model.pane = .chart
            Check.expectEqual(ConnectionsViewModel(monitor: monitor, defaults: defaults).pane, .chart,
                              "Chart wasn't remembered")
            model.pane = .map
            Check.expectEqual(ConnectionsViewModel(monitor: monitor, defaults: defaults).pane, .map)
        }

        // A company's row names its apps and countries, so only one found by a
        // server inside it has anything to open for (#978).
        Check.test("search opens a company found by a server inside it, and closes it once cleared") {
            reset()
            model.search = "teams"
            Check.expectEqual(model.groups.map(\.item.title), ["Microsoft"])
            Check.expectTrue(model.expanded.isEmpty, "opened for what its row already says")
            // Safari's path holds "applications", which the row doesn't say.
            model.showConnections([Connection(usage: ServerUsage(
                appKey: "/Applications/Safari.app", address: "17.0.0.1", bytesIn: 5, bytesOut: 0, firstSeen: reference,
                appName: "Safari", name: "applications.akamai.net"), country: "US", owner: owner("Akamai"))])
            model.search = "applications"
            Check.expectTrue(model.groups.first.map { model.expanded.contains($0.id) } ?? false, "closed, with nothing to say why")
            reset()
            model.search = "142.250.0.2"
            let open = Set(model.groups.filter { model.expanded.contains($0.id) }.map(\.item.title))
            Check.expectEqual(open, ["Google"])
            model.search = ""
            Check.expectTrue(model.expanded.isEmpty, "still open: \(model.expanded)")
        }
    }

    Check.suite("Lists — Usage History (#593)") {
        let defaults = Check.defaults("history-lists")
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("history-lists-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"))
        let metering = MeteringController(store: store,
                                          journal: SuppressionJournal(url: dir.appendingPathComponent("journal.json")),
                                          suppressors: [], defaults: defaults)
        let model = HistoryViewModel(monitor: MonitorViewModel(store: store, metering: metering), defaults: defaults)

        Check.test("Escape lets go of a visit, then a network, then an app") {
            model.toggleApp("/Applications/Safari.app")
            model.toggleNetwork("home")
            Check.expectTrue(model.canGoBack)
            model.goBack()
            Check.expectNil(model.filter.networkID, "the network wasn't let go of first")
            Check.expectEqual(model.filter.appKey, "/Applications/Safari.app")
            model.goBack()
            Check.expectNil(model.filter.appKey)
            Check.expectFalse(model.canGoBack)
        }

        Check.test("filtering to an app opens and closes nothing") {
            model.setExpanded("/System/Applications/Utilities/Terminal.app", true)
            model.toggleApp("/System/Applications/Utilities/Terminal.app")
            Check.expectTrue(model.expandedApps.contains("/System/Applications/Utilities/Terminal.app"),
                             "filtering closed it")
            model.toggleApp("/System/Applications/Utilities/Terminal.app")
            Check.expectTrue(model.expandedApps.contains("/System/Applications/Utilities/Terminal.app"),
                             "letting go closed it")
            model.toggleApp("/Applications/Safari.app")
            Check.expectFalse(model.expandedApps.contains("/Applications/Safari.app"), "filtering opened it")
            model.toggleApp("/Applications/Safari.app")
            model.setExpanded("/System/Applications/Utilities/Terminal.app", false)
        }

        Check.test("Show everything lets go of the search, the app, the network and the visit (#798)") {
            model.toggleApp("/Applications/Safari.app")
            model.toggleNetwork("home")
            model.search = "Saf"
            model.showEverything()
            Check.expectNil(model.filter.appKey)
            Check.expectNil(model.filter.networkID)
            Check.expectNil(model.filter.sessionID)
            Check.expectEqual(model.search, "")
            Check.expectFalse(model.canGoBack)
        }

        Check.test("System opens and closes, by hand") {
            model.setExpanded(HistoryViewModel.systemID, true)
            Check.expectTrue(model.systemExpanded)
            model.toggleExpanded(HistoryViewModel.systemID)
            Check.expectFalse(model.systemExpanded)
        }
    }

    Check.suite("Lists — Ads and Trackers (#593)") {
        let defaults = Check.defaults("ads-lists")
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ads-lists-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"))
        let metering = MeteringController(store: store,
                                          journal: SuppressionJournal(url: dir.appendingPathComponent("journal.json")),
                                          suppressors: [], defaults: defaults)
        let model = AdsViewModel(monitor: MonitorViewModel(store: store, metering: metering), defaults: defaults)

        Check.test("Filter keeps a row and lets it go, opening and closing nothing") {
            let open = AdsViewModel.Selection(grouping: model.grouping, parent: "doubleclick.net", title: "doubleclick.net")
            let closed = AdsViewModel.Selection(grouping: model.grouping, parent: "bing.com", title: "bing.com")
            model.setExpanded("doubleclick.net", true)
            model.select(open)
            Check.expectEqual(model.selection, open)
            Check.expectTrue(model.isExpanded("doubleclick.net"), "filtering closed it")
            Check.expectTrue(model.canGoBack)
            model.select(open)
            Check.expectNil(model.selection, "Filter again didn't let go")
            Check.expectTrue(model.isExpanded("doubleclick.net"), "letting go closed it")
            model.select(closed)
            Check.expectFalse(model.isExpanded("bing.com"), "filtering opened it")
            model.goBack()
            Check.expectNil(model.selection, "Escape didn't let go")
        }

        Check.test("Show everything lets go of the search and the row (#798)") {
            model.select(AdsViewModel.Selection(grouping: model.grouping, parent: "bing.com", title: "bing.com"))
            model.logSearch = "bing"
            model.showEverything()
            Check.expectNil(model.selection)
            Check.expectEqual(model.logSearch, "")
            Check.expectFalse(model.canGoBack)
        }
    }
}
