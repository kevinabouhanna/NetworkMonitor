import AppKit
import SwiftUI

/// What a feature that's switched on says when it can't work (#868): the same
/// orange notice everywhere, saying what isn't happening, in plain words, and
/// the one button that fixes it. It starts the same steps as the welcome
/// window, goes away by itself once the permission is given, and has no close
/// button while the feature is on: closing it wouldn't make the feature work.
public struct PermissionNotice: Equatable {
    /// What its button does.
    public enum Action: Equatable {
        /// Turns the content filter on: macOS's two approvals follow.
        case turnOnFilter
        /// System Settings › Login Items & Extensions, where the filter waits.
        case openExtensionSettings
        /// System Settings › Network, where a filter is switched off and on (#1096).
        case openNetworkSettings
        /// Registers the background helper.
        case allowHelper
        /// System Settings › Login Items, where the helper waits.
        case openHelperSettings
        /// macOS's Location question.
        case askLocation
        /// System Settings › Location Services, once macOS was told no.
        case openLocationSettings
        /// Stops waiting for System Settings (#869).
        case cancelWaiting
    }

    public let title: String
    public let detail: String
    /// The button's word, with `action`; nil when there's nothing to press,
    /// only to wait for.
    public let button: String?
    public let action: Action?
    /// A second button, Cancel, while it waits for System Settings (#869).
    public let cancels: Bool

    public init(title: String, detail: String, button: String? = nil, action: Action? = nil, cancels: Bool = false) {
        self.title = title
        self.detail = detail
        self.button = button
        self.action = action
        self.cancels = cancels
    }

    /// A filter notice's button: turns the filter on, or opens System Settings
    /// where it waits. The other actions belong to their own notices.
    public static func perform(_ action: Action?, filter: FilterController) {
        switch action {
        case .turnOnFilter:          filter.turnOn()
        case .openExtensionSettings: WebsiteNamesRow.openSystemSettings()
        case .openNetworkSettings:   openNetworkSettings()
        case .cancelWaiting:         filter.cancelWaiting()
        default:                     break
        }
    }

    /// System Settings › Network, where Filters is.
    static func openNetworkSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!)
    }

    /// The filter is on but reports nothing (#1096). The app never switches it
    /// off and on by itself, so this says how, with the wait macOS needs.
    public static var silentFilter: PermissionNotice {
        PermissionNotice(title: L("The content filter isn't responding"),
                         detail: L("Blocking and website names may not work. In System Settings › Network › Filters, turn NetworkMonitor off, wait 10 seconds, then turn it on again."),
                         button: L("Open System Settings"), action: .openNetworkSettings)
    }

    /// The filter answers, but macOS refuses every connection (#1106). A
    /// router that's down looks the same, so this says how to tell.
    public static var refusedConnections: PermissionNotice {
        PermissionNotice(title: L("This Mac's connections keep failing"),
                         detail: L("If your other devices are offline too, check your router. If they're online, the content filter may be stuck: in System Settings › Network › Filters, turn NetworkMonitor off. Once the network is back, turn it on again."),
                         button: L("Open System Settings"), action: .openNetworkSettings)
    }

    /// What's wrong with a filter that's on, whatever needs it; nil if nothing.
    public static func trouble(_ filter: FilterController) -> PermissionNotice? {
        filter.isSilent ? silentFilter : filter.isRefused ? refusedConnections : nil
    }

    /// What needs the content filter.
    public enum FilterFeature: Equatable {
        case adBlocking
        case blockEverything
        /// Your rules in Connections, and Only Allowed and Ask Me.
        case rules
    }

    /// A feature that needs the content filter, while it's on: nil once the
    /// filter runs, and in a build that can't have one. The title says what
    /// isn't happening; the detail, why, and what's next.
    public static func filter(_ state: FilterController.State, for feature: FilterFeature) -> PermissionNotice? {
        let title: String
        switch feature {
        case .adBlocking:      title = L("Ads aren't being blocked")
        case .blockEverything: title = BlockEverythingCopy.notBlocking
        case .rules:           title = L("Your rules aren't being applied")
        }
        switch state {
        case .unavailable, .on:
            return nil
        case .off:
            return PermissionNotice(title: title, detail: L("The content filter is off: macOS asks you to allow it once."),
                                    button: L("Turn On…"), action: .turnOnFilter)
        case .failed:
            return PermissionNotice(title: title, detail: SetupCopy.failed, button: L("Try Again"), action: .turnOnFilter)
        case .refused:
            return PermissionNotice(title: title, detail: SetupCopy.refused, button: L("Try Again"), action: .turnOnFilter)
        case .needsApplicationsFolder:
            return PermissionNotice(title: title, detail: SetupCopy.needsApplications)
        case .starting:
            return PermissionNotice(title: title, detail: L("The content filter is starting."))
        case .waitingForApproval:
            return PermissionNotice(title: title, detail: SetupCopy.waiting + " " + SetupCopy.websitesSteps[0],
                                    button: L("Open System Settings"), action: .openExtensionSettings, cancels: true)
        case .confirming:
            return PermissionNotice(title: title, detail: SetupCopy.websitesSteps[1])
        }
    }

    /// The same for the filter as it is now, nil until it has said whether it
    /// was left on: it starts as off, and a running filter would be offered
    /// Turn On… for a moment at every launch.
    public static func filter(_ filter: FilterController, for feature: FilterFeature) -> PermissionNotice? {
        guard filter.hasResolved, !filter.featuresOff.contains(feature == .adBlocking ? .ads : .connections) else { return nil }
        return trouble(filter) ?? Self.filter(filter.state, for: feature)
    }

    /// Hotspot mode on without the background helper: the rest of it works,
    /// but macOS's own updates, and the others the Network page lists, carry
    /// on. Nil once it's allowed, or where it can't run.
    public static func hotspotHelper(_ helper: HelperInstaller.State, isAvailable: Bool,
                                     hotspotModeOn: Bool) -> PermissionNotice? {
        guard isAvailable, hotspotModeOn else { return nil }
        let title = L("macOS updates aren't paused")
        switch helper {
        case .current:
            return nil
        case .waitingForApproval:
            return PermissionNotice(title: title,
                                    detail: SetupCopy.helperStep,
                                    button: L("Open System Settings"), action: .openHelperSettings)
        case .missing, .outdated:
            return PermissionNotice(title: title,
                                    detail: L("This needs the background helper, which macOS asks you to allow once."),
                                    button: L("Allow Helper…"), action: .allowHelper)
        }
    }

    /// Wi-Fi networks listed by a code because Location isn't allowed. An
    /// offer rather than a feature that's on, so it can be closed.
    public static func wifiNames(_ access: WiFiNames.Access) -> PermissionNotice? {
        switch access {
        case .allowed:
            return nil
        case .asking:
            return PermissionNotice(title: L("Wi-Fi networks show by a code, not by name."),
                                    detail: L("Names need Location, which macOS asks you about once. NetworkMonitor keeps only the country."),
                                    button: L("Turn On…"), action: .askLocation)
        case .denied:
            return PermissionNotice(title: L("Wi-Fi networks show by a code, not by name."),
                                    detail: SetupCopy.wifiStep,
                                    button: L("Open System Settings"), action: .openLocationSettings)
        }
    }
}

