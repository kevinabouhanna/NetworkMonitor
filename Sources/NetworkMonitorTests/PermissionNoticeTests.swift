import FirewallPolicy
import Foundation
import NetworkMonitorCore

// #868: a feature that's on but can't work says so, with the one button that
// fixes it.

func runPermissionNoticeTests() {
    Check.suite("A notice in every feature that's on but can't work (#868)") {

        Check.test("the content filter: a notice until it runs, none in a build that can't have it") {
            for feature: PermissionNotice.FilterFeature in [.adBlocking, .blockEverything, .rules] {
                Check.expectNil(PermissionNotice.filter(.on, for: feature), "\(feature) once it runs")
                Check.expectNil(PermissionNotice.filter(.unavailable, for: feature), "\(feature) without a filter")
                for state: FilterController.State in [.off, .failed("x"), .needsApplicationsFolder, .starting,
                                                      .waitingForApproval, .confirming] {
                    Check.expectNotNil(PermissionNotice.filter(state, for: feature), "\(feature), \(state)")
                }
            }
        }

        Check.test("nothing before the filter has said whether it was left on") {
            let filter = FilterController()
            // A test build has no filter: resolved at once, and unavailable.
            Check.expectTrue(filter.hasResolved)
            Check.expectNil(PermissionNotice.filter(filter, for: .adBlocking))
        }

        Check.test("its button does what the state needs, and waits when there's nothing to press") {
            let off = PermissionNotice.filter(.off, for: .adBlocking)
            Check.expectEqual(off?.action, .turnOnFilter)
            Check.expectEqual(off?.title, L("Ads aren't being blocked"))
            Check.expectEqual(PermissionNotice.filter(.failed("x"), for: .adBlocking)?.action, .turnOnFilter)
            Check.expectEqual(PermissionNotice.filter(.failed("x"), for: .adBlocking)?.button, L("Try Again"))
            Check.expectEqual(PermissionNotice.filter(.waitingForApproval, for: .rules)?.action, .openExtensionSettings)
            for state: FilterController.State in [.needsApplicationsFolder, .starting, .confirming] {
                let notice = PermissionNotice.filter(state, for: .blockEverything)
                Check.expectNil(notice?.button, "\(state)")
                Check.expectNil(notice?.action, "\(state)")
            }
        }

        #if DEBUG
        Check.test("on but silent, it says how to switch it off and on, until it isn't (#1096)") {
            let filter = FilterController()
            filter.showForPictures(.on, silent: true)
            for feature: PermissionNotice.FilterFeature in [.adBlocking, .blockEverything, .rules] {
                let notice = PermissionNotice.filter(filter, for: feature)
                Check.expectEqual(notice, PermissionNotice.silentFilter, "\(feature)")
                Check.expectEqual(notice?.action, .openNetworkSettings)
            }
            filter.showForPictures(.on)
            Check.expectNil(PermissionNotice.filter(filter, for: .adBlocking))
            filter.showForPictures(.on, silent: true)
            filter.flowsSeen(Data())
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            Check.expectFalse(filter.isSilent, "heard from again")
        }

        Check.test("every connection refused, it says how to tell the router from the filter (#1106)") {
            let filter = FilterController()
            filter.showForPictures(.on, refused: true)
            for feature: PermissionNotice.FilterFeature in [.adBlocking, .blockEverything, .rules] {
                Check.expectEqual(PermissionNotice.filter(filter, for: feature), PermissionNotice.refusedConnections, "\(feature)")
            }
            Check.expectTrue(filter.isFiltering, "the filter isn't blamed")
            filter.showForPictures(.on, silent: true, refused: true)
            Check.expectEqual(PermissionNotice.trouble(filter), PermissionNotice.silentFilter, "one notice at a time")
            filter.showForPictures(.on, refused: true)
            filter.flowsSeen(Data())
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            Check.expectNil(PermissionNotice.trouble(filter), "a connection got through")
        }
        #endif

        Check.test("each feature says what isn't happening, whatever the state") {
            let titles = [PermissionNotice.FilterFeature.adBlocking, .blockEverything, .rules].map {
                PermissionNotice.filter(.off, for: $0)?.title ?? ""
            }
            Check.expectEqual(Set(titles).count, 3, "\(titles)")
            Check.expectEqual(PermissionNotice.filter(.waitingForApproval, for: .rules)?.title,
                              PermissionNotice.filter(.off, for: .rules)?.title)
        }

        Check.test("Don't Allow is said, with Try Again; waiting offers Cancel (#869)") {
            for feature: PermissionNotice.FilterFeature in [.adBlocking, .blockEverything, .rules] {
                let refused = PermissionNotice.filter(.refused, for: feature)
                Check.expectEqual(refused?.detail, SetupCopy.refused)
                Check.expectEqual(refused?.button, L("Try Again"))
                Check.expectEqual(refused?.action, .turnOnFilter)
                let waiting = PermissionNotice.filter(.waitingForApproval, for: feature)
                Check.expectTrue(waiting?.cancels == true, "\(feature) waiting has Cancel")
                Check.expectTrue(waiting?.detail.hasPrefix(SetupCopy.waiting) == true, waiting?.detail ?? "")
                Check.expectFalse(PermissionNotice.filter(.off, for: feature)?.cancels ?? true, "\(feature) off has no Cancel")
            }
        }

        #if DEBUG
        Check.test("Cancel stops waiting for System Settings, and nothing else (#869)") {
            let filter = FilterController()
            filter.showForPictures(.waitingForApproval)
            filter.cancelWaiting()
            Check.expectFalse(filter.state == .waitingForApproval, "still waiting")
            filter.showForPictures(.on)
            filter.cancelWaiting()
            Check.expectEqual(filter.state, .on, "Cancel never switches off a running filter")
            filter.showForPictures(.starting)
            filter.cancelWaiting()
            Check.expectEqual(filter.state, .starting, "only waiting for System Settings is cancelled")
        }
        #endif

        Check.test("Hotspot mode without the helper, only while it's on and where the helper can run") {
            Check.expectNil(PermissionNotice.hotspotHelper(.missing, isAvailable: true, hotspotModeOn: false))
            Check.expectNil(PermissionNotice.hotspotHelper(.missing, isAvailable: false, hotspotModeOn: true))
            Check.expectNil(PermissionNotice.hotspotHelper(.current, isAvailable: true, hotspotModeOn: true))
            Check.expectEqual(PermissionNotice.hotspotHelper(.missing, isAvailable: true, hotspotModeOn: true)?.action,
                              .allowHelper)
            Check.expectEqual(PermissionNotice.hotspotHelper(.outdated, isAvailable: true, hotspotModeOn: true)?.action,
                              .allowHelper)
            Check.expectEqual(PermissionNotice.hotspotHelper(.waitingForApproval, isAvailable: true,
                                                             hotspotModeOn: true)?.action, .openHelperSettings)
        }

        Check.test("Wi-Fi names: asks macOS once, then sends you to System Settings") {
            Check.expectNil(PermissionNotice.wifiNames(.allowed))
            Check.expectEqual(PermissionNotice.wifiNames(.asking)?.action, .askLocation)
            Check.expectEqual(PermissionNotice.wifiNames(.denied)?.action, .openLocationSettings)
        }

        Check.test("Block Everything says it isn't blocking while the filter doesn't run") {
            Check.expectEqual(BlockEverythingCopy.line(filter: .on), L("Everything is blocked"))
            Check.expectEqual(BlockEverythingCopy.line(filter: .on, silent: true), BlockEverythingCopy.notBlocking, "silent (#1096)")
            Check.expectEqual(BlockEverythingCopy.line(filter: .off), BlockEverythingCopy.notBlocking)
            Check.expectEqual(BlockEverythingCopy.line(filter: .waitingForApproval), BlockEverythingCopy.notBlocking)
            Check.expectEqual(BlockEverythingCopy.line(filter: .unavailable), BlockEverythingCopy.notBlocking,
                              "a build without the filter blocks nothing")
            Check.expectEqual(BlockEverythingCopy.line(filter: .off, resolved: false), L("Everything is blocked"),
                              "not before the filter has said whether it runs")
        }

        Check.test("the login item is set up once, from Applications only (#871)") {
            Check.expectTrue(LoginItem.shouldSetUpAtLaunch(alreadySetUp: false, inApplications: true))
            Check.expectFalse(LoginItem.shouldSetUpAtLaunch(alreadySetUp: false, inApplications: false),
                              "a first launch from Downloads or the disk image registers nothing")
            Check.expectFalse(LoginItem.shouldSetUpAtLaunch(alreadySetUp: true, inApplications: true), "only once")
            Check.expectTrue(LoginItem.isInApplications(URL(fileURLWithPath: "/Applications/NetworkMonitor.app")))
            let own = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/NetworkMonitor.app")
            Check.expectTrue(LoginItem.isInApplications(own), "your own Applications folder counts")
            let downloads = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Downloads/NetworkMonitor.app")
            Check.expectFalse(LoginItem.isInApplications(downloads))
            Check.expectFalse(LoginItem.isInApplications(URL(fileURLWithPath: "/Volumes/NetworkMonitor/NetworkMonitor.app")))
        }

        Check.test("rules count as on with a rule, Only Allowed or Ask Me") {
            let defaults = Check.defaults("permission-notice-rules")
            let firewall = FirewallRules(defaults: defaults)
            Check.expectFalse(firewall.hasRulesToEnforce)
            firewall.mode = .ask
            Check.expectTrue(firewall.hasRulesToEnforce)
            firewall.mode = .anywhere
            firewall.add(FirewallRule(subject: .site, key: "example.com", title: "example.com", action: .block))
            Check.expectTrue(firewall.hasRulesToEnforce)
        }
    }
}
