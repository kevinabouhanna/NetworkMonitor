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
            setting.setPart(.ads, shown: true)
            Check.expectEqual(setting.itemsShown, [.live, .data, .ads], "any combination, each its own item")
            Check.expectEqual(AppPlacementSetting(defaults: defaults).parts, [.live, .data, .ads],
                              "kept across launches")

            setting.setPart(.live, shown: false)
            Check.expectEqual(setting.itemsShown, [.data, .ads], "Data used alone, without the speeds")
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
            let again = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(again.dataCount, .allTime)
            Check.expectEqual(again.dataNetworks, .hotspots)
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
            Check.expectTrue(month.tooltip.hasPrefix("This month: "), "what the bar shows, first: " + month.tooltip)
            Check.expectTrue(today.tooltip.hasPrefix("Today: 1.8 GB"), today.tooltip)

            let hotspots = MenuBarFigureText.data(amounts, count: .today, networks: .hotspots, place: place,
                                                  locale: english)
            Check.expectEqual(hotspots.label, "Hotspot")
            Check.expectTrue(hotspots.spoken.hasSuffix("on hotspots only"), hotspots.spoken)

            let away = MenuBarFigureText.data(amounts, count: .connection, networks: .all, place: offline,
                                              locale: english)
            Check.expectEqual(away.figure, "412.6 MB", "the last figure, kept")
            Check.expectEqual(away.label, "Offline")
            Check.expectTrue(away.dimmed)
            Check.expectTrue(away.tooltip.hasPrefix("Offline · This connection: 412.6 MB"), away.tooltip)

            // Nothing to count yet: the bar says 0, and the tooltip says of what (#1049).
            let none = MenuBarFigureText.DataAmounts(today: 1_000_000, connection: nil, month: 1_000_000, allTime: nil)
            for (count, name) in [(MenuBarDataCount.connection, "This connection: "), (.allTime, "All time on this network: ")] {
                let empty = MenuBarFigureText.data(none, count: count, networks: .all, place: place, locale: english)
                Check.expectTrue(empty.tooltip.hasPrefix(name + empty.figure), empty.tooltip)
            }
        }

        // #956: ad blocking's state, not a count, as a shield's shape.
        Check.test("Ad blocking is a shield: whole while on, struck through while off or paused") {
            let on = MenuBarFigureText.ads(state: .blocking, place: place, locale: english)
            Check.expectEqual(on.shield, .on)
            Check.expectEqual(on.spoken, L("On"))
            let off = MenuBarFigureText.ads(state: .off, place: place, locale: english)
            Check.expectEqual(off.shield, .off)
            Check.expectEqual(off.spoken, L("Off"))
            let until = Date(timeIntervalSince1970: 1_797_806_400)
            let paused = MenuBarFigureText.ads(state: .paused(until: until), place: place, locale: english)
            Check.expectEqual(paused.shield, .paused)
            Check.expectTrue(paused.spoken.hasPrefix("Paused until "), paused.spoken)
            Check.expectEqual(MenuBarFigureText.ads(state: .offHere, place: place).shield, .paused)
            Check.expectTrue(MenuBarPartImage.shieldSymbol(.on) != MenuBarPartImage.shieldSymbol(.off),
                             "on and off differ in shape, not only colour")
            // Chosen but not allowed yet (#1038): never the tick.
            for waiting in [true, false] {
                let notOn = MenuBarFigureText.ads(state: .notOn(waiting: waiting), place: place, locale: english)
                Check.expectEqual(notOn.shield, .notOn)
                Check.expectEqual(notOn.spoken, L("Not on"))
            }
            let signs = [DockFigure.AdBlocking.on, .off, .notOn].map(MenuBarPartImage.shieldSymbol)
            Check.expectEqual(Set(signs).count, 3, "\(signs)")
            for sign in signs {
                Check.expectTrue(NSImage(systemSymbolName: sign, accessibilityDescription: nil) != nil, "no symbol \(sign)")
            }
            let image = MenuBarPartImage.image(on, part: .ads)
            Check.expectTrue(image.isTemplate, "drawn in the menu bar's own colour")
            Check.expectEqual(Double(image.size.height), Double(MenuBarTitle.menuBarHeight))
            Check.expectEqual(MenuBarPart.ads.title, L("Ad blocking"))
            Check.expectEqual(MenuBarPart.allCases, [.live, .data, .ads], "no Connections in the menu bar")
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
            let off = MenuBarFigureText.ads(state: .off, place: place, locale: chinese)
            Check.expectEqual(off.spoken, "已关闭")
            Check.expectEqual(MenuBarPart.data.title, "已用流量")
            Check.expectEqual(MenuBarPart.live.hideTitle, "从菜单栏隐藏“实时网速”")
        }

        Check.test("Data used is one line, larger, its sign beside its figure (#1049)") {
            func figure(_ text: String, _ label: String) -> MenuBarFigure {
                MenuBarFigure(figure: text, label: label, spoken: "", tooltip: "")
            }
            // No room kept for a longer figure: that's what set the sign apart.
            let short = MenuBarPartImage.width(figure("0 B", "Today"))
            let wide = MenuBarPartImage.width(figure("1023.9 MB", "Ethernet"))
            Check.expectTrue(short < wide, "\(short) and \(wide)")
            Check.expectEqual(Double(MenuBarPartImage.width(figure("111.1 MB", "Today"))),
                              Double(MenuBarPartImage.width(figure("888.8 MB", "Today"))), "nothing shifts as digits change")
            Check.expectEqual(Double(MenuBarPartImage.width(figure("1.8 GB", "Today"))),
                              Double(MenuBarPartImage.width(figure("1.8 GB", "This connection"))), "the figure alone")
            Check.expectTrue(MenuBarPartImage.figureFont.pointSize > MenuBarPartImage.oneLineFont.pointSize)
            Check.expectTrue(MenuBarPartImage.figureFont.pointSize < NSFont.menuBarFont(ofSize: 0).pointSize)
            let image = MenuBarPartImage.image(figure("1.8 GB", "Today"), part: .data)
            Check.expectEqual(Double(image.size.height), Double(MenuBarTitle.menuBarHeight),
                              "as tall as the readout")
            Check.expectTrue(image.isTemplate, "in the menu bar's own colour, readable on any bar (#956)")
        }

        // #1009: Data used in a color of its own, as Live speed has.
        Check.test("Data used takes a color picked, darker on a light bar, and the bar's own by default (#1009)") {
            let defaults = Check.defaults("data-color-1009")
            let colors = MenuBarColors(defaults: defaults)
            Check.expectNil(colors.data, "the menu bar's own color to begin with")
            Check.expectNil(colors.color(of: .data))
            let figure = MenuBarFigure(figure: "1.8 GB", label: "Today", spoken: "", tooltip: "")
            Check.expectTrue(MenuBarPartImage.image(figure, part: .data, color: colors.color(of: .data)).isTemplate)
            let gold = MenuBarColors.dataPresets.first { $0.id == "gold" }!
            colors.data = gold.color
            Check.expectEqual(colors.dataPreset, "gold")
            Check.expectEqual(defaults.string(forKey: "menuBarDataColor"), MenuBarColors.hex(gold.color), "kept")
            Check.expectEqual(MenuBarColors(defaults: defaults).data.map(MenuBarColors.hex),
                              MenuBarColors.hex(gold.color), "and read back")
            Check.expectNil(colors.color(of: .live), "the speeds keep their own")
            let image = MenuBarPartImage.image(figure, part: .data, color: colors.color(of: .data))
            Check.expectFalse(image.isTemplate, "drawn in the color, not the bar's")
            let dark = MenuBarPartImage.colors(gold.color, dark: true)
            Check.expectEqual(MenuBarColors.hex(dark.figure), MenuBarColors.hex(gold.color), "as picked on a dark bar")
            let light = MenuBarPartImage.colors(gold.color, dark: false)
            Check.expectTrue(MenuBarColors.oklab(light.figure).0 <= MenuBarColors.lightestOnLightBar + 0.01,
                             "darker on a light bar, so it reads")
            Check.expectEqual(Double(light.label.alphaComponent), 0.72, accuracy: 0.001, "its line a little lighter")
            colors.data = nil
            Check.expectNil(defaults.string(forKey: "menuBarDataColor"), "Menu bar again: nothing kept")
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

        // #956: no order; the Dock icon's one choice instead.
        Check.test("the Dock icon shows Live speed until another is chosen, and the old order's first is kept") {
            let defaults = Check.defaults("dock-shows")
            let setting = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(setting.dockShows, .live)
            setting.placement = .dock
            Check.expectTrue(setting.drawsSpeedsOnDock)
            setting.dockChoice = .shows(.data)
            Check.expectEqual(setting.dockShows, .data)
            Check.expectTrue(setting.drawsOnDock)
            Check.expectFalse(setting.drawsSpeedsOnDock, "Data used's figure instead")
            Check.expectEqual(AppPlacementSetting(defaults: defaults).dockShows, .data, "kept across launches")
            setting.dockChoice = .appIcon
            Check.expectEqual(setting.dockIcon, .appIcon)
            Check.expectFalse(setting.drawsOnDock)
            Check.expectEqual(setting.dockChoice, .appIcon)
            setting.dockChoice = .shows(.live)
            Check.expectNil(defaults.object(forKey: AppPlacementSetting.dockShowsKey), "back to the default, unsaved")
            Check.expectEqual(DockChoice.allCases.map(\.label),
                              [L("Live speed"), L("Data used"), L("Ad blocking"), L("Network"), L("App icon")])

            let old = Check.defaults("dock-shows-old")
            old.set(["ads", "live", "data", "connections"], forKey: "menuBarPriority")
            let migrated = AppPlacementSetting(defaults: old)
            Check.expectEqual(migrated.dockShows, .ads, "what the Dock showed before")
            migrated.dockShows = .live
            Check.expectEqual(AppPlacementSetting(defaults: old).dockShows, .live, "Live speed chosen since is kept")
            let connections = Check.defaults("dock-shows-connections")
            connections.set(["connections", "live"], forKey: "menuBarPriority")
            Check.expectEqual(AppPlacementSetting(defaults: connections).dockShows, .live, "Connections is gone")
            let parts = Check.defaults("parts-connections")
            parts.set(["live", "connections"], forKey: AppPlacementSetting.partsKey)
            Check.expectEqual(AppPlacementSetting(defaults: parts).parts, [.live], "Connections leaves the menu bar")
        }

        // The Dock's figure for each part (#938).
        Check.test("the Dock icon's figure: Data used big, ad blocking as its state, the network by its sign") {
            let data = MenuBarFigure(figure: "1.8 GB", label: "Today", spoken: "Today, 1.8 GB", tooltip: "")
            Check.expectEqual(DockFigure.make(.data, figure: data, ads: .blocking, place: place),
                              .amount(figure: "1.8", caption: "GB · Today", tint: .data, dimmed: false, onHotspot: false))
            let hot = MenuBarFigure(figure: "412 MB", label: "Hotspot", onHotspot: true, spoken: "", tooltip: "")
            Check.expectEqual(DockFigure.make(.data, figure: hot, ads: .blocking, place: place),
                              .amount(figure: "412", caption: "MB · Hotspot", tint: .data, dimmed: false, onHotspot: true))
            let big = MenuBarFigure(figure: "1,023.9 MB", label: "Dec", spoken: "", tooltip: "")
            Check.expectEqual(DockFigure.make(.data, figure: big, ads: .blocking, place: place),
                              .amount(figure: "1.00", caption: "GB · Dec", tint: .data, dimmed: false, onHotspot: false),
                              "three figures at most, as the speeds")
            Check.expectNil(DockFigure.make(.data, figure: nil, ads: .blocking, place: place),
                            "nothing before the first reading")
            Check.expectNil(DockFigure.make(.live, figure: data, ads: .blocking, place: place))
            Check.expectEqual(DockFigure.make(.ads, figure: nil, ads: .blocking, place: place), .adBlocking(.on), "not a count")
            Check.expectEqual(DockFigure.make(.ads, figure: nil, ads: .paused(until: Date()), place: place), .adBlocking(.paused))
            Check.expectEqual(DockFigure.make(.ads, figure: nil, ads: .offHere, place: place), .adBlocking(.paused))
            Check.expectEqual(DockFigure.make(.ads, figure: nil, ads: .off, place: place), .adBlocking(.off))
            Check.expectEqual(DockFigure.make(.network, figure: nil, ads: .off, place: place),
                              .network(word: place.word, symbol: "wifi", onHotspot: false))
            Check.expectEqual(DockFigure.make(.network, figure: nil, ads: .off, place: hotspot),
                              .network(word: hotspot.word, symbol: "personalhotspot", onHotspot: true))
            Check.expectEqual(DockFigure.spoken(.ads, figure: nil, ads: .off, place: place),
                              L("Ad blocking") + L(", ") + L("Off"))
            Check.expectEqual(DockFigure.spoken(.network, figure: nil, ads: .off, place: place),
                              L("Network") + L(", ") + place.word)
        }

        Check.test("the Dock icon draws each figure, in light and dark") {
            let figures: [DockFigure] = [
                .amount(figure: "1.8", caption: "GB · Today", tint: .data, dimmed: false, onHotspot: false),
                .amount(figure: "1.8", caption: "GB · Today", tint: .data, dimmed: true, onHotspot: false),
                .adBlocking(.on), .adBlocking(.paused), .adBlocking(.off),
                .network(word: "Wi-Fi", symbol: "wifi", onHotspot: false),
                .network(word: "Hotspot", symbol: "personalhotspot", onHotspot: true),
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

        Check.test("each item keeps its place under a name of its own") {
            // Each item under a name of its own, Live speed's the one it
            // always had, whatever order they're made in.
            Check.expectEqual(MenuBarPart.live.autosaveName, "Item-0")
            Check.expectEqual(Set(MenuBarPart.allCases.map(\.autosaveName)).count, MenuBarPart.allCases.count)
        }

        // #956: the default colours follow the menu bar, so they read on
        // any bar; picked colours stay possible.
        Check.test("the speeds follow the menu bar's own colour unless colours were picked") {
            let fresh = MenuBarColors(defaults: Check.defaults("follows-bar"))
            Check.expectTrue(fresh.followsBar)
            let readout = SpeedReadout(down: MenuBarTitle.downLine(1_000), up: MenuBarTitle.upLine(0),
                                       tints: fresh.live, followsBar: fresh.followsBar)
            Check.expectTrue(MenuBarTitle.image(readout).isTemplate, "macOS colours it as its own icons")
            Check.expectTrue(MenuBarPartImage.oneSpeed(readout, upload: false).isTemplate)
            let picked = SpeedReadout(down: "↓ 1", up: "↑ 0", tints: fresh.live, followsBar: false)
            Check.expectFalse(MenuBarTitle.image(picked).isTemplate, "picked colours are drawn as picked")

            let before = Check.defaults("follows-bar-picked")
            before.set("#3FE6C8", forKey: "menuBarDownloadColor")
            Check.expectFalse(MenuBarColors(defaults: before).followsBar, "colours picked before #956 keep showing")
            MenuBarColors(defaults: before).followsBar = true
            Check.expectTrue(MenuBarColors(defaults: before).followsBar, "Menu bar color chosen since is kept")
            // #968: one choice; a pair picked is the menu bar's colour too.
            let gold = MenuBarColors.presets.first { $0.id == "gold" }!
            fresh.choose(gold)
            Check.expectTrue(fresh.followsBar, "a pair picked for the Dock alone leaves the menu bar as it is")
            fresh.choose(gold, menuBarToo: true)
            Check.expectFalse(fresh.followsBar, "a pair picked beside Menu bar colours the menu bar")
            fresh.followsBar = true
            fresh.download = MenuBarColors.color(hex: "#FF0000")!
            Check.expectTrue(fresh.followsBar, "a colour set is not by itself a choice of the menu bar's")
            let offDefaults = Check.defaults("follows-bar-off")
            MenuBarColors(defaults: offDefaults).followsBar = false
            Check.expectFalse(MenuBarColors(defaults: offDefaults).followsBar, "kept across launches")
        }
    }
}
