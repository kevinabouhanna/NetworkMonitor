import FirewallPolicy
import Foundation
@testable import NetworkMonitorCore

/// Switching features off (#1045): what goes, what stops, and what's kept.
func runFeatureTests() {
    func temporary(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("features-\(name)-\(UUID().uuidString)")
    }
    func remove(_ url: URL) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
    }
    /// Every mix of the four, as the ones that are off.
    let mixes: [Set<Feature>] = (0..<(1 << Feature.allCases.count)).map { bits in
        Set(Feature.allCases.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element))
    }
    func switches(_ name: String, off: Set<Feature> = []) -> FeatureSwitches {
        let features = FeatureSwitches(defaults: Check.defaults(name))
        for feature in off { features.set(feature, false) }
        return features
    }

    Check.suite("Switching features off (#1045)") {
        Check.test("all of them are on until one is switched off, so an update changes nothing") {
            let defaults = Check.defaults("features-update")
            let features = FeatureSwitches(defaults: defaults)
            Check.expectEqual(features.off, [])
            Check.expectFalse(features.wasChosen)
            let layout = PopoverLayout(defaults: defaults, features: features)
            Check.expectEqual(layout.rows, PopoverSection.allCases)
            features.set(.connections, false)
            Check.expectEqual(FeatureSwitches(defaults: defaults).off, [.connections], "kept for the next launch")
            features.set(.connections, true)
            Check.expectTrue(FeatureSwitches(defaults: defaults).wasChosen, "all on again is a choice too")
        }

        Check.test("in every mix, the popover, the menu bar and the Dock show only what's on") {
            for off in mixes {
                let defaults = Check.defaults("features-shown")
                let features = switches("features-shown-switches", off: off)
                let layout = PopoverLayout(defaults: defaults, features: features)
                Check.expectEqual(Set(layout.rows), Set(PopoverSection.allCases.filter { features.isOn($0.feature) }), "\(off)")
                Check.expectTrue(layout.isShown(.live), "\(off): always something to open on")
                Check.expectTrue(layout.isShown(layout.opening), "\(off)")
                let placement = AppPlacementSetting(defaults: defaults, features: features)
                for part in MenuBarPart.allCases { placement.setPart(part, shown: true) }
                Check.expectEqual(placement.partsShown, Set(MenuBarPart.allCases.filter { features.isOn($0.feature) }), "\(off)")
                Check.expectEqual(placement.partChoices.count, placement.partsShown.count, "\(off)")
                for shows in DockShows.allCases {
                    placement.dockShows = shows
                    Check.expectEqual(placement.dockShown, features.isOn(shows.feature) ? shows : .live, "\(off), \(shows)")
                }
                Check.expectTrue(placement.dockChoices.contains(.appIcon))
                Check.expectEqual(placement.dockChoices.count,
                                  DockShows.allCases.filter { features.isOn($0.feature) }.count + 1, "\(off)")
                // Back on, as it was.
                for feature in off { features.set(feature, true) }
                Check.expectEqual(layout.rows, PopoverSection.allCases, "\(off)")
                Check.expectEqual(placement.partsShown, Set(MenuBarPart.allCases), "\(off)")
                Check.expectEqual(placement.dockShown, DockShows.allCases.last, "\(off)")
            }
        }

        Check.test("moving a popover button steps over the views that are off, and Appearance leaves their options") {
            let features = switches("features-move", off: [.connections])
            let layout = PopoverLayout(defaults: Check.defaults("features-move-layout"), features: features)
            Check.expectEqual(layout.buttons, [.today, .blocked, .connection])
            layout.move(.blocked, by: -1)
            Check.expectEqual(layout.buttons, [.blocked, .today, .connection])
            Check.expectFalse(layout.canMove(.blocked, by: -1))
            features.set(.connections, true)
            features.set(.history, false)
            layout.move(.blocked, by: 1)
            Check.expectEqual(layout.buttons, [.companies, .blocked, .connection])

            let state = AppearanceState()
            state.pick = .popover(.today)
            state.leaveWhatsOff(parts: [.live], views: layout.rows)
            Check.expectEqual(state.pick, .part(.live))
            state.pick = .part(.data)
            state.leaveWhatsOff(parts: [.live], views: layout.rows)
            Check.expectEqual(state.pick, .part(.live))
            state.pick = .popover(.blocked)
            state.leaveWhatsOff(parts: [.live], views: layout.rows)
            Check.expectEqual(state.pick, .popover(.blocked), "still on: kept")
        }

        Check.test("a feature that's off asks for nothing from the filter") {
            let filter = FilterController()
            filter.showForPictures(.off)
            Check.expectTrue(PermissionNotice.filter(filter, for: .adBlocking) != nil)
            filter.setNeeded(true, off: [.ads])
            Check.expectTrue(PermissionNotice.filter(filter, for: .adBlocking) == nil)
            Check.expectTrue(PermissionNotice.filter(filter, for: .rules) != nil, "Connections is still on")
            filter.setNeeded(false, off: [.ads, .connections])
            Check.expectTrue(PermissionNotice.filter(filter, for: .rules) == nil)
            filter.turnOn()
            Check.expectEqual(filter.state, .off, "nothing on needs it")
        }

        Check.test("with a view on top or alone in the popover switched off, it opens on Live") {
            let features = switches("features-top")
            let layout = PopoverLayout(defaults: Check.defaults("features-top-layout"), features: features)
            layout.setTop(.today)
            Check.expectEqual(layout.opening, .today)
            features.set(.history, false)
            Check.expectTrue(layout.isShown(layout.opening) && layout.opening != .today)
            features.set(.history, true)
            for section in PopoverSection.allCases where section != .connection { layout.setShown(section, false) }
            Check.expectFalse(layout.isShown(.live))
            features.set(.network, false)
            Check.expectEqual(layout.opening, .live)
            Check.expectTrue(layout.isShown(.live))
        }

        Check.test("in every mix, only what's on is written, and what was saved stays") {
            let now = Date(timeIntervalSince1970: 1_792_573_800)
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let home = NetworkFingerprint(id: "A", kind: .wifi, gatewayMAC: "A", defaultLabel: "Net A",
                                          isExpensive: false, isConstrained: false)
            let app = AppIdentity(key: "/Applications/FeatureTest.app", displayName: "FeatureTest",
                                  bundlePath: "/Applications/FeatureTest.app", isSystem: false, parent: nil)
            let day = HistoryPeriod(scale: .day, containing: now, calendar: calendar)
            func use(_ history: UsageHistory, at time: Date) {
                history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: time)
                history.recordApps([(app, 1_000, 0)],
                                   servers: [app.key: ["203.0.113.7": ByteCounts(bytesIn: 1_000, bytesOut: 0)]], now: time)
                history.recordListBlocks([(app, "ads.example", "ads")], now: time)
                history.flush(now: time)
            }
            for off in mixes {
                let url = temporary("history.sqlite"); defer { remove(url) }
                let history = UsageHistory(databaseURL: url, calendar: calendar)
                history.join(home, label: "A", switched: false, now: now)
                use(history, at: now)
                history.records = UsageHistory.Records(usage: !off.contains(.history), servers: !off.contains(.connections),
                                                       ads: !off.contains(.ads))
                use(history, at: now + 60)
                let start = day.interval.start, end = day.interval.end
                Check.expectEqual(history.report(for: day).total, off.contains(.history) ? 1_000 : 2_000, "\(off): usage")
                let servers = history.servers(from: start, to: end).reduce(Int64(0)) { $0 + $1.bytesIn }
                Check.expectEqual(servers, off.contains(.connections) ? 1_000 : 2_000, "\(off): servers")
                Check.expectEqual(history.listBlockCount(from: start, to: end), off.contains(.ads) ? 1 : 2, "\(off): ads")
                history.records = UsageHistory.Records()
                use(history, at: now + 120)
                Check.expectEqual(history.report(for: day).total, off.contains(.history) ? 2_000 : 3_000, "\(off): on again")
            }
        }

        Check.test("in every mix, the filter gets only the rules of what's on, and runs only when needed") {
            let full = FirewallPolicy(mode: .ask, pausesUpdates: true, lists: [.ads], blocksEverything: true,
                                      adRules: [], downloadedLists: ["one"], threatLists: ["one"])
            for off in mixes {
                let policy = full.without(off)
                Check.expectEqual(policy.blocksEverything, !off.contains(.connections), "\(off)")
                Check.expectEqual(policy.mode, off.contains(.connections) ? .anywhere : .ask, "\(off)")
                Check.expectEqual(policy.lists.isEmpty, off.contains(.ads), "\(off)")
                Check.expectEqual(policy.downloadedLists.isEmpty && policy.threatLists.isEmpty, off.contains(.ads), "\(off)")
                Check.expectEqual(policy.pausesUpdates, !off.contains(.network), "\(off)")
                Check.expectEqual(policy.enhancedBlocking, full.enhancedBlocking, "\(off): its certificate is kept")
                for saves in [false, true] {
                    for encrypts in [false, true] {
                        let needed = !off.contains(.ads) || !off.contains(.connections) || encrypts
                            || (saves && !off.contains(.network))
                        Check.expectEqual(FeatureSwitches.needsFilter(off: off, savesData: saves, encryptsLookups: encrypts),
                                          needed, "\(off), saving \(saves), lookups \(encrypts)")
                    }
                }
            }
        }

        Check.test("setup and Finish setting up offer only what the features on can use") {
            for off in mixes {
                Check.expectEqual(SetupChecklist.hasAny(filter: .off, wifi: .allowed, helper: nil, off: off),
                                  !off.contains(.ads) || !off.contains(.connections), "\(off): the filter")
                Check.expectEqual(SetupChecklist.hasAny(filter: .on, wifi: .denied, helper: nil, off: off),
                                  !off.contains(.history), "\(off): Wi-Fi names")
                Check.expectEqual(SetupChecklist.hasAny(filter: .on, wifi: .allowed, helper: .allow, off: off),
                                  !off.contains(.history) || !off.contains(.network), "\(off): the helper")
            }
        }

        func world(_ name: String, enabled: Bool = false, _ body: (MonitorViewModel, FakeSuppressor, UsageStore) -> Void) {
            let dir = temporary(name)
            defer { try? FileManager.default.removeItem(at: dir) }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"),
                                   history: UsageHistory(databaseURL: dir.appendingPathComponent("history.sqlite")))
            store.setCurrentNetwork(NetworkFingerprint.make(kind: .hotspot, gatewayMAC: "00:00:5e:00:53:64",
                                                            interfaceName: "en0", isExpensive: true, isConstrained: false))
            let defaults = Check.defaults("features-" + name)
            defaults.set(enabled, forKey: MeteringController.enabledKey)
            let fake = FakeSuppressor()
            let metering = MeteringController(store: store,
                                              journal: SuppressionJournal(url: dir.appendingPathComponent("journal.json")),
                                              suppressors: [fake], defaults: defaults)
            let model = MonitorViewModel(store: store, metering: metering,
                                         features: FeatureSwitches(defaults: defaults))
            let lists = model.firewall.lists
            defer { model.firewall.lists = lists }
            body(model, fake, store)
        }

        Check.test("the filter is switched only on what's known, and stops asking once nothing needs it (#1057)") {
            typealias Filter = FilterController
            func settling(_ state: Filter.State, needed: Bool, known: Bool = true, resting: Bool = false) -> Filter.Settling {
                Filter.settling(state: state, isNeeded: needed, isKnown: known, isResting: resting)
            }
            Check.expectEqual(settling(.waitingForApproval, needed: false), .stopAsking)
            Check.expectEqual(settling(.on, needed: false), .switchOff)
            Check.expectEqual(settling(.starting, needed: false), .nothing, "each step ends by asking again")
            Check.expectEqual(settling(.off, needed: true, resting: true), .switchOn)
            Check.expectEqual(settling(.off, needed: true), .nothing, "one never turned on stays off")
            Check.expectEqual(settling(.off, needed: true, known: false, resting: true), .nothing, "only assumed, at launch")
            Check.expectEqual(settling(.on, needed: true, known: false), .nothing)
            for (state, needed, expected) in [(.off, true, .finishTurningOn), (.off, false, .nothing), (.on, true, .nothing)]
                as [(Filter.State, Bool, Filter.Settling)] {
                Check.expectEqual(Filter.settling(state: state, isNeeded: needed, isKnown: true, isResting: false,
                                                  allowedWhileUnneeded: true), expected, "allowed late, \(state), \(needed)")
            }

            let none: Set<Feature> = [.ads, .connections]
            func need(_ off: Set<Feature>, saves: Bool = false, _ encrypts: Bool?) -> [Bool] {
                let need = FeatureSwitches.filterNeed(off: off, savesData: saves, encryptsLookups: encrypts)
                return [need.needed, need.isKnown]
            }
            Check.expectEqual(need(none, nil), [true, false], "not known yet")
            Check.expectEqual(need(none, false), [false, true])
            Check.expectEqual(need(none, true), [true, true])
            Check.expectEqual(need([], nil), [true, true], "needed whatever lookups are")
            Check.expectEqual(need(none, saves: true, nil), [true, true])
        }

        Check.test("Encrypt lookups can wake a filter that's off only because nothing needs it (#1057)") {
            func can(_ state: FilterController.State, needed: Bool, resting: Bool) -> Bool {
                FilterController.canCarryLookups(state: state, isNeeded: needed, isResting: resting)
            }
            Check.expectTrue(can(.on, needed: true, resting: false))
            Check.expectTrue(can(.off, needed: false, resting: true))
            Check.expectFalse(can(.off, needed: false, resting: false), "never allowed: nothing to wake")
            Check.expectFalse(can(.off, needed: true, resting: false), "Turn On… is offered instead")
            Check.expectFalse(can(.waitingForApproval, needed: true, resting: false))
            Check.expectTrue(EncryptedLookups.canSwitch(.on, filterCanCarry: false), "on, it can always be switched off")
            Check.expectFalse(EncryptedLookups.canSwitch(.off, filterCanCarry: false))
            Check.expectFalse(EncryptedLookups.canSwitch(.starting, filterCanCarry: true))
        }

        Check.test("General offers ad blocking only while it's switched on (#1057)") {
            Check.expectEqual(SetupChecklist.off([], blocksAds: true), [])
            let off = SetupChecklist.off([], blocksAds: false)
            Check.expectEqual(off, [.ads])
            Check.expectEqual(SetupCopy.filterTitle(off: off), SetupCopy.websitesTitle)
            Check.expectTrue(SetupChecklist.hasAny(filter: .off, wifi: .allowed, helper: nil, off: off), "website names still are")
            Check.expectFalse(SetupChecklist.hasAny(filter: .off, wifi: .allowed, helper: nil,
                                                    off: SetupChecklist.off([.connections], blocksAds: false)))
        }

        Check.test("Block ads and trackers, in the settings of a switched-off feature, switches it on (#1057)") {
            world("ads-settings") { model, _, _ in
                let connections = ConnectionsViewModel(monitor: model, defaults: Check.defaults("features-ads-settings-window"))
                model.firewall.lists = [.ads]
                model.setFeature(.ads, false)
                connections.setBlocksAds(true)
                Check.expectTrue(model.features.isOn(.ads))
                Check.expectEqual(model.firewall.lists, [.ads], "the lists chosen are kept")
                connections.setBlocksAds(false)
                Check.expectTrue(model.firewall.lists.isEmpty)
                Check.expectTrue(model.features.isOn(.ads), "off, it's only the blocking")
                connections.setBlocksAds(true)
                Check.expectFalse(model.firewall.lists.isEmpty)
            }
        }

        Check.test("Network off undoes hotspot saving and its limit, and on brings both back") {
            world("network", enabled: true) { model, fake, _ in
                model.metering.start()
                Check.expectTrue(model.metering.isSuppressing)
                model.limits.networkDidChange()
                model.limits.setOn(true)
                Check.expectTrue(model.limits.isOn)
                model.setFeature(.network, false)
                Check.expectFalse(model.metering.isSuppressing, "still saving data")
                Check.expectEqual(fake.calls.last, "revert")
                Check.expectNil(model.limits.limit, "could still warn")
                Check.expectTrue(model.metering.isEnabled, "the setting itself is kept")
                model.setFeature(.network, true)
                Check.expectTrue(model.metering.isSuppressing)
                Check.expectTrue(model.limits.isOn, "the limit is as it was")
                // Usage History counts it: without it, no limit.
                model.setFeature(.history, false)
                Check.expectNil(model.limits.limit)
                Check.expectTrue(model.metering.isSuppressing, "saving data needs no history")
                model.setFeature(.history, true)
                Check.expectTrue(model.limits.isOn)
            }
        }

        Check.test("Usage History off stops the totals, and keeps the one there was") {
            world("history") { model, _, store in
                store.recordInterface(bytesIn: 500, bytesOut: 0)
                let before = store.currentBucket.internetTotal
                Check.expectEqual(before, 500)
                model.setFeature(.history, false)
                store.recordInterface(bytesIn: 700, bytesOut: 0)
                Check.expectEqual(store.currentBucket.internetTotal, before)
                model.setFeature(.history, true)
                store.recordInterface(bytesIn: 100, bytesOut: 0)
                Check.expectEqual(store.currentBucket.internetTotal, 600)
            }
        }

        Check.test("Ads and Trackers comes back with the lists it had, and turns on for someone new") {
            world("ads") { model, _, _ in
                model.firewall.lists = [.ads]
                model.setFeature(.ads, false)
                Check.expectEqual(model.firewall.lists, [.ads], "kept while it's off")
                Check.expectEqual(model.menuBarFigures.adsState, .off)
                model.setFeature(.ads, true, asks: false)
                Check.expectEqual(model.firewall.lists, [.ads])
                // Its blocking was already off: it stays so.
                model.firewall.lists = []
                model.setFeature(.ads, false)
                model.setFeature(.ads, true, asks: false)
                Check.expectTrue(model.firewall.lists.isEmpty)
                // Its blocking turned off in its settings, meanwhile.
                model.firewall.lists = [.ads]
                model.setFeature(.ads, false)
                model.firewall.setAdBlocking(false, network: nil)
                model.setFeature(.ads, true, asks: false)
                Check.expectTrue(model.firewall.lists.isEmpty, "switched off by the person, it stays off")
            }
            world("ads-new") { model, _, _ in
                model.firewall.lists = []
                model.prepareForSetup()
                Check.expectEqual(model.features.off, [.ads], "setup opens with everything picked but ad blocking")
                model.setFeature(.ads, true, asks: false)
                Check.expectFalse(model.firewall.lists.isEmpty, "picked, it blocks")
                model.firewall.lists = []
                model.prepareForSetup()
                Check.expectEqual(model.features.off, [], "chosen already: setup leaves it")
            }
            world("ads-blocking") { model, _, _ in
                model.firewall.lists = [.ads]
                model.prepareForSetup()
                Check.expectEqual(model.features.off, [], "blocking already: setup leaves it on")
            }
        }

        Check.test("with ads off no list is downloaded, and Block Everything is Connections'") {
            world("lists") { model, _, _ in
                model.firewall.lists = [.ads]
                let blockedEverything = model.firewall.blocksEverything
                defer { model.firewall.blocksEverything = blockedEverything }
                Check.expectTrue(model.wantsLists)
                model.setFeature(.ads, false)
                Check.expectFalse(model.wantsLists)
                model.firewall.blocksEverything = true
                Check.expectTrue(model.isBlockingEverything)
                model.setFeature(.connections, false)
                Check.expectFalse(model.isBlockingEverything)
                Check.expectTrue(model.firewall.blocksEverything, "kept for when it's back")
            }
        }
    }
}
