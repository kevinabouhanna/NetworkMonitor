import AppKit
import SwiftUI

// Settings' panes, each a grouped form in the shape of System Settings: labels on
// the left, controls on the right, sections with a line of explanation beneath.
// The main window shows them: General under Settings, the rest behind each section's gear (#436).
//
// Quit is deliberately not here. It is a menu bar app, and the menu bar is where
// a Mac user looks to quit one — it stays on the status item's right-click menu.

/// The narrowest a settings page reads well at in the main window (#436):
/// between the 648 pt the forms had and the 768 pt the History pane had
/// (#61). Wider than this, the page fills the window (#825).
enum SettingsMetrics {
    static let paneWidth: CGFloat = 720
    /// The lists and your rules in Ads and Trackers' settings (#436): they scroll inside
    /// this height, so the pane is the same size whichever is shown.
    static let adsSetupHeight: CGFloat = 420
}

// MARK: - General

struct GeneralSettingsPane: View {
    @ObservedObject var model: MonitorViewModel
    @ObservedObject var speedTest: SpeedTestController
    @ObservedObject var colors: MenuBarColors
    @ObservedObject var wifiNames: WiFiNames
    @ObservedObject var state: SettingsPaneState
    @ObservedObject var updates: UpdateController
    /// Menu bar, Dock or both (#69).
    @ObservedObject var placement: AppPlacementSetting
    /// The popover's views and their order (#802).
    @ObservedObject var popoverLayout: PopoverLayout
    /// How often the live speeds refresh (#808).
    @ObservedObject var speedRefresh: SpeedRefreshSetting
    /// Opens a section's settings in the main window (#436).
    let onOpenSection: (MainSection) -> Void
    /// Uninstall…, which the old About pane had.
    let onUninstall: () -> Void

    init(model: MonitorViewModel, state: SettingsPaneState, onOpenSection: @escaping (MainSection) -> Void = { _ in },
         onUninstall: @escaping () -> Void = {}) {
        self.model = model
        self.speedTest = model.speedTest
        self.colors = model.menuBarColors
        self.wifiNames = model.wifiNames
        self.state = state
        self.updates = model.updates
        self.placement = AppPlacementSetting.shared
        self.popoverLayout = model.popoverLayout
        self.speedRefresh = model.speedRefresh
        self.onOpenSection = onOpenSection
        self.onUninstall = onUninstall
    }

    var body: some View {
        Form {
            // The app's language (#433): the Mac's unless one is chosen here.
            Section {
                LanguageRow()
            }

            // Each row's explanation is behind an ⓘ beside it (#189).
            Section {
                ExplainedRow(L("Start at login"),
                             L("Opens NetworkMonitor automatically when you log in. Quitting still quits it — it won't reopen until your next login."), docs: .install) {
                    Toggle(L("Start at login"), isOn: $state.launchAtLogin)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .onChange(of: state.launchAtLogin) { enabled in apply(enabled) }
                }
                // Where the app shows (#69): one control with three choices,
                // never neither. Takes effect at once.
                ExplainedRow(L("Show NetworkMonitor in"),
                             L("Menu bar: the live speeds or the app's icon in the menu bar, and a Dock icon only while a window is open. Dock: nothing in the menu bar; the Dock icon shows the speeds or the app's icon, and its menu has what the menu bar item's menu has. Both: the menu bar item, and a Dock icon all the time, showing the app's icon or the speeds."), docs: .dock) {
                    SettingsSwitch(L("Show NetworkMonitor in"), selection: $placement.placement, options: AppPlacement.allCases) { $0.label }
                }
                // What the Dock icon shows (#523): only there while there's a
                // Dock icon all the time, in Dock or Both, each with its own.
                if placement.placement.showsDock {
                    ExplainedRow(L("Dock icon"),
                                 L("First priority: the whole Dock icon shows the first of What matters most: the live speeds in the speed colors, the data you've used, your connections, or a shield that says whether ad blocking is on. App icon: NetworkMonitor's own icon. Dock and Both each keep their own choice: First priority to begin with in Dock, App icon in Both."), docs: .dock) {
                        SettingsSwitch(L("Dock icon"), selection: $placement.dockIcon, options: DockIcon.allCases) { $0.label }
                    }
                }
                // How that icon looks (#807): only while it shows the speeds,
                // one choice for Dock and Both.
                if placement.drawsOnDock {
                    ExplainedRow(L("Appearance"),
                                 L("System: the Dock icon follows your Mac's appearance, and changes when it does. Light or Dark: it stays that way whatever the Mac is set to. One choice for Dock and Both."), docs: .dock) {
                        SettingsSwitch(L("Appearance"), selection: $placement.dockAppearance, options: DockAppearance.allCases) { $0.label }
                    }
                }
            }

            // What matters most (#936): the parts in your order, the menu
            // bar's in it (#923) and the Dock's the first.
            MenuBarPartsSection(placement: placement)

            if updates.isAvailable { updatesSection }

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

            // Finish setting up (#870): what the welcome window offers that's
            // still off, for anyone who said "not now" (#134). Gone once
            // everything's on.
            FinishSettingUpSection(filter: model.filter, wifiNames: wifiNames, metering: model.metering)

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
                SpeedColorPresets(colors: colors)
                let custom = state.customColorsShown || colors.preset == nil
                // Your own colors stay in view while they're in use: no
                // button to hide them then.
                if colors.preset != nil {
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

            // What the popover shows, and the buttons' order (#802).
            Section {
                PopoverViewsList(layout: popoverLayout)
            } header: {
                Text(L("Popover"))
            } footer: {
                SettingsFootnote(L("The popover opens on Live, or on the first view shown while Live is hidden. A hidden view keeps its window and its settings."))
            }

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

            if let error = state.errorMessage {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }

            // Each section's own settings (#436): the same pages its gear
            // shows, one home each, reached from here too.
            Section {
                ForEach(MainSection.features) { section in
                    Button { onOpenSection(section) } label: {
                        HStack {
                            Label(section.title, systemImage: section.symbol)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Open the settings for %@", section.title))
                }
            } header: {
                Text(L("Sections"))
            } footer: {
                SettingsFootnote(L("Also behind the gear in each section."))
            }

            Section {
                LabeledContent(L("Remove NetworkMonitor and everything it set up")) {
                    Button(L("Uninstall NetworkMonitor…"), action: onUninstall)
                }
            }
        }
        .settingsForm()
        // Each time it shows (#871): the login item changed in the welcome
        // window or in System Settings, and the helper as it is now.
        .onAppear {
            state.launchAtLogin = LoginItem.isEnabled
            model.metering.refreshHelper()
        }
        // Custom… starts folded again next time, unless your own colors are in use.
        .onDisappear { state.customColorsShown = false }
    }

    /// Updating itself (#132, #710), in view as Settings opens: the version,
    /// what it's doing, and a sentence that says what the switches, as they
    /// are, do. The details are behind each ⓘ.
    private var updatesSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    if updates.readyVersion != nil {
                        Button(L("Restart Now")) { updates.restartNow() }
                    } else if updates.pendingVersion != nil {
                        Button(L("What's New")) { updates.showPendingUpdate() }
                        Button(L("Install & Restart")) { updates.installPendingUpdate() }
                    } else {
                        Button(L("Check Now")) { updates.checkForUpdates() }
                            .disabled(!updates.canCheck)
                    }
                }
            } label: {
                Text(verbatim: "NetworkMonitor \(updates.currentVersion)")
                Text(updates.status)
            }
            ExplainedRow(L("Check for updates automatically"),
                         L("Once a day, NetworkMonitor asks GitHub whether there's a newer version. Never on a hotspot."), docs: .updates) {
                Toggle(L("Check for updates automatically"), isOn: $updates.checksAutomatically)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
            ExplainedRow(L("Install updates automatically"), UpdateCopy.installsInfo, docs: .updates) {
                Toggle(L("Install updates automatically"), isOn: $updates.installsAutomatically)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    // Only the switch: the ⓘ says what it needs.
                    .disabled(!updates.checksAutomatically)
            }
            // Betas (#585): new versions before everyone else.
            ExplainedRow(L("Get beta versions"),
                         L("Beta versions come to you before everyone else, to try new things early. They may have problems. Switched off, you keep a beta until the next version comes out."), docs: .updates) {
                Toggle(L("Get beta versions"), isOn: $updates.getsBetas)
                    .toggleStyle(.switch)
                    .labelsHidden()
            }
        } header: {
            Text(L("Updates"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                SettingsFootnote(updates.whatHappens)
                if updates.getsBetas {
                    Link(L("Report a problem with a beta"), destination: Self.betaReportURL)
                        .font(.system(size: 11))
                }
            }
        }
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
                    colors[keyPath: line] = MenuBarColors.normalized(color)
                })
    }

    private func apply(_ enabled: Bool) {
        // Read again when General shows (#871): nothing to change. A login
        // item waiting for approval reads as off, and mustn't be unregistered.
        guard enabled != LoginItem.isEnabled else { return }
        do {
            if enabled { try LoginItem.enable() } else { try LoginItem.disable() }
            state.errorMessage = nil
        } catch {
            state.errorMessage = error.localizedDescription
            // Snap the switch back so it never claims a state that did not stick.
            state.launchAtLogin = LoginItem.isEnabled
        }
    }
}

