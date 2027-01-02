import AppKit
import SwiftUI

// What NetworkMonitor can do with the person's OK (#134), said as what they
// get rather than how it works. Each is a row with the button that turns it
// on: in the welcome window on first launch, and again where it's used, for
// anyone who said "not now" and changes their mind. Website names are in
// Connections' settings and the Connections window, Wi-Fi names in
// Settings. Once on, neither is shown there: there's nothing to
// manage (#181).

/// The words, in one place, so every row says the same thing and a test can
/// keep them plain.
public enum SetupCopy {
    public static var welcome: String { L("Only what your picks can use. Skip any you like.") }
    public static var later: String { L("What you skipped waits in Settings › General. What NetworkMonitor sees stays on your Mac.") }

    public static var websitesTitle: String { L("See which websites your apps visit") }
    public static var websitesSummary: String { L("Slack shows up as slack.com, not just as Amazon, whose computers it runs on. It also lets you block any app, company or country.") }

    /// The same switch, offered in the Network page for what it does there (#98).
    public static var hotspotUpdatesTitle: String { L("Stop every app's updates while saving data") }
    public static var hotspotUpdatesSummary: String { L("Not only the apps listed here: any app's updater is stopped while data is being saved. It turns on the same thing as seeing which websites your apps visit.") }
    public static var hotspotUpdatesOn: String { L("Any app's updater is stopped while data is being saved, including ones listed as can't be paused when they update with a program of their own. Choose Blocked in Connections to see them.") }

    /// The filter's row where its features are picked (#1045): in setup, and
    /// Finish setting up. Ad blocking first, which can't work without it.
    static func filterTitle(off: Set<Feature>) -> String {
        guard !off.contains(.ads) else { return websitesTitle }
        return off.contains(.connections) ? L("Block ads and trackers")
            : L("Block ads, and see which websites your apps visit")
    }
    static func filterSummary(off: Set<Feature>) -> String {
        off.contains(.ads) ? websitesSummary : L("Ad blocking can't work without this. macOS asks you to allow it.")
    }
    /// The helper's, for Usage History's total, Network's saving, or both.
    static func helperTitle(off: Set<Feature>) -> String {
        off.contains(.history) ? L("Pause macOS's own updates while saving data") : helperTitle
    }
    static func helperSummary(off: Set<Feature>) -> String {
        if off.contains(.history) { return L("A small helper that macOS asks you to allow once.") }
        return off.contains(.network)
            ? L("Remote desktops and calls stop counting as internet. A small helper that macOS asks you to allow once.")
            : helperSummary
    }
    public static var notBlockingYet: String { L("Not blocking yet: macOS needs your OK.") }

    public static var wifiTitle: String { L("Know your Wi-Fi networks by name") }
    public static var wifiSummary: String { L("Usage History calls them Home and Office, not “Wi-Fi · 3f2a”. macOS calls this Location. NetworkMonitor also uses it to find your country for the Connections map, and keeps only the country.") }

    // The steps name what macOS shows, so they can be followed, and hold for
    // every version (#1038): the extensions are listed by app or by kind, and
    // the background list has had several names.
    public static var websitesSteps: [String] {
        [
            L("In System Settings, scroll down to Extensions, click ⓘ beside NetworkMonitor or Network Extensions, and switch on NetworkMonitor."),
            L("Click Allow when macOS asks."),
        ]
    }
    /// The background helper (#870), offered beside the rest: what you get.
    public static var helperTitle: String { L("Leave your own network out of the total") }
    public static var helperSummary: String { L("Remote desktops and calls stop counting as internet, and macOS's own updates pause too while saving data. A small helper macOS asks you to allow once.") }
    public static var helperStep: String { L("To finish, switch on NetworkMonitor in System Settings, in the list of apps that can run in the background.") }
    public static var loginTitle: String { L("Start at login") }
    public static var loginSummary: String { L("So the numbers keep counting after a restart. Quitting still quits it until your next login.") }

