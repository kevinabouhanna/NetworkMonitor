import AppKit
import SwiftUI

// The live speeds' settings and the popover's (#936), moved from General into
// Settings › Appearance's panel: shown when Live speed or the popover is
// clicked in the picture. One home each.

/// Live speed's speeds: their unit, how often they refresh, and their colors.
struct LiveSpeedSections: View {
    @ObservedObject var speedTest: SpeedTestController
    @ObservedObject var speedRefresh: SpeedRefreshSetting
    @ObservedObject var colors: MenuBarColors
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var state: SettingsPaneState

    var body: some View {
        Group {
            // One choice for every speed, so the menu bar and the speed test never
            // show the same line in two different units.
            Section {
                // In LabeledContent, so the switch sits at the row's right edge
                // like every other control here. A segmented Picker sized to fit
                // keeps its label, and stopped short of the edge (#51).
                ExplainedRow(L("Show speeds in"),
                             L("In the menu bar or on the Dock icon, and in the speed test. Data you've used is always counted in MB and GB, the way data plans are sold."), docs: .menuBarReadout) {
                    SettingsSwitch(L("Show speeds in"), selection: $speedTest.unit, options: SpeedUnit.allCases) { $0.label }
                }
                // One interval for the live speeds (#808): Auto at the left,
                // then 1–5 s. Always shown, as the main window's Live page
                // follows it whatever the app shows in.
                // Stepped, so ← and → move it a position (unstepped, an arrow
                // moved it less than half of one, and it stayed put); its
                // steps show as a fine dotted scale under the track.
                ExplainedRow(L("Refresh speeds every"),
                             L("How often the live speeds change: in the menu bar, on the Dock icon, and in Live, in the popover and in the main window. Auto: as often as the Mac's power allows, each figure smoothed a little. 1 to 5 seconds: each figure is the average speed over that time, short bursts included, and the menu bar and the Dock icon change together. Totals are the same either way."), docs: .menuBarReadout) {
                    HStack(spacing: 8) {
                        Slider(value: $speedRefresh.position,
                               in: 0...Double(SpeedRefresh.lastPosition), step: 1) {
                            Text(L("Refresh speeds every"))
                        }
                        .labelsHidden()
                        .frame(width: 180)
                        .accessibilityValue(speedRefresh.refresh.spoken)
                        // The slider reads it out; this is for the eye.
                        Text(speedRefresh.refresh.label)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                }
            }
            // The live rates' colours (#45), and which of them is on top in the
            // menu bar (#772). A speed test's colours follow from these, so the
            // two never look alike; they're shown, not offered. Ready-made pairs
            // first (#688), your own behind Custom….
            Section {
                // One order wherever the speeds show: the menu bar, and the
                // Dock icon when it's the speeds (#772). Gone when neither
                // shows them (#904).
                if placement.showsSpeeds {
                    ExplainedRow(L("Speed on top"),
                                 L("Which speed is on the upper line wherever the speeds show: in the menu bar, and on the Dock icon when it shows them. Live and during a speed test. Each keeps its arrow and color, and VoiceOver reads them in that order."), docs: .menuBarReadout) {
                        SettingsSwitch(L("Speed on top"), selection: $colors.uploadFirst, options: [false, true]) {
                            $0 ? L("Upload") : L("Download")
                        }
                    }
                }
                // The menu bar's own colour by default (#956), first among
                // the pairs (#968): white on a dark bar, black on a light
                // one, as macOS draws its icons. The Dock icon and Live keep
                // the last pair picked then.
                SpeedColorPresets(colors: colors, offersMenuBar: placement.drawsSpeedsInMenuBar)
                let custom = state.customColorsShown || (colors.preset == nil && !colors.followsBar)
                // Your own colors stay in view while they're in use: no
                // button to hide them then.
                if colors.preset != nil || colors.followsBar {
                    HStack {
                        Spacer()
                        Button(custom ? L("Hide Custom Colors") : L("Custom…")) {
                            state.customColorsShown = !custom
                        }
                    }
                }
                if custom {
                    // How the bar's light or dark changes them (#672), behind an ⓘ.
                    ExplainedRow(L("Download"), L("Drawn as picked on a dark menu bar. On a light one, as over a light wallpaper, it's drawn darker, in the same hue, so it stays readable."), docs: .menuBarReadout) {
                        ColorPicker(L("Download"), selection: binding(\.download), supportsOpacity: false)
                            .labelsHidden()
                    }
                    ExplainedRow(L("Upload"), L("Drawn as picked on a dark menu bar. On a light one, as over a light wallpaper, it's drawn darker, in the same hue, so it stays readable."), docs: .menuBarReadout) {
                        ColorPicker(L("Upload"), selection: binding(\.upload), supportsOpacity: false)
                            .labelsHidden()
                    }
                    // Once shown, kept until hidden or the pane closes: a pair
                    // chosen with the color panel open mustn't take its well
                    // away, or change the pane's height under it.
                    .onAppear { state.customColorsShown = true }
                }
                ExplainedRow(L("During a speed test"),
                             L("A speed test shows its figures in its own colors, kept clear of these, so they're never taken for live rates."), docs: .menuBarReadout) {
                    // In the menu bar's order (#772).
                    let rows = [("↓", colors.test.down), ("↑", colors.test.up)]
                    HStack(spacing: 6) {
                        ForEach(Array((colors.uploadFirst ? rows.reversed() : rows).enumerated()), id: \.offset) { index, row in
                            Text(row.0).padding(.leading, index == 0 ? 0 : 4)
                            ColorSwatch(color: row.1)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Speed colors"))
            } footer: {
                // Where they show, which the menu bar's icon changes: Live
                // keeps them (#904).
                SettingsFootnote(speedColorsFootnote)
            }
        }
        // Custom… starts folded again next time, unless your own colors are in use.
        .onDisappear { state.customColorsShown = false }
    }

    /// Where the speed colors show (#904): Live always, the menu bar only
    /// while it shows the speeds, and the popover only where there's a menu
    /// bar item. Kevin took them for unused once the menu bar showed the icon.
    private var speedColorsFootnote: String {
        guard placement.placement.showsMenuBar else {
            return L("On the Dock icon when it shows the speeds, and in Live, in the main window.")
        }
        guard placement.drawsSpeedsInMenuBar else {
            return L("In Live, in the popover and the main window, and on the Dock icon when it shows the speeds. The menu bar shows the icon, in the speed test's colors during a test.")
        }
        if colors.followsBar {
            return L("Menu bar: the speeds in the menu bar's own color, white on a dark bar and black on a light one, like macOS's icons, readable over any wallpaper. The Dock icon and Live keep the last colors picked. A pair or Custom… puts the speeds in the menu bar in those colors too.")
        }
        return L("In the menu bar, on the Dock icon when it shows the speeds, and in Live, in the popover and the main window.")
    }

    /// A colour well's binding. Whatever space the colour panel hands back, the
    /// menu bar gets the sRGB colour that is saved.
    private func binding(_ line: ReferenceWritableKeyPath<MenuBarColors, NSColor>) -> Binding<CGColor> {
        Binding(get: { colors[keyPath: line].cgColor },
                set: { picked in
                    guard let color = NSColor(cgColor: picked) else { return }
                    // Kept open while picking, even past a ready-made pair:
                    // the pane's height mustn't change under the color panel.
                    state.customColorsShown = true
                    let new = MenuBarColors.normalized(color)
                    // The panel sends its colour again while it's open: only
                    // a new one is a choice, the menu bar's too (#968).
                    guard MenuBarColors.hex(new) != MenuBarColors.hex(colors[keyPath: line]) else { return }
                    if placement.drawsSpeedsInMenuBar { colors.stopFollowingBar() }
                    colors[keyPath: line] = new
                })
    }
}

/// The popover's Data totals (#946): when they started, how often they're
/// read, and starting them over. Moved from General to the popover's Data,
/// what they're the totals of.
struct PopoverTotalsSection: View {
    @ObservedObject var model: MonitorViewModel

    var body: some View {
        Section {
            ExplainedRow(L("Counting since"),
                         L("What this connection has used, per app, all the time. The totals start over when you join a different network, and at midnight. History keeps every hour of it."), docs: .perConnectionTotal) {
                Text(model.countingSince, format: .dateTime.hour().minute())
                    .monospacedDigit()
            }
            // Stated, not offered. There is nothing to choose here — the
            // point is that the app handles it — but a reader who notices the
            // list updating every 3 s instead of every 1 s deserves to know
            // that is deliberate and costs them no accuracy.
            LabeledContent(L("Sampling")) {
                switch model.profile {
                case .performance:
                    Label(L("Every second, plugged in"), systemImage: "bolt.fill")
                case .balanced:
                    Label(L("Every 3 seconds on battery, same totals"), systemImage: "battery.75")
                case .saver:
                    Label(L("Every 10 seconds in Low Power Mode, same totals"), systemImage: "leaf.fill")
                }
            }
            // One button, not two. Usage is bucketed per network internally,
            // but the popover never names the network, so "this network" vs
            // "all networks" had no visible referent and only caused doubt.
            LabeledContent(L("Start the totals over")) {
                Button(L("Reset Now")) { model.resetCurrentNetwork() }
            }
        } header: {
            Text(L("Popover totals"))
        }
    }
}

/// Data used's color in the menu bar (#1009), as Live speed has its colors:
/// the menu bar's own first, the default, then ready-made colors, and your
/// own behind Custom…. Kevin, 23 Dec 2026: "I should be able to change the
/// color of data too, just like live speed."
struct DataColorSection: View {
    @ObservedObject var colors: MenuBarColors
    @ObservedObject var state: SettingsPaneState

    static let menuBarID = SpeedColorPresets.menuBarID
    /// What the color well shows while Menu bar is picked.
    static let wellStandIn = MenuBarColors.normalized(.white)

    var body: some View {
        let chosen = colors.data == nil ? Self.menuBarID : colors.dataPreset
        let custom = state.customDataColorShown || (colors.data != nil && colors.dataPreset == nil)
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 7), spacing: 10) {
                choice(L("Menu bar"), id: Self.menuBarID, chosen: chosen,
                       hint: L("Data used in the menu bar's own color, like macOS's icons")) {
                    HStack(spacing: 0) {
                        sample(.white, background: Color(white: 0.12))
                        sample(.black, background: Color(white: 0.93))
                    }
                } action: { colors.data = nil }
                ForEach(MenuBarColors.dataPresets, id: \.id) { preset in
                    choice(preset.name, id: preset.id, chosen: chosen, hint: nil) {
                        HStack(spacing: 0) {
                            sample(preset.color, background: Color(white: 0.12))
                            sample(MenuBarColors.readable(preset.color, onDark: false,
                                                          lightest: MenuBarColors.lightestOnLightBar),
                                   background: Color(white: 0.93))
                        }
                    } action: { colors.data = preset.color }
                }
            }
            if !custom {
                HStack {
                    Spacer()
                    Button(L("Custom…")) { state.customDataColorShown = true }
                }
            } else {
                ExplainedRow(L("Color"), L("Drawn as picked on a dark menu bar. On a light one, as over a light wallpaper, it's drawn darker, in the same hue, so it stays readable."), docs: .menuBarReadout) {
                    ColorPicker(L("Color"), selection: binding, supportsOpacity: false)
                        .labelsHidden()
                }
                .onAppear { state.customDataColorShown = true }
            }
        } header: {
            Text(L("Data used's color"))
        } footer: {
            SettingsFootnote(L("In the menu bar. Menu bar: its own color, white on a dark bar and black on a light one, like macOS's icons, readable over any wallpaper."))
        }
        .onDisappear { state.customDataColorShown = false }
    }

    /// The color well's: whatever space the color panel hands back, the
    /// sRGB color that's saved.
    private var binding: Binding<CGColor> {
        Binding(get: { (colors.data ?? Self.wellStandIn).cgColor },
                set: { picked in
                    guard let color = NSColor(cgColor: picked) else { return }
                    state.customDataColorShown = true
                    let new = MenuBarColors.normalized(color)
                    // The panel sends its color again while it's open: with
                    // Menu bar picked, that's the well's stand-in white, never
                    // a choice, or Menu bar wouldn't stay picked.
                    let shown = colors.data ?? Self.wellStandIn
                    guard MenuBarColors.hex(shown) != MenuBarColors.hex(new) else { return }
                    colors.data = new
                })
    }

    private func choice<Sample: View>(_ name: String, id: String, chosen: String?, hint: String?,
                                      @ViewBuilder sample: () -> Sample,
                                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                sample()
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.35)))
                Text(name).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(5)
            .overlay(RoundedRectangle(cornerRadius: 7)
                .strokeBorder(chosen == id ? Color.accentColor : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityHint(hint ?? "")
        .accessibilityAddTraits(chosen == id ? .isSelected : [])
        .help(hint ?? name)
    }

    /// Data used's figure as the menu bar shows it, in one color.
    private func sample(_ color: NSColor, background: Color) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(verbatim: ByteFormat.bytes(1_200_000_000)).foregroundStyle(Color(nsColor: color))
            Text(L("Today")).foregroundStyle(Color(nsColor: color).opacity(0.72))
        }
        .font(.system(size: 10, design: .monospaced))
        .lineLimit(1).minimumScaleFactor(0.6)
        .padding(.horizontal, 5).padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .background(background)
        .accessibilityHidden(true)
    }
}