/// The ready-made speed color pairs (#688), each shown as the readout looks
/// on a dark and on a light menu bar, the one in use ringed. A button each,
/// named for VoiceOver by its color, and said to be chosen when it is.
private struct SpeedColorPresets: View {
    @ObservedObject var colors: MenuBarColors

    var body: some View {
        let chosen = colors.preset?.id
        // Six equal columns across the whole row (#695).
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
            ForEach(MenuBarColors.presets) { preset in
                Button { colors.choose(preset) } label: {
                    VStack(spacing: 4) {
                        HStack(spacing: 0) {
                            chip(preset.tints, background: Color(white: 0.12))
                            chip(preset.tints.onBar(dark: false), background: Color(white: 0.93))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.35)))
                        Text(preset.name).font(.callout)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(5)
                    .overlay(RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(chosen == preset.id ? Color.accentColor : .clear, lineWidth: 2))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.name)
                .accessibilityAddTraits(chosen == preset.id ? .isSelected : [])
            }
        }
    }

    private func chip(_ tints: MenuBarTints, background: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("↓ 1.2").foregroundStyle(Color(nsColor: tints.down))
            Text("↑ 85").foregroundStyle(Color(nsColor: tints.up))
        }
        .font(.system(size: 11, design: .monospaced))
        // A narrow window shrinks the samples rather than cutting them.
        .lineLimit(1).minimumScaleFactor(0.6)
        .padding(.horizontal, 6).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .accessibilityHidden(true)
    }
}

/// A colour shown, not offered: shaped like a colour well, smaller, with
/// nothing to press.
private struct ColorSwatch: View {
    let color: NSColor

    var body: some View {
        Capsule()
            .fill(Color(nsColor: color))
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.35)))
            .frame(width: 30, height: 16)
    }
}

// MARK: - Speed Test

/// How the popover shows the speed test, in Network's settings (#436).
struct SpeedTestStylePane: View {
    @ObservedObject var speedTest: SpeedTestController
    /// The internet address in the popover's Network view (#803).
    @ObservedObject var addresses: InternetAddress
    /// While Live is hidden in the popover, the test runs in Network, so
    /// Network's settings have its style too.
    @ObservedObject var layout: PopoverLayout
    /// Live's settings are the speed test's, Network's the internet
    /// address's (#812).
    enum Part { case speedTest, address, both }
    var part: Part = .both

    private var showsTest: Bool { part != .address || !layout.showsLive }