    public static var wifiStep: String { L("In System Settings, switch on Location Services for NetworkMonitor.") }
    public static var needsApplications: String { L("Move NetworkMonitor to your Applications folder, open it from there, and try again.") }
    public static var failed: String { L("It didn't turn on. Try again, or restart your Mac if it keeps happening.") }
    /// Switched on, but it never said it runs (#1097).
    public static var filterLeftOff: String { L("It didn't start, so it was switched off again to keep your network working.") }
    /// Don't Allow (#869), for website names and Encrypt lookups.
    public static var refused: String { L("macOS wasn't allowed to turn it on. Try again, and choose Allow.") }
    /// While macOS waits for the switch in System Settings (#869).
    public static var waiting: String { L("Waiting for you in System Settings.") }

    /// Everything the person reads before a step: what they get, never how.
    public static var plain: [String] {
        [welcome, later, websitesTitle, websitesSummary, hotspotUpdatesTitle, hotspotUpdatesSummary,
         hotspotUpdatesOn, wifiTitle, wifiSummary, UpdateCopy.installsSummary, needsApplications, failed,
         refused, waiting, helperTitle, helperSummary, loginTitle, loginSummary]
    }
}

/// One of them: what it is and what you get, and on the right the button that
/// turns it on, or a word that says it's on.
struct PermissionRow<Trailing: View, Detail: View>: View {
    let symbol: String
    let title: String
    let summary: String
    /// Marked Needed (#1045): what was picked can't work without it.
    var isNeeded = false
    var tint = Color.accentColor
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(tint)
                .frame(width: 24, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).fontWeight(.semibold)
                    if isNeeded {
                        Text(L("Needed"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                Text(summary)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
    }
}

/// What macOS needs from the person, numbered, the one they're on in full
/// strength.
struct SetupSteps: View {
    let steps: [String]
    var current = 0
    var onOpenSettings: (() -> Void)?
    /// Cancel, beside Open System Settings (#869).
    var onCancel: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if steps.count > 1 { Text("\(index + 1).").monospacedDigit() }
                    Text(step).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(index == current ? HierarchicalShapeStyle.primary : .secondary)
            }
            if onOpenSettings != nil || onCancel != nil {
                HStack(spacing: 8) {
                    if let onOpenSettings { Button(L("Open System Settings"), action: onOpenSettings) }
                    if let onCancel { Button(L("Cancel"), action: onCancel) }
                }
                .padding(.top, 4)
            }
        }
        .padding(.top, 6)
    }
}

struct OnBadge: View {
    var body: some View {
        Label(L("On"), systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green)
    }
}

/// Website names: the content filter (#128), in the person's terms. Turned
/// off in System Settings, not here (#181).
struct WebsiteNamesRow: View {
    @ObservedObject var filter: FilterController
    /// What it's offered as: website names, or, in the Network page, a stop
    /// to every app's updates there (#98).
    var symbol = "globe"
    var title = SetupCopy.websitesTitle
    var summary = SetupCopy.websitesSummary
    var isNeeded = false
    var tint = Color.accentColor

    var body: some View {
        PermissionRow(symbol: symbol, title: title, summary: summary, isNeeded: isNeeded && filter.state != .on,
                      tint: tint) {
            trailing
        } detail: {
            detail
        }
    }

    @ViewBuilder private var trailing: some View {
        switch filter.state {
        case .unavailable:
            EmptyView()
        case .off:
            Button(L("Turn On…")) { filter.turnOn() }
        case .failed, .refused:
            Button(L("Try Again")) { filter.turnOn() }
        case .needsApplicationsFolder:
            Button(L("Turn On…")) {}.disabled(true)
        case .starting, .waitingForApproval, .confirming:
            ProgressView().controlSize(.small)
        case .on:
            OnBadge()
        }
    }

