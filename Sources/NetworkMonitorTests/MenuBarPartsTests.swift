import AppKit
import Foundation
@testable import NetworkMonitorCore

/// The menu bar in parts (#923): which parts show, what each counts and says,
/// its width, and its right-click menu changing what Settings shows.
func runMenuBarPartsTests() {
    let place = MenuBarFigureText.Place(kind: .wifi, isHotspot: false)
    let hotspot = MenuBarFigureText.Place(kind: .hotspot, isHotspot: true)
    let offline = MenuBarFigureText.Place(kind: .offline, isHotspot: false)
    let english = Locale(identifier: "en_US")
    let amounts = MenuBarFigureText.DataAmounts(today: 1_932_735_283, connection: 432_640_000,
                                                month: 41_016_655_052, allTime: 99_000_000_000)

    Check.suite("Menu bar parts") {
        Check.test("only Live speed shows after the update, and every part off leaves the app's icon") {
            let defaults = Check.defaults("menu-bar-parts")
            let setting = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(setting.parts, [.live], "nobody's menu bar changes with the update")
            Check.expectEqual(setting.itemsShown, [.live])
            Check.expectFalse(setting.liveShowsIcon)
            Check.expectNil(defaults.object(forKey: AppPlacementSetting.partsKey), "the default isn't saved")

            setting.setPart(.data, shown: true)
            setting.setPart(.connections, shown: true)
            Check.expectEqual(setting.itemsShown, [.live, .data, .connections], "any combination, each its own item")
            Check.expectEqual(AppPlacementSetting(defaults: defaults).parts, [.live, .data, .connections],
                              "kept across launches")

            setting.setPart(.live, shown: false)
            Check.expectEqual(setting.itemsShown, [.data, .connections], "Data used alone, without the speeds")
            Check.expectFalse(setting.drawsSpeedsInMenuBar)

            setting.parts = []
            Check.expectEqual(setting.itemsShown, [.live], "with every part off, the app's icon stays")
            Check.expectTrue(setting.liveShowsIcon)

            setting.placement = .dock
            Check.expectEqual(setting.itemsShown, [], "no parts in the menu bar in Dock mode")
            // While the placement is being switched, the app asks for the new
            // one: the setting still holds the old.
            Check.expectEqual(AppPlacementSetting.itemsShown(.menuBar, parts: [.data]), [.data])
            Check.expectEqual(AppPlacementSetting.itemsShown(.dock, parts: [.data]), [])
            Check.expectFalse(AppPlacementSetting.liveShowsIcon(.download, parts: [.live]),
                              "Download chosen, while the setting still says Icon")
            setting.placement = .menuBar
            setting.parts = [.live]
            Check.expectNil(defaults.object(forKey: AppPlacementSetting.partsKey), "back to the default, unsaved")
        }

        Check.test("Live speed shows both speeds, one, or the icon; Speed on top only with both") {
            let setting = AppPlacementSetting(defaults: Check.defaults("menu-bar-live"))
            setting.menuBarShows = .download
            Check.expectTrue(setting.drawsSpeedsInMenuBar)
            Check.expectFalse(setting.showsSpeeds, "one speed has nothing to put on top")
            setting.menuBarShows = .speeds
            Check.expectTrue(setting.showsSpeeds)
            Check.expectEqual(MenuBarShows.allCases, [.speeds, .download, .upload, .icon])
        }

        Check.test("each option is kept, and only while it isn't the default") {
            let defaults = Check.defaults("menu-bar-options")
            let setting = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(setting.dataCount, .today)
            Check.expectEqual(setting.dataNetworks, .all)
            setting.dataCount = .allTime
            setting.dataNetworks = .hotspots
            setting.adsSpan = .connection
            setting.connectionsCount = .countries
            setting.connectionsSpan = .connection
            let again = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(again.dataCount, .allTime)
            Check.expectEqual(again.dataNetworks, .hotspots)
            Check.expectEqual(again.adsSpan, .connection)
            Check.expectEqual(again.connectionsCount, .countries)
            Check.expectEqual(again.connectionsSpan, .connection)
            setting.dataCount = .today
            Check.expectNil(defaults.object(forKey: AppPlacementSetting.dataCountKey))
        }

        Check.test("Data used says the amount and what it counts") {
            let today = MenuBarFigureText.data(amounts, count: .today, networks: .all, place: place, locale: english)
            Check.expectEqual(today.figure, "1.8 GB")
            Check.expectEqual(today.label, "Today")
            Check.expectFalse(today.onHotspot)
            Check.expectEqual(today.spoken, "Today, 1.8 GB, on every network")
            Check.expectTrue(today.tooltip.contains("This connection: 412.6 MB"), today.tooltip)

            let visit = MenuBarFigureText.data(amounts, count: .connection, networks: .all, place: hotspot,
                                               locale: english)
            Check.expectEqual(visit.figure, "412.6 MB")
            Check.expectEqual(visit.label, "Hotspot")
            Check.expectTrue(visit.onHotspot, "Hotspot in the app's orange")

            let december = Date(timeIntervalSince1970: 1_797_800_000)  // 2026-12-18
            let month = MenuBarFigureText.data(amounts, count: .month, networks: .all, place: place,
                                               now: december, locale: english)
            Check.expectEqual(month.label, "Dec")

            let hotspots = MenuBarFigureText.data(amounts, count: .today, networks: .hotspots, place: place,
                                                  locale: english)
            Check.expectEqual(hotspots.label, "Hotspot")
            Check.expectTrue(hotspots.spoken.hasSuffix("on hotspots only"), hotspots.spoken)

            let away = MenuBarFigureText.data(amounts, count: .connection, networks: .all, place: offline,
                                              locale: english)
            Check.expectEqual(away.figure, "412.6 MB", "the last figure, kept")
            Check.expectEqual(away.label, "Offline")
            Check.expectTrue(away.dimmed)
        }

        Check.test("Ads blocked says Off and Paused as the popover does") {
            let off = MenuBarFigureText.ads(today: 0, connection: nil, span: .today, state: .off, place: place,
                                            locale: english)
            Check.expectEqual(off.figure, "Off")
            Check.expectTrue(off.dimmed)
            let until = Date(timeIntervalSince1970: 1_797_806_400)
            let paused = MenuBarFigureText.ads(today: 9, connection: nil, span: .today,
                                               state: .paused(until: until), place: place, locale: english)
            Check.expectEqual(paused.figure, "Paused")
            Check.expectTrue(paused.label.hasPrefix("to "), paused.label)
            let counting = MenuBarFigureText.ads(today: 12_345, connection: 37, span: .connection,
                                                 state: .blocking, place: place, locale: english)
            Check.expectEqual(counting.figure, "37")
            Check.expectEqual(counting.label, "Wi-Fi")
            Check.expectEqual(counting.spoken, "This connection, 37")
            Check.expectTrue(counting.tooltip.contains("12,345"), counting.tooltip)
        }

        Check.test("Connections counts connections, companies or countries") {
            let counts = MenuBarFigureText.ConnectionCounts(connections: 568, companies: 42, countries: 9)
            let figure = MenuBarFigureText.connections(counts, count: .companies, span: .today, place: place,
                                                       locale: english)
            Check.expectEqual(figure.figure, "42")
            Check.expectEqual(figure.label, "Today")
            Check.expectEqual(figure.spoken, "Companies, Today, 42")
            Check.expectTrue(figure.tooltip.contains("568 connections, 42 companies, 9 countries"), figure.tooltip)
        }

        // Done when 1: in Chinese too, from the app's table.
        Check.test("each part speaks the app's language") {
            Localization.shared.useTables(in: Check.repositoryRoot().appendingPathComponent("Resources/Localization"))
            Localization.shared.showForThisRun("zh-Hans")
            defer { Localization.shared.showForThisRun(Localization.source) }
            let chinese = Locale(identifier: "zh_Hans_CN")
            let today = MenuBarFigureText.data(amounts, count: .today, networks: .all, place: place, locale: chinese)
            Check.expectEqual(today.label, "今天")
            Check.expectEqual(today.spoken, "今天、1.8 GB、所有网络")
            let off = MenuBarFigureText.ads(today: 0, connection: nil, span: .today, state: .off, place: place,
                                            locale: chinese)
            Check.expectEqual(off.figure, "已关闭")
            Check.expectEqual(MenuBarPart.data.title, "已用流量")
            Check.expectEqual(MenuBarPart.live.hideTitle, "从菜单栏隐藏“实时网速”")
        }

        // Done when 3: nothing beside a part shifts as its figure grows.
        Check.test("each part keeps one width as its figure grows") {
            func figure(_ text: String, _ label: String) -> MenuBarFigure {
                MenuBarFigure(figure: text, label: label, spoken: "", tooltip: "")
            }
            let small = MenuBarPartImage.width(figure("0 B", "Today"), part: .data)
            let wide = MenuBarPartImage.width(figure("1023.9 MB", "Ethernet"), part: .data)
            Check.expectEqual(Double(small), Double(wide))
            let few = MenuBarPartImage.width(figure("3", "Today"), part: .ads)
            let many = MenuBarPartImage.width(figure("12,345", "Ethernet"), part: .ads)
            Check.expectEqual(Double(few), Double(many))
            let image = MenuBarPartImage.image(figure("1.8 GB", "Today"), part: .data)
            Check.expectEqual(Double(image.size.height), Double(MenuBarTitle.menuBarHeight),
                              "as tall as the readout")
            Check.expectFalse(image.isTemplate, "a template would lose the hotspot orange")
        }

        Check.test("one speed alone keeps one width") {
            func width(_ down: Double) -> Double {
                let readout = SpeedReadout(down: MenuBarTitle.downLine(down), up: MenuBarTitle.upLine(0), tints: .live)
                return Double(MenuBarPartImage.oneSpeed(readout, upload: false).size.width)
            }
            Check.expectEqual(width(0), width(123_456_789))
        }

        // Done when 2: an option chosen in a part's menu is the one Settings shows.
        Check.test("a part's right-click menu has its options, and choosing one changes the setting") {
            let setting = AppPlacementSetting(defaults: Check.defaults("menu-bar-menu"))
            setting.parts = [.live, .data]
            let colors = MenuBarColors(defaults: Check.defaults("menu-bar-menu-colors"))
            let figure = MenuBarFigureText.data(amounts, count: .today, networks: .all, place: place, locale: english)
            let items = MenuBarPartMenu.items(for: .data, setting: setting, colors: colors, unit: .bytes,
                                              setUnit: { _ in }, figure: figure, liveSpoken: "")
            Check.expectEqual(items.first?.title, figure.spoken, "it starts with what it shows, as a line to read")
            Check.expectFalse(items.first?.isEnabled ?? true)
            let ticked = items.filter { $0.state == .on }.map(\.title)
            Check.expectEqual(ticked, [L("Today"), L("All Networks")])
            let month = items.first { $0.title == L("This Month") } as? ActionMenuItem
            Check.expectNotNil(month)
            month?.perform()
            Check.expectEqual(setting.dataCount, .month)
            let hotspotsOnly = items.first { $0.title == L("Hotspots Only") } as? ActionMenuItem
            hotspotsOnly?.perform()
            Check.expectEqual(setting.dataNetworks, .hotspots)

            let hide = MenuBarPartMenu.hide(.data, setting: setting) as? ActionMenuItem
            Check.expectEqual(hide?.title, L("Hide Data Used from the Menu Bar"))
            hide?.perform()
            Check.expectEqual(setting.parts, [.live], "Hide switches it off, as Settings' switch does")

            let live = MenuBarPartMenu.items(for: .live, setting: setting, colors: colors, unit: .bytes,
                                             setUnit: { _ in }, figure: nil, liveSpoken: "Download 1 MB/s")
            let iconItem = live.first { $0.title == L("App Icon") } as? ActionMenuItem
            iconItem?.perform()
            Check.expectEqual(setting.menuBarShows, .icon)
            Check.expectNil(live.first { $0.title == L("Hide Live Speed from the Menu Bar") },
                            "Hide is the app's to add, after the window")
        }

        Check.test("the visit Usage History is on, and what was blocked in it") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("parts-test-\(UUID().uuidString).sqlite")
            defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
            let history = UsageHistory(databaseURL: url, calendar: calendar)
            let start = Date(timeIntervalSince1970: 1_792_573_800)
            Check.expectNil(history.currentVisit(now: start), "no visit before any traffic")
            let net = NetworkFingerprint(id: "A", kind: .wifi, gatewayMAC: "A", defaultLabel: "Net A",
                                         isExpensive: false, isConstrained: false)
            history.join(net, label: "A", switched: false, now: start)
            history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: start)
            let visit = history.currentVisit(now: start + 60)
            Check.expectEqual(visit?.networkID, "A")
            Check.expectNil(history.currentVisit(now: start + UsageHistory.sessionGap + 60),
                            "after 30 minutes with no traffic, the next is a new visit")
            let chrome = AppIdentity(key: "Chrome", displayName: "Chrome", bundlePath: "/Applications/Chrome.app",
                                     isSystem: false)
            history.recordListBlocks([(chrome, "ads.example", "ads"), (chrome, "ads.example", "ads")], now: start)
            let count = history.readNow { $0.listBlockCount(from: start - 3600, to: start + 3600) }
            Check.expectEqual(count, 2)
        }

        // What matters most (#936): an order of every part, the menu bar's
        // items in it and the Dock's the first.
        Check.test("What matters most: the speeds first, then data, connections, ads; kept only when changed") {
            let defaults = Check.defaults("priority")
            let setting = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(setting.priority, [.live, .data, .connections, .ads])
            Check.expectEqual(setting.firstPart, .live)
            setting.makeFirst(.data)
            Check.expectEqual(setting.priority, [.data, .live, .connections, .ads], "the rest keep their order")
            Check.expectEqual(AppPlacementSetting(defaults: defaults).priority, [.data, .live, .connections, .ads])
            setting.move(.data, by: -1)
            Check.expectEqual(setting.priority.first, .data, "past the top, nothing")
            setting.move(.data, by: 1)
            Check.expectEqual(setting.priority, [.live, .data, .connections, .ads])
            Check.expectNil(defaults.object(forKey: AppPlacementSetting.priorityKey), "back to the default, unsaved")
            Check.expectEqual(setting.rank(.ads), 4)
            setting.move(.ads, by: 1)
            Check.expectEqual(setting.rank(.ads), 4, "past the bottom, nothing")
        }

        Check.test("a stored order from another version still has every part once") {
            Check.expectEqual(MenuBarPart.normalized([.ads, .ads]), [.ads, .live, .data, .connections])
            Check.expectEqual(MenuBarPart.normalized([]), MenuBarPart.defaultPriority)
            let defaults = Check.defaults("priority-stored")
            defaults.set(["connections", "sideways", "connections"], forKey: AppPlacementSetting.priorityKey)
            Check.expectEqual(AppPlacementSetting(defaults: defaults).priority, [.connections, .live, .data, .ads])
            let setting = AppPlacementSetting(defaults: defaults)
            setting.priority = [.ads]
            Check.expectEqual(setting.priority, [.ads, .live, .data, .connections], "a short order is filled in")
        }

        Check.test("the menu bar's items follow What matters most") {
            let setting = AppPlacementSetting(defaults: Check.defaults("priority-items"))
            setting.parts = [.live, .ads, .data]
            Check.expectEqual(setting.itemsShown, [.live, .data, .ads])
            setting.makeFirst(.ads)
            Check.expectEqual(setting.itemsShown, [.ads, .live, .data], "the first is made first, nearest the clock")
            Check.expectEqual(AppPlacementSetting.itemsShown(.menuBar, parts: [.data, .live], priority: [.data]),
                              [.data, .live])
        }

        Check.test("the Dock shows the first: the speeds only while Live speed is first") {
            let setting = AppPlacementSetting(defaults: Check.defaults("priority-dock"))
            setting.placement = .dock
            Check.expectTrue(setting.drawsOnDock)
            Check.expectTrue(setting.drawsSpeedsOnDock)
            setting.makeFirst(.data)
            Check.expectTrue(setting.drawsOnDock)
            Check.expectFalse(setting.drawsSpeedsOnDock, "Data used's figure instead")
            Check.expectEqual(PriorityText.place(.data, in: setting), L("Dock"))
            Check.expectEqual(PriorityText.place(.live, in: setting), L("Not shown"))
            setting.placement = .both
            setting.dockIcon = .speeds
            setting.parts = [.data]
            Check.expectEqual(PriorityText.place(.data, in: setting), L("Dock and menu bar"))
            setting.dockIcon = .appIcon
            Check.expectEqual(PriorityText.place(.data, in: setting), L("Menu bar"))
        }

        // The Dock's figure for each part (#938).
        Check.test("the Dock icon's figure: Data used and Connections big, ad blocking as its state") {
            let data = MenuBarFigure(figure: "1.8 GB", label: "Today", spoken: "Today, 1.8 GB", tooltip: "")
            Check.expectEqual(DockFigure.make(.data, figure: data, ads: .blocking, connectionsCount: .connections),
                              .amount(figure: "1.8", caption: "GB · Today", tint: .data, dimmed: false, onHotspot: false))
            let hot = MenuBarFigure(figure: "412 MB", label: "Hotspot", onHotspot: true, spoken: "", tooltip: "")
            Check.expectEqual(DockFigure.make(.data, figure: hot, ads: .blocking, connectionsCount: .connections),
                              .amount(figure: "412", caption: "MB · Hotspot", tint: .data, dimmed: false, onHotspot: true))
            let servers = MenuBarFigure(figure: "568", label: "Today", spoken: "", tooltip: "")
            Check.expectEqual(DockFigure.make(.connections, figure: servers, ads: .blocking, connectionsCount: .companies),
                              .amount(figure: "568", caption: L("Companies"), tint: .connections, dimmed: false,
                                      onHotspot: false))
            let big = MenuBarFigure(figure: "1,023.9 MB", label: "Dec", spoken: "", tooltip: "")
            Check.expectEqual(DockFigure.make(.data, figure: big, ads: .blocking, connectionsCount: .connections),
                              .amount(figure: "1.00", caption: "GB · Dec", tint: .data, dimmed: false, onHotspot: false),
                              "three figures at most, as the speeds")
            Check.expectNil(DockFigure.make(.data, figure: nil, ads: .blocking, connectionsCount: .connections),
                            "nothing before the first reading")
            Check.expectNil(DockFigure.make(.live, figure: data, ads: .blocking, connectionsCount: .connections))
            Check.expectEqual(DockFigure.make(.ads, figure: nil, ads: .blocking, connectionsCount: .connections),
                              .adBlocking(.on), "not a count")
            Check.expectEqual(DockFigure.make(.ads, figure: nil, ads: .paused(until: Date()), connectionsCount: .connections),
                              .adBlocking(.paused))
            Check.expectEqual(DockFigure.make(.ads, figure: nil, ads: .offHere, connectionsCount: .connections),
                              .adBlocking(.paused))
            Check.expectEqual(DockFigure.make(.ads, figure: nil, ads: .off, connectionsCount: .connections),
                              .adBlocking(.off))
            Check.expectEqual(DockFigure.spoken(.ads, figure: nil, ads: .off), L("Ad blocking") + L(", ") + L("Off"))
        }

        Check.test("the Dock icon draws each figure, in light and dark") {
            let figures: [DockFigure] = [
                .amount(figure: "1.8", caption: "GB · Today", tint: .data, dimmed: false, onHotspot: false),
                .amount(figure: "12,345", caption: "Connections", tint: .connections, dimmed: true, onHotspot: false),
                .adBlocking(.on), .adBlocking(.paused), .adBlocking(.off),
            ]
            for figure in figures {
                for dark in [false, true] {
                    let empty = DockSpeedView.image(nil, side: 64, dark: dark)
                    let drawn = DockSpeedView.image(nil, figure: figure, side: 64, dark: dark)
                    Check.expectTrue(drawn.tiffRepresentation != empty.tiffRepresentation,
                                     "\(figure) draws something on \(dark ? "dark" : "light")")
                }
            }
        }

        Check.test("the wallpaper behind Appearance's picture, or nothing and the gradient (#936)") {
            let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wallpaper-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            Check.expectNil(Wallpaper.image(at: dir), "a folder of pictures that take turns")
            Check.expectNil(Wallpaper.image(at: dir.appendingPathComponent("gone.heic")), "a file that's gone")
            let file = dir.appendingPathComponent("still.png")
            let big = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3000, pixelsHigh: 2000, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                       bytesPerRow: 0, bitsPerPixel: 0)!
            try? big.representation(using: .png, properties: [:])?.write(to: file)
            let image = Wallpaper.image(at: file)
            Check.expectNotNil(image, "a still picture")
            Check.expectEqual(image.map { max($0.size.width, $0.size.height) }, CGFloat(Wallpaper.maxPixels),
                              "read small, not at 6K")
        }

        Check.test("forgetting where ⌘-drags put the items") {
            let defaults = Check.defaults("status-places")
            defaults.set(120.0, forKey: "NSStatusItem Preferred Position NetworkMonitor.data")
            defaults.set(true, forKey: "NSStatusItem Visible NetworkMonitor.data")
            StatusItemPlaces.forget(in: defaults)
            Check.expectNil(defaults.object(forKey: "NSStatusItem Preferred Position NetworkMonitor.data"))
            Check.expectNotNil(defaults.object(forKey: "NSStatusItem Visible NetworkMonitor.data"),
                               "only the places")
            // Each item under a name of its own, Live speed's the one it
            // always had, whatever order they're made in.
            Check.expectEqual(MenuBarPart.live.autosaveName, "Item-0")
            Check.expectEqual(Set(MenuBarPart.allCases.map(\.autosaveName)).count, MenuBarPart.allCases.count)
        }
    }
}