    var body: some View {
        Form {
            if showsTest {
            Section {
                // Each choice is a picture of the popover showing it, so there's
                // no running a test to see what a style looks like (#398).
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("Show the test in the popover as"))
                    HStack(spacing: 40) {
                        ForEach(SpeedTestStyle.allCases) { style in
                            SpeedTestStyleChoice(style: style, unit: speedTest.unit,
                                                 isSelected: speedTest.style == style) {
                                speedTest.style = style
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 4)
            } header: {
                Text(L("Speed test"))
            } footer: {
                SettingsFootnote(speedTest.style.summary)
            }
            }

            // Off until you turn it on, here or with Show in the popover (#803).
            if part != .speedTest {
            Section {
                ExplainedRow(L("Look up the internet address"),
                             L("Asks Cloudflare's 1.1.1.1 for the address websites see, once on each network you join, and never on a hotspot, a metered connection or in Low Data Mode. It learns that address, as every website does, and nothing else. The country and provider come from the data already in the app."), docs: .internetAddress) {
                    Toggle(L("Look up the internet address"), isOn: $addresses.isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            } header: {
                Text(L("Internet address"))
            } footer: {
                SettingsFootnote(L("This Mac's own address on the network is always shown: it's read from the Mac and sends nothing."))
            }
            }
        }
        .settingsForm()
    }
}

/// The test inside Settings: a button to start it, then the same dial and figures
/// the popover's card shows.
struct SpeedTestPanel: View {
    @ObservedObject var speedTest: SpeedTestController
    /// One thing under another, for Live's narrow column (#825): its words,
    /// then Test Now, then the last result.
    var stacked = false

    var body: some View {
        VStack(spacing: 10) {
            switch speedTest.phase {
            case .idle where stacked:
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 26))
                            .foregroundStyle(SpeedTestPalette.download)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Test your internet speed")).font(.system(size: 13, weight: .semibold))
                            Text(L("Download, upload, ping and jitter, measured now."))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button(L("Test Now")) { speedTest.run() }
                        .keyboardShortcut(.defaultAction)
                    Text(PopoverSpeedTestRow.lastResult(speedTest))
                        .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            case .confirming(let estimate) where stacked:
                VStack(alignment: .leading, spacing: 10) {
                    Label {
                        Text(SpeedTestPalette.meteredNote(estimate))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.orange)
                    }
                    HStack {
                        Spacer()
                        Button(L("Cancel")) { speedTest.dismiss() }
                        Button(L("Run Anyway")) { speedTest.confirm() }.keyboardShortcut(.defaultAction)
                    }
                }
            case .idle:
                HStack(spacing: 12) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 26))
                        .foregroundStyle(SpeedTestPalette.download)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Test your internet speed")).font(.system(size: 13, weight: .semibold))
                        Text(L("Download, upload, ping and jitter, measured now."))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L("Test Now")) { speedTest.run() }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.vertical, 4)
            case .confirming(let estimate):
                HStack(spacing: 10) {
                    Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.orange)
                    Text(SpeedTestPalette.meteredNote(estimate))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("Cancel")) { speedTest.dismiss() }
                    Button(L("Run Anyway")) { speedTest.confirm() }.keyboardShortcut(.defaultAction)
                }
            case .running(let startedAt):
                CardBody(live: speedTest.live, result: nil, startedAt: startedAt, unit: speedTest.unit)
                    .frame(width: 320)
                HStack { Spacer(); Button(L("Stop")) { speedTest.dismiss() } }
            case .finished(let result):
                CardBody(live: speedTest.live, result: result, startedAt: nil, unit: speedTest.unit)
                    .frame(width: 320)
                HStack {
                    Spacer()
                    Button(L("Done")) { speedTest.dismiss() }
                    Button(L("Test Again")) { speedTest.run() }.keyboardShortcut(.defaultAction)
                }
            case .failed(let message):
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Speed test didn't finish")).font(.system(size: 12, weight: .semibold))
                        Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Spacer()
                    Button(L("Done")) { speedTest.dismiss() }
                    Button(L("Try Again")) { speedTest.run() }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Hotspot

struct HotspotSettingsPane: View {
    /// Observed directly: the controller publishes its own state, and reaching it
    /// through a `let` on the view model would neither give a writable binding
    /// for the switch nor redraw when the verdict changes.
    @ObservedObject var metering: MeteringController
    @ObservedObject var state: SettingsPaneState
    /// What stops any app's updater on a hotspot, at the network (#98).
    @ObservedObject var filter: FilterController

