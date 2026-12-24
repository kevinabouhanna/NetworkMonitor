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

    /// Closed in a copy outside Applications (#1038), where most of it can't
    /// be set up: not again there, but once more from Applications.
    public static let shownOutsideKey = "welcomeShownOutsideApplications"

    public static func isDue(_ defaults: UserDefaults = .standard,
                             inApplications: Bool = LoginItem.isInApplications) -> Bool {
        shouldShow(shown: defaults.bool(forKey: shownKey) || (!inApplications && defaults.bool(forKey: shownOutsideKey)))
    }

    public static func markSeen(_ defaults: UserDefaults, inApplications: Bool) {
        defaults.set(true, forKey: inApplications ? shownKey : shownOutsideKey)
    }
}

public final class WelcomeWindowController {
    public let window: NSWindow
    /// Its steps (#940).
    public let onboarding: OnboardingState
    /// Start at login's switch: on a first launch, only a choice until this
    /// is closed (#1038).
    public let login: LoginItemSwitch
    /// Done with "Show me around Settings" on (#974): Settings, and its tour.
    public var onShowAround: (() -> Void)?
    /// macOS closes the window as the app quits, too: that isn't seeing it
    /// through, so it's back next time, with nothing added (#1038).
    public var isQuitting = false
    private var languageObserver: NSObjectProtocol?
    private var closeObserver: NSObjectProtocol?
    private var frameObservers: [NSObjectProtocol] = []