    @ViewBuilder private var detail: some View {
        switch filter.state {
        case .needsApplicationsFolder:
            SetupSteps(steps: [SetupCopy.needsApplications])
        case .waitingForApproval:
            Text(SetupCopy.waiting).padding(.top, 6)
            SetupSteps(steps: SetupCopy.websitesSteps, current: 0, onOpenSettings: Self.openSystemSettings,
                       onCancel: { filter.cancelWaiting() })
        case .confirming:
            SetupSteps(steps: SetupCopy.websitesSteps, current: 1)
        case .failed(let reason):
            SetupSteps(steps: [SetupCopy.failed])
            // macOS's own reason, in view, not only on hover (#869).
            if !reason.isEmpty {
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        case .refused:
            SetupSteps(steps: [SetupCopy.refused])
        default:
            EmptyView()
        }
    }

    /// General › Login Items & Extensions, where Network Extensions is.
    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
    }
}

/// Wi-Fi names: Location (#85), in the person's terms.
struct WiFiNamesRow: View {
    @ObservedObject var wifiNames: WiFiNames

    var body: some View {
        PermissionRow(symbol: "wifi", title: SetupCopy.wifiTitle, summary: SetupCopy.wifiSummary) {
            if wifiNames.access == .allowed {
                OnBadge()
            } else {
                // macOS asks once. Once it's been told no, only System Settings
                // can change that.
                Button(L("Turn On…")) {
                    if !wifiNames.ask() { Self.openSystemSettings() }
                }
            }
        } detail: {
            if wifiNames.access == .denied {
                SetupSteps(steps: [SetupCopy.wifiStep])
            }
        }
        // Switched on in System Settings while NetworkMonitor was open.
        .onAppear { wifiNames.refresh() }
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:"
            + "com.apple.preference.security?Privacy_LocationServices")!)
    }
}

/// Installing new versions by itself (#710), in the welcome window: a choice
/// rather than a permission, so a switch, off until it's turned on. Settings
/// has it too.
struct InstallUpdatesRow: View {
    @ObservedObject var updates: UpdateController

    var body: some View {
        PermissionRow(symbol: "arrow.down.circle", title: L("Install updates automatically"),
                      summary: UpdateCopy.installsSummary) {
            Toggle(L("Install updates automatically"), isOn: $updates.installsAutomatically)
                .toggleStyle(.switch)
                .labelsHidden()
        } detail: {
            EmptyView()
        }
    }
}

/// Starting at login (#870): set on first launch, and shown here as a switch
/// so it's never set without saying so.
struct StartAtLoginRow: View {
    @ObservedObject var login: LoginItemSwitch