    var body: some View {
        Form {
            Section {
                // One switch for the whole feature, Low Data Mode included: it
                // serves the same purpose, and a second switch would only ask the
                // user to make the same decision twice.
                Toggle(L("Stop apps updating on hotspots"), isOn: $metering.isEnabled)
                    .toggleStyle(.switch)
                    .onChange(of: metering.isEnabled) { enabled in
                        // Switching it on is the moment to ask for the helper —
                        // the one thing here that needs a password. Deferred a
                        // turn so the switch has finished drawing before the
                        // administrator dialog takes over.
                        guard enabled else { return }
                        DispatchQueue.main.async { askForHelper() }
                    }
                // What it decided about this network, and the switch to settle
                // it, are above it on the Network page (#436).
            } header: {
                Text(L("Hotspots"))
            } footer: {
                // Said once, plainly, because Low Data Mode does a little more
                // than the switch's name: iCloud Photos waits too.
                SettingsFootnote(L("Also puts the hotspot in Low Data Mode, so iCloud and other background downloads wait until you're off it."))
            }

            if metering.isEnabled {
                Section {
                    // Collapsed by default. "Which apps?" is a question asked
                    // occasionally; it is not worth a dozen permanent rows.
                    DisclosureGroup(isExpanded: $state.appsExpanded) {
                        // A line between rows, so each switch sits with its own (#185).
                        ForEach(Array(state.coveredItems.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Divider() }
                            PausedAppRow(item: item, metering: metering)
                        }
                        if state.coveredItems.isEmpty && state.listLoaded {
                            Text(L("Nothing on this Mac to pause.")).foregroundStyle(.secondary)
                        }
                    } label: {
                        Text(coverageSummary).togglesDisclosure($state.appsExpanded)
                    }
                } footer: {
                    // Where the list comes from and when it acts, said under it
                    // because both are the first things someone new asks.
                    SettingsFootnote(L("Found by looking inside the apps on this Mac. They're paused only while you're on a hotspot, and put back when you leave."))
                }

                // The other half of the honesty the list above owes: what it does
                // not reach on this Mac, found by how each app updates rather than
                // by a list of names, each with the reason behind its ⓘ (#185).
                if !state.uncovered.isEmpty {
                    Section {
                        DisclosureGroup(isExpanded: $state.uncoveredExpanded) {
                            ForEach(Array(state.uncovered.enumerated()), id: \.element.id) { index, finding in
                                if index > 0 { Divider() }
                                UncoveredAppRow(name: finding.displayName, reason: uncoveredReason(finding),
                                                isActionable: helperWouldPause(finding))
                            }
                        } label: {
                            Text(L("Can't be paused (%@)", String(state.uncovered.count)))
                                .togglesDisclosure($state.uncoveredExpanded)
                        }
                    } footer: {
                        SettingsFootnote(L("Quit these while you're on a hotspot to be sure they don't update. Low Data Mode slows the ones that respect it."))
                    }
                }

                // Every app's updater, stopped at the network: what the lists
                // above can't promise (#98).
                if filter.state == .on {
                    Section {
                        LabeledContent(L("Every app's updater")) {
                            Text(L("Stopped on hotspots")).foregroundStyle(.secondary)
                        }
                    } footer: {
                        SettingsFootnote(SetupCopy.hotspotUpdatesOn)
                    }
                } else if filter.state.isOffered {
                    Section {
                        WebsiteNamesRow(filter: filter, symbol: "arrow.down.circle",
                                        title: SetupCopy.hotspotUpdatesTitle,
                                        summary: SetupCopy.hotspotUpdatesSummary)
                    }
                }

                if hasStatus {
                    Section {
                        lowDataModeStatus
                        if !metering.updatesGotThrough.isEmpty { gotThrough }
                        helperNotice
                    }
                }
            }
        }
        .settingsForm()
        // Refreshed on each appearance rather than held, because apps get
        // installed. Off the main thread (#65): the pane shows at once with what
        // was found last time, and the re-check and the lists arrive after.
        .onAppear {
            metering.refreshInBackground { listing in
                state.coveredItems = listing.items
                state.uncovered = listing.uncovered
                state.listLoaded = true
            }
        }
    }

    private var hasStatus: Bool {
        if case .off = metering.lowDataMode {} else { return true }
        return !metering.updatesGotThrough.isEmpty || metering.helperState != .current
            || !metering.failed.isEmpty
    }

    // MARK: Low Data Mode

