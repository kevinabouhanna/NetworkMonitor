import AppKit
import BrowserBridge
import FirewallPolicy
import SwiftUI
import NetworkMonitorCore

/// Every window toured with Tab as with Keyboard navigation on, and with
/// VoiceOver's ears (#455): each stop named, each control one stop, every
/// control reached, Tab coming back round; and what the keys do in the
/// sidebar, a switch and search. Built here with empty data; `make
/// design-shots KEYBOARD=1` tours the same windows with rows in their lists.
func runKeyboardTests() {
    Check.windowSuite("Keyboard and VoiceOver") {
        OutOfSight.startApp()
        KeyboardTour.start()
        defer { KeyboardTour.stop() }

        func place(_ window: NSWindow) {
            window.placeOutOfSight()
        }
        func settle(_ seconds: TimeInterval = 0.6) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        func expectNoProblems(_ window: NSWindow, _ name: String) {
            var tour = KeyboardTour.walk(window)
            var problems = KeyboardTour.problems(in: window, tour)
            // A section still being laid out gives a short tour: with the Mac
            // busy (builds, VMs), Connections' was two stops, Tab ran out after
            // Settings, and 20 of its controls "can't be reached" (#567). So
            // look again, waiting longer each time, before calling it a
            // problem. A real one is still there 7 s later.
            for wait in [1.0, 2.0, 4.0] {
                guard !problems.isEmpty else { break }
                settle(wait)
                tour = KeyboardTour.walk(window)
                problems = KeyboardTour.problems(in: window, tour)
            }
            for problem in problems { Check.expectTrue(false, "\(name): \(problem)") }
            if !problems.isEmpty {
                print("      \(name), Tab by Tab:\n" + tour.description.split(separator: "\n").map { "        " + $0 }.joined(separator: "\n"))
                for stop in tour.stops where stop.role == nil {
                    print("      \(stop.responder) at \(stop.frame) has round it:")
                    KeyboardTour.surroundings(of: stop, in: window).forEach { print("        \($0)") }
                }
            }
        }

        // The check itself: a window with each problem in it must fail, or a
        // pass below means nothing.
        func faultyProblems(_ view: some View, _ title: String) -> [String] {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.title = title
            window.contentView = NSHostingView(rootView: view)
            place(window)
            settle(0.4)
            defer { window.orderOut(nil) }
            return KeyboardTour.problems(in: window, KeyboardTour.walk(window))
        }
        Check.test("the tour finds a control that's two stops and a stop with no name") {
            let problems = faultyProblems(FaultyKeyboardView(), "Faulty keyboard")
            Check.expectTrue(problems.contains { $0.contains("one control, two stops") },
                             "missed the switch whose choices are stops too: \(problems)")
            Check.expectTrue(problems.contains { $0.contains("nothing VoiceOver can read out") },
                             "missed the stop with no name: \(problems)")
        }
        // A window of its own: beside other controls, Tab's order by where
        // they sit put one between the rows now and then.
        Check.test("the tour finds a list's rows that are each a stop (#546)") {
            let rows = VStack { ForEach(0..<3) { _ in Button("Expand") {}.buttonStyle(.plain) } }
            let problems = faultyProblems(rows, "Faulty list")
            Check.expectTrue(problems.contains { $0.contains("a list's rows each a stop") },
                             "missed the rows that are each a stop: \(problems)")
        }

        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("keyboard-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = Check.defaults("keyboard")
        let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"))
        let metering = MeteringController(store: store,
                                          journal: SuppressionJournal(url: dir.appendingPathComponent("journal.json")),
                                          suppressors: [], defaults: defaults)
        let model = MonitorViewModel(store: store, metering: metering, features: FeatureSwitches(defaults: defaults))
        let connections = ConnectionsViewModel(monitor: model, defaults: defaults)
        let historyModel = HistoryViewModel(monitor: model, defaults: defaults)
        let adsModel = AdsViewModel(monitor: model, defaults: defaults)
        let main = MainWindowController(model: model, history: historyModel,
                                        connections: connections, ads: adsModel)
        let window = main.window
        place(window)
        main.windowDidShow()
        settle(0.8)

        // Settings with its Updates section (#710).
        model.updates.previewsSettings = true

        Check.test("the welcome window: each stop named, every control reached (#710)") {
            let welcome = WelcomeWindowController(filter: model.filter, wifiNames: model.wifiNames, updates: model.updates,
                                                  model: model)
            place(welcome.window)
            // Each step (#940).
            for step in OnboardingStep.allCases {
                welcome.onboarding.step = step
                settle()
                expectNoProblems(welcome.window, "welcome, \(step)")
            }
            welcome.window.orderOut(nil)
            window.makeKeyAndOrderFront(nil)
            settle()
        }
        Check.test("the cards of an update about to install, and installed: every control reached (#710)") {
            for notice: UpdateController.Notice in [.available("9.9.9"), .ready("9.9.9"), .updated("9.9.9")] {
                model.updates.preview(notice)
                settle()
                expectNoProblems(window, "the \(notice) card")
            }
            model.updates.preview(nil)
            settle()
        }

        // One window, each section shown in turn: Tab reaches what each
        // brings in, not only the first one's (#455).
        for section in MainSection.allCases {
            Check.test("the main window › \(section.rawValue): each stop named, once, every control reached") {
                main.show(section)
                settle(0.8)
                expectNoProblems(window, section.rawValue)
            }
            if section == .settings {
                // Each page, and each of Appearance's panels (#936).
                let parts: [(String, AppearancePick)] = MenuBarPart.allCases.map { ($0.rawValue, .part($0)) }
                let picks: [(String, AppearancePick)] = parts
                    + PopoverSection.allCases.map { ("popover \($0.rawValue)", .popover($0)) }
                    + [("Dock", .dock)]
                for (name, pick) in picks {
                    Check.test("the main window › settings › Appearance › \(name): each stop named, once, every control reached") {
                        main.show(.settings)
                        main.appearance.choose(pick, in: model)
                        settle(0.8)
                        expectNoProblems(window, "settings, Appearance, \(name)")
                    }
                }
                // Narrower, the settings under the picture (#974); and the
                // tour's card over the page.
                Check.test("the main window › settings › Appearance, narrow: each stop named, once, every control reached (#974)") {
                    main.show(.settings)
                    let frame = window.frame
                    defer { window.setFrame(frame, display: true) }
                    window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 930,
                                           height: frame.height), display: true)
                    main.appearance.choose(.part(.live), in: model)
                    settle(0.8)
                    expectNoProblems(window, "settings, Appearance, narrow")
                }
                Check.test("the main window › settings › Appearance's tour: each stop named, once, every control reached (#974)") {
                    main.show(.settings)
                    main.appearance.tour.start()
                    defer { main.appearance.tour.finish() }
                    settle(0.8)
                    expectNoProblems(window, "settings, Appearance's tour")
                }
                Check.test("the main window › settings › General: each stop named, once, every control reached") {
                    main.show(.settings)
                    main.appearance.page = .general
                    defer { main.appearance.page = .appearance; main.appearance.pick = .part(.live) }
                    settle(0.8)
                    expectNoProblems(window, "settings, General")
                }
                continue
            }
            Check.test("the main window › \(section.rawValue) › settings: each stop named, once, every control reached") {
                main.showSettings()
                settle(0.8)
                expectNoProblems(window, "\(section.rawValue) settings")
            }
        }

        // Devices, connected and not (#1062): the list one stop.
        for (name, show) in homePreviews() {
            Check.test("the main window › Devices, \(name): each stop named, once, every control reached (#1062)") {
                main.show(.devices)
                show(model.homeServer)
                defer { model.homeServer.showForPictures(.notConnected) }
                settle(0.8)
                expectNoProblems(window, "Devices, \(name)")
            }
        }

        Check.test("a feature switched off: its page, its settings and General, every control reached (#1045)") {
            model.setFeature(.connections, false)
            defer { model.setFeature(.connections, true) }
            main.show(.connections)
            settle(0.8)
            expectNoProblems(window, "Connections, off")
            main.showSettings()
            settle(0.8)
            expectNoProblems(window, "Connections, off, settings")
            main.show(.settings)
            main.appearance.page = .general
            defer { main.appearance.page = .appearance }
            settle(0.8)
            expectNoProblems(window, "General, with Connections off")
        }

        // Settings with Dock and Speeds (#523, #807): Dock icon and its
        // Appearance reached, Appearance one stop, and VoiceOver hears its
        // choice. ← and → below, with every Settings switch (#830).
        Check.test("the main window › settings with the Dock's speeds: every control reached, Appearance one stop") {
            let setting = AppPlacementSetting.shared
            let before = (setting.placement, setting.dockIconInDock, setting.dockAppearance)
            defer {
                setting.placement = before.0
                setting.dockIconInDock = before.1
                setting.dockAppearance = before.2
            }
            setting.placement = .dock
            setting.dockIconInDock = .speeds
            setting.dockAppearance = .system
            main.show(.settings)
            main.appearance.pick = .dock
            settle(0.8)
            expectNoProblems(window, "settings, Dock with Speeds")
            let stops = KeyboardTour.walk(window).stops
            let matching = stops.indices.filter { stops[$0].name == L("Appearance") }
            guard matching.count == 1, let index = matching.first else {
                Check.expectTrue(false, "not one Appearance stop among \(stops)")
                return
            }
            window.makeFirstResponder(nil)
            for _ in 0...index { KeyboardTour.press(.tab, in: window, settle: 0.05) }
            let focused = KeyboardTour.focused(in: window)
            Check.expectEqual(focused?.role, "AXRadioGroup", "Appearance isn't one switch")
            Check.expectEqual(focused?.value, DockAppearance.system.label, "VoiceOver doesn't hear the choice")
            setting.dockAppearance = .dark
            settle(0.3)
            Check.expectEqual(KeyboardTour.focused(in: window)?.value, DockAppearance.dark.label,
                              "VoiceOver doesn't hear the new choice")
        }

        // Every switch in Settings (#830): one stop whose choice ← and →
        // change, as the toolbar's do, and VoiceOver hears the new one. Real
        // keys in a VM found SwiftUI's segmented Picker moved a ring between
        // its choices and only Space chose one; `SettingsSwitch` is the
        // toolbar's control. The keys go through the window, as a real key comes.
        let placement = AppPlacementSetting.shared
        // Settings' are in Appearance's panels (#936): the Dock's, and Live
        // speed's.
        let settingsSwitches: [(section: MainSection, name: String, start: () -> Void, choice: () -> String)] = [
            (.settings, L("Show NetworkMonitor in"), { placement.placement = .menuBar; main.appearance.pick = .dock },
             { placement.placement.label }),
            (.settings, L("Dock icon shows"), {
                placement.placement = .dock
                placement.dockChoice = .shows(.live)
                main.appearance.pick = .dock
            }, { placement.dockChoice.label }),
            (.settings, L("Appearance"), {
                placement.placement = .dock
                placement.dockIcon = .speeds
                placement.dockAppearance = .system
                main.appearance.pick = .dock
            }, { placement.dockAppearance.label }),
            (.settings, L("Show speeds in"), {
                model.speedTest.unit = SpeedUnit.allCases[0]
                main.appearance.pick = .part(.live)
            }, { model.speedTest.unit.label }),
            (.settings, L("Speed on top"), {
                placement.placement = .menuBar
                model.menuBarColors.uploadFirst = false
                main.appearance.pick = .part(.live)
            }, { model.menuBarColors.uploadFirst ? L("Upload") : L("Download") }),
            (.connections, L("Opens with"), { connections.layout = .list }, { connections.layout.label }),
            (.connections, L("Let apps connect"), { model.firewall.mode = .anywhere }, {
                switch model.firewall.mode {
                case .anywhere: return L("Anywhere")
                case .ask: return L("Ask Me")
                case .onlyAllowed: return L("Only Where I Allow")
                }
            }),
        ]
        for control in settingsSwitches {
            let page = control.section == .settings ? "settings" : "\(control.section.rawValue) › settings"
            Check.test("the main window › \(page) › \(control.name) is one stop whose choice ← and → change (#830)") {
                // Each mode's own Dock icon, not the one `dockIcon` reads for
                // the mode at hand, which Menu bar's setter leaves as it is.
                let before = (placement.placement, (placement.dockIconInDock, placement.dockIconInBoth),
                              placement.dockAppearance, model.speedTest.unit,
                              model.menuBarColors.uploadFirst, connections.layout, model.firewall.mode)
                let shows = placement.dockShows
                defer {
                    placement.dockShows = shows
                    placement.placement = before.0
                    (placement.dockIconInDock, placement.dockIconInBoth) = before.1
                    placement.dockAppearance = before.2
                    model.speedTest.unit = before.3
                    model.menuBarColors.uploadFirst = before.4
                    connections.layout = before.5
                    model.firewall.mode = before.6
                }
                control.start()
                if control.section == .settings {
                    main.show(.settings)
                } else {
                    main.show(control.section)
                    main.showSettings()
                }
                settle(0.8)
                let stops = KeyboardTour.walk(window).stops
                let matching = stops.indices.filter { stops[$0].name == control.name && stops[$0].role == "AXRadioGroup" }
                guard matching.count == 1, let index = matching.first else {
                    Check.expectTrue(false, "not one \(control.name) switch among \(stops)")
                    return
                }
                window.makeFirstResponder(nil)
                for _ in 0...index { KeyboardTour.press(.tab, in: window, settle: 0.05) }
                let first = control.choice()
                Check.expectEqual(KeyboardTour.focused(in: window)?.value, first, "VoiceOver doesn't hear the choice")
                KeyboardTour.press(.right, in: window, throughWindow: true)
                Check.expectTrue(control.choice() != first, "→ didn't change the choice")
                Check.expectEqual(KeyboardTour.focused(in: window)?.value, control.choice(),
                                  "VoiceOver doesn't hear the new choice")
                KeyboardTour.press(.left, in: window, throughWindow: true)
                Check.expectEqual(control.choice(), first, "← didn't change it back")
            }
        }

        // Refresh speeds every (#808): one stop, a slider, its value in
        // words, and ← and → move it a position at a time (a stepped slider:
        // without the step, an arrow moved it less than half a position, and
        // it stayed where it was).
        Check.test("the main window › settings › Refresh speeds every: one slider stop, moved a position by ← and →") {
            let setting = model.speedRefresh
            let before = setting.refresh
            defer { setting.refresh = before }
            setting.refresh = .auto
            main.show(.settings)
            main.appearance.pick = .part(.live)
            settle(0.8)
            let stops = KeyboardTour.walk(window).stops
            let matching = stops.indices.filter { stops[$0].name == L("Refresh speeds every") }
            guard matching.count == 1, let index = matching.first else {
                Check.expectTrue(false, "not one Refresh speeds every stop among \(stops)")
                return
            }
            window.makeFirstResponder(nil)
            for _ in 0...index { KeyboardTour.press(.tab, in: window, settle: 0.05) }
            let focused = KeyboardTour.focused(in: window)
            Check.expectEqual(focused?.role, "AXSlider", "Refresh speeds every isn't a slider")
            Check.expectEqual(focused?.value, SpeedRefresh.auto.spoken, "VoiceOver doesn't hear Auto")
            KeyboardTour.press(.right, in: window, throughWindow: true)
            Check.expectEqual(setting.refresh, SpeedRefresh(position: 1), "→ from Auto isn't 1.0 s")
            Check.expectEqual(KeyboardTour.focused(in: window)?.value, SpeedRefresh(position: 1).spoken,
                              "VoiceOver doesn't hear the new value")
            KeyboardTour.press(.right, in: window, throughWindow: true)
            Check.expectEqual(setting.refresh, SpeedRefresh(position: 2), "→ again isn't 1.1 s")
            KeyboardTour.press(.left, in: window, throughWindow: true)
            KeyboardTour.press(.left, in: window, throughWindow: true)
            Check.expectEqual(setting.refresh, .auto, "← didn't go back to Auto")
        }

        // The helper's own section on the Network page, with Hotspot mode
        // off (#848): its button reached and named, in each state.
        Check.test("the main window › network with the helper's section: every control reached (#848)") {
            defer { metering.previewHelper(nil) }
            for (state, button) in [(HelperInstaller.State.missing, L("Allow Helper…")),
                                    (.waitingForApproval, L("Open System Settings"))] {
                metering.previewHelper(state)
                main.show(.network)
                settle(0.8)
                expectNoProblems(window, "network, helper \(state)")
                let stops = KeyboardTour.walk(window).stops.compactMap(\.name)
                Check.expectTrue(stops.contains(button), "Tab never reaches \(button): \(stops)")
            }
        }

        // The data limit (#1012): its switch, amount and day are stops.
        #if DEBUG
        Check.test("the main window › network with a data limit: every control reached (#1012)") {
            model.showConnectionForPictures(ConnectionStatus.make(
            network: NetworkFingerprint(id: "gw:phone", kind: .hotspot, gatewayMAC: "phone", defaultLabel: "Hotspot",
                                        isExpensive: true, isConstrained: false),
            verdict: .expensive, name: "My phone"))
            model.limits.preview(DataLimitUsage(limit: DataLimit(gigabytes: 10), used: 6_120_328_397,
                                                period: DateInterval(start: Date(), duration: 86_400)))
            defer {
                model.limits.preview(nil)
                model.refreshHeader()
            }
            main.show(.network)
            settle(0.8)
            expectNoProblems(window, "network with a data limit")
            let stops = KeyboardTour.walk(window).stops.compactMap(\.name)
            for name in [L("Save data on this network"), L("Set a limit"), L("Limit in gigabytes a month"), L("Starts again on day")] {
                Check.expectTrue(stops.contains(name), "Tab never reaches \(name): \(stops)")
            }
        }
        #endif

        // Rules (#592), with rules in them: each rule's menu, Show and −
        // are stops of their own, named after the rule, and the bar above
        // and the line below are reached.
        Check.test("the main window › connections and ads › rules: each stop named, once, every control reached") {
            let rule = FirewallRule(subject: .company, key: "Meta", title: "Meta", action: .block)
            let adRule = AdRule(kind: .alwaysBlock, site: "tracker.example")
            let hidden = HideRule(site: "news.example", selector: "div.promo-unit")
            model.firewall.add(rule)
            model.firewall.add(adRule)
            model.firewall.add(hidden)
            defer {
                model.firewall.remove(rule)
                model.firewall.remove(adRule)
                model.firewall.remove(hidden)
                connections.showsRules = false
                main.ads.select(.overview)
            }
            main.show(.connections)
            connections.showsRules = true
            settle(0.8)
            expectNoProblems(window, "connections rules")
            main.show(.ads)
            main.ads.select(.rules)
            settle(0.8)
            expectNoProblems(window, "ads rules")
        }

        // Enhanced ad blocking on (#685): Apps… and Try Again… reached in Ads'
        // settings, and every control of its two sheets.
        Check.test("the main window › ads › settings with Enhanced ad blocking on: each stop named, every control reached") {
            let before = model.firewall.enhancedBlocking
            model.firewall.enhancedBlocking.isOn = true
            model.firewall.enhancedBlocking.pinnedApps = ["com.example.pinning"]
            model.enhanced.preview(.needsApproval)
            defer {
                model.firewall.enhancedBlocking = before
                model.enhanced.preview(.off)
            }
            main.show(.ads)
            main.showSettings()
            settle(0.8)
            expectNoProblems(window, "ads settings, enhanced on")
            for (title, sheet) in [("Turn on Enhanced ad blocking", AnyView(EnhancedApprovalSheet(enhanced: model.enhanced))),
                                   ("Apps it reaches", AnyView(EnhancedAppsSheet(enhanced: model.enhanced,
                                                                                 firewall: model.firewall)))] {
                let sheetWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 520), styleMask: [.titled],
                                           backing: .buffered, defer: false)
                sheetWindow.title = title
                sheetWindow.contentView = NSHostingView(rootView: sheet.localizedRoot())
                place(sheetWindow)
                settle(0.6)
                expectNoProblems(sheetWindow, title)
                sheetWindow.orderOut(nil)
            }
        }

        Check.test("the sidebar is one stop, named, that ↑ and ↓ move through") {
            main.show(.history)
            settle(0.8)
            window.makeFirstResponder(nil)
            KeyboardTour.press(.tab, in: window)
            let stop = KeyboardTour.focused(in: window)
            Check.expectEqual(stop?.name, L("Sections"), "Tab's first stop: \(String(describing: stop))")
            Check.expectEqual(stop?.value, MainSection.history.title, "the sidebar doesn't say which section")
            KeyboardTour.press(.down, in: window)
            Check.expectEqual(main.section, .connections, "↓ didn't move to Connections")
            Check.expectEqual(KeyboardTour.focused(in: window)?.value, MainSection.connections.title,
                              "the sidebar doesn't say the section ↓ chose")
            KeyboardTour.press(.up, in: window)
            Check.expectEqual(main.section, .history, "↑ didn't move back to Usage History")
            let stops = KeyboardTour.walk(window).stops
            Check.expectTrue(!stops.contains { $0.name == MainSection.connections.title },
                             "a section in the sidebar is a Tab stop of its own: \(stops)")
        }

        Check.test("a switch is one stop whose choice ← and → change") {
            main.show(.history)
            settle(0.8)
            let stops = KeyboardTour.walk(window).stops
            guard let index = stops.firstIndex(where: { $0.name == L("Show") && $0.role == "AXTabGroup" }) else {
                Check.expectTrue(false, "no Show switch among \(stops)")
                return
            }
            window.makeFirstResponder(nil)
            for _ in 0...index { KeyboardTour.press(.tab, in: window, settle: 0.05) }
            let before = historyModel.tab
            Check.expectEqual(KeyboardTour.focused(in: window)?.value, before.label, "VoiceOver doesn't hear the choice")
            KeyboardTour.press(.right, in: window)
            Check.expectTrue(historyModel.tab != before, "→ didn't change the choice")
            Check.expectEqual(KeyboardTour.focused(in: window)?.value, historyModel.tab.label,
                              "VoiceOver doesn't hear the new choice")
            KeyboardTour.press(.left, in: window)
            Check.expectEqual(historyModel.tab, before, "← didn't change it back")
        }

        // The toolbar's View in Usage History and Ads and Trackers, and Ads'
        // Sites · Apps (#524, checked for #525): one stop each, whose choice
        // ← and → change, and VoiceOver hears the new one.
        // Connections' View and each Period too, the same control.
        let switches: [(section: MainSection, name: String, role: String, choice: () -> String)] = [
            (.history, L("View"), "AXRadioGroup", { historyModel.layout.label }),
            (.ads, L("View"), "AXRadioGroup", { adsModel.layout.label }),
            (.ads, L("Group by"), "AXTabGroup", { adsModel.grouping.label }),
            (.connections, L("View"), "AXRadioGroup", { connections.layout.label }),
            // Map | Chart in the pane's corner (#798).
            (.connections, L("Map or chart"), "AXTabGroup", { connections.pane.label }),
            (.history, L("Period"), "AXRadioGroup", { historyModel.scale.label }),
            // The heading's figures, the switch between them (#955). With
            // nothing recorded, each reads as its zero.
            (.history, L("Download or upload"), "AXTabGroup", {
                switch historyModel.direction {
                case .both: return L("%@ in all", ByteFormat.bytes(historyModel.report.total))
                case .down: return L("↓ %@ downloaded", ByteFormat.bytes(historyModel.report.bytesIn))
                case .up:   return L("↑ %@ uploaded", ByteFormat.bytes(historyModel.report.bytesOut))
                }
            }),
            // Who opened the connections, on the date's line (#955).
            (.connections, L("Started by"), "AXTabGroup", {
                switch connections.startedBy {
                case .anyone:  return L("Anyone")
                case .thisMac: return L("This Mac")
                case .others:  return L("Others (%@)", String(connections.deviceCount))
                }
            }),
        ]
        for control in switches {
            Check.test("\(control.section.rawValue) › \(control.name) is one stop whose choice ← and → change") {
                historyModel.layout = .both
                adsModel.layout = .both
                connections.layout = .both
                historyModel.scale = .day
                main.show(control.section)
                settle(0.8)
                let stops = KeyboardTour.walk(window).stops
                let matching = stops.indices.filter { stops[$0].name == control.name && stops[$0].role == control.role }
                guard matching.count == 1, let index = matching.first else {
                    Check.expectTrue(false, "not one \(control.name) stop among \(stops)")
                    return
                }
                window.makeFirstResponder(nil)
                for _ in 0...index { KeyboardTour.press(.tab, in: window, settle: 0.05) }
                let before = control.choice()
                Check.expectEqual(KeyboardTour.focused(in: window)?.value, before, "VoiceOver doesn't hear the choice")
                KeyboardTour.press(.right, in: window)
                settle(0.3)
                let changed = control.choice()
                Check.expectTrue(changed != before, "→ didn't change the choice")
                // A choice that narrows adds the Showing only line, which moves
                // the switch down (#955). It keeps the keyboard, as ← shows, but
                // SwiftUI's view for its focus stays where it was, so there the
                // tour finds the switch by its name instead.
                let moved = historyModel.direction != .both || connections.startedBy != .anyone
                if !moved {
                    Check.expectEqual(KeyboardTour.focused(in: window)?.value, changed,
                                      "VoiceOver doesn't hear the new choice")
                }
                KeyboardTour.press(.left, in: window)
                Check.expectEqual(control.choice(), before, "← didn't change it back")
                guard moved else { return }
                settle(0.3)
                KeyboardTour.press(.right, in: window)
                settle(0.3)
                Check.expectEqual(KeyboardTour.walk(window).stops.first { $0.name == control.name }?.value, changed,
                                  "VoiceOver doesn't hear the new choice")
                historyModel.direction = .both
                connections.startedBy = .anyone
            }
        }

        Check.test("⌘F opens search, Escape clears it then closes it, and focus goes back where it was") {
            main.show(.history)
            settle(0.8)
            // On a busy Mac the window can take longer to be ready for Tab (#1031).
            var before = KeyboardTour.focused(in: window)
            for _ in 0..<5 {
                window.makeFirstResponder(nil)
                for _ in 0..<3 { KeyboardTour.press(.tab, in: window, settle: 0.05) }
                before = KeyboardTour.focused(in: window)
                if before != nil { break }
                settle(0.5)
            }
            Check.expectTrue(before != nil, "Tab reached nothing in Usage History")
            main.beginSearch()
            settle(0.8)
            let search = main.history.search
            // A window narrower than its toolbar (a VM's small screen) drops
            // search out of it, and ⌘F has nothing to open (#678).
            guard search.field.window === window else {
                Check.expectTrue(false, "search isn't in the toolbar: the window is \(Int(window.frame.width)) points wide, "
                                 + "on a screen \(Int(window.screen?.frame.width ?? 0)) wide")
                return
            }
            Check.expectTrue(search.field.currentEditor() != nil, "⌘F didn't put the cursor in search")
            search.field.currentEditor()?.insertText("Sa")
            settle(0.3)
            KeyboardTour.press(.escape, in: window)
            Check.expectEqual(search.field.stringValue, "", "the first Escape didn't clear the search")
            Check.expectTrue(search.isOpen, "the first Escape closed search rather than clearing it")
            KeyboardTour.press(.escape, in: window)
            Check.expectTrue(!search.isOpen, "the second Escape didn't close search")
            let after = KeyboardTour.focused(in: window)
            Check.expectTrue(after != nil && after?.name == before?.name && after?.role == before?.role,
                             "focus went to \(String(describing: after)), not back to \(String(describing: before))")
        }
        main.windowWillClose()
        window.orderOut(nil)

        let popover = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
                               styleMask: [.titled], backing: .buffered, defer: false)
        popover.title = "Popover keyboard"
        popover.contentView = NSHostingView(rootView: MenuBarPopoverView(
            model: model, onSettings: {}, onHistory: {}, onConnections: {}, onAds: {}))
        place(popover)
        for section in PopoverSection.allCases {
            Check.test("the popover › \(section.rawValue): each stop named, once, every control reached") {
                model.popoverSection = section
                settle(0.6)
                expectNoProblems(popover, "popover \(section.rawValue)")
            }
        }
        // The notice that the total may include your own network (#848).
        Check.test("the popover with the helper notice: Allow Helper reached and named (#848)") {
            model.popoverSection = .today
            model.previewHelperNotice(.allow)
            defer { model.previewHelperNotice(nil) }
            settle(0.6)
            expectNoProblems(popover, "popover with the helper notice")
            let stops = KeyboardTour.walk(popover).stops.compactMap(\.name)
            Check.expectTrue(stops.contains(L("Allow Helper")), "Tab never reaches Allow Helper: \(stops)")
        }
        // The Virtual machines row (#856): its ⓘ is a stop of its own, named,
        // as Settings' are, and the row's name is no stop.
        Check.test("the popover with the Virtual machines row: its ⓘ reached and named (#856)") {
            store.recordInterface(bytesIn: 300_000_000, bytesOut: 10_000_000)
            store.recordVirtualMachines(ByteCounts(bytesIn: 250_000_000, bytesOut: 5_000_000))
            model.setPopoverOpen(true)
            model.popoverSection = .today
            // Today's apps, whatever an earlier test left chosen.
            let shown = (model.glance.period, model.glance.dataGrouping)
            (model.glance.period, model.glance.dataGrouping) = (.today, .apps)
            defer {
                (model.glance.period, model.glance.dataGrouping) = shown
                model.setPopoverOpen(false)
            }
            settle(0.6)
            expectNoProblems(popover, "popover with the Virtual machines row")
            let stops = KeyboardTour.walk(popover).stops.compactMap(\.name)
            Check.expectTrue(stops.contains(L("Explanation")), "Tab never reaches the row's ⓘ: \(stops)")
        }
        model.popoverSection = .today
        popover.orderOut(nil)
    }
}

/// One of each problem the tour looks for: a switch whose choices are stops
/// as well as the switch, and a focusable picture with no name.
private struct FaultyKeyboardView: View {
    var body: some View {
        VStack {
            HStack {
                Button("One") {}.buttonStyle(.plain)
                Button("Two") {}.buttonStyle(.plain)
            }
            .padding(4)
            .focusable()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Switch")
            Button {} label: { Image(systemName: "gearshape.fill") }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
        }
    }
}
