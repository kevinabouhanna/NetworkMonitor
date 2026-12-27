import AppKit
import Foundation
import NetworkMonitorCore

func runAppNapTests() {
    Check.suite("AppNap") {
        Check.test("macOS is told not to slow the app down, for this run only (#1093)") {
            AppNap.keepOff()
            Check.expectEqual(AppNap.isOff(), true)
            // Registered, so nothing is stored in the settings.
            Check.expectEqual(UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)["NSAppSleepDisabled"] as? Bool, true)
        }
    }
}

func runPowerProfileTests() {
    Check.suite("PowerProfile") {

        Check.test("the power source and Low Power Mode pick the profile") {
            Check.expectEqual(PowerProfile.forPowerSource(onACPower: true), .performance)
            Check.expectEqual(PowerProfile.forPowerSource(onACPower: false), .balanced)
            Check.expectEqual(PowerProfile.forPowerSource(onACPower: false, lowPowerMode: true), .saver)
            Check.expectEqual(PowerProfile.forPowerSource(onACPower: true, lowPowerMode: true), .saver,
                              "Low Power Mode asks for less even when plugged in")
        }

        // The whole point of the profiles: each samples less often than the last,
        // never less completely. The figures stay exact because interface counters
        // are read by difference and nettop reports a delta per sample.
        Check.test("each profile samples less often than the one before") {
            let order: [PowerProfile] = [.performance, .balanced, .saver]
            for (faster, slower) in zip(order, order.dropFirst()) {
                Check.expectTrue(slower.interfaceInterval(unattended: false)
                                 > faster.interfaceInterval(unattended: false),
                                 "\(slower.rawValue) must read the counters less often than \(faster.rawValue)")
                Check.expectTrue(slower.nettopSampleInterval > faster.nettopSampleInterval,
                                 "\(slower.rawValue) must sample nettop less often than \(faster.rawValue)")
            }
        }

        // Relaxed again while nobody can see the menu bar, in every profile: totals
        // keep accumulating, but nobody is reading a readout they cannot see.
        Check.test("nobody watching relaxes the sampler further") {
            for profile in PowerProfile.allCases {
                Check.expectTrue(profile.interfaceInterval(unattended: true)
                                 > profile.interfaceInterval(unattended: false),
                                 "\(profile.rawValue) should relax while nobody watches")
            }
        }

        // For measuring a profile without unplugging. Only a launch argument can
        // do it, so an override never outlives the run that asked for it.
        Check.test("a launch argument can force a profile") {
            Check.expectEqual(PowerProfile.current(arguments: [PowerProfile.argumentKey: "saver"]), .saver)
            Check.expectEqual(PowerProfile.current(arguments: [PowerProfile.argumentKey: "balanced"]), .balanced)
            let live = PowerProfile.forPowerSource(onACPower: PowerSource.isOnACPower,
                                                   lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
            Check.expectEqual(PowerProfile.current(arguments: [PowerProfile.argumentKey: "turbo"]), live,
                              "an unknown name falls back to the live profile")
            Check.expectEqual(PowerProfile.current(arguments: [:]), live)
        }

        // nettop's interval is a whole number of seconds, its own minimum, and a
        // restart-costing change — so it must never be varied by screen state.
        Check.test("nettop intervals are whole seconds of at least one") {
            for profile in PowerProfile.allCases {
                Check.expectTrue(profile.nettopSampleInterval >= 1,
                                 "\(profile.rawValue) asked for a sub-second nettop")
            }
        }

        // Otherwise the "active now" dot blinks off between samples on an app that
        // never stopped transferring.
        Check.test("the activity window covers the gap between samples") {
            for profile in PowerProfile.allCases {
                Check.expectTrue(profile.activityWindow
                                 >= TimeInterval(profile.nettopSampleInterval) * 2,
                                 "\(profile.rawValue) would blink the active dot")
            }
        }

        // No stored preference, no migration, nothing to get out of step: the
        // profile is derived, and this is what keeps it that way.
        Check.test("the profile is derived, never persisted") {
            let key = "powerProfile"
            UserDefaults.standard.removeObject(forKey: key)
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("profile-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: url) }
            let model = MonitorViewModel(store: UsageStore(storeURL: url))
            let live = PowerProfile.forPowerSource(onACPower: PowerSource.isOnACPower,
                                                   lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
            Check.expectEqual(model.profile, live,
                              "the model must adopt the live power source")
            Check.expectNil(UserDefaults.standard.object(forKey: key),
                            "the profile must not be written to defaults")
            // And a stored value, however it got there, is not an override.
            UserDefaults.standard.set("saver", forKey: key)
            defer { UserDefaults.standard.removeObject(forKey: key) }
            Check.expectEqual(PowerProfile.current(), live, "only a launch argument can force a profile")
        }
    }
}

func runMenuBarTitleTests() {
    // Every case the status item will realistically display, spanning all units.
    let cases: [(down: Double, up: Double, label: String)] = [
        (0, 0, "idle"),
        (1, 1, "1 B/s"),
        (512, 64, "bytes"),
        (131_072, 12_288, "spec example 128 KB/s ↑ 12 KB/s"),
        (1_048_576, 524_288, "1 MB/s"),
        (10_485_760, 1_048_576, "10 MB/s"),
        (117_440_512, 8_388_608, "gigabit"),
        (1_073_741_824, 104_857_600, "1 GB/s"),
        (0, 1_073_741_824, "upload only"),
    ]

    // `MonitorViewModel` publishes a new rate only when these strings change, so
    // what counts as "the same title" is a correctness contract, not cosmetics:
    // too loose and the menu bar freezes, too tight and an idle machine re-lays out
    // the popover twice a second for nothing.
    Check.suite("MenuBarTitle — the redraw key") {

        // The idle case, and the reason the optimisation is worth anything: a Mac
        // doing nothing renders the identical title on every single tick.
        Check.test("an idle machine renders one unchanging title") {
            let a = MenuBarTitle.string(down: 0, up: 0)
            let b = MenuBarTitle.string(down: 0, up: 0)
            Check.expectEqual(a, b)
            // Sub-1 B/s is sampler noise and formats to "0 B/s", so a trickle of
            // stray bytes must not start repainting the menu bar either.
            Check.expectEqual(MenuBarTitle.string(down: 0.4, up: 0.9), a,
                              "sub-1 B/s noise must not count as a change")
        }

        // Rates that round to the same displayed figure are the same title: the
        // image is a pure function of these two lines.
        Check.test("rates that display identically share a title") {
            Check.expectEqual(MenuBarTitle.string(down: 1_048_576, up: 0),
                              MenuBarTitle.string(down: 1_048_580, up: 0),
                              "1.0 MB/s either way")
        }

        // And the converse, or the menu bar would stop updating.
        Check.test("a visible change is a different title") {
            let quiet = MenuBarTitle.string(down: 0, up: 0)
            for rate in [1.0, 1500.0, 2_500_000.0] {
                Check.expectFalse(MenuBarTitle.string(down: rate, up: 0) == quiet,
                                  "\(rate) B/s should differ from idle")
            }
            Check.expectFalse(MenuBarTitle.string(down: 1500, up: 0)
                              == MenuBarTitle.string(down: 1500, up: 2500),
                              "the upload line must count too")
        }
    }

    // The same live title, written in bits when Settings says so.
    Check.suite("MenuBarTitle — speeds in bits") {

        // The readout must not twitch when someone changes the unit, nor as
        // traffic crosses a boundary while in bits.
        Check.test("every rate renders at the bytes title's width in bits too") {
            let reference = (MenuBarTitle.renderedWidth(down: 0, up: 0) * 100).rounded()
            for c in cases {
                let width = (MenuBarTitle.renderedWidth(down: c.down, up: c.up, unit: .bits) * 100).rounded()
                Check.expectEqual(width, reference, c.label)
            }
        }

        // Eight bits to the byte, then the decimal steps lines are sold in.
        Check.test("bytes per second are written as bits on the line-speed scale") {
            Check.expectEqual(MenuBarTitle.string(down: 1_250_000, up: 125_000, unit: .bits),
                              "↓ 10.00 Mb/s\n↑  1.00 Mb/s")
            Check.expectEqual(MenuBarTitle.string(down: 2_000, up: 0, unit: .bits),
                              "↓ 16.00 Kb/s\n↑  0.00 b/s ")
        }

        Check.test("sub-1 B/s noise is zero in bits as well") {
            Check.expectEqual(MenuBarTitle.string(down: 0.4, up: 0.9, unit: .bits),
                              MenuBarTitle.string(down: 0, up: 0, unit: .bits))
        }

        // The view model skips a redraw when this key is unchanged, so changing
        // the unit with the rates standing still must still count as a change.
        Check.test("the unit is part of the redraw key") {
            Check.expectFalse(MenuBarTitle.string(down: 1_048_576, up: 0, unit: .bits)
                              == MenuBarTitle.string(down: 1_048_576, up: 0, unit: .bytes))
        }
    }

    Check.suite("MenuBarTitle — width stability") {

        // The invariant that actually matters. An earlier version padded only
        // the digits and used `monospacedDigitSystemFont`; that rendered these
        // same cases at 7 different widths spanning 97.19–125.67 pt, so the menu
        // bar shifted every time traffic crossed a unit boundary. Character
        // counts alone do not catch it — this must measure real glyph metrics.
        Check.test("every rate renders at an identical pixel width") {
            let widths = cases.map { MenuBarTitle.renderedWidth(down: $0.down, up: $0.up) }
            let rounded = Set(widths.map { ($0 * 100).rounded() })
            Check.expectEqual(rounded.count, 1,
                              "expected one width, got "
                              + "\(rounded.sorted().map { $0 / 100 })")
        }

        // Guards the font choice specifically: monospacedDigitSystemFont would
        // pass a character-count test and fail this one.
        Check.test("the title font is fully monospaced, not monospaced-digit") {
            let font = MenuBarTitle.font
            let digit = NSAttributedString(string: "0", attributes: [.font: font]).size().width
            let space = NSAttributedString(string: " ", attributes: [.font: font]).size().width
            let letter = NSAttributedString(string: "B", attributes: [.font: font]).size().width
            Check.expectEqual(Double((digit * 100).rounded()), Double((space * 100).rounded()),
                              "space must match digit advance")
            Check.expectEqual(Double((digit * 100).rounded()), Double((letter * 100).rounded()),
                              "letter must match digit advance")
        }

        // Right alignment discards trailing whitespace during layout, which
        // silently undoes the unit-field padding and shifts the glyphs by a
        // character even though the measured width stays constant.
        Check.test("alignment is left so trailing pad is not discarded") {
            let attributed = MenuBarTitle.attributed(down: 0, up: 0)
            let style = attributed.attribute(.paragraphStyle, at: 0,
                                             effectiveRange: nil) as? NSParagraphStyle
            Check.expectNotNil(style)
            Check.expectTrue(style?.alignment == .left,
                             "got \(String(describing: style?.alignment))")
        }

        // The padding only survives if it is actually present in the string.
        Check.test("short units are trailing-padded") {
            Check.expectTrue(ByteFormat.menuBarRate(0).hasSuffix("B/s "),
                             "‘\(ByteFormat.menuBarRate(0))’ should end in a pad space")
            Check.expectTrue(ByteFormat.menuBarRate(131_072).hasSuffix("KB/s"),
                             "4-char units need no pad")
        }

        Check.test("renders as two stacked lines, download first") {
            let title = MenuBarTitle.string(down: 14.14 * 1024, up: 28.69 * 1024)
            let lines = title.components(separatedBy: "\n")
            Check.expectEqual(lines.count, 2, "got ‘\(title)’")
            Check.expectTrue(lines[0].hasPrefix("↓"), "first line must be download")
            Check.expectTrue(lines[1].hasPrefix("↑"), "second line must be upload")
            Check.expectTrue(lines[0].contains("14.14 KB/s"), "got ‘\(lines[0])’")
            Check.expectTrue(lines[1].contains("28.69 KB/s"), "got ‘\(lines[1])’")
        }

        /// The stacked pair has to fit the 22 pt menu bar. At 9 pt it measured
        /// exactly 22.0 and the top line's ascenders were clipped once the
        /// button's insets applied, so there must be real margin.
        Check.test("two lines fit inside the menu bar height") {
            for (down, up, _) in cases {
                let height = MenuBarTitle.renderedHeight(down: down, up: up)
                Check.expectTrue(height < Double(MenuBarTitle.menuBarHeight),
                                 "two-line height \(height) must be under "
                                 + "\(MenuBarTitle.menuBarHeight) pt")
            }
        }

        /// The status item shows an image, not a title, because NSButton drew a
        /// multi-line title outside its own bounds. The image must be exactly the
        /// menu bar height and keep its colour.
        Check.test("status item image is menu-bar sized and not a template") {
            let image = MenuBarTitle.image(down: 14.14 * 1024, up: 28.69 * 1024)
            Check.expectEqual(Double(image.size.height),
                              Double(MenuBarTitle.menuBarHeight),
                              "image must fill the bar height exactly")
            Check.expectTrue(image.size.width > 0, "image has no width")
            // A template image would be recoloured to the monochrome bar tint,
            // discarding the green.
            Check.expectFalse(image.isTemplate, "template would lose the tint")
        }

        Check.test("image width is identical for every rate") {
            let widths = Set(cases.map {
                (MenuBarTitle.image(down: $0.down, up: $0.up).size.width * 100).rounded()
            })
            Check.expectEqual(widths.count, 1,
                              "expected one width, got \(widths.sorted().map { $0 / 100 })")
        }

        /// The two lines carry different colours, so the attributed string must
        /// have two distinct foreground runs rather than one uniform tint.
        Check.test("download and upload lines are tinted separately") {
            let attributed = MenuBarTitle.attributed(down: 1024, up: 1024)
            let text = attributed.string
            let newline = text.distance(from: text.startIndex,
                                        to: text.firstIndex(of: "\n")!)

            let downColour = attributed.attribute(.foregroundColor, at: 0,
                                                  effectiveRange: nil) as? NSColor
            let upColour = attributed.attribute(.foregroundColor, at: newline + 1,
                                                effectiveRange: nil) as? NSColor
            Check.expectTrue(downColour == MenuBarTitle.downTint, "download tint")
            Check.expectTrue(upColour == MenuBarTitle.upTint, "upload tint")
            Check.expectFalse(downColour == upColour, "the two lines must differ")
        }

        /// The exact values requested: #51FF70 download, #E5E5E5 upload.
        Check.test("tints are the specified sRGB values") {
            func hex(_ colour: NSColor) -> String {
                let c = colour.usingColorSpace(.sRGB) ?? colour
                return String(format: "#%02X%02X%02X",
                              Int((c.redComponent * 255).rounded()),
                              Int((c.greenComponent * 255).rounded()),
                              Int((c.blueComponent * 255).rounded()))
            }
            Check.expectEqual(hex(MenuBarTitle.downTint), "#51FF70")
            Check.expectEqual(hex(MenuBarTitle.upTint), "#E5E5E5")
        }

        // AppKit announces the appearance again after every new picture; a
        // new picture for each announcement kept the app busy for good (#719).
        Check.test("the bar's appearance asks for a new picture only when it turns light or dark") {
            let dark = NSAppearance(named: .darkAqua)!
            let vibrantDark = NSAppearance(named: .vibrantDark)!
            let light = NSAppearance(named: .aqua)!
            let start = Date(timeIntervalSinceReferenceDate: 0)
            func at(_ s: TimeInterval) -> Date { start.addingTimeInterval(s) }
            var gate = BarShadeGate()
            Check.expectEqual(gate.decide(dark, now: at(0)), .draw, "the first one draws")
            Check.expectEqual(gate.decide(dark, now: at(5)), .same, "the same again: no new picture")
            Check.expectEqual(gate.decide(vibrantDark, now: at(6)), .same, "another dark: no new picture")
            Check.expectEqual(gate.decide(light, now: at(7)), .draw, "dark to light: a new picture")
            Check.expectEqual(gate.decide(light, now: at(9)), .same, "light again: no new picture")
            Check.expectEqual(gate.decide(dark, now: at(10)), .draw, "light to dark: a new picture")
        }

        // Two displays, one bar light and one dark: the announcements could
        // take turns, each a change. Spaced out, at most one picture a second.
        Check.test("bars that take turns light and dark make at most one picture a second") {
            let dark = NSAppearance(named: .darkAqua)!
            let light = NSAppearance(named: .aqua)!
            let start = Date(timeIntervalSinceReferenceDate: 0)
            var gate = BarShadeGate()
            var pictures = 0
            // Ten announcements a second for ten seconds, alternating.
            for i in 0..<100 {
                if gate.decide(i % 2 == 0 ? dark : light, now: start.addingTimeInterval(Double(i) / 10)) == .draw {
                    pictures += 1
                }
            }
            Check.expectTrue(pictures <= 10, "\(pictures) pictures in 10 s")
            // A change that comes too soon is asked again, not lost.
            var later = BarShadeGate()
            _ = later.decide(dark, now: start)
            Check.expectEqual(later.decide(light, now: start.addingTimeInterval(0.25)), .wait(0.75))
            Check.expectEqual(later.decide(light, now: start.addingTimeInterval(1)), .draw)
        }
    }
}