    /// A status line, not a control: Low Data Mode is part of the one switch
    /// above. Shown only while metered, where there is something to report.
    @ViewBuilder
    private var lowDataModeStatus: some View {
        switch metering.lowDataMode {
        case .on:
            // "macOS confirms it" is macOS's own network path agreeing, not just
            // the flag reading back — the difference between claiming it and it
            // being so.
            Label(metering.lowDataModeConfirmed
                  ? L("Low Data Mode is on — macOS confirms it") : L("Low Data Mode is on"),
                  systemImage: "checkmark.circle")
                .foregroundStyle(.green)
        case .alreadyOn:
            Label(L("This connection was already in Low Data Mode"), systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
        case .off:
            EmptyView()
        }
    }

    // MARK: The helper

    /// What the helper still needs, with the one button that does it.
    ///
    /// This replaces "run `make helper` in Terminal". The button shows macOS's
    /// administrator dialog; nothing else about installing it is the user's job.
    @ViewBuilder
    private var helperNotice: some View {
        if metering.helperState == .waitingForApproval {
            // The daemon (#131): macOS lists it in Login Items for the person
            // to switch on. Said as what to do there, not what it is.
            LabeledContent {
                Button(L("Open System Settings")) { HelperService.openSystemSettings() }
            } label: {
                Label(L("To finish, switch on NetworkMonitor in System Settings, under Allow in the Background."),
                      systemImage: "lock.shield")
            }
            .onAppear { metering.watchForApproval() }
        } else if metering.helperState != .current {
            if HelperInstaller.canInstall {
                LabeledContent {
                    Button(L("Allow…")) { askForHelper() }
                } label: {
                    Label(metering.helperState == .outdated
                          ? L("macOS updates, Chrome, Claude, Slack and Low Data Mode need a quick update to NetworkMonitor's helper.")
                          : L("macOS updates, Chrome, Claude, Slack and Low Data Mode need your permission once."),
                          systemImage: "lock.shield")
                }
            } else {
                // The helper's self-heal looks for the app in /Applications and
                // would remove itself within the hour for a copy anywhere else.
                Label(L("Move NetworkMonitor to your Applications folder to pause macOS updates and use Low Data Mode too."), systemImage: "folder")
                    .foregroundStyle(.orange)
            }
            if let message = state.helperMessage {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        } else if !metering.failed.isEmpty {
            // Never silently: a tier that refused every call must not keep its
            // apps listed as paused.
            Label(L("Couldn't pause %@", metering.failed.joined(separator: L(", "))),
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func askForHelper() {
        guard let outcome = metering.ensureHelper(userAsked: true) else { return }
        switch outcome {
        case .done:
            state.helperMessage = nil
            // The helper adds a row: macOS, the App Store, and the apps it reaches.
            state.coveredItems = metering.toggleItems()
            state.uncovered = metering.uncoveredUpdaters()
        case .cancelled:
            state.helperMessage = nil
        case .waitingForApproval:
            // macOS has listed it; the notice above says where to switch it on.
            state.helperMessage = nil
            HelperService.openSystemSettings()
        case .failed(let message):
            state.helperMessage = message
        }
    }

    // MARK: What got through

    /// Updates that downloaded on a metered connection anyway, with what they
    /// cost. The report this feature owes for the updates it could not prevent.
    @ViewBuilder
    private var gotThrough: some View {
        Text(metering.isSuppressing
             ? L("Got through on this connection")
             : L("Got through on your last metered connection"))
            .font(.system(size: 12, weight: .medium))
        let paused = pausedNames
        ForEach(metering.updatesGotThrough) { sighting in
            LabeledContent {
                Text(Self.amount(for: sighting)).monospacedDigit()
                    .help(Self.amountHelp(for: sighting))
            } label: {
                Label(Self.label(for: sighting, wasPaused: paused.contains(sighting.appName)),
                      systemImage: sighting.source == .traffic
                          ? "arrow.triangle.2.circlepath" : "arrow.down.circle")
                    .foregroundStyle(paused.contains(sighting.appName) ? AnyShapeStyle(.orange)
                                                                       : AnyShapeStyle(.primary))
                    .help(sighting.app == nil ? "" : L("Through its updater, %@.", sighting.name))
            }
        }
    }

    /// Every app on the paused list, group members included: one that got
    /// through anyway is a pause that didn't hold, and says so (#94).
    private var pausedNames: Set<String> {
        Set(state.coveredItems.filter { metering.isSuppressionEnabled(for: $0.id) }
                .flatMap { item in item.isGroup ? item.members.map(\.name) : [item.label] })
    }

    /// "120 MB", or "up to 272 MB" when only the most it could be is known.
    static func amount(for sighting: UpdateWatch.Sighting) -> String {
        guard sighting.bytes > 0 else { return "—" }
        return sighting.isUpperBound ? L("up to %@", ByteFormat.bytes(sighting.bytes))
                                     : ByteFormat.bytes(sighting.bytes)
    }

    static func amountHelp(for sighting: UpdateWatch.Sighting) -> String {
        if sighting.includesOtherUse == true {
            return L("All %@ used on this connection, so its update used no more than this.", sighting.appName)
        }
        if sighting.isSizeOnDisk == true {
            return L("The update's size on your Mac. It used no more than this to download.")
        }
        return sighting.source == .download
            ? L("What %@ used while the update downloaded.", sighting.appName)
            : L("What its updater used on this connection.")
    }

    /// The app, not its updater's process, and the version once it changed:
    /// "Slack updated to 4.41". "Anyway" when it was on the paused list.
    static func label(for sighting: UpdateWatch.Sighting, wasPaused: Bool = false) -> String {
        if let version = sighting.version {
            return wasPaused ? L("%@ updated to %@ anyway", sighting.appName, version)
                             : L("%@ updated to %@", sighting.appName, version)
        }
        return wasPaused ? L("%@ downloaded an update anyway", sighting.appName)
                         : L("%@ downloaded an update", sighting.appName)
    }

    // MARK: Can't be paused

    /// Why it can't be paused, or — for an app only the helper reaches — what
    /// would pause it, which is the more useful thing to know.
    private func uncoveredReason(_ finding: UpdaterScan.Finding) -> String {
        helperWouldPause(finding) ? L("Paused once you allow the helper below") : finding.mechanism.whyNotPaused
    }

    private func helperWouldPause(_ finding: UpdaterScan.Finding) -> Bool {
        !metering.helperInstalled && PrivilegedSuppressor.coveredApplications.contains {
            ($0.bundleID != nil && $0.bundleID == finding.bundleIdentifier)
                || $0.app == finding.displayName
        }
    }

    /// "Paused on a hotspot (7)" when everything is on, "(6 of 7)" once one is
    /// switched off. Named for when, because "Apps paused" read as happening
    /// already, on home Wi-Fi too.
    private var coverageSummary: String {
        // No count until the apps have been looked at, rather than "(0)".
        guard state.listLoaded else { return L("Paused on a hotspot") }
        let total = state.coveredItems.count
        let on = state.coveredItems.filter { metering.isSuppressionEnabled(for: $0.id) }.count
        return on == total ? L("Paused on a hotspot (%@)", String(total))
                           : L("Paused on a hotspot (%@ of %@)", String(on), String(total))
    }
}

/// One row of *Paused on a hotspot*: an app, or a tier of apps that one switch
/// moves together.
///
/// The name and the switch on one line, so it's plain which switch is whose,
/// and what pausing it does behind an ⓘ that shows while the pointer is over
/// the row (#185). What needs attention stays in view.
///
/// On by default and on for every app the moment the parent switch goes on —
/// the opt-out set starts empty, so there is no state to seed and nothing to
/// migrate for anyone upgrading.
struct PausedAppRow: View {
    let item: MeteringController.ToggleItem
    @ObservedObject var metering: MeteringController
    /// Not `@State`; see `SettingsPaneState`.
    @StateObject private var info = RowInfoState()

    var body: some View {
        Toggle(isOn: Binding(
            get: { metering.isSuppressionEnabled(for: item.id) },
            set: { metering.setSuppressionEnabled($0, for: item.id) })) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(item.label)
                    RowInfoButton(help: Self.effect(of: item), state: info, docs: .hotspotPauses, about: item.label) {
                        if item.isGroup {
                            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                                ForEach(item.members) { member in
                                    GridRow {
                                        Text(member.name)
                                        Text(member.effect).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        } else {
                            Text(item.effect)
                        }
                    }
                    // Only while a change is really waiting: on a hotspot, for an
                    // app that was open when it was due. Its settings can't be
                    // changed safely while it runs, so the change is made the
                    // moment it quits, and the note goes (#65). It used to show
                    // whenever the app was open, on any network, so quitting and
                    // reopening changed nothing.
                    if metering.deferred.contains(item.label) {
                        Text(L("paused once you quit it"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .help(L("NetworkMonitor can't change %@'s settings while it's open. It pauses its updates as soon as you quit it.", item.label))
                    }
                    if !item.isGroup { updatedAnyway([item.label]) }
                }
                if item.isGroup {
                    // Who the one switch moves, by name.
                    SettingsRowDetail(ListFormatter.localizedString(byJoining: item.members.map(\.name)))
                    updatedAnyway(item.members.map(\.name))
                }
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .accessibilityHint(Self.effect(of: item))
        .docsAction(.hotspotPauses)
        .contentShape(Rectangle())
        .onHover { info.isHovering = $0 }
    }

    /// What pausing it does: for a tier, each app's, a line each.
    static func effect(of item: MeteringController.ToggleItem) -> String {
        item.isGroup ? item.members.map { L("%@: %@", $0.name, $0.effect) }.joined(separator: "\n") : item.effect
    }

    /// Beside a paused app that updated on the last metered connection, or
    /// under a tier's apps, naming those that did: the one place it's learned
    /// that a pause didn't hold. Goes when the next metered connection starts
    /// a new report (#94).
    @ViewBuilder
    private func updatedAnyway(_ names: [String]) -> some View {
        let updated = names.filter { name in metering.updatesGotThrough.contains { $0.appName == name } }
        if !updated.isEmpty {
            Text(item.isGroup ? L("%@ updated anyway", ListFormatter.localizedString(byJoining: updated))
                              : L("updated anyway"))
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .help(updated.count == 1
                      ? L("%@ updated on your last metered connection although it was paused. Its row under Got through says how much it used.", updated[0])
                      : L("These updated on your last metered connection although they were paused. Their rows under Got through say how much each used."))
        }
    }
}

/// One row of *Can't be paused*: the app, and why behind an ⓘ (#185). What
/// would pause it, the helper, is something to do, so it stays in view.
struct UncoveredAppRow: View {
    let name: String
    let reason: String
    let isActionable: Bool
    /// Not `@State`; see `SettingsPaneState`.
    @StateObject private var info = RowInfoState()

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
                Text(name)
                if !isActionable {
                    RowInfoButton(help: reason, state: info, docs: .hotspotGaps, about: name) { Text(reason) }
                }
            }
            if isActionable { SettingsRowDetail(reason) }
        }
        // Full width, or each row centres itself on its own text's width.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onHover { info.isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityHint(isActionable ? "" : reason)
        .docsAction(.hotspotGaps)
    }
}

/// An ⓘ beside a row's name, there only while the pointer is over the row:
/// what it says is a tooltip, or a popover when clicked (#185). VoiceOver
/// gets it from the row instead, unless it has a name of its own: then it's a
/// button VoiceOver reads by that name, whose popover it can open (#402).
///
/// It also shows while it has keyboard focus, with the focus ring round it
/// (#512): with Keyboard navigation on, Tab reaches it, and focus on a button
/// no one can see leaves whoever moves with the keyboard lost. A button takes
/// focus only from the keyboard, never from a click (#452), so the pointer
/// sees no change.
///
/// With a docs topic, the popover ends with *Learn more*, which opens the docs
/// page that explains it, in the app's language (#230). The tooltip can't
/// hold a link, so it's in the popover only. VoiceOver reads it as *Learn more
/// about* `about`, a link.
struct RowInfoButton<Content: View>: View {
    let help: String
    @ObservedObject var state: RowInfoState
    var accessibilityLabel: String? = nil
    var docs: DocsTopic? = nil
    /// What the link is about, for VoiceOver: the row's name.
    var about: String? = nil
    @ViewBuilder let content: Content
    /// A property wrapper, not a macro like `@State`, so it builds with
    /// Command Line Tools; mirrored into `state`, which decides what shows.
    @FocusState private var isFocused: Bool

    var body: some View {
        Button { state.showsInfo.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .help(help)
        .focused($isFocused)
        .onChange(of: isFocused) { state.hasFocus = $0 }
        .opacity(state.isShown ? 1 : 0)
        // With focus, VoiceOver reads it too, as Tab lands on it (#455):
        // the explanation, which it otherwise reads off the row.
        .accessibilityLabel(accessibilityLabel ?? L("Explanation"))
        .accessibilityValue(accessibilityLabel == nil ? help : "")
        .accessibilityHidden(accessibilityLabel == nil && !state.hasFocus)
        .popover(isPresented: $state.showsInfo, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                content
                if let docs { DocsLink(topic: docs, about: about, state: state) }
            }
            .font(.system(size: 12))
            .frame(maxWidth: 420, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
        }
    }
}

/// An ⓘ's *Learn more* (#230): the docs page at its heading, in the browser.
/// The popover closes as it opens, so the ⓘ isn't left open behind it.
struct DocsLink: View {
    let topic: DocsTopic
    let about: String?
    @ObservedObject var state: RowInfoState

    var body: some View {
        Link(L("Learn more"), destination: topic.url())
            .environment(\.openURL, OpenURLAction { _ in
                state.showsInfo = false
                return .systemAction
            })
            .accessibilityLabel(about.map { L("Learn more about %@", $0) } ?? L("Learn more"))
    }
}

/// Which language the app is in (#433): the Mac's, or one chosen for this app.
/// The same setting as the app's entry in System Settings › General › Language &
/// Region › Applications, so the two never disagree. Each language is named in
/// its own words, so it can be found whichever one is showing.
struct LanguageRow: View {
    @ObservedObject private var localization = Localization.shared

    var body: some View {
        ExplainedRow(L("Language"),
                     L("The language NetworkMonitor's windows, menus and VoiceOver are in. Same as the Mac follows System Settings › General › Language & Region."), docs: .settings) {
            Picker(L("Language"), selection: Binding(
                get: { localization.choice ?? "" },
                set: { localization.choose($0.isEmpty ? nil : $0) })) {
                Text(L("Same as the Mac")).tag("")
                Divider()
                ForEach(localization.available, id: \.self) { code in
                    Text(verbatim: Localization.nativeName(of: code)).tag(code)
                }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

/// A row whose explanation is behind an ⓘ beside its label, rather than a
/// paragraph under the section (#189). Every one names the docs topic its
/// *Learn more* opens (#230), so a new row can't be added without one.
struct ExplainedRow<Control: View>: View {
    let title: String
    let explanation: String
    let docs: DocsTopic
    @ViewBuilder let control: Control
    /// Not `@State`; see `SettingsPaneState`.
    @StateObject private var info = RowInfoState()

    init(_ title: String, _ explanation: String, docs: DocsTopic, @ViewBuilder control: () -> Control) {
        self.title = title
        self.explanation = explanation
        self.docs = docs
        self.control = control()
    }

    var body: some View {
        LabeledContent {
            control
        } label: {
            HStack(spacing: 5) {
                Text(title)
                RowInfoButton(help: explanation, state: info, docs: docs, about: title) { Text(explanation) }
            }
        }
        .contentShape(Rectangle())
        .onHover { info.isHovering = $0 }
        .accessibilityHint(explanation)
        .docsAction(docs)
    }
}

extension View {
    /// *Learn more* as an action VoiceOver offers (VO-Command-Space) on a row
    /// that reads its explanation itself, rather than from its ⓘ (#230): that
    /// ⓘ is hidden from VoiceOver unless Tab lands on it.
    func docsAction(_ topic: DocsTopic) -> some View {
        accessibilityAction(named: L("Learn more")) { NSWorkspace.shared.open(topic.url()) }
    }
}

/// Whether the pointer is over a row, whether its ⓘ is open, and whether the
/// ⓘ has keyboard focus (#512). Public for the tests.
public final class RowInfoState: ObservableObject {
    @Published public var isHovering = false
    @Published public var showsInfo = false
    @Published public var hasFocus = false

    public init() {}

    /// Whether the ⓘ shows: under the pointer, open, or reached with Tab.
    public var isShown: Bool { isHovering || showsInfo || hasFocus }
}

// MARK: - About

/// Who made it, which version this is, where to read more, and the way out —
/// uninstalling, which lived only on the right-click menu before.
// MARK: - Shared

/// The plain-words line under a row's name: how an app is paused, or why it
/// can't be.
struct SettingsRowDetail: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension GeneralSettingsPane {
    /// A new issue on GitHub, labelled beta (#585).
    static let betaReportURL = URL(string: "https://github.com/kevinabouhanna/NetworkMonitor/issues/new?labels=beta")!
}

/// The line of explanation under a section, as System Settings sets it.
struct SettingsFootnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The grouped form every pane uses, across the window's whole width as
    /// the other pages are (#825), as tall as its content so the window can
    /// size itself to the pane. macOS's own grouped form keeps its rows to a
    /// readable width of about 700 points and centres them, whatever width
    /// it's given; from macOS 15 the sections are drawn here instead, edge to
    /// edge. Before 15 it's macOS's, centred.
    @ViewBuilder
    func settingsForm() -> some View {
        if #available(macOS 15.0, *) {
            formStyle(WideGroupedFormStyle())
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            formStyle(.grouped)
                .scrollDisabled(true)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Lets a disclosure group's label open and close it from anywhere on the
    /// row, as System Settings does. On its own, only the chevron responds.
    func togglesDisclosure(_ isExpanded: Binding<Bool>) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation { isExpanded.wrappedValue.toggle() } }
    }
}

/// macOS's grouped form, section by section, across all the width it's
/// given (#825): each section's header, its rows in a rounded box with a
/// line between them, each row's name at the left and its control at the
/// right, and the footnote under it. A row lights up under the pointer, to
/// carry the eye across a wide window.
@available(macOS 15.0, *)
struct WideGroupedFormStyle: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(sections: configuration.content) { section in
                VStack(alignment: .leading, spacing: 6) {
                    section.header
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 10)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        // By each row's own identity, so a row shown or
                        // hidden above (Custom's colours) leaves the rest theirs.
                        ForEach(section.content) { row in
                            if row.id != section.content.first?.id { Divider().padding(.horizontal, 10) }
                            WideFormRow { row }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.035)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06)))
                    section.footer
                        .padding(.horizontal, 10)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .labeledContentStyle(WideFormRowStyle())
    }
}

/// A row's name at the left, its control or value at the right, as a
/// grouped form sets them. Toggles and pickers lay themselves out through
/// it too.
@available(macOS 15.0, *)
struct WideFormRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            // A second text in the name is its subtitle, under it, as a
            // grouped form sets it ("Not checked yet" under NetworkMonitor).
            VStack(alignment: .leading, spacing: 2) {
                Group(subviews: configuration.label) { parts in
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        if index == 0 {
                            part
                        } else {
                            part.font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Spacer(minLength: 12)
            configuration.content
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// One row of `WideGroupedFormStyle`, lit under the pointer.
private struct WideFormRow<Content: View>: View {
    @ViewBuilder let content: Content
    /// Not `@State`; see `SettingsPaneState`.
    @StateObject private var hover = RowInfoState()

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(hover.isHovering ? 0.04 : 0))
                .padding(.horizontal, 3))
            .onHover { hover.isHovering = $0 }
    }
}

/// What the panes own themselves, held in an `ObservableObject` rather than in
/// `@State` properties, and shared by General and Hotspot so it survives
/// switching between panes.
///
/// From the macOS 27 SDK on, `@State` is a macro, and its implementation ships
/// only with Xcode. With Command Line Tools alone — the only toolchain this
/// project assumes — every `@State` fails to compile with "plugin for module
/// 'SwiftUIMacros' not found". `@Published` is a Combine property wrapper, not a
/// macro, so it builds with either toolchain.
final class SettingsPaneState: ObservableObject {
    @Published var launchAtLogin = LoginItem.isEnabled
    @Published var errorMessage: String?
    @Published var appsExpanded = false
    /// Loaded off the main thread when the pane appears, never from `body`.
    ///
    /// Finding them walks `/Applications` reading Info.plists to find Sparkle
    /// frameworks; see `MeteringController.refreshInBackground(_:)`.
    @Published var coveredItems: [MeteringController.ToggleItem] = []
    /// Loaded alongside `coveredItems`, and for the same reason never from
    /// `body`: it walks the same bundles.
    @Published var uncovered: [UpdaterScan.Finding] = []
    @Published var uncoveredExpanded = false
    /// Whether the lists above have been loaded at least once.
    @Published var listLoaded = false
    /// Why the last helper install failed, if it did. Cleared by a success or a
    /// deliberate cancel, which is an answer rather than a failure.
    @Published var helperMessage: String?
    /// Speed colors' own pickers, behind Custom… (#688). Shown anyway while
    /// the colors are no ready-made pair.
    @Published var customColorsShown = false
}

/// Settings › General's Finish setting up (#870), shown only while something
/// the welcome window offers is still off.
struct FinishSettingUpSection: View {
    @ObservedObject var filter: FilterController
    @ObservedObject var wifiNames: WiFiNames
    @ObservedObject var metering: MeteringController

    var body: some View {
        if SetupChecklist.hasAny(filter: filter.state, wifi: wifiNames.access, helper: metering.helperForSetup) {
            Section {
                FinishSettingUpRows(filter: filter, wifiNames: wifiNames, metering: metering)
            } header: {
                Text(L("Finish setting up"))
            } footer: {
                SettingsFootnote(L("Optional: what NetworkMonitor can do with your OK."))
            }
        }
    }
}

// MARK: - What matters most (#936) and the menu bar's parts (#923)

/// Settings › What matters most: the parts in your order, each with ↑ ↓ to
/// move it, where it shows, and while there's a menu bar item, a switch for
/// it there and, while it's on, its options under it, the same as its
/// right-click menu has. The Dock icon shows the first.
struct MenuBarPartsSection: View {
    @ObservedObject var placement: AppPlacementSetting

    var body: some View {
        Section {
            ForEach(placement.priority) { part in
                let rank = placement.rank(part)
                ExplainedRow(L("%@. %@", String(rank), part.title), explanation(part), docs: .menuBarReadout) {
                    HStack(spacing: 8) {
                        Text(PriorityText.place(part, in: placement))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Button { placement.move(part, by: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.borderless)
                            .disabled(rank == 1)
                            .accessibilityLabel(L("Move %@ up", part.title))
                            .help(L("Move %@ up", part.title))
                        Button { placement.move(part, by: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.borderless)
                            .disabled(rank == placement.priority.count)
                            .accessibilityLabel(L("Move %@ down", part.title))
                            .help(L("Move %@ down", part.title))
                        if placement.placement.showsMenuBar {
                            Toggle(L("%@ in the menu bar", part.title),
                                   isOn: Binding(get: { placement.parts.contains(part) },
                                                 set: { placement.setPart(part, shown: $0) }))
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    }
                }
                if placement.placement.showsMenuBar, placement.parts.contains(part) { options(part) }
            }
        } header: {
            Text(L("What matters most"))
        } footer: {
            SettingsFootnote(PriorityText.footnote(placement))
        }
    }

    private func explanation(_ part: MenuBarPart) -> String {
        switch part {
        case .live:
            return L("The live speeds, as always: both, download or upload alone, or the app's icon with the speeds when you hold the pointer over it. Click it for the popover on Live.")
        case .data:
            return L("How much data you've used, with what it counts under it: today, this connection, this month or all time on this network, on every network or only on hotspots. This connection is the visit Usage History lists under Sessions: it starts over on another network or after 30 minutes with no traffic, not at midnight. Click it for the popover on Data.")
        case .ads:
            return L("How many times ad blocking stopped something, today or on this connection, as the popover counts them. Off or Paused while ad blocking is. Click it for the popover on Ads blocked. First on the Dock icon, it's a shield that says whether ad blocking is on, paused or off.")
        case .connections:
            return L("How many servers the apps talked to, or the companies or countries behind them, today or on this connection. Click it for the popover on Connections.")
        }
    }

    /// A part's own options, set in from its switch.
    @ViewBuilder
    private func options(_ part: MenuBarPart) -> some View {
        switch part {
        case .live:
            option(L("Show"), part) {
                SettingsSwitch(name(part, L("Show")), selection: $placement.menuBarShows,
                               options: MenuBarShows.allCases) { $0.label }
            }
        case .data:
            option(L("Count"), part) {
                SettingsSwitch(name(part, L("Count")), selection: $placement.dataCount,
                               options: MenuBarDataCount.allCases) { $0.label }
            }
            option(L("Networks"), part) {
                SettingsSwitch(name(part, L("Networks")), selection: $placement.dataNetworks,
                               options: MenuBarNetworks.allCases) { $0.label }
            }
        case .ads:
            option(L("Count"), part) {
                SettingsSwitch(name(part, L("Count")), selection: $placement.adsSpan,
                               options: MenuBarSpan.allCases) { $0.label }
            }
        case .connections:
            option(L("Count"), part) {
                SettingsSwitch(name(part, L("Count")), selection: $placement.connectionsCount,
                               options: MenuBarConnectionsCount.allCases) { $0.label }
            }
            option(L("Over"), part) {
                SettingsSwitch(name(part, L("Over")), selection: $placement.connectionsSpan,
                               options: MenuBarSpan.allCases) { $0.label }
            }
        }
    }

    /// For VoiceOver, which reads a switch by its name: the part's, so two
    /// Counts aren't taken for one.
    private func name(_ part: MenuBarPart, _ option: String) -> String {
        [part.title, option].joined(separator: L(", "))
    }

    private func option<Control: View>(_ title: String, _ part: MenuBarPart,
                                       @ViewBuilder control: () -> Control) -> some View {
        LabeledContent {
            control()
        } label: {
            Text(title).padding(.leading, 16)
        }
    }
}
