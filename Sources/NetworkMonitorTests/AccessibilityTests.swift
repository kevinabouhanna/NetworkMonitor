import AppKit
import BrowserBridge
import DataTodayWidget
import FirewallPolicy
import SwiftUI
import NetworkMonitorCore

/// Every window VoiceOver can reach, read through the Accessibility API and
/// checked for the problems a program can find (#346). Built here with empty
/// data; `make site-audit` checks the installed app with real rows in its lists.
func runAccessibilityTests() {
    // Every SF Symbol the app's code names, so a control named after one is
    // caught on any macOS (see `AccessibilityAudit.audit`).
    let sources = Check.repositoryRoot().appendingPathComponent("Sources/NetworkMonitorCore")
    var symbols: Set<String> = ["gearshape.fill"]   // FaultyView's
    let pattern = try! NSRegularExpression(pattern: #"(?:systemName|systemSymbolName): "([a-z0-9.]+)""#)
    for file in (try? FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)) ?? [] {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
        for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            symbols.insert((text as NSString).substring(with: m.range(at: 1)))
        }
    }

    Check.windowSuite("Accessibility") {
        // What the audits lean on, read from the checkout, or in the VM from
        // the copy of it (#675): without them they'd pass, checking less.
        Check.test("the app's symbols and every language's table are there to check against") {
            Check.expectTrue(symbols.count > 20, "only \(symbols.count) symbols, from \(sources.path)")
            Check.expectTrue(Localization.shared.available.count > 1,
                             "only \(Localization.shared.available) to show the windows in")
        }

        OutOfSight.startApp()

        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("a11y-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = Check.defaults("a11y")
        let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"))
        let metering = MeteringController(store: store,
                                          journal: SuppressionJournal(url: dir.appendingPathComponent("journal.json")),
                                          suppressors: [], defaults: defaults)
        let model = MonitorViewModel(store: store, metering: metering, features: FeatureSwitches(defaults: defaults))
        let connections = ConnectionsViewModel(monitor: model, defaults: defaults)
        /// A phone's hotspot with 5.7 GB of 10 used, for the data limit (#1012).
        let phone = ConnectionStatus.make(
            network: NetworkFingerprint(id: "gw:phone", kind: .hotspot, gatewayMAC: "phone", defaultLabel: "Hotspot",
                                        isExpensive: true, isConstrained: false),
            verdict: .expensive, name: "My phone")
        let usage = DataLimitUsage(limit: DataLimit(gigabytes: 10), used: 6_120_328_397,
                                   period: DateInterval(start: Date(), duration: 86_400))

        /// Shows the window out of sight, lets SwiftUI lay it out, and audits it.
        func check(_ window: NSWindow, _ name: String) {
            Check.test("\(name) names everything VoiceOver reads") {
                window.placeOutOfSight()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                guard let problems = AccessibilityAudit.auditOwnWindow(titled: window.title, symbols: symbols) else {
                    Check.expectTrue(false, "couldn't read the \(window.title) window's accessibility tree")
                    return
                }
                for problem in problems { Check.expectTrue(false, problem.description) }
                window.orderOut(nil)
            }
        }

        // The check itself: a window with each problem in it must fail, or a
        // pass below means nothing.
        Check.test("the check finds an unnamed switch, a symbol's name and a bare image") {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Faulty"
            window.contentView = NSHostingView(rootView: FaultyView())
            window.placeOutOfSight()
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let rules = AccessibilityAudit.auditOwnWindow(titled: "Faulty", symbols: symbols)?.map(\.rule) ?? []
            Check.expectTrue(rules.contains { $0.hasPrefix("has no name") }, "missed the unnamed switch: \(rules)")
            Check.expectTrue(rules.contains { $0.hasPrefix("is named only by its symbol") }, "missed the symbol's name: \(rules); saw \(AccessibilityAudit.outlineOwnWindow(titled: "Faulty"))")
            Check.expectTrue(rules.contains { $0.hasPrefix("is an image") }, "missed the bare image: \(rules)")
            window.orderOut(nil)
        }

        // Every window in every language the app has (#433): a name that fits
        // in English can still go missing from a translation.
        for code in Localization.shared.available {
            Localization.shared.showForThisRun(code)
            let language = code == Localization.source ? "" : " (\(code))"
            // The main window as people see it (#436, #527): one window, the
            // sidebar, the section's toolbar and the section together, each
            // section and each section's settings shown in turn. Read on the
            // main thread (#500), its split view reads through.
            let historyModel = HistoryViewModel(monitor: model, defaults: defaults)
            let adsModel = AdsViewModel(monitor: model, defaults: defaults)
            let main = MainWindowController(model: model, history: historyModel,
                                            connections: connections, ads: adsModel)
            let window = main.window
            window.placeOutOfSight()
            main.windowDidShow()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            /// Audits the main window as it is now, under the title it has now.
            func checkMain(_ name: String) {
                Check.test("The main window › \(name)\(language) names everything VoiceOver reads") {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    guard let problems = AccessibilityAudit.auditOwnWindow(titled: window.title, symbols: symbols) else {
                        Check.expectTrue(false, "couldn't read the main window's accessibility tree, titled \(window.title)")
                        return
                    }
                    for problem in problems { Check.expectTrue(false, problem.description) }
                    // Nothing left in English (#621): a name that has a
                    // translation is read in it. AppKit's own buttons (the
                    // sidebar's, the search's glass) kept the language the
                    // app was launched in, as this test process always does.
                    guard code != Localization.source else { return }
                    for name in AccessibilityAudit.namesOwnWindow(titled: window.title) where L(name) != name {
                        Check.expectTrue(false, "reads “\(name)” in English, not “\(L(name))”")
                    }
                }
            }
            func namesNow() -> [String] { AccessibilityAudit.namesOwnWindow(titled: window.title) }
            func outlineNow() -> [String] { AccessibilityAudit.outlineOwnWindow(titled: window.title) }
            /// Waited for, not timed: a slow Mac takes a while to fade one
            /// page into the next, and both are read until it has.
            func settle(until done: () -> Bool) {
                let end = Date().addingTimeInterval(8)
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
            }

            main.show(.connections)
            checkMain("Connections")
            // Rules, beside Traffic and Blocked (#592), with a rule of each
            // kind, and Ads and Trackers' own (checked with its tabs below).
            let made: [FirewallRule] = [
                FirewallRule(subject: .company, key: "Meta", title: "Meta", action: .block),
                FirewallRule(subject: .site, key: "example.com", title: "example.com", action: .allow,
                             network: "router-office", networkTitle: "Office"),
            ]
            let madeAds = [AdRule(kind: .alwaysBlock, site: "tracker.example"),
                           AdRule(kind: .neverBlock, site: nil, appKey: "/Applications/Bank.app", appTitle: "Bank")]
            for rule in made { model.firewall.add(rule) }
            model.firewall.add(madeAds)
            // What Block Ad Manually hid in the browser (#298).
            model.firewall.add(HideRule(site: "news.example", selector: "div.promo-unit", blockHost: "cdn.example"))
            connections.showsRules = true
            checkMain("Connections › Rules")
            connections.showsRules = false
            // What makes the checks above mean something: one read reaches the
            // sidebar, the section's toolbar and the section's own controls,
            // through the split view the parts were once checked apart for.
            Check.test("The main window reads as one: sidebar, toolbar and section\(language)") {
                let wanted = MainSection.allCases.map(\.title) + [L("View"), L("Period"), L("Show")]
                settle { Set(wanted).isSubset(of: namesNow()) }
                let names = namesNow()
                for name in wanted {
                    Check.expectTrue(names.contains(name), "the main window has no \(name) in \(names)")
                }
            }
            // List is only the list; Both and Map have Map | Chart (#798), and
            // Chart is the period's chart in the map's place.
            let chartName = L("Chart of the period, bar by bar. Click a bar, or drag across bars, to show only that time.")
            let savedLayout = connections.layout
            connections.layout = .list
            Check.test("Connections › List shows no chart and no Map | Chart\(language)") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                Check.expectFalse(names.contains(L("Map or chart")), "List has the Map or chart switch")
                Check.expectFalse(names.contains(chartName), "List has a chart")
            }
            for layout in [ConnectionsViewModel.Layout.both, .map] {
                connections.layout = layout
                connections.pane = .chart
                checkMain("Connections › \(layout.label) › Chart")
                Check.test("Connections › \(layout.label) has Map | Chart, and Chart in the map's place\(language)") {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    let names = namesNow()
                    Check.expectTrue(names.contains(L("Map or chart")), "no Map or chart switch in \(names)")
                    Check.expectTrue(names.contains(chartName), "no chart in \(names)")
                }
                connections.pane = .map
            }
            connections.layout = savedLayout
            // What the list is narrowed to, in words (#798): each part's ✕
            // says what it removes, and Show everything is named.
            connections.search = "zz"
            checkMain("Connections, narrowed")
            Check.test("Connections' Showing only line names its ✕ and Show everything\(language)") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                for name in [L("Remove %@", L("“%@”", "zz")), L("Show everything")] {
                    Check.expectTrue(names.contains(name), "no \(name) in \(names)")
                }
            }
            connections.search = ""
            // AppKit's own buttons, named by the app (#621): read in the
            // language shown.
            Check.test("The sidebar's button and the search's glass read in the language shown\(language)") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                for name in [L("Sidebar"), L("Search")] {
                    Check.expectTrue(names.contains(name), "the main window has no \(name) in \(names)")
                }
            }
            // Each of the View's layouts (#524), and Ads and Trackers' Sites and Apps.
            main.show(.history)
            for layout in ChartLayout.allCases {
                historyModel.layout = layout
                checkMain("Usage History › \(layout.label)")
            }
            main.show(.ads)
            for tab in AdsViewModel.Tab.allCases {
                main.ads.select(tab)
                checkMain("Ads and Trackers › \(tab.label)")
            }
            main.ads.select(.overview)
            for rule in made { model.firewall.remove(rule) }
            for rule in madeAds { model.firewall.remove(rule) }
            for layout in ChartLayout.allCases {
                adsModel.layout = layout
                for grouping in PopoverAdsGrouping.allCases where layout.showsList || grouping == .sites {
                    adsModel.grouping = grouping
                    checkMain("Ads and Trackers › \(layout.label) › \(grouping.label)")
                }
            }
            adsModel.grouping = .sites
            // A row chosen (#536): its chip's ✕ says what it does. The rows
            // themselves, open and chosen, are checked with real data by
            // `make design-shots ONLY=ads-audit`.
            adsModel.layout = .both
            adsModel.select(.init(grouping: .sites, parent: "doubleclick.net", title: "doubleclick.net"))
            checkMain("Ads and Trackers › a row chosen")
            adsModel.clearSelection()
            // VoiceOver on the total (#402, checked for #525): VO-→ reads the
            // total, then its ⓘ, "Blocked by each list" with each list's
            // count, which VO-Space opens.
            Check.test("Ads and Trackers reads its total, then each list's share, which VO-Space opens\(language)") {
                // On, so there's a total rather than "Ad blocking is off".
                let lists = model.firewall.lists
                model.firewall.lists = [.ads]
                defer {
                    model.firewall.lists = lists
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                }
                main.ads.select(.overview)
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                let order = AccessibilityAudit.readingOrderOwnWindow(titled: window.title)
                let total = "AXStaticText: " + L("%@ blocked", adsModel.report.total.formatted())
                guard let at = order.firstIndex(of: total) else {
                    Check.expectTrue(false, "no \(total) in \(order)")
                    return
                }
                let next = order.indices.contains(at + 1) ? order[at + 1] : "nothing"
                Check.expectTrue(next.hasPrefix("AXButton: " + L("Blocked by each list")),
                                 "after the total VoiceOver reads \(next)")
                func popoverShown() -> Bool {
                    NSApp.windows.contains { String(describing: type(of: $0)).contains("Popover") && $0.isVisible }
                }
                let name = L("Blocked by each list")
                Check.expectTrue(AccessibilityAudit.pressOwnWindow(titled: window.title, named: name),
                                 "VO-Space can't press \(name)")
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                Check.expectTrue(popoverShown(), "VO-Space didn't open each list's share")
                // Its Learn more, a link VoiceOver names for what it's about (#230).
                let link = "AXLink: " + L("Learn more about %@", name)
                let shown = AccessibilityAudit.readingOrderOwnWindow(titled: window.title)
                Check.expectTrue(shown.contains(link), "no \(link) in the open ⓘ: \(shown.suffix(8))")
                _ = AccessibilityAudit.pressOwnWindow(titled: window.title, named: name)
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            }
            // A feature on whose permission is missing (#868): each notice's
            // words and its button named, in Ads and Trackers and in
            // Connections, for each state that has a button.
            #if DEBUG
            do {
                let lists = model.firewall.lists
                let rule = FirewallRule(subject: .site, key: "notice.example", title: "notice.example", action: .block)
                model.firewall.lists = [.ads]
                model.firewall.add(rule)
                for state: FilterController.State in [.off, .waitingForApproval, .needsApplicationsFolder, .refused] {
                    model.filter.showForPictures(state)
                    for section in [MainSection.ads, .connections] {
                        main.show(section)
                        if section == .ads { main.ads.select(.overview) }
                        checkMain("\(section.title) with its permission notice, \(state)")
                        let feature: PermissionNotice.FilterFeature = section == .ads ? .adBlocking : .rules
                        guard let notice = PermissionNotice.filter(state, for: feature) else { continue }
                        Check.test("\(section.title)'s notice reads its words and names its button, \(state)\(language) (#868)") {
                            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                            let order = AccessibilityAudit.readingOrderOwnWindow(titled: window.title)
                            Check.expectTrue(order.contains { $0.contains(notice.title) && $0.contains(notice.detail) },
                                             "no “\(notice.title)” with its detail in \(order.prefix(30))")
                            if let button = notice.button {
                                Check.expectTrue(order.contains("AXButton: " + button), "no \(button) in \(order.prefix(30))")
                            }
                            if notice.cancels {
                                Check.expectTrue(order.contains("AXButton: " + L("Cancel")), "no Cancel in \(order.prefix(30))")
                            }
                        }
                    }
                }
                // On but silent (#1096), or every connection refused (#1106):
                // the same notice, in both. Said with no rules too.
                model.firewall.remove(rule)
                for (silent, notice) in [(true, PermissionNotice.silentFilter), (false, PermissionNotice.refusedConnections)] {
                    model.filter.showForPictures(.on, silent: silent, refused: !silent)
                    for section in [MainSection.ads, .connections] {
                        main.show(section)
                        if section == .ads { main.ads.select(.overview) }
                        checkMain("\(section.title) with “\(notice.title)”")
                        Check.test("\(section.title) says “\(notice.title)”\(language) (#1096, #1106)") {
                            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                            let order = AccessibilityAudit.readingOrderOwnWindow(titled: window.title)
                            Check.expectTrue(order.contains { $0.contains(notice.title) && $0.contains(notice.detail) },
                                             "no “\(notice.title)” with its detail in \(order.prefix(30))")
                            Check.expectTrue(order.contains("AXButton: " + L("Open System Settings")), "no button in \(order.prefix(30))")
                        }
                    }
                }
                model.filter.showForPictures(.unavailable)
                model.firewall.lists = lists
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            }
            #endif
            // The same View as Connections' (#524): named View, each segment
            // by its layout, in the language shown.
            Check.test("Usage History's and Ads and Trackers' View reads as Connections'\(language)") {
                for section in [MainSection.history, .ads] {
                    main.show(section)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    let names = namesNow()
                    for name in [L("View")] + ChartLayout.allCases.map(\.label) {
                        Check.expectTrue(names.contains(name), "\(section.title) has no \(name) in \(names)")
                    }
                }
            }
            // Both is the list and the chart side by side, as in Connections
            // (#534): the list's Show and the chart are both there to read.
            historyModel.layout = .both
            Check.test("Usage History's Both has the list and the chart\(language)") {
                main.show(.history)
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                let chart = [L("Usage by hour"), L("Usage by day"), L("Usage by month")]
                Check.expectTrue(names.contains(L("Show")) && names.contains { chart.contains($0) },
                                 "Both doesn't have the list's Show and the chart: \(names)")
            }
            main.show(.live)
            checkMain("Live")
            // Live across the whole width, and the speed test where it is
            // however many apps come and go (#825): in its own column at full
            // screen, under a list of fixed height at the narrowest.
            if code == Localization.source, SpeedTestRunner.isAvailable {
                Check.test("Live fills the window and its speed test stays put as apps come and go") {
                    let size = window.contentRect(forFrameRect: window.frame).size
                    defer { window.setContentSize(size) }
                    func testNow() -> CGRect? {
                        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                        return AccessibilityAudit.framesOwnWindow(titled: window.title)
                            .first { $0.name == L("Test Now") }?.frame
                    }
                    func apps(_ count: Int) {
                        let entries = (0..<count).map { (id: "app\($0)", name: "App \($0)", bundlePath: String?.none,
                                                          bytesIn: Int64(1_000 * ($0 + 1)), bytesOut: Int64(100)) }
                        let now = Date()
                        model.live.recordApps(entries.map { ($0.id, $0.name, $0.bundlePath, 0, 0) }, at: now - 1)
                        model.live.recordApps(entries, at: now)
                    }
                    for (width, columns) in [(CGFloat(1400), true), (window.contentMinSize.width, false)] {
                        window.setContentSize(NSSize(width: width, height: 880))
                        apps(2)
                        guard let few = testNow() else {
                            Check.expectTrue(false, "no Test Now at \(width) points wide")
                            continue
                        }
                        apps(20)
                        let many = testNow() ?? .zero
                        Check.expectEqual(Double(many.minY), Double(few.minY), accuracy: 0.5)
                        Check.expectEqual(Double(many.minX), Double(few.minX), accuracy: 0.5)
                        if columns {
                            // In the column at the right, not under a list
                            // capped at 900 points.
                            let column = window.frame.maxX - 20 - LivePageMetrics.testColumnWidth
                            Check.expectTrue(few.minX > column - 10,
                                             "Test Now starts at \(few.minX), the column at \(column)")
                        }
                    }
                    model.live.recordApps([], at: Date() + 120)
                }
            }
            main.show(.network)
            checkMain("Network")
            // The helper's own section, with Hotspot mode off (#848), in each
            // of its states: Allow Helper…, Open System Settings, On.
            let helperButtons: [(HelperInstaller.State, String?)] = [
                (.missing, L("Allow Helper…")), (.waitingForApproval, L("Open System Settings")), (.current, nil),
            ]
            for (state, button) in helperButtons {
                metering.previewHelper(state)
                checkMain("Network, with the helper \(state)")
                if let button {
                    Check.test("Network's helper section names \(button)\(language) (#848)") {
                        Check.expectTrue(namesNow().contains(button), "no \(button) in \(namesNow())")
                    }
                }
            }
            metering.previewHelper(nil)
            // On a phone, with a data limit (#1012): the switch, the amount
            // and the day named, and what's left read.
            #if DEBUG
            model.showConnectionForPictures(phone)
            model.limits.preview(usage)
            checkMain("Network, with a data limit")
            Check.test("Network's data limit reads its switches, fields and what's left\(language) (#1012)") {
                let names = namesNow()
                for name in [L("Save data on this network"), L("Set a limit"), L("Limit in gigabytes a month"),
                             L("Starts again on day")] {
                    Check.expectTrue(names.contains(name), "no \(name) in \(names)")
                }
                Check.expectTrue(names.contains { $0.contains(usage.left) }, "no \(usage.left) in \(names)")
            }
            model.limits.preview(nil)
            model.refreshHeader()
            #endif
            main.show(.settings)
            // Appearance (#936): the picture, and the panel of each part of it.
            let parts: [(String, AppearancePick)] = MenuBarPart.allCases.map { ($0.title, .part($0)) }
            let picks: [(String, AppearancePick)] = parts
                + PopoverSection.allCases.map { ("popover › \($0.title)", .popover($0)) }
                + [("Dock", .dock)]
            for (name, pick) in picks {
                main.appearance.choose(pick, in: model)
                checkMain("Settings › Appearance › \(name)")
            }
            // The picture's controls change the settings themselves (#936).
            if code == Localization.source { Check.test("Appearance's preview adds a part, and Show on Top and Move Left place the popover's views (#994)") {
                let setting = AppPlacementSetting.shared
                let before = (setting.placement, setting.parts)
                defer {
                    setting.placement = before.0
                    setting.parts = before.1
                    model.popoverLayout.restore()
                    model.popoverLayout.restoreArrangement()
                    main.appearance.pick = .part(.live)
                }
                func press(_ name: String) {
                    Check.expectTrue(AccessibilityAudit.pressOwnWindow(titled: window.title, named: name), "no \(name)")
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                }
                setting.placement = .menuBar
                setting.parts = [.live]
                main.appearance.pick = .part(.live)
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                press(L("Add %@ to the menu bar", MenuBarPart.data.title))
                Check.expectTrue(setting.parts.contains(.data), "the dotted + didn't add Data used")
                Check.expectEqual(main.appearance.pick, .part(.data), "Data used's options aren't shown")
                // The picture's popover is the app's own: a view chosen in it
                // chooses its panel, and one chosen for its panel shows (#946).
                // A slow Mac takes a while to draw it: waited for, not timed.
                func settle(until done: () -> Bool) {
                    let end = Date().addingTimeInterval(3)
                    while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
                }
                model.popoverSection = .companies
                settle { main.appearance.pick == .popover(.companies) }
                model.popoverSection = .today
                settle { main.appearance.pick == .popover(.today) }
                Check.expectEqual(main.appearance.pick, .popover(.today), "the popover's Data didn't choose its panel")
                // Placed without dragging (#994): Data on top, then
                // Connections one place left among the buttons.
                settle { AccessibilityAudit.namesOwnWindow(titled: window.title).contains(L("Show on Top")) }
                press(L("Show on Top"))
                Check.expectEqual(model.popoverLayout.top, .today, "Show on Top didn't put Data on top")
                model.popoverSection = .companies
                settle { main.appearance.pick == .popover(.companies) }
                settle { AccessibilityAudit.namesOwnWindow(titled: window.title).contains(L("Move Left")) }
                press(L("Move Left"))
                Check.expectEqual(model.popoverLayout.order, [.companies, .live, .blocked, .connection],
                                  "Move Left didn't move Connections")
                model.popoverLayout.restoreArrangement()
                model.popoverSection = .today
                settle { main.appearance.pick == .popover(.today) }
                // Hidden, it's a dotted + under the popover, which brings it back.
                model.popoverLayout.setShown(.today, false)
                let add = L("Add %@ to the popover", PopoverSection.today.title)
                settle { AccessibilityAudit.namesOwnWindow(titled: window.title).contains(add) }
                Check.expectEqual(main.appearance.pick, .popover(.today), "hiding Data left its panel")
                press(add)
                settle { model.popoverLayout.isShown(.today) }
                Check.expectTrue(model.popoverLayout.isShown(.today), "the dotted + didn't show Data again")
                press(L("Dock icon"))
                Check.expectEqual(main.appearance.pick, .dock, "the Dock isn't chosen")
                // Every part by name, above the picture (#974): each a
                // button that chooses it.
                for (group, title, pick) in [(L("Popover"), PopoverSection.companies.title, AppearancePick.popover(.companies)),
                                             (L("Menu bar"), MenuBarPart.ads.title, .part(.ads)),
                                             (L("Dock"), L("Dock icon"), .dock)] {
                    press(L("%@: %@", group, title))
                    Check.expectEqual(main.appearance.pick, pick, "\(group): \(title) didn't choose it")
                }
                // The tour (#974): Next through every stop, Back, then Done.
                let tour = main.appearance.tour
                press(L("Take the Tour"))
                Check.expectEqual(tour.stop, .names, "Take the Tour didn't start at the names")
                settle { AccessibilityAudit.namesOwnWindow(titled: window.title).contains(L("Skip Tour")) }
                Check.expectTrue(AccessibilityAudit.namesOwnWindow(titled: window.title).contains(L("Skip Tour")),
                                 "the tour's card isn't read")
                press(L("Next"))
                Check.expectEqual(tour.stop, .menuBar)
                press(L("Previous Step"))
                Check.expectEqual(tour.stop, .names)
                for _ in 1..<AppearanceTourStop.allCases.count { press(L("Next")) }
                Check.expectEqual(tour.stop, .again, "the last stop isn't Take the Tour")
                press(L("Done"))
                Check.expectFalse(tour.isOn, "Done didn't end the tour")
            } }
            // Real clicks, which land on whatever is on top (#1008): Kevin's
            // square wallpaper, drawn to fill the preview, reached over the
            // names and took theirs. Pressing through Accessibility never
            // shows that.
            if code == Localization.source { Check.test("a click on a name above the preview chooses it, whatever the wallpaper's shape (#1008)") {
                let setting = AppPlacementSetting.shared
                let before = (setting.placement, setting.parts, main.appearance.wallpaper, window.frame.size)
                defer {
                    setting.placement = before.0
                    setting.parts = before.1
                    main.appearance.wallpaper = before.2
                    window.setContentSize(before.3)
                    main.appearance.pick = .part(.live)
                }
                setting.placement = .menuBar
                setting.parts = Set(MenuBarPart.allCases)
                func click(_ name: String) {
                    guard let frame = AccessibilityAudit.framesOwnWindow(titled: window.title)
                        .first(where: { $0.name == name })?.frame, let screen = NSScreen.screens.first else {
                        return Check.expectTrue(false, "no \(name) to click")
                    }
                    // Accessibility counts from the first screen's top.
                    let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: screen.frame.maxY - frame.midY))
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: window.windowNumber, context: nil,
                                                             eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                        window.sendEvent(event)
                        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                    }
                    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                }
                let names: [(String, AppearancePick)] = MenuBarPart.allCases.map { (L("%@: %@", L("Menu bar"), $0.title), .part($0)) }
                    + [(L("%@: %@", L("Popover"), PopoverSection.companies.title), .popover(.companies)),
                       (L("%@: %@", L("Dock"), L("Dock icon")), .dock)]
                // Settings beside the popover, then under the preview.
                for width in [1400, 1000] as [CGFloat] {
                    window.setContentSize(NSSize(width: width, height: 750))
                    for (shape, size) in [("wide", NSSize(width: 1600, height: 1000)), ("square", NSSize(width: 1600, height: 1600)),
                                          ("tall", NSSize(width: 900, height: 1600))] {
                        main.appearance.wallpaper = NSImage(size: size, flipped: false) { rect in
                            NSColor.black.setFill()
                            rect.fill()
                            return true
                        }
                        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                        for (name, pick) in names {
                            main.appearance.pick = pick == .part(.live) ? .dock : .part(.live)
                            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                            click(name)
                            Check.expectEqual(main.appearance.pick, pick,
                                              "\(name) didn't answer a click, \(Int(width)) wide, with a \(shape) wallpaper")
                        }
                    }
                }
            } }
            // Anywhere on the row, which lights up whole (#1031): only the
            // 16 points of its words answered, of the row's 36.
            if code == Localization.source { Check.test("a settings row answers a click anywhere on it, for every view (#1031)") {
                let size = window.frame.size
                defer {
                    window.setContentSize(size)
                    main.appearance.page = .appearance
                    main.show(.settings)
                    main.appearance.pick = .part(.live)
                }
                func frame(_ name: String) -> CGRect? {
                    AccessibilityAudit.framesOwnWindow(titled: window.title)
                        .filter { $0.name == name }.max { $0.frame.width < $1.frame.width }?.frame
                }
                /// Where the row named `name` comes to rest: it slides there as
                /// the view changes, for longer on a busy Mac, and a click where
                /// it was a moment ago lands beside it.
                func restingFrame(_ name: String) -> CGRect? {
                    var last = frame(name), still = 0
                    let deadline = Date().addingTimeInterval(10)
                    while still < 4, Date() < deadline {
                        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                        let now = frame(name)
                        still = now != nil && now == last ? still + 1 : 0
                        last = now
                    }
                    return still < 4 ? nil : last
                }
                /// A real click on the row named `name`, `dy` points under its middle.
                func click(_ name: String, dy: CGFloat, dx: CGFloat) {
                    guard let frame = restingFrame(name), let screen = NSScreen.screens.first else {
                        return Check.expectTrue(false, "no \(name) to click")
                    }
                    let point = window.convertPoint(fromScreen: NSPoint(x: frame.minX + frame.width * dx,
                                                                        y: screen.frame.maxY - frame.midY - dy))
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                                             windowNumber: window.windowNumber, context: nil,
                                                             eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
                        window.sendEvent(event)
                        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                    }
                    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                }
                // Its top edge, its middle and its bottom edge.
                let places: [(dy: CGFloat, dx: CGFloat)] = [(-16, 0.2), (0, 0.5), (16, 0.9)]
                window.setContentSize(NSSize(width: 1300, height: 800))
                for section in PopoverSection.allCases {
                    let target: MainSection = [.live: .live, .today: .history, .companies: .connections,
                                               .blocked: .ads, .connection: .network][section]!
                    for (dy, dx) in places {
                        main.show(.settings)
                        main.appearance.pickPopover(section, in: model)
                        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                        click(L("Settings for %@", target.title), dy: dy, dx: dx)
                        Check.expectEqual(main.section, target, "Settings for \(target.title) didn't answer a click \(Int(dy)) points from its middle")
                    }
                }
                // General's rows are the same.
                main.appearance.page = .general
                for (dy, dx) in places {
                    main.show(.settings)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    click(L("%@ Settings", MainSection.history.title), dy: dy, dx: dx)
                    Check.expectEqual(main.section, .history, "General's Usage History didn't answer a click \(Int(dy)) points from its middle")
                }
            } }
            // Appearance and General in the toolbar, as every section's
            // switch is: over the page, a click on General did nothing (#946).
            if code == Localization.source { Check.test("Settings' toolbar switch shows General, then Appearance") {
                defer { main.appearance.page = .appearance }
                for page in [SettingsPage.general, .appearance] {
                    Check.expectTrue(AccessibilityAudit.pressOwnWindow(titled: window.title, named: page.label,
                                                                       within: L("Settings page")),
                                     "no \(page.label) in the toolbar's switch")
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    Check.expectEqual(main.appearance.page, page, "\(page.label) didn't show")
                }
            } }
            // General keeps what isn't Appearance: no setting in both (#936).
            if code == Localization.source { Check.test("no setting is on both of Settings' pages") {
                func controls(_ outline: [String]) -> Set<String> {
                    Set(outline.filter { line in
                        ["AXCheckBox ", "AXRadioButton ", "AXSlider ", "AXPopUpButton "].contains { line.hasPrefix($0) }
                    }.compactMap { line in
                        line.components(separatedBy: " title=").first?.components(separatedBy: "name=").last
                    })
                }
                var appearance = Set<String>()
                for (_, pick) in picks {
                    main.appearance.choose(pick, in: model)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    appearance.formUnion(controls(outlineNow()))
                }
                main.appearance.page = .general
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                // The page switch itself is on both.
                let general = controls(outlineNow()).subtracting(SettingsPage.allCases.map(\.label))
                main.appearance.page = .appearance
                main.appearance.pick = .part(.live)
                Check.expectEqual(general.intersection(appearance.subtracting(SettingsPage.allCases.map(\.label))), [],
                                  "on both pages")
            } }
            // One slider, named, its value in words (#808): Live speed's.
            main.appearance.pick = .part(.live)
            Check.test("Settings' Refresh speeds every slider is named\(language)") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let sliders = outlineNow().filter { $0.hasPrefix("AXSlider ") }
                Check.expectEqual(sliders.count, 1, "not one slider in Live speed's panel: \(sliders)")
                Check.expectTrue(sliders.first?.contains("name=\(L("Refresh speeds every"))") == true,
                                 "the slider isn't named: \(sliders)")
            }
            // With the Dock alone, the Dock's panel has what it shows and
            // that one's options (#956).
            if code == Localization.source { Check.test("the Dock's panel offers each thing it can show, with no menu bar too") {
                let setting = AppPlacementSetting.shared
                let before = (setting.placement, setting.dockIconInDock)
                defer { setting.placement = before.0; setting.dockIconInDock = before.1; main.appearance.pick = .part(.live) }
                setting.placement = .dock
                main.appearance.pick = .dock
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                for choice in DockChoice.allCases {
                    Check.expectTrue(names.contains(choice.label), "no \(choice.label) in the Dock's panel: \(names)")
                }
            } }
            // With no menu bar there's no popover to click: Data's totals
            // are Data used's then, so Reset Now is never out of reach (#946).
            if code == Localization.source { Check.test("Reset Now is in the Dock's panel when it shows Data used alone") {
                let setting = AppPlacementSetting.shared
                let before = (setting.placement, setting.dockIconInDock, setting.dockShows)
                defer {
                    setting.placement = before.0
                    setting.dockIconInDock = before.1
                    setting.dockShows = before.2
                    main.appearance.pick = .part(.live)
                }
                setting.placement = .dock
                setting.dockChoice = .shows(.data)
                main.appearance.pick = .dock
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                Check.expectTrue(namesNow().contains(L("Reset Now")), "no Reset Now with the Dock alone")
                main.appearance.pick = .part(.data)
                AppPlacementSetting.shared.placement = .menuBar
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                Check.expectFalse(namesNow().contains(L("Reset Now")), "Reset Now in two places with the menu bar")
            } }
            main.appearance.pick = .part(.live)
            main.appearance.page = .general
            // With its Updates section (#710), as in a copy that updates itself.
            model.updates.previewsSettings = true
            checkMain("Settings › General")
            Check.test("Settings' update switches are named\(language)") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                for name in [L("Check Now"), L("Check for updates automatically"), L("Install updates automatically"),
                             L("Get beta versions")] {
                    Check.expectTrue(names.contains(name), "Settings has no \(name) in \(names)")
                }
            }
            // The row reads its explanation, and its ⓘ is hidden from
            // VoiceOver, so the docs link is an action on its switch (#230).
            Check.test("a Settings row offers Learn more to VoiceOver\(language)") {
                let actions = AccessibilityAudit.actionsOwnWindow(titled: window.title, named: L("Start at login"))
                Check.expectTrue(actions.contains(L("Learn more")), "Start at login offers \(actions)")
            }
            // Settings across the whole width (#825): a row's control at the
            // window's right, not at 720 points.
            if code == Localization.source {
                Check.test("Settings fills the window's width") {
                    let size = window.contentRect(forFrameRect: window.frame).size
                    defer { window.setContentSize(size) }
                    window.setContentSize(NSSize(width: 1400, height: 880))
                    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                    let frames = AccessibilityAudit.framesOwnWindow(titled: window.title)
                    // macOS's grouped form stops near 700 points, centred;
                    // only from macOS 15 are the rows drawn edge to edge.
                    guard #available(macOS 15.0, *) else { return }
                    // A button, a switch and a menu alike.
                    for name in [L("Check Now"), L("Start at login"), L("Language")] {
                        let end = frames.filter { $0.name == name }.map(\.frame.maxX).max() ?? 0
                        Check.expectTrue(end > window.frame.maxX - 60,
                                         "\(name) ends at \(end), the window at \(window.frame.maxX)")
                    }
                }
            }
            // A new version waiting on its card in the sidebar, above Settings
            // (#520): the ✕ says what it does, and each button reads as it's
            // labelled.
            let height = window.frame.height
            model.updates.preview(.available("9.9.9"))
            checkMain("Settings, with an update waiting")
            Check.test("The update card's buttons are named\(language)") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                for name in [L("Install & Restart"), L("What's New"), L("Remind Me Later")] {
                    Check.expectTrue(names.contains(name), "the update card has no \(name) in \(names)")
                }
            }
            // Waiting to install by itself, and installed (#710).
            model.updates.preview(.ready("9.9.9"))
            checkMain("Settings, with an update about to install")
            Check.test("The card of an update about to install has its buttons\(language)") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                for name in [L("Restart Now"), L("What's New"), L("Hide")] {
                    Check.expectTrue(names.contains(name), "the card has no \(name) in \(names)")
                }
            }
            model.updates.preview(.updated("9.9.9"))
            checkMain("Settings, with an update that installed by itself")
            Check.test("The card of an update that installed has its buttons\(language)") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = namesNow()
                for name in [L("What's New"), L("Hide this")] {
                    Check.expectTrue(names.contains(name), "the card has no \(name) in \(names)")
                }
                Check.expectFalse(names.contains(L("Restart Now")), "nothing left to restart for")
            }
            // It grew by the card's height and stayed that way (#710).
            Check.test("The update card leaves the window's height alone\(language)") {
                Check.expectEqual(window.frame.height, height)
            }
            model.updates.preview(nil)
            // The welcome window (#134), with its update switch (#710).
            // Its first two steps (#940): each card named, with its number
            // or whether it's chosen.
            for step in [OnboardingStep.features, .placement, .finish] {
                Check.test("The welcome window's \(step) step names everything VoiceOver reads\(language)") {
                    let welcome = WelcomeWindowController(filter: model.filter, wifiNames: model.wifiNames,
                                                          updates: model.updates, model: model)
                    welcome.onboarding.step = step
                    welcome.window.placeOutOfSight()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                    defer { welcome.window.orderOut(nil) }
                    guard let problems = AccessibilityAudit.auditOwnWindow(titled: welcome.window.title, symbols: symbols) else {
                        Check.expectTrue(false, "couldn't read the welcome window's accessibility tree")
                        return
                    }
                    for problem in problems { Check.expectTrue(false, problem.description) }
                    let names = AccessibilityAudit.namesOwnWindow(titled: welcome.window.title)
                    let read = AccessibilityAudit.readingOrderOwnWindow(titled: welcome.window.title)
                    let cards: [String]
                    switch step {
                    case .features:  cards = MainSection.features.filter { $0 != .devices }.map(\.title)
                    case .placement: cards = AppPlacement.allCases.map(\.label) + [L("Preview of your menu bar and Dock")]
                    // What it ends on (#1045): ad blocking named with its
                    // state, and the way to Settings.
                    default:         cards = [MainSection.ads.title, L("Show me around Settings afterwards")]
                    }
                    for card in cards {
                        // A text's words are its value, not its name.
                        Check.expectTrue(read.contains { $0.contains(card) }, "no \(card) in \(read)")
                    }
                    Check.expectTrue(names.contains(L("Next")) || names.contains(L("Done")), "no Next or Done in \(names)")
                }
            }
            Check.test("The welcome window names everything VoiceOver reads\(language)") {
                let welcome = WelcomeWindowController(filter: model.filter, wifiNames: model.wifiNames,
                                                      updates: model.updates)
                welcome.onboarding.step = .permissions
                welcome.window.placeOutOfSight()
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                defer { welcome.window.orderOut(nil) }
                guard let problems = AccessibilityAudit.auditOwnWindow(titled: welcome.window.title, symbols: symbols) else {
                    Check.expectTrue(false, "couldn't read the welcome window's accessibility tree")
                    return
                }
                for problem in problems { Check.expectTrue(false, problem.description) }
                let names = AccessibilityAudit.namesOwnWindow(titled: welcome.window.title)
                Check.expectTrue(names.contains(L("Install updates automatically")), "no update switch in \(names)")
                // Start at login, as a switch (#870), only from an installed
                // copy: the test runner isn't one, the design pictures' is.
                Check.expectEqual(names.contains(L("Start at login")), LoginItem.isInstalledBundle,
                                  "Start at login in \(names)")
            }
            // On a small screen (#1038): 1280×800, less the menu bar and the
            // Dock. No step is taller, and its buttons are inside it.
            Check.test("Every setup step fits a small screen, its buttons in view\(language) (#1038)") {
                model.metering.previewHelper(.waitingForApproval)
                let filterWas = model.filter.state
                model.filter.showForPictures(.waitingForApproval)
                defer { model.metering.previewHelper(nil); model.filter.showForPictures(filterWas) }
                let welcome = WelcomeWindowController(filter: model.filter, wifiNames: model.wifiNames,
                                                      updates: model.updates, metering: model.metering, model: model,
                                                      filterCanRun: false)
                welcome.window.placeOutOfSight()
                defer { welcome.window.orderOut(nil) }
                for step in OnboardingStep.allCases {
                    welcome.onboarding.step = step
                    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                    let whole = welcome.window.frame.height
                    welcome.onboarding.fit(height: 640)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                    let frame = welcome.window.frame
                    Check.expectTrue(frame.height <= 640.5, "\(step) is \(frame.height) tall")
                    if whole <= 640 { Check.expectEqual(frame.height, whole, "\(step) shrank though it fits") }
                    let button = welcome.onboarding.isLast ? L("Done") : L("Next")
                    let places = AccessibilityAudit.framesOwnWindow(titled: welcome.window.title).filter { $0.name == button }
                    Check.expectEqual(places.count, 1, "\(step): \(button)")
                    let all = AccessibilityAudit.framesOwnWindow(titled: welcome.window.title)
                    // From the top, as Accessibility counts.
                    let top = (NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY
                    for place in places {
                        Check.expectTrue(place.frame.minY >= top && place.frame.maxY <= top + frame.height,
                                         "\(step): \(button) at \(place.frame), window \(top)–\(top + frame.height), \(all.count) named")
                    }
                    if step == .features {
                        Check.expectTrue(all.contains { $0.name == L("Quit") }, "nothing says to move it to Applications")
                    }
                    welcome.onboarding.fit(height: 2000)
                }
            }
            // With the helper offered (#870): its button, and its steps while
            // macOS waits.
            for helper: HelperInstaller.State in [.missing, .waitingForApproval] {
                Check.test("The welcome window offers the helper, \(helper)\(language) (#870)") {
                    model.metering.previewHelper(helper)
                    defer { model.metering.previewHelper(nil) }
                    let welcome = WelcomeWindowController(filter: model.filter, wifiNames: model.wifiNames,
                                                          updates: model.updates, metering: model.metering)
                    welcome.onboarding.step = .permissions
                    welcome.window.placeOutOfSight()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                    defer { welcome.window.orderOut(nil) }
                    guard let problems = AccessibilityAudit.auditOwnWindow(titled: welcome.window.title, symbols: symbols) else {
                        Check.expectTrue(false, "couldn't read the welcome window's accessibility tree")
                        return
                    }
                    for problem in problems { Check.expectTrue(false, problem.description) }
                    let names = AccessibilityAudit.namesOwnWindow(titled: welcome.window.title)
                    let button = helper == .missing ? L("Allow Helper…") : L("Open System Settings")
                    Check.expectTrue(names.contains(button), "no \(button) in \(names)")
                }
            }
            // With Dock chosen, and so its Dock icon choice showing (#523).
            let placement = AppPlacementSetting.shared.placement
            let iconInDock = AppPlacementSetting.shared.dockIconInDock
            AppPlacementSetting.shared.placement = .dock
            AppPlacementSetting.shared.dockIconInDock = .speeds
            main.appearance.page = .appearance
            main.appearance.pick = .dock
            checkMain("Settings › Appearance › Dock, with Dock chosen")
            // Its Appearance (#807): only while the Dock icon is the speeds.
            if code == Localization.source { Check.test("Appearance is there only while the Dock icon is Speeds") {
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                func choices(_ outline: [String]) -> [String] {
                    outline.filter { line in
                        DockAppearance.allCases.contains { line.hasPrefix("AXRadioButton name=\($0.label) ") }
                    }
                }
                let shown = outlineNow()
                Check.expectEqual(choices(shown).count, 3, "no System · Light · Dark with Speeds: \(shown)")
                AppPlacementSetting.shared.dockIconInDock = .appIcon
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                Check.expectEqual(choices(outlineNow()), [], "an Appearance choice with App icon")
                AppPlacementSetting.shared.dockIconInDock = .speeds
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            } }
            if code == Localization.source { Check.test("Dock icon is there with Dock or Both, Menu bar with Menu bar or Both") {
                // Each by the choice only it has, as the segments the outline
                // lists: App icon for the Dock's panel, Icon for Live speed's
                // (#904, #923). Network is the Dock icon's alone (#956).
                func dockIcon(_ outline: [String]) -> Bool {
                    outline.contains { $0.hasPrefix("AXRadioButton name=App icon ") }
                }
                func menuBar(_ outline: [String]) -> Bool {
                    outline.contains { $0.hasPrefix("AXRadioButton name=Icon ") }
                }
                func outline(_ pick: AppearancePick) -> [String] {
                    main.appearance.choose(pick, in: model)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    return outlineNow()
                }
                let parts = AppPlacementSetting.shared.parts
                defer { AppPlacementSetting.shared.parts = parts }
                AppPlacementSetting.shared.parts.insert(.live)
                for placement in AppPlacement.allCases {
                    AppPlacementSetting.shared.placement = placement
                    let dock = outline(.dock)
                    Check.expectEqual(dockIcon(dock), placement.showsDock, "Dock icon's choice with \(placement): \(dock)")
                    Check.expectEqual(dock.filter { $0.hasPrefix("AXRadioButton name=\(DockChoice.shows(.network).label) ") }.count,
                                      placement.showsDock ? 1 : 0, "Network with \(placement): \(dock)")
                    let live = outline(.part(.live))
                    Check.expectEqual(menuBar(live), placement.showsMenuBar, "Live speed's Show with \(placement): \(live)")
                    Check.expectEqual(live.contains { $0.hasPrefix("AXRadioButton name=Both speeds ") },
                                      placement.showsMenuBar, "Both speeds with \(placement): \(live)")
                }
                AppPlacementSetting.shared.placement = .dock
                main.appearance.pick = .dock
            } }
            // Switched while Settings is open, as Kevin did (#904).
            if code == Localization.source { Check.test("Speed on top goes when the menu bar shows the icon") {
                // Its Upload segment: Live speed's Show has one of its own
                // (#923), so Speed on top is the second.
                func speedOnTop(_ outline: [String]) -> Bool {
                    outline.filter { $0.hasPrefix("AXRadioButton name=Upload ") }.count > 1
                }
                let before = (AppPlacementSetting.shared.placement, AppPlacementSetting.shared.menuBarShows)
                defer {
                    AppPlacementSetting.shared.placement = before.0
                    AppPlacementSetting.shared.menuBarShows = before.1
                    main.appearance.pick = .dock
                }
                AppPlacementSetting.shared.placement = .menuBar
                AppPlacementSetting.shared.menuBarShows = .speeds
                main.appearance.pick = .part(.live)
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let speeds = outlineNow()
                Check.expectTrue(speedOnTop(speeds), "no Speed on top with the speeds in the menu bar: \(speeds)")
                AppPlacementSetting.shared.menuBarShows = .icon
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let icon = outlineNow()
                Check.expectFalse(speedOnTop(icon), "Speed on top with the icon and no speeds anywhere: \(icon)")
            } }
            AppPlacementSetting.shared.placement = placement
            AppPlacementSetting.shared.dockIconInDock = iconInDock
            main.appearance.pick = .part(.live)
            for section in MainSection.features {
                main.show(section)
                main.showSettings()
                checkMain("\(section.title) › settings")
            }
            // Devices as it's connected, and as it isn't (#1062).
            for (name, show) in homePreviews() {
                main.show(.devices)
                show(model.homeServer)
                checkMain("Devices, \(name)")
                if name == "connected" {
                    Check.test("Devices reads each device with what was blocked\(language) (#1062)") {
                        settle { namesNow().contains("Kitchen TV") }
                        let read = AccessibilityAudit.readingOrderOwnWindow(titled: window.title)
                        Check.expectTrue(read.contains { $0.contains("Kitchen TV") && $0.contains(L("%@ blocked of %@ lookups", "3", "12")) },
                                         "no Kitchen TV with its figures in \(read)")
                        Check.expectTrue(read.contains { $0.contains("site0.example") }, "no site in \(read)")
                    }
                    main.showSettings()
                    checkMain("Devices › settings, connected")
                }
            }
            model.homeServer.showForPictures(.notConnected)
            // Switched off (#1045): gray and Off in the sidebar, a page that
            // says so with Turn On, and its settings behind the gear as ever.
            for feature in Feature.allCases {
                main.show(feature.section)
                model.setFeature(feature, false)
                checkMain("\(feature.title), off")
                Check.test("\(feature.title) off says so, and Turn On brings it back\(language) (#1045)") {
                    settle { namesNow().contains(L("%@ is off", feature.title)) }
                    Check.expectEqual(main.section, feature.section, "it stays in the sidebar")
                    Check.expectFalse(main.canSearch)
                    let read = AccessibilityAudit.readingOrderOwnWindow(titled: window.title)
                    Check.expectTrue(read.contains("AXButton: \(feature.title), \(L("Off"))"),
                                     "not marked Off in the sidebar: \(read)")
                    Check.expectTrue(namesNow().contains(L("%@ is off", feature.title)), "nothing says it's off: \(namesNow())")
                    Check.expectTrue(AccessibilityAudit.pressOwnWindow(titled: window.title, named: L("Turn On")), "no Turn On")
                    settle { !namesNow().contains(L("%@ is off", feature.title)) }
                    Check.expectTrue(model.features.isOn(feature))
                    Check.expectFalse(namesNow().contains(L("%@ is off", feature.title)), "its page didn't come back")
                }
                model.setFeature(feature, false)
                main.showSettings()
                checkMain("\(feature.title), off › settings")
                model.setFeature(feature, true, asks: false)
            }
            main.show(.network)
            model.setFeature(.history, false)
            checkMain("Network, with Usage History off")
            main.appearance.page = .general
            main.show(.settings)
            checkMain("General, with a feature off")
            Check.test("General's switches turn features off and on\(language) (#1045)") {
                settle { namesNow().contains(L("%@ Settings", MainSection.history.title)) }
                Check.expectTrue(namesNow().contains(L("%@ Settings", MainSection.history.title)), "no way to its settings")
                Check.expectTrue(AccessibilityAudit.pressOwnWindow(titled: window.title, named: MainSection.history.title,
                                                                   role: "AXCheckBox"), "no switch for Usage History: \(outlineNow())")
                settle { model.features.isOn(.history) }
                Check.expectTrue(model.features.isOn(.history), "the switch didn't turn it on")
            }
            model.setFeature(.history, true)
            main.appearance.page = .appearance
            // Enhanced ad blocking on (#685): its apps, an app left alone,
            // waiting for approval with Try Again; then its two sheets.
            let enhancedBefore = model.firewall.enhancedBlocking
            model.firewall.enhancedBlocking.isOn = true
            model.firewall.enhancedBlocking.pinnedApps = ["com.example.pinning"]
            model.enhanced.preview(.needsApproval)
            main.show(.ads)
            main.showSettings()
            checkMain("Ads and Trackers › settings, Enhanced ad blocking waiting for approval")
            model.enhanced.preview(.on)
            checkMain("Ads and Trackers › settings, Enhanced ad blocking on")
            for (title, sheet) in [("Turn on Enhanced ad blocking", AnyView(EnhancedApprovalSheet(enhanced: model.enhanced))),
                                   ("Apps it reaches", AnyView(EnhancedAppsSheet(enhanced: model.enhanced,
                                                                                 firewall: model.firewall)))] {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 520), styleMask: [.titled],
                                      backing: .buffered, defer: false)
                window.title = title + language
                window.contentView = NSHostingView(rootView: sheet.localizedRoot())
                check(window, title + language)
            }
            model.firewall.enhancedBlocking = enhancedBefore
            model.enhanced.preview(.off)
            // The speed test's styles are in Live's settings (#436, #812).
            if code == Localization.source { Check.test("Live's settings read each speed test style's picture as one button") {
                main.show(.live)
                main.showSettings()
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                let outline = outlineNow()
                for style in ["Card", "Compact"] {
                    Check.expectTrue(outline.contains { $0.hasPrefix("AXButton name=\(style) ") },
                                     "no \(style) button in \(outline)")
                }
                // The pictures' sample card has a Test Again button; the page
                // has none of its own, so finding one means the sample leaked.
                Check.expectTrue(!outline.contains { $0.contains("name=Test Again ") },
                                 "the picture's sample buttons reach VoiceOver: \(outline)")
            } }
            main.show(.history)
            main.windowWillClose()
            window.orderOut(nil)

            // Where the map's lines start, as hovering its ring shows (#231),
            // in a main window of its own with a Mac that knows its place.
            if code == Localization.source { Check.test("VoiceOver reads where the map's lines start, and why") {
                let located = ConnectionsViewModel(monitor: model, defaults: defaults, homeSources: .init(
                    location: { $0("LB") }, internetAddress: { $0(nil) }, region: { "US" }))
                located.layout = .map
                let locatedMain = MainWindowController(model: model, history: HistoryViewModel(monitor: model),
                                                       connections: located, ads: AdsViewModel(monitor: model))
                locatedMain.window.placeOutOfSight()
                locatedMain.windowDidShow()
                locatedMain.show(.connections)
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                let names = AccessibilityAudit.namesOwnWindow(titled: locatedMain.window.title)
                Check.expectTrue(names.contains { $0.hasPrefix("World map of") && $0.hasSuffix(" Your Mac, in Lebanon (from Location): the lines start there.") },
                                 "the map doesn't say where its lines start: \(names.filter { $0.contains("map") })")
                locatedMain.windowWillClose()
                locatedMain.window.orderOut(nil)
            } }
            // The standard About panel (#494): AppKit leaves its credits text
            // unnamed, so the app names it once the panel is up.
            Check.test("About names everything VoiceOver reads\(language)") {
                AboutPanel.show()
                guard let window = AboutPanel.window() else {
                    Check.expectTrue(false, "no About panel showing the credits")
                    return
                }
                // Out of sight before the run loop draws it.
                window.placeOutOfSight(order: false)
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                guard let problems = AccessibilityAudit.auditOwnWindow(titled: window.title, symbols: symbols) else {
                    Check.expectTrue(false, "couldn't read the About panel's accessibility tree")
                    return
                }
                for problem in problems { Check.expectTrue(false, problem.description) }
                let outline = AccessibilityAudit.outlineOwnWindow(titled: window.title)
                Check.expectTrue(outline.contains { $0.hasPrefix("AXTextArea name=\(AboutPanel.creditsName) ") },
                                 "the credits aren't named \(AboutPanel.creditsName): \(outline)")
                // VO-→ into them (checked for #525): the description, then
                // the links, then the licence.
                let credits = AccessibilityAudit.readingOrderOwnWindow(titled: window.title)
                    .first { $0.hasPrefix("AXTextArea: \(AboutPanel.creditsName), ") } ?? ""
                let parts = [L("Live network speed in your menu bar, and which app used your data."), L("Website"),
                             L("What's new"), L("Source code"), L("Free and open source, under the Apache 2.0 licence.")]
                let places = parts.map { credits.range(of: $0)?.lowerBound }
                Check.expectTrue(!places.contains(nil) && places.map { $0! } == places.map { $0! }.sorted(),
                                 "the credits don't read description, links, licence: \(credits)")
                window.orderOut(nil)
            }

            let popover = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
                                   styleMask: [.titled], backing: .buffered, defer: false)
            popover.title = "Popover"
            popover.contentView = NSHostingView(rootView: MenuBarPopoverView(
                model: model, onSettings: {}, onHistory: {}, onConnections: {}, onAds: {}))
            // Each of its four views (#436).
            for section in PopoverSection.allCases {
                model.popoverSection = section
                check(popover, "The popover › \(section.rawValue)\(language)")
            }
            // Network with a data limit (#1012): what's left on its button.
            #if DEBUG
            model.popoverSection = .connection
            model.showConnectionForPictures(phone)
            model.limits.preview(usage)
            check(popover, "The popover › Network with a data limit\(language)")
            Check.test("the popover's Network button says what's left\(language) (#1012)") {
                popover.placeOutOfSight()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = AccessibilityAudit.namesOwnWindow(titled: popover.title)
                Check.expectTrue(names.contains(L("%@, %@", L("Network"), usage.left)), "no \(usage.left) in \(names)")
                popover.orderOut(nil)
            }
            model.limits.preview(nil)
            model.refreshHeader()
            #endif
            // The notice that the total may include your own network (#848):
            // its button named, and what it does read as its hint.
            for notice: HelperOffer in [.allow, .waitingForApproval] {
                model.popoverSection = .today
                model.previewHelperNotice(notice)
                check(popover, "The popover with the helper notice, \(notice)\(language)")
                Check.test("the popover's helper notice names Allow Helper, \(notice)\(language) (#848)") {
                    popover.placeOutOfSight()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    let names = AccessibilityAudit.namesOwnWindow(titled: popover.title)
                    Check.expectTrue(names.contains(L("Allow Helper")), "no Allow Helper in \(names)")
                    popover.orderOut(nil)
                }
            }
            model.previewHelperNotice(nil)
            // A device new to this Mac (#955): named, with what to do about it.
            model.incoming.preview([IncomingArrival(address: "192.168.1.42", place: .ownNetwork,
                                                    country: nil, appKey: "airplay", reached: L("AirPlay Receiver"))])
            check(popover, "The popover with a new device's line\(language)")
            Check.test("the popover's line for a new device reads, with Show and Dismiss\(language) (#955)") {
                popover.placeOutOfSight()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = AccessibilityAudit.namesOwnWindow(titled: popover.title)
                for name in [L("Show"), L("Dismiss")] {
                    Check.expectTrue(names.contains(name), "no \(name) in \(names)")
                }
                popover.orderOut(nil)
            }
            model.incoming.preview([])
            // Block Everything with no filter, and Hotspot mode with no helper
            // (#868): each line says so, and its button is named.
            #if DEBUG
            do {
                model.firewall.blocksEverything = true
                model.filter.showForPictures(.off)
                model.popoverSection = .today
                check(popover, "The popover with Block Everything not blocking\(language)")
                Check.test("the popover says Block Everything isn't blocking, with Turn On…\(language) (#868)") {
                    popover.placeOutOfSight()
                    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                    let names = AccessibilityAudit.namesOwnWindow(titled: popover.title)
                    Check.expectTrue(names.contains(L("Turn On…")), "no Turn On… in \(names)")
                    popover.orderOut(nil)
                }
                model.firewall.blocksEverything = false
                model.filter.showForPictures(.unavailable)
                let hotspotMode = model.metering.isEnabled
                model.metering.isEnabled = true
                for helper: HelperInstaller.State in [.missing, .waitingForApproval] {
                    model.metering.previewHelper(helper)
                    model.popoverSection = .connection
                    check(popover, "The popover's Connection with the hotspot helper notice, \(helper)\(language)")
                }
                model.metering.previewHelper(nil)
                model.metering.isEnabled = hotspotMode
            }
            #endif
            // The Virtual machines row (#856): what a VM downloaded, beside
            // an app, with its ⓘ.
            if code == Localization.source {
                store.recordInterface(bytesIn: 300_000_000, bytesOut: 10_000_000)
                store.recordApps([(AppIdentity(key: "/System/Applications/Safari.app", displayName: "Safari",
                                               bundlePath: "/System/Applications/Safari.app", isSystem: false),
                                   20_000_000, 1_000_000)])
                store.recordVirtualMachines(ByteCounts(bytesIn: 250_000_000, bytesOut: 5_000_000))
            }
            model.setPopoverOpen(true)
            model.popoverSection = .today
            // Today's apps, whatever an earlier test left chosen.
            let shown = (model.glance.period, model.glance.dataGrouping)
            (model.glance.period, model.glance.dataGrouping) = (.today, .apps)
            check(popover, "The popover with the Virtual machines row\(language)")
            Check.test("the popover's Virtual machines row is named, with its ⓘ (#856)\(language)") {
                popover.placeOutOfSight()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let order = AccessibilityAudit.readingOrderOwnWindow(titled: popover.title)
                Check.expectTrue(order.contains { $0.contains(L("Virtual machines")) },
                                 "no Virtual machines row: \(order.dropFirst(10).prefix(24))")
                popover.orderOut(nil)
            }
            (model.glance.period, model.glance.dataGrouping) = shown
            model.setPopoverOpen(false)
            // The Live line has no caption on screen (#823), so its spoken
            // name is all that says it's Live: "Live, download …, upload …".
            // This guards that name only: the button's label hides its
            // texts from Accessibility, so a caption can't be seen from here.
            // The speeds change as it reads, so only the words before them
            // are compared.
            Check.test("the popover's Live line is named Live without a caption (#823)\(language)") {
                guard model.popoverLayout.showsLive else {
                    Check.expectTrue(false, "the popover's layout hides Live, so its line can't be checked")
                    return
                }
                popover.placeOutOfSight()
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let names = [L("Live, no speeds yet"),
                             L("Live, download %@, upload %@", "\u{1}", "\u{1}").components(separatedBy: "\u{1}")[0]]
                let order = AccessibilityAudit.readingOrderOwnWindow(titled: popover.title)
                Check.expectTrue(order.contains { item in names.contains { item.hasPrefix("AXButton: \($0)") } },
                                 "the Live line isn't named \(names): \(order.prefix(6))")
                popover.orderOut(nil)
            }
            // Each view's other groupings, over a week (#449).
            let glance = model.glance
            let saved = (glance.period, glance.dataGrouping, glance.adsGrouping)
            glance.period = .week
            model.popoverSection = .today
            glance.dataGrouping = .networks
            check(popover, "The popover › today by networks, this week\(language)")
            model.popoverSection = .companies
            check(popover, "The popover › companies, this week\(language)")
            model.popoverSection = .blocked
            glance.adsGrouping = .apps
            check(popover, "The popover › blocked by apps, this week\(language)")
            (glance.period, glance.dataGrouping, glance.adsGrouping) = saved
            model.popoverSection = .today

            // The Data Today widget (#108), each size, with figures and
            // without: VoiceOver reads it in the desktop's widget too.
            WidgetText.shared.useTables(in: Check.repositoryRoot().appendingPathComponent("Resources/Localization"))
            let now = Date()
            var figures = DataTodayKind.sample(now: now)
            figures.language = code
            let sizes: [(DataTodayContent.Size, CGSize)] = [(.small, CGSize(width: 170, height: 170)),
                                                           (.medium, CGSize(width: 364, height: 170)),
                                                           (.large, CGSize(width: 364, height: 382))]
            for (shown, name) in [(figures as DataTodayFigures?, "with figures"), (nil, "before any figures")] {
                for (size, frame) in sizes {
                    let window = NSWindow(contentRect: NSRect(origin: .zero, size: frame),
                                          styleMask: [.titled], backing: .buffered, defer: false)
                    window.title = "Data Today \(size) \(name)\(language)"  // untranslated: the test's window
                    window.contentView = NSHostingView(rootView: DataTodayView(
                        DataTodayContent(shown.map { var f = $0; f.language = code; return f }, now: now),
                        size: size).padding(14))
                    check(window, "The Data Today widget, \(size), \(name)\(language)")
                }
            }
        }
        Localization.shared.showForThisRun(Localization.source)
    }
}

/// One of each problem the audit looks for.
private struct FaultyView: View {
    final class State: ObservableObject { @Published var on = true }
    @StateObject private var state = State()
    var body: some View {
        VStack {
            Toggle("", isOn: $state.on).labelsHidden()
            Button {} label: { Image(systemName: "gearshape.fill") }
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 32, height: 32)
        }
    }
}
