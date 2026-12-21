import AppKit
import SwiftUI

/// The welcome window (#134): on first launch, hello, and what NetworkMonitor
/// can do with the person's OK, each a button away. Permissions belong to
/// setting an app up, as they do in most Mac apps that need them, not to a
/// switch in Settings that says how it works.
public enum Welcome {
    public static let shownKey = "welcomeShown"

    /// Once, on the first launch: it sets the app up (#940), so even an
    /// install whose permissions are all given has What matters most to
    /// choose. Its permissions step shows only while one is still off.
    public static func shouldShow(shown: Bool) -> Bool { !shown }
}

public final class WelcomeWindowController {
    public let window: NSWindow
    /// Its steps (#940).
    public let onboarding: OnboardingState
    private var languageObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?

    /// `metering` offers the background helper where it can run (#870).
    /// Marked as seen only once it's closed, with Done or its close button,
    /// so quitting while it's open brings it back at the next launch.
    public init(filter: FilterController, wifiNames: WiFiNames, updates: UpdateController,
                metering: MeteringController? = nil, defaults: UserDefaults = .standard) {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        // Nothing to minimise or zoom: it's read once and closed.
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        let offers = SetupChecklist.hasAny(filter: filter.state, wifi: wifiNames.access,
                                           helper: metering?.helperForSetup)
            || (LoginItem.isInApplications && !LoginItem.isEnabled)
            || (updates.isAvailable && updates.checksAutomatically && !updates.installsAutomatically)
        onboarding = OnboardingState(offersPermissions: offers)
        let host = NSHostingController(rootView: WelcomeView(filter: filter, wifiNames: wifiNames, updates: updates,
                                                             metering: metering, onboarding: onboarding) {
            [weak window] in window?.performClose(nil)
        }.localizedRoot())
        // Grows when a row shows its steps, and shrinks back.
        host.sizingOptions = [.preferredContentSize]
        window.contentViewController = host
        // Its real size before it's centred.
        window.setContentSize(host.view.fittingSize)
        self.window = window
        nameControls()
        languageObserver = NotificationCenter.default.addObserver(
            forName: Localization.didChange, object: nil, queue: .main
        ) { [weak self] _ in self?.nameControls() }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in defaults.set(true, forKey: Welcome.shownKey) }
    }

    deinit {
        if let languageObserver { NotificationCenter.default.removeObserver(languageObserver) }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
    }

    /// The window's AppKit text, set again when the language changes.
    private func nameControls() {
        window.title = L("Welcome to NetworkMonitor")
    }
}

struct WelcomeView: View {
    @ObservedObject var filter: FilterController
    @ObservedObject var wifiNames: WiFiNames
    @ObservedObject var updates: UpdateController
    var metering: MeteringController?
    @ObservedObject var onboarding: OnboardingState
    /// Not `@State`; see `SettingsPaneState`.
    @StateObject private var login = LoginItemSwitch()
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: onboarding.step == .priority ? 72 : 48,
                           height: onboarding.step == .priority ? 72 : 48)
                    .accessibilityHidden(true)
                if onboarding.step == .priority {
                    Text(L("Welcome to NetworkMonitor"))
                        .font(.system(size: 20, weight: .semibold))
                }
                Text(onboarding.position.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                Text(onboarding.title)
                    .font(.system(size: onboarding.step == .priority ? 15 : 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(onboarding.about)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 40)

            Group {
                switch onboarding.step {
                case .priority:    PriorityCards(state: onboarding)
                case .placement:   PlacementCards(state: onboarding, placement: onboarding.placement)
                case .permissions: permissions
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)

            HStack(spacing: 12) {
                if onboarding.step == .priority, onboarding.steps.count > 2 {
                    Button(L("Skip Setup")) { onboarding.skip() }
                } else if onboarding.step == .permissions {
                    Text(SetupCopy.later)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if onboarding.step != .priority {
                    // "Back" alone is how VoiceOver names the chevron.backward
                    // symbol: said in full, so it's never taken for one.
                    Button(L("Back")) { onboarding.back() }
                        .controlSize(.large)
                        .accessibilityLabel(L("Previous Step"))
                }
                if onboarding.isLast {
                    Button(L("Done"), action: onDone)
                        .keyboardShortcut(.defaultAction)
                        .controlSize(.large)
                } else {
                    Button(L("Next")) { onboarding.next() }
                        .keyboardShortcut(.defaultAction)
                        .controlSize(.large)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .padding(.top, 28)
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// What the welcome window always offered (#134): each optional.
    private var permissions: some View {
        VStack(alignment: .leading, spacing: 14) {
            if filter.state != .unavailable {
                WebsiteNamesRow(filter: filter)
                Divider()
            }
            WiFiNamesRow(wifiNames: wifiNames)
            // Only from Applications, as at first launch (#871).
            if LoginItem.isInApplications {
                Divider()
                StartAtLoginRow(login: login)
            }
            if let metering { BackgroundHelperRow(metering: metering, dividerAbove: true) }
            // Nothing to offer without the daily check it needs.
            if updates.isAvailable, updates.checksAutomatically {
                Divider()
                InstallUpdatesRow(updates: updates)
            }
        }
        .padding(16)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08)))
    }
}