/// The notice itself: an orange triangle, what isn't happening and why, and
/// its button. `onClose`, only for an offer, adds a close button.
struct PermissionNoticeView: View {
    let notice: PermissionNotice
    /// Smaller, for the popover.
    var compact = false
    var onClose: (() -> Void)? = nil
    /// Cancel's action, for a notice that `cancels`.
    var onCancel: (() -> Void)? = nil
    let onAction: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: compact ? 8 : 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: compact ? 12 : 14))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title)
                    .font(.system(size: compact ? 11 : 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(notice.detail)
                    .font(.system(size: compact ? 10 : 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let button = notice.button {
                Button(button, action: onAction)
                    .controlSize(compact ? .small : .regular)
                    .help(notice.detail)
            }
            if notice.cancels, let onCancel {
                Button(L("Cancel"), action: onCancel)
                    .controlSize(compact ? .small : .regular)
                    .help(L("Stop waiting: it stays off until you turn it on again"))
            }
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Close"))
                .help(L("Close"))
            }
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 7 : 9)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.orange.opacity(0.35)))
    }
}

/// "New: iPhone reached AirPlay Receiver" (#955): the line in Connections and
/// the popover, until it's shown or dismissed in either.
struct IncomingLine: View {
    @ObservedObject var watch: IncomingWatch
    /// Smaller, for the popover.
    var compact = false
    let onShow: () -> Void

    var body: some View {
        if !watch.arrivals.isEmpty {
            HStack(spacing: compact ? 6 : 8) {
                Image(systemName: "arrow.down.left")
                    .accessibilityHidden(true)
                Text(L("New: %@", IncomingWatch.title(watch.arrivals)))
                    .lineLimit(compact ? 2 : 1)
                    .truncationMode(.tail)
                    .help(IncomingWatch.detail(watch.arrivals))
                Spacer(minLength: 4)
                Button(L("Show"), action: onShow)
                    .help(L("Show Connections, with only what other devices started"))
                Button(L("Dismiss")) { watch.dismiss() }
            }
            .buttonStyle(.link)
            .font(.system(size: compact ? 11 : 12, weight: .medium))
            .padding(.horizontal, compact ? 8 : 12)
            .padding(.vertical, compact ? 5 : 7)
            .background(AppPalette.connections.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }
}

/// The notice for a feature that needs the content filter, following the
/// filter as it goes from off to on.
struct FilterNotice: View {
    @ObservedObject var filter: FilterController
    let feature: PermissionNotice.FilterFeature
    var compact = false
    /// Around it while it's shown; nothing takes room once it's gone.
    var insets = EdgeInsets()

    var body: some View {
        if let notice = PermissionNotice.filter(filter, for: feature) {
            PermissionNoticeView(notice: notice, compact: compact,
                                 onCancel: { PermissionNotice.perform(.cancelWaiting, filter: filter) }) {
                PermissionNotice.perform(notice.action, filter: filter)
            }
            .padding(insets)
        }
    }
}

/// Block Everything's words where it's shown on (#198, #868): it says when it
/// isn't blocking, so a red line never claims what isn't happening.
public enum BlockEverythingCopy {
    public static var notBlocking: String { L("Block Everything isn't blocking") }

    /// The popover's red line: blocked only while the filter runs, or before
    /// it has said whether it does.
    public static func line(filter: FilterController.State, resolved: Bool = true, silent: Bool = false) -> String {
        (filter == .on && !silent) || !resolved ? L("Everything is blocked") : notBlocking
    }
}