    /// `metering` offers the background helper where it can run (#870).
    /// Marked as seen only once it's closed, with Done or its close button,
    /// so quitting while it's open brings it back at the next launch.
    public init(filter: FilterController, wifiNames: WiFiNames, updates: UpdateController,
                metering: MeteringController? = nil, model: MonitorViewModel? = nil,
                login: LoginItemSwitch = LoginItemSwitch(), inApplications: Bool = LoginItem.isInApplications,
                filterCanRun: Bool = FilterController.isInApplications || !FilterController.isBundled,
                defaults: UserDefaults = .standard) {
        self.login = login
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
        onboarding = OnboardingState(offersPermissions: offers, filterCanRun: filterCanRun)
        weak var welcome: WelcomeWindowController?
        let onboarding = onboarding
        let host = NSHostingController(rootView: WelcomeView(filter: filter, wifiNames: wifiNames, updates: updates,
                                                             metering: metering, model: model, onboarding: onboarding,
                                                             login: login) {
            [weak window] in
            window?.performClose(nil)
            if onboarding.showsTour { welcome?.onShowAround?() } else { AppearanceTour.markSeen(defaults) }
        }.localizedRoot())
        // Grows when a row shows its steps, and shrinks back.
        host.sizingOptions = [.preferredContentSize]
        window.contentViewController = host
        onboarding.titleBar = NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled, .closable]).height
        onboarding.fit(NSScreen.main)
        // Its real size before it's centred.
        window.setContentSize(host.view.fittingSize)
        self.window = window
        welcome = self
        nameControls()
        languageObserver = NotificationCenter.default.addObserver(
            forName: Localization.didChange, object: nil, queue: .main
        ) { [weak self] _ in self?.nameControls() }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] _ in
            guard self?.isQuitting != true else { return }
            Welcome.markSeen(defaults, inApplications: inApplications)
            if login.settle(asked: onboarding.askedPermissions) { defaults.set(true, forKey: LoginItem.setUpKey) }
        }
        frameObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.isQuitting = true })
        // A step taller than the last grows it downward: back up, so its
        // buttons never end under the Dock (#1038).
        for name in [NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
            frameObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                [weak window] _ in
                guard let window, let screen = window.screen else { return }
                if name == NSWindow.didChangeScreenNotification { onboarding.fit(screen) }
                let frame = Self.kept(window.frame, in: screen.visibleFrame)
                if frame != window.frame { window.setFrameOrigin(frame.origin) }
            })
        }
    }

    /// `frame`, moved up as far as it takes for its bottom to show.
    public static func kept(_ frame: NSRect, in visible: NSRect) -> NSRect {
        guard frame.minY < visible.minY else { return frame }
        return frame.offsetBy(dx: 0, dy: visible.minY - frame.minY)
    }

    deinit {
        frameObservers.forEach(NotificationCenter.default.removeObserver)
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
    /// For setup's picture and Make it yours (#974).
    var model: MonitorViewModel?
    @ObservedObject var onboarding: OnboardingState
    @ObservedObject var login: LoginItemSwitch
    let onDone: () -> Void
    private static let topPadding: CGFloat = 28
    private static let ringRoom: CGFloat = 6

    var body: some View {
        // The header and the buttons always show; what's between them scrolls
        // when the screen is too small for it (#1038).
        FittedColumn(maxHeight: onboarding.maxHeight.map { $0 - Self.topPadding }) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: onboarding.step == .parts ? 72 : 48,
                           height: onboarding.step == .parts ? 72 : 48)
                    .accessibilityHidden(true)
                if onboarding.step == .parts {
                    Text(L("Welcome to NetworkMonitor"))
                        .font(.system(size: 20, weight: .semibold))
                }
                Text(onboarding.position.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                Text(onboarding.title)
                    .font(.system(size: onboarding.step == .parts ? 15 : 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(onboarding.about)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 40)

            ScrollView { VStack(spacing: 0) {
            if onboarding.step == .parts, !onboarding.filterCanRun { NotInApplicationsNote() }
            if let model, onboarding.step != .permissions {
                OnboardingPreview(model: model, placement: onboarding.placement)
                    .padding(.horizontal, 24)
                    .padding(.top, 16)
            }

            Group {
                switch onboarding.step {
                case .parts:       PartCards(state: onboarding)
                case .placement:   PlacementCards(state: onboarding, placement: onboarding.placement)
                case .look:
                    if let model { LookStep(model: model, placement: onboarding.placement).padding(.horizontal, -20) }
                case .permissions: permissions
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, onboarding.step == .look ? 4 : 20)

            if onboarding.isLast {
                Toggle(L("Show me around Settings afterwards"), isOn: $onboarding.showsTour)
                    .toggleStyle(.checkbox)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
            }
            }
            // Room for the focus ring, which a scroll view cuts.
            .padding(.bottom, Self.ringRoom) }
            // Each step from its top, not from where the last was scrolled.
            .id(onboarding.step)

            HStack(spacing: 12) {
                if onboarding.step == .parts, onboarding.steps.contains(.permissions) {
                    Button(L("Skip Setup")) { onboarding.skip() }
                } else if onboarding.step == .permissions {
                    Text(SetupCopy.later)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if onboarding.step != .parts {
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
            .padding(.top, 20 - Self.ringRoom)
            .padding(.bottom, 20)
        }
        .padding(.top, Self.topPadding)
        // Room for Make it yours' seven colour cards (#974).
        .frame(width: 680)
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

/// Opened from the disk image or Downloads (#1038): said on the first step,
/// with what to do, not found out at the last one. Quit is the way on: with
/// this copy still open, the one in Applications wouldn't start.
struct NotInApplicationsNote: View {
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 17))
                .foregroundStyle(Color.orange)
                .frame(width: 24, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Move NetworkMonitor to Applications first")).fontWeight(.semibold)
                Text(L("It can't block ads from here. Quit, drag it to the main Applications folder, and open it from there."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("Quit")) { NSApp.terminate(nil) }
        }
        .padding(12)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 24)
        .padding(.top, 16)
    }
}

/// A header, what's between, and the buttons, in a column no taller than
/// `maxHeight` (#1038): only the middle gives way, and scrolls.
struct FittedColumn: Layout {
    var maxHeight: CGFloat?

    private func heights(_ width: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        var heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        guard let maxHeight, heights.count == 3 else { return heights }
        heights[1] = max(0, min(heights[1], maxHeight - heights[0] - heights[2]))
        return heights
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: heights(width, subviews).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for (subview, height) in zip(subviews, heights(bounds.width, subviews)) {
            subview.place(at: CGPoint(x: bounds.midX, y: y), anchor: .top,
                          proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }
}