    var body: some View {
        PermissionRow(symbol: "power", title: SetupCopy.loginTitle, summary: SetupCopy.loginSummary) {
            Toggle(SetupCopy.loginTitle, isOn: Binding(get: { login.isEnabled }, set: { login.set($0) }))
                .toggleStyle(.switch)
                .labelsHidden()
        } detail: {
            if let failure = login.failure {
                Text(failure)
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { login.refresh() }
    }
}

/// The login item's switch, read again each time it's shown (#870), and
/// put back if macOS didn't take the change.
public final class LoginItemSwitch: ObservableObject {
    @Published public private(set) var isEnabled: Bool
    @Published public private(set) var failure: String?
    /// In setup on a first launch (#1038): on to begin with, and only a
    /// choice until setup is closed, so macOS doesn't say it was added before
    /// anyone was asked.
    public private(set) var asksFirst: Bool
    private let read: () -> Bool
    private let change: (Bool) throws -> Void

    public init(asksFirst: Bool = false, read: @escaping () -> Bool = { LoginItem.isEnabled },
                change: @escaping (Bool) throws -> Void = { try $0 ? LoginItem.enable() : LoginItem.disable() }) {
        self.asksFirst = asksFirst
        self.read = read
        self.change = change
        isEnabled = asksFirst || read()
    }

    /// Setup closed: the choice, made. Closed before the switch was on screen
    /// (`asked` false), nobody chose, so nothing is added: it stays in
    /// Settings' Finish setting up. Whether there was a choice to settle.
    @discardableResult
    public func settle(asked: Bool) -> Bool {
        guard asksFirst else { return false }
        asksFirst = false
        guard asked else {
            isEnabled = read()
            return true
        }
        if isEnabled != read() { set(isEnabled) }
        return true
    }

    public func refresh() {
        guard !asksFirst else { return }
        let now = read()
        if now != isEnabled { isEnabled = now }
    }

    public func set(_ enabled: Bool) {
        guard !asksFirst else { return isEnabled = enabled }
        do {
            try change(enabled)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
        isEnabled = read()
    }
}

/// The background helper (#848, #870), offered beside the rest where it can
/// run: a Developer ID build in Applications.
struct BackgroundHelperRow: View {
    @ObservedObject var metering: MeteringController
    var title = SetupCopy.helperTitle
    var summary = SetupCopy.helperSummary
    /// A divider above it, in the welcome window's list, only when it shows.
    var dividerAbove = false

    var body: some View {
        if let offer = metering.helperForSetup {
            if dividerAbove { Divider() }
            PermissionRow(symbol: "shield.lefthalf.filled", title: title, summary: summary) {
                switch offer {
                case .allow:
                    Button(L("Allow Helper…")) { allow() }
                case .waitingForApproval:
                    ProgressView().controlSize(.small)
                        .onAppear { metering.watchForApproval() }
                case .on:
                    OnBadge()
                }
            } detail: {
                if offer == .waitingForApproval {
                    SetupSteps(steps: [SetupCopy.helperStep], onOpenSettings: HelperService.openSystemSettings)
                } else if offer == .allow, let message = metering.helperFailure {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func allow() {
        if metering.allowHelper() == .waitingForApproval { HelperService.openSystemSettings() }
    }
}

/// Whether anything the welcome window offers is still off (#870), of what a
/// feature that's on can use (#1045).
public enum SetupChecklist {
    public static func hasAny(filter: FilterController.State, wifi: WiFiNames.Access, helper: HelperOffer?,
                              off: Set<Feature> = []) -> Bool {
        (filter.isOffered && usesFilter(off: off)) || (wifi != .allowed && usesWiFiNames(off: off))
            || (helper != nil && helper != .on && usesHelper(off: off))
    }

    /// The features off for what the filter is offered for in General: Ads
    /// and Trackers too while its blocking is off (#1057), as turning the
    /// filter on wouldn't block an ad.
    static func off(_ off: Set<Feature>, blocksAds: Bool) -> Set<Feature> {
        blocksAds ? off : off.union([.ads])
    }

    static func usesFilter(off: Set<Feature>) -> Bool { !off.contains(.ads) || !off.contains(.connections) }
    /// Usage History names your networks by it.
    static func usesWiFiNames(off: Set<Feature>) -> Bool { !off.contains(.history) }
    /// Usage History's total, and what Network pauses.
    static func usesHelper(off: Set<Feature>) -> Bool { !off.contains(.history) || !off.contains(.network) }
}

/// Everything the welcome window offers that's still off (#870): in Settings
/// › General as Finish setting up, so a skipped row is found again in one
/// place. Starting at login has its own switch in General, so it isn't here.
struct FinishSettingUpRows: View {
    let off: Set<Feature>
    @ObservedObject var filter: FilterController
    @ObservedObject var wifiNames: WiFiNames
    @ObservedObject var metering: MeteringController

    var body: some View {
        if filter.state.isOffered, SetupChecklist.usesFilter(off: off) {
            WebsiteNamesRow(filter: filter, title: SetupCopy.filterTitle(off: off),
                            summary: SetupCopy.filterSummary(off: off), isNeeded: !off.contains(.ads))
        }
        if wifiNames.access != .allowed, SetupChecklist.usesWiFiNames(off: off) { WiFiNamesRow(wifiNames: wifiNames) }
        if let helper = metering.helperForSetup, helper != .on, SetupChecklist.usesHelper(off: off) {
            BackgroundHelperRow(metering: metering, title: SetupCopy.helperTitle(off: off),
                                summary: SetupCopy.helperSummary(off: off))
        }
    }
}
