import AppKit
import SwiftUI
import FirewallPolicy
import NetworkMonitorCore

/// Pausing ad blocking from the menu bar (#600): the popover's Ads blocked
/// bar and the right-click menu share the window's pause, one setting.
func runPauseAdsTests() {
    let office = FirewallRules.CurrentNetwork(id: "router-office", name: "Office")

    func rules(_ name: String) -> FirewallRules {
        let rules = FirewallRules(defaults: Check.defaults(name), teamOf: { _ in nil })
        rules.lists = [.ads]
        return rules
    }

    Check.suite("Pause ad blocking from the menu bar (#600)") {
        Check.test("blocking, paused until a time, or off on this network") {
            let firewall = rules("pause-600-state")
            Check.expectEqual(firewall.listsState(on: office), .blocking)
            let now = Date()
            firewall.pauseListsForAnHour(now: now)
            Check.expectEqual(firewall.listsState(on: office), .paused(until: now.addingTimeInterval(3600)))
            firewall.resumeLists(on: office)
            Check.expectEqual(firewall.listsState(on: office), .blocking)

            firewall.pauseLists(on: office, true)
            Check.expectEqual(firewall.listsState(on: office), .offHere(network: "Office"))
            Check.expectEqual(firewall.listsState(on: nil), .blocking, "off on Office, not everywhere")
            firewall.resumeLists(on: office)
            Check.expectEqual(firewall.listsState(on: office), .blocking)
        }

        Check.test("a pause for a time is said first, and Resume ends it before the network's") {
            let firewall = rules("pause-600-both")
            firewall.pauseLists(on: office, true)
            firewall.pauseListsForAnHour()
            guard case .paused = firewall.listsState(on: office) else {
                Check.expectTrue(false, "a pause for a time wasn't said first: \(firewall.listsState(on: office))")
                return
            }
            firewall.resumeLists(on: office)
            Check.expectEqual(firewall.listsState(on: office), .offHere(network: "Office"))
            firewall.resumeLists(on: office)
            Check.expectEqual(firewall.listsState(on: office), .blocking)
        }

        Check.test("the popover's switch (#974): off keeps the lists to put back; on ends a pause and an off here") {
            let firewall = rules("switch-974")
            Check.expectTrue(firewall.blocksAds(on: office))
            firewall.setAdBlocking(false, network: office)
            Check.expectTrue(firewall.lists.isEmpty)
            Check.expectFalse(firewall.blocksAds(on: office))
            firewall.setAdBlocking(true, network: office)
            Check.expectEqual(firewall.lists, [.ads], "the lists that were on come back, not every list")
            firewall.pauseListsForAnHour()
            firewall.pauseLists(on: office, true)
            Check.expectFalse(firewall.blocksAds(on: office), "paused reads as off")
            firewall.setAdBlocking(true, network: office)
            Check.expectTrue(firewall.blocksAds(on: office), "on ends the pause and the off here")
            Check.expectEqual(firewall.listsState(on: office), .blocking)
            let fresh = rules("switch-974-fresh")
            fresh.lists = []
            fresh.setAdBlocking(true, network: nil)
            Check.expectEqual(fresh.lists, Set(BlocklistTopic.allCases), "never set up: every list")
        }

        Check.test("the popover's pauses: one at a time, and which is in use (#991)") {
            let firewall = rules("pause-991")
            firewall.lists = [.ads]
            Check.expectEqual(firewall.pauseChoice(on: office), nil)
            for choice in FirewallRules.PauseChoice.allCases + [.hour, .network, .tomorrow] {
                firewall.pause(choice, on: office)
                Check.expectEqual(firewall.pauseChoice(on: office), choice)
                Check.expectEqual(firewall.listsPausedNetworks.isEmpty, choice != .network, "\(choice): this network's")
                Check.expectEqual(firewall.listsPausedUntil == nil, choice == .network, "\(choice): the time's")
            }
            firewall.setAdBlocking(true, network: office)
            Check.expectEqual(firewall.pauseChoice(on: office), nil, "the switch ends it")
            Check.expectTrue(firewall.blocksAds(on: office))
        }

        Check.test("Until Tomorrow ends at the start of the next day") {
            let firewall = rules("pause-600-tomorrow")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Beirut")!
            let now = Date()
            firewall.pauseListsUntilTomorrow(calendar: calendar, now: now)
            let expected = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            Check.expectEqual(firewall.listsPausedUntil, expected)
            firewall.pauseLists(until: nil)
        }
    }

    // Reads a window, so in a VM while the screen is locked (#675).
    Check.windowSuite("Ad blocking's switch in the popover (#600, #974): its window") {
        Check.test("the switch names everything VoiceOver reads, and Tab reaches it and the pauses") {
            OutOfSight.startApp()
            KeyboardTour.start()
            defer { KeyboardTour.stop() }
            let firewall = rules("pause-600-bar")
            let filter = FilterController()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 60),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Ad blocking switch"
            window.setContentSize(NSSize(width: 320, height: 220))
            // As a build with the filter: this one may have none.
            window.contentView = NSHostingView(rootView: AdBlockingSwitch(firewall: firewall, filter: filter,
                                                                          network: office, canBlock: true) { on in
                firewall.setAdBlocking(on, network: office)
            })
            window.placeOutOfSight()
            defer { window.orderOut(nil) }
            let symbols: Set<String> = ["checkmark.shield.fill", "shield.slash"]

            for (state, button) in [("blocking", L("Pause for 1 Hour")), ("paused", L("Ad blocking")), ("off here", L("Ad blocking"))] {
                switch state {
                case "paused": firewall.pauseListsForAnHour()
                case "off here":
                    firewall.pauseLists(until: nil)
                    firewall.pauseLists(on: office, true)
                default: break
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                guard let problems = AccessibilityAudit.auditOwnWindow(titled: window.title, symbols: symbols) else {
                    Check.expectTrue(false, "couldn't read the switch's accessibility tree, \(state)")
                    continue
                }
                for problem in problems { Check.expectTrue(false, "\(state): \(problem.description)") }
                let outline = AccessibilityAudit.outlineOwnWindow(titled: window.title)
                Check.expectTrue(outline.contains { $0.contains("name=\(button)") },
                                 "\(state): no \(button) control in \(outline)")
                let tour = KeyboardTour.walk(window)
                for problem in KeyboardTour.problems(in: window, tour) {
                    Check.expectTrue(false, "\(state): \(problem)")
                }
            }
            firewall.resumeLists(on: office)
        }
    }
}
