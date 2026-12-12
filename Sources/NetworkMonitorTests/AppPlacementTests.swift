import AppKit
import Foundation
import NetworkMonitorCore

/// Menu bar, Dock or both (#69), and the Dock icon that is the speeds (#523).
func runAppPlacementTests() {
    Check.suite("AppPlacement") {

        // Never neither: with no status item and no Dock icon there'd be no
        // way back to the app.
        Check.test("every choice shows the app somewhere") {
            for placement in AppPlacement.allCases {
                Check.expectTrue(placement.showsMenuBar || placement.showsDock,
                                 "\(placement.rawValue) shows the app nowhere")
            }
            Check.expectFalse(AppPlacement.dock.showsMenuBar, "Dock mode has nothing in the menu bar")
            Check.expectTrue(AppPlacement.both.showsMenuBar && AppPlacement.both.showsDock)
            Check.expectFalse(AppPlacement.menuBar.showsDock,
                              "Menu bar mode has a Dock icon only while a window is open")
        }

        // The speeds are drawn on the Dock icon only where there's one all
        // the time, and it's to show them (#523).
        Check.test("Dock and Both draw the speeds on the Dock icon with Speeds") {
            Check.expectEqual(AppPlacement.allCases.filter { $0.drawsSpeedsOnDock(.speeds) }, [.dock, .both])
            Check.expectEqual(AppPlacement.allCases.filter { $0.drawsSpeedsOnDock(.appIcon) }, [])
        }

        // Each mode keeps its own choice: Speeds to begin with in Dock, where
        // the speeds are nowhere else, and the app's icon in Both, as it was
        // before there was a choice.
        Check.test("the Dock icon's choice, per mode, with its own default") {
            let defaults = Check.defaults("app-placement")

            let setting = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(setting.dockIcon, .appIcon, "Menu bar mode's Dock icon is the app's")
            Check.expectFalse(setting.drawsSpeedsOnDock)
            setting.placement = .dock
            Check.expectEqual(setting.dockIcon, .speeds)
            Check.expectTrue(setting.drawsSpeedsOnDock)
            setting.placement = .both
            Check.expectEqual(setting.dockIcon, .appIcon, "existing Both users see no change")
            Check.expectFalse(setting.drawsSpeedsOnDock)

            setting.dockIcon = .speeds
            Check.expectTrue(setting.drawsSpeedsOnDock)
            setting.placement = .dock
            setting.dockIcon = .appIcon
            Check.expectFalse(setting.drawsSpeedsOnDock)
            let reread = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(reread.dockIconInDock, .appIcon)
            Check.expectEqual(reread.dockIconInBoth, .speeds, "choosing in Dock leaves Both's alone")

            reread.dockIconInDock = .speeds
            reread.dockIconInBoth = .appIcon
            for mode in [AppPlacement.dock, .both] {
                Check.expectNil(defaults.object(forKey: AppPlacementSetting.dockIconKey(mode)),
                                "a default isn't saved, so a future default reaches everyone")
            }
            defaults.set("sideways", forKey: AppPlacementSetting.dockIconKey(.dock))
            Check.expectEqual(AppPlacementSetting(defaults: defaults).dockIconInDock, .speeds,
                              "an unknown value falls back to the default")
        }

        // How the Dock icon looks with Speeds (#807): System to begin with,
        // one choice for Dock and Both, kept across launches.
        Check.test("the Dock icon's appearance: System by default, shared by Dock and Both, and kept") {
            let defaults = Check.defaults("app-placement")

            let setting = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(setting.dockAppearance, .system)
            Check.expectEqual(DockAppearance.allCases, [.system, .light, .dark], "System · Light · Dark")
            setting.placement = .dock
            setting.dockAppearance = .dark
            setting.placement = .both
            Check.expectEqual(setting.dockAppearance, .dark, "Both has the choice made in Dock")
            Check.expectEqual(AppPlacementSetting(defaults: defaults).dockAppearance, .dark, "not kept")
            setting.dockAppearance = .light
            Check.expectEqual(AppPlacementSetting(defaults: defaults).dockAppearance, .light, "not kept")
            setting.dockAppearance = .system
            Check.expectNil(defaults.object(forKey: AppPlacementSetting.dockAppearanceKey),
                            "the default isn't saved, so a future default reaches everyone")
            defaults.set("purple", forKey: AppPlacementSetting.dockAppearanceKey)
            Check.expectEqual(AppPlacementSetting(defaults: defaults).dockAppearance, .system,
                              "an unknown value falls back to System")
        }

        // Light and Dark hold whatever the Mac is set to; System follows it.
        // A change marks the icon to be drawn again with the figures it has,
        // so it shows at once even when they haven't moved (both zero).
        Check.test("the Dock icon is drawn light or dark as Appearance says, at once") {
            let readout = SpeedReadout(down: "↓ 0 KB/s", up: "↑ 0 KB/s", tints: .live)
            let view = DockSpeedView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
            view.readout = readout
            // In a window, never shown, as the Dock's tile holds it: a view
            // in none isn't marked to be drawn. The window's appearance
            // stands in for the Mac's, which reaches the view through it.
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
            window.contentView = view
            // The square's colour above the figures, as drawn.
            func drawnBrightness() -> CGFloat {
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return -1 }
                view.cacheDisplay(in: view.bounds, to: rep)
                let color = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh * 15 / 100)?.usingColorSpace(.sRGB)
                return color?.brightnessComponent ?? -1
            }
            for macIsDark in [false, true] {
                let mac = NSAppearance(named: macIsDark ? .darkAqua : .aqua)!
                view.systemAppearance = { mac }
                // The window says the opposite: System follows the Mac, not
                // what the view inherits (#860).
                window.appearance = NSAppearance(named: macIsDark ? .aqua : .darkAqua)
                for choice in DockAppearance.allCases {
                    view.dockAppearance = choice
                    let dark: Bool
                    switch choice {
                    case .system: dark = macIsDark
                    case .light:  dark = false
                    case .dark:   dark = true
                    }
                    let mac = macIsDark ? "a dark Mac" : "a light Mac"
                    Check.expectEqual(view.isDark, dark, "\(choice.rawValue) on \(mac)")
                    let brightness = drawnBrightness()
                    Check.expectTrue(dark ? brightness < 0.3 : brightness > 0.85,
                                     "\(choice.rawValue) on \(mac) drawn at brightness \(brightness)")
                }
            }
            // As drawn, with nothing waiting (a window never shown doesn't
            // clear it by drawing).
            view.needsDisplay = false
            view.dockAppearance = .light
            Check.expectEqual(view.readout, readout)
            Check.expectTrue(view.needsDisplay, "a change of Appearance waits for the figures to change")
        }

        // As in the Dock: the tile's view has no window, and what it inherits
        // is light even on a dark Mac (#860).
        Check.test("System draws the Dock icon dark on a dark Mac, with no window (#860)") {
            let view = DockSpeedView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
            view.readout = SpeedReadout(down: "↓ 0 KB/s", up: "↑ 0 KB/s", tints: .live)
            Check.expectNil(view.window)
            view.dockAppearance = .system
            for macIsDark in [false, true] {
                let mac = NSAppearance(named: macIsDark ? .darkAqua : .aqua)!
                view.systemAppearance = { mac }
                Check.expectEqual(view.isDark, macIsDark, macIsDark ? "a dark Mac" : "a light Mac")
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                    return Check.expectTrue(false, "no picture to draw in")
                }
                view.cacheDisplay(in: view.bounds, to: rep)
                let brightness = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh * 15 / 100)?
                    .usingColorSpace(.sRGB)?.brightnessComponent ?? -1
                Check.expectTrue(macIsDark ? brightness < 0.3 : brightness > 0.85,
                                 "drawn at brightness \(brightness) on a \(macIsDark ? "dark" : "light") Mac")
            }
            // Light and Dark still hold whatever the Mac is.
            view.systemAppearance = { NSAppearance(named: .darkAqua)! }
            view.dockAppearance = .light
            Check.expectFalse(view.isDark)
            // And so do the pictures `image(dark:)` draws (DesignShots), on
            // whichever Mac draws them.
            for dark in [false, true] {
                let image = DockSpeedView.image(view.readout, side: 128, dark: dark)
                guard let rep = image.representations.first as? NSBitmapImageRep else {
                    return Check.expectTrue(false, "no picture drawn")
                }
                let brightness = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh * 15 / 100)?
                    .usingColorSpace(.sRGB)?.brightnessComponent ?? -1
                Check.expectTrue(dark ? brightness < 0.3 : brightness > 0.85,
                                 "image(dark: \(dark)) drawn at brightness \(brightness)")
            }
        }

        Check.test("the menu bar by default, and the choice kept") {
            let defaults = Check.defaults("app-placement")

            Check.expectEqual(AppPlacementSetting(defaults: defaults).placement, .menuBar)
            AppPlacementSetting(defaults: defaults).placement = .dock
            Check.expectEqual(AppPlacementSetting(defaults: defaults).placement, .dock)
            AppPlacementSetting(defaults: defaults).placement = .menuBar
            Check.expectNil(defaults.object(forKey: AppPlacementSetting.key),
                            "the default isn't saved, so a future default reaches everyone")
            defaults.set("nowhere", forKey: AppPlacementSetting.key)
            Check.expectEqual(AppPlacementSetting(defaults: defaults).placement, .menuBar,
                              "an unknown value falls back to the menu bar")
        }

        // The widest figures there are, live and a speed test's, fit the
        // icon's squircle across and down at every tile size, never overlap,
        // sit on whole pixels, and stay big enough to read in the Dock (#523).
        Check.test("the Dock icon's speeds fit its square") {
            let widest = [
                SpeedReadout(down: MenuBarTitle.downLine(999_000_000, unit: .bytes),
                             up: MenuBarTitle.upLine(0, unit: .bytes), tints: .live),
                SpeedReadout(down: MenuBarTitle.downLine(99_960, unit: .bits),
                             up: MenuBarTitle.upLine(123_456, unit: .bits), tints: .live),
                SpeedReadout(down: "↓ \(ByteFormat.menuBarSpeed(950_000_000, unit: .bits))",
                             up: "↑ \(ByteFormat.menuBarSpeed(45_000_000, unit: .bits))",
                             tints: MenuBarTints.testChoices[0]),
            ]
            for side in [CGFloat(32), 64, 128, 256] {
                let bounds = NSRect(x: 0, y: 0, width: side, height: side)
                let square = DockSpeedView.squareRect(in: bounds)
                let quiet = DockSpeedView.layout(for: SpeedReadout(down: MenuBarTitle.downLine(0),
                                                                   up: MenuBarTitle.upLine(0), tints: .live),
                                                 in: bounds)
                for readout in widest {
                    let layout = DockSpeedView.layout(for: readout, in: bounds)
                    let boxes = layout.lines.flatMap { [$0.arrowFrame, $0.figureFrame, $0.unitFrame] }
                    Check.expectEqual(layout.lines.map(\.unit).filter(\.isEmpty), [],
                                      "\(readout.down) has no unit")
                    Check.expectTrue(boxes.allSatisfy { square.contains($0) },
                                     "\(readout.down) goes outside the square at \(side) pt")
                    for (index, box) in boxes.enumerated() {
                        for other in boxes[(index + 1)...] {
                            Check.expectFalse(box.intersects(other),
                                              "\(readout.down): two boxes overlap at \(side) pt")
                        }
                    }
                    // Baselines, arrows and left edges are whole pixels at 2x.
                    let edges = boxes.map(\.minY) + layout.lines.flatMap {
                        [$0.arrowFrame.maxY, $0.arrowFrame.minX, $0.arrowFrame.maxX,
                         $0.figureFrame.minX, $0.unitFrame.minX] }
                    Check.expectTrue(edges.allSatisfy { ($0 * 2).rounded() == $0 * 2 },
                                     "an edge between pixels at \(side) pt")
                    Check.expectTrue(layout.figureFont.pointSize >= side * 0.22,
                                     "\(layout.figureFont.pointSize) pt is too small to read on a \(side) pt tile")
                    // The same size and edges whatever the figures, so it never jumps.
                    Check.expectEqual(Double(quiet.figureFont.pointSize), Double(layout.figureFont.pointSize))
                    Check.expectEqual(Double(quiet.lines[0].arrowFrame.minX), Double(layout.lines[0].arrowFrame.minX))
                    Check.expectTrue(abs(quiet.lines[1].figureFrame.maxX - layout.lines[1].figureFrame.maxX) <= 0.5,
                                     "the figures' right edge moves at \(side) pt")
                }
            }
        }

        // Three significant figures: what the Dock has room to show large.
        Check.test("the Dock icon shows three significant figures") {
            let cases: [(String, String, String)] = [
                ("↓  0.00 B/s ", "0", "B/s"), ("↑  1.23 KB/s", "1.23", "KB/s"), ("↓ 12.34 MB/s", "12.3", "MB/s"),
                ("↓ 99.96 MB/s", "100", "MB/s"), ("↑ 948.2 Mb/s", "948", "Mb/s"), ("↓ 999.7 KB/s", "999", "KB/s"),
            ]
            for (line, figure, unit) in cases {
                let layout = DockSpeedView.layout(for: SpeedReadout(down: line, up: line, tints: .live),
                                                  in: NSRect(x: 0, y: 0, width: 128, height: 128))
                Check.expectEqual(layout.lines[0].figure, figure, line)
                Check.expectEqual(layout.lines[0].unit, unit, line)
            }
        }

        // The square follows light and dark, so the speed colors, made for a
        // dark menu bar, are drawn darker on light, and any chosen too dark,
        // lighter on dark: at least 3:1 against the square either way.
        Check.test("the Dock icon's speeds read on light and on dark") {
            func luminance(_ color: NSColor) -> Double {
                let c = color.usingColorSpace(.sRGB)!
                func linear(_ v: CGFloat) -> Double {
                    let v = Double(v)
                    return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
                }
                return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent)
                    + 0.0722 * linear(c.blueComponent)
            }
            func contrast(_ a: NSColor, _ b: NSColor) -> Double {
                let (x, y) = (luminance(a), luminance(b))
                return (max(x, y) + 0.05) / (min(x, y) + 0.05)
            }
            let chosenDark = MenuBarTints(down: MenuBarColors.color(hex: "#0A2A8A")!,
                                          up: MenuBarColors.color(hex: "#333333")!)
            for tints in [MenuBarTints.live, .blockingEverything, chosenDark] + MenuBarTints.testChoices {
                for dark in [false, true] {
                    for tint in [tints.down, tints.up] {
                        let drawn = MenuBarColors.readable(tint, onDark: dark)
                        let (top, bottom) = DockSpeedView.background(dark: dark)
                        Check.expectTrue(min(contrast(drawn, top), contrast(drawn, bottom)) >= 3,
                                         "\(MenuBarColors.hex(tint)) doesn't read on \(dark ? "dark" : "light")")
                    }
                }
            }
            // On dark, the defaults are drawn as chosen.
            Check.expectEqual(MenuBarColors.hex(MenuBarColors.readable(MenuBarTints.live.down, onDark: true)),
                              MenuBarColors.hex(MenuBarTints.live.down))
            Check.expectEqual(MenuBarColors.hex(MenuBarColors.readable(MenuBarTints.live.up, onDark: true)),
                              MenuBarColors.hex(MenuBarTints.live.up))
        }

        Check.test("the Dock moves each live arrow and its figure together in the chosen order") {
            let bounds = NSRect(x: 0, y: 0, width: 64, height: 64)
            let normal = SpeedReadout(down: "↓ 128 KB/s", up: "↑ 16 MB/s", tints: .live)
            let reversed = SpeedReadout(down: normal.down, up: normal.up, tints: normal.tints, uploadFirst: true)
            let before = DockSpeedView.layout(for: normal, in: bounds)
            let after = DockSpeedView.layout(for: reversed, in: bounds)
            Check.expectEqual(before.lines.map(\.isDownload), [true, false])
            Check.expectEqual(after.lines.map(\.isDownload), [false, true])
            Check.expectEqual(after.lines.map(\.figure), Array(before.lines.map(\.figure).reversed()))
            Check.expectEqual(after.lines.map(\.unit), Array(before.lines.map(\.unit).reversed()))
            Check.expectEqual(after.lines.map(\.arrowFrame), before.lines.map(\.arrowFrame))
        }

        // The menu bar draws what the readout says, so the two never differ.
        Check.test("the menu bar's picture is the readout's") {
            let readout = SpeedReadout(down: MenuBarTitle.downLine(1_234_567), up: MenuBarTitle.upLine(4_321),
                                       tints: .live)
            let fromReadout = MenuBarTitle.image(readout)
            let direct = MenuBarTitle.image(down: 1_234_567, up: 4_321)
            Check.expectEqual(Double(fromReadout.size.width), Double(direct.size.width))
            Check.expectEqual(Double(fromReadout.size.height), Double(direct.size.height))
        }

        // What the menu bar item shows (#904): the speeds until someone
        // chooses, saved only while it's the icon, and Speed on top only
        // while the speeds show somewhere.
        Check.test("the menu bar shows the speeds or the icon") {
            let defaults = Check.defaults("menu-bar-shows")
            let setting = AppPlacementSetting(defaults: defaults)
            Check.expectEqual(setting.menuBarShows, .speeds, "everyone keeps the speeds until they choose")
            Check.expectTrue(setting.drawsSpeedsInMenuBar)
            Check.expectTrue(setting.showsSpeeds)

            setting.menuBarShows = .icon
            Check.expectFalse(setting.drawsSpeedsInMenuBar)
            Check.expectFalse(setting.showsSpeeds, "no speeds anywhere: Speed on top has nothing to order")
            Check.expectEqual(AppPlacementSetting(defaults: defaults).menuBarShows, .icon)

            setting.placement = .both
            setting.dockIcon = .speeds
            Check.expectFalse(setting.drawsSpeedsInMenuBar)
            Check.expectTrue(setting.showsSpeeds, "the Dock icon still shows them")

            setting.placement = .dock
            setting.menuBarShows = .speeds
            Check.expectFalse(setting.drawsSpeedsInMenuBar, "Dock mode has no menu bar item")
            Check.expectNil(defaults.object(forKey: AppPlacementSetting.menuBarShowsKey),
                            "the default isn't saved, so a future default reaches everyone")
            defaults.set("sideways", forKey: AppPlacementSetting.menuBarShowsKey)
            Check.expectEqual(AppPlacementSetting(defaults: defaults).menuBarShows, .speeds)
        }

        // The icon (#904): the arrows, in one color AppKit draws like the
        // icons beside it, unless a speed test or Block Everything colors it.
        Check.test("the menu bar icon is the two arrows, 18 points wide") {
            let plain = MenuBarIcon.plain.image
            Check.expectEqual(Double(plain.size.width), 18)
            Check.expectEqual(Double(plain.size.height), Double(MenuBarTitle.menuBarHeight),
                              "as tall as the readout, so the item doesn't move")
            Check.expectTrue(plain.isTemplate, "one color, following the bar and the highlight")
            Check.expectFalse(MenuBarIcon.tinted(.blockingEverything).image.isTemplate,
                              "a template would lose the red")
            Check.expectEqual(MenuBarIcon.plain.image.accessibilityDescription, "NetworkMonitor")
        }

        // Each arrow in its direction's color, darkened on a light bar as the
        // speeds are (#672).
        Check.test("a colored icon draws each arrow in its direction's color, on light and dark") {
            func pixel(_ image: NSImage, _ name: NSAppearance.Name, x: CGFloat, y: CGFloat) -> NSColor? {
                guard let appearance = NSAppearance(named: name),
                      let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width) * 2,
                                                    pixelsHigh: Int(image.size.height) * 2, bitsPerSample: 8,
                                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                else { return nil }
                bitmap.size = image.size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                appearance.performAsCurrentDrawingAppearance {
                    image.draw(in: NSRect(origin: .zero, size: image.size))
                }
                NSGraphicsContext.restoreGraphicsState()
                // Points from the top, at 2x.
                return bitmap.colorAt(x: Int(x * 2), y: Int(y * 2))?.usingColorSpace(.sRGB)
            }
            func near(_ a: NSColor?, _ b: NSColor) -> Bool {
                guard let a, let b = b.usingColorSpace(.sRGB) else { return false }
                return a.alphaComponent > 0.95
                    && abs(a.redComponent - b.redComponent) < 0.03
                    && abs(a.greenComponent - b.greenComponent) < 0.03
                    && abs(a.blueComponent - b.blueComponent) < 0.03
            }
            // The arrows sit 2 points down in the 22-point picture: the down
            // arrow's shaft is at x 5.5, y 8; the up arrow's at x 12.5, y 14.
            for tints in [MenuBarTints.blockingEverything, MenuBarTints.test(clearOf: .live)] {
                let image = MenuBarIcon.tinted(tints).image
                for (name, dark) in [(NSAppearance.Name.darkAqua, true), (.aqua, false)] {
                    let drawn = tints.onBar(dark: dark)
                    let down = pixel(image, name, x: 5.5, y: 8)
                    let up = pixel(image, name, x: 12.5, y: 14)
                    Check.expectTrue(near(down, drawn.down),
                                     "down arrow \(down.map(MenuBarColors.hex) ?? "none"), not \(MenuBarColors.hex(drawn.down)), dark \(dark)")
                    Check.expectTrue(near(up, drawn.up),
                                     "up arrow \(up.map(MenuBarColors.hex) ?? "none"), not \(MenuBarColors.hex(drawn.up)), dark \(dark)")
                }
                // And clear below the up arrow, which ends 18 points down.
                Check.expectTrue((pixel(image, .darkAqua, x: 12.5, y: 18.5)?.alphaComponent ?? 1) < 0.05,
                                 "nothing under the up arrow")
            }
        }

        // The speeds as the icon's tooltip: on one line, in the order Speed
        // on top sets, without the readout's padding.
        Check.test("the icon's tooltip is the speeds, in the chosen order") {
            let normal = SpeedReadout(down: MenuBarTitle.downLine(2_610_000), up: MenuBarTitle.upLine(117_000),
                                      tints: .live)
            let tip = MenuBarIcon.tooltip(normal)
            let parts = tip.components(separatedBy: "   ")
            Check.expectEqual(parts.count, 2, tip)
            Check.expectTrue(parts[0].hasPrefix("↓ ") && parts[1].hasPrefix("↑ "), tip)
            Check.expectFalse(parts.contains { $0.contains("  ") }, "no padding: \(tip)")
            Check.expectTrue(parts[0].contains("MB/s") && parts[1].contains("KB/s"), tip)

            let reversed = SpeedReadout(down: normal.down, up: normal.up, tints: .live, uploadFirst: true)
            Check.expectEqual(MenuBarIcon.tooltip(reversed), parts.reversed().joined(separator: "   "))
        }
    }
}
