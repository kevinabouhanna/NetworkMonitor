import Combine
import FilterProtocol
import FirewallPolicy
import Foundation
import NetworkExtension
import os
import SystemExtensions

/// The app's side of the content filter (#128): installing the system
/// extension, switching the filter on and off, removing it, and receiving
/// what it saw.
///
/// Nothing happens until someone turns it on, in the welcome window or
/// Connections' settings (#134). Then macOS asks twice: once to allow the
/// system extension (in System Settings), once to allow the filter. From then
/// on it runs in the background. Turned off, which is done in System Settings
/// (#181), the extension stays installed but filters nothing; uninstalling
/// NetworkMonitor removes it.
public final class FilterController: NSObject, ObservableObject, OSSystemExtensionRequestDelegate,
                                     FilterAppInterface {

    public enum State: Equatable {
        /// Not built in: a build without the Developer ID.
        case unavailable
        case off
        /// macOS only installs system extensions from the Applications folder.
        case needsApplicationsFolder
        /// Turned on, before macOS says what it needs.
        case starting
        /// Waiting for the person to allow the extension in System Settings.
        case waitingForApproval
        /// Allowed there; now the filter itself, which macOS asks about too.
        case confirming
        case on
        case failed(String)
        /// Don't Allow, when macOS asked to let it filter network content
        /// (#869): said, so the person knows why it's off.
        case refused

        /// Whether it's offered, in the welcome window and where it's used:
        /// until it's on, when there's nothing left to manage (#181), and
        /// never in a build that can't have it.
        public var isOffered: Bool { self != .unavailable && self != .on }

        /// Whether choosing a feature that needs it starts turning it on.
        public var canTurnOn: Bool {
            switch self {
            case .off, .failed, .refused: return true
            default:                      return false
            }
        }
    }

    @Published public private(set) var state: State {
        didSet {
            guard state != oldValue else { return }
            Self.log.notice("filter \(String(describing: oldValue), privacy: .public) → \(String(describing: self.state), privacy: .public)")
            state == .on ? startWatching() : stopWatching()
            if isSilent { isSilent = false }
        }
    }
    /// On, but it reports nothing, even the app's own test connections
    /// (#1096): said, with how to put it right, until it's heard from again.
    @Published public private(set) var isSilent = false
    /// On and answering: only then is anything said to be blocked.
    public var isFiltering: Bool { state == .on && !isSilent }
    /// False until `resume()` has found out whether the filter was left on,
    /// so the welcome window doesn't offer what's already there.
    @Published public private(set) var hasResolved: Bool

    /// Each batch the filter reports, on the main queue.
    public let flows = PassthroughSubject<[FlowReport], Never>()
    let downloads = PassthroughSubject<[FilterDownload], Never>()
    /// Ask Me's questions (#129), and those nobody answered in time, on the
    /// main queue.
    public let questions = PassthroughSubject<FlowQuestion, Never>()
    public let expiredQuestions = PassthroughSubject<String, Never>()

    private var connection: NSXPCConnection?
    /// What the filter should enforce (#114), sent each time it connects.
    private var policy = FirewallPolicy()
    /// A month of data newer than the filter shipped with (#121), sent each
    /// time it connects; the filter ignores one it already has.
    private var geoData: (directory: URL, month: String)?
    /// The newest lists (#176), for the filter to keep its own copy of.
    private var blocklists: (directory: URL, version: String)?
    /// The downloaded lists in use (#254), in one file.
    private var downloadedLists: (file: URL, version: String)?
    private var removing = false
    /// Set while the launch's request brings the running filter up to this
    /// build's (#136).
    private var updating = false
    /// Set while the app switches the filter off and on (#278), so that
    /// isn't taken for the person doing it in System Settings.
    private var restarting = false
    /// Counts up when a switch back on, waiting for its pause, is no longer
    /// wanted: the filter was removed meanwhile.
    private var restartRound = 0
    private var watchdog = FilterWatchdog()
    private var watchTimer: Timer?

    /// Where an update's swap of the filter has got to (#278): the running
    /// filter is switched off, replaced, then switched on again, so the new
    /// one starts a session of its own instead of taking over a live one.
    /// Being switched on, replaced or removed: no time to restart (#710).
    public var isBusy: Bool { removing || swap != nil || state == .starting || state == .confirming }

    private enum Swap { case switchingOff, replacing, switchingOn }
    private var swap: Swap?
    /// Whether the router answered just before the swap, so the guard knows
    /// a silence after it is the swap's doing.
    private var networkAnsweredBefore: Bool?
    private var updateGuard: UpdateGuard?
    private var guardTimer: Timer?
    /// The request whose answer counts: one the app cancelled, or replaced
    /// with another, answers too, and is ignored.
    private var activeRequest: OSSystemExtensionRequest?
    /// The request Cancel stopped waiting for (#869), which macOS still holds.
    private var cancelledRequest: OSSystemExtensionRequest?
    /// Set while the filter is off for an update, so a launch after one cut
    /// short (the app quit or crashed) switches it back on.
    static let offForUpdateKey = "filterOffForUpdate"
    /// The DNS proxy (#291) lives in the same extension: off for the swap too,
    /// and on again after.
    static let lookupsOffForUpdateKey = "lookupsOffForUpdate"
    /// Set while the filter is off because nothing that's on needs it
    /// (#1045), so it's switched back on, unasked, once something does.
    static let restingKey = "filterRestingUnneeded"

    static let log = Logger(subsystem: "com.kevinabouhanna.NetworkMonitor", category: "filter")

    /// The filter is in the app only when it was signed with the Developer ID
    /// and its profiles; see `Scripts/bundle.sh`.
    public static var isBundled: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundlePath
            + "/Contents/Library/SystemExtensions/\(FilterIdentity.extensionIdentifier).systemextension")
    }

    /// The service of the filter this app ships, which is the one macOS was
    /// asked to run (#142).
    static var machServiceName: String {
        let path = Bundle.main.bundlePath
            + "/Contents/Library/SystemExtensions/\(FilterIdentity.extensionIdentifier).systemextension"
        return FilterIdentity.machServiceName(inInfo: Bundle(path: path)?.infoDictionary)
    }

    /// Whether the app runs from the Applications folder, the only place
    /// macOS installs a system extension from.
    public static var isInApplications: Bool {
        Bundle.main.bundleURL.standardizedFileURL.deletingLastPathComponent().path == "/Applications"
    }

    /// Off, or why it can't be turned on yet.
    private static var offState: State {
        guard isBundled else { return .unavailable }
        return isInApplications ? .off : .needsApplicationsFolder
    }

    public override init() {
        state = Self.offState
        hasResolved = !Self.isBundled
        super.init()
    }

    #if DEBUG
    /// For DesignShots' pictures (#437): says the filter is in `state`
    /// without asking macOS anything, and watches nothing. Debug builds only;
    /// the app is always built for release.
    public func showForPictures(_ state: State, silent: Bool = false) {
        self.state = state
        hasResolved = true
        stopWatching()
        isSilent = silent
    }
    #endif

    /// At launch: if the filter was left on, reconnect to it, and bring it up
    /// to this build's. And from then on, follow it being switched off or on
    /// in System Settings.
    public func resume() {
        guard Self.isBundled else { return }
        NotificationCenter.default.addObserver(forName: .NEFilterConfigurationDidChange,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.followConfiguration()
        }
        NEFilterManager.shared().loadFromPreferences { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                let manager = NEFilterManager.shared()
                if !manager.isEnabled, UserDefaults.standard.bool(forKey: Self.offForUpdateKey),
                   manager.providerConfiguration != nil {
                    Self.log.notice("the filter was left off partway through an update; switching it back on")
                    self.state = .on
                    self.restarting = true
                    self.setFilterEnabled(true) { error in
                        self.restarting = false
                        if let error {
                            Self.log.error("switching the filter back on failed: \(error.localizedDescription, privacy: .public)")
                            self.state = .failed(error.localizedDescription)
                        } else {
                            UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey)
                            Self.setLookupsEnabled(true)
                            self.update()
                            self.settleNeed()
                        }
                    }
                } else if manager.isEnabled, !self.isNeeded {
                    // On its way off: brought up to this build's when it's
                    // next needed, not swapped while it's being switched off.
                    UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey)
                    Self.setLookupsEnabled(true)
                    self.state = .on
                } else if manager.isEnabled {
                    UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey)
                    // Lookups switched off for an update cut short come back.
                    Self.setLookupsEnabled(true)
                    // Connected only once the update is through: held open
                    // across the swap, the old filter kept its service name,
                    // and the new one came up without it (#114).
                    self.state = .on
                    self.update()
                }
                self.hasResolved = true
                self.settleNeed()
            }
        }
    }

    // MARK: Only while it's needed (#1045)

    /// Whether anything that's on needs the filter. Not needed, it's switched
    /// off, and macOS passes it no traffic; needed again, it's switched on as it
    /// was, which macOS doesn't ask about. One the person never turned on, or
    /// turned off in System Settings, stays off.
    @Published public private(set) var isNeeded = true
    /// False at launch while it's only assumed: enough to leave a running
    /// filter alone, not to switch one on (#1057).
    private var needIsKnown = true
    /// The extension was allowed once nothing needed it any more (#1057): the
    /// filter itself is asked for when something does.
    private var allowedWhileUnneeded = false

    /// The features switched off: what they'd say about the filter isn't
    /// said, and an open question of Connections' goes.
    @Published public private(set) var featuresOff: Set<Feature> = []

    public func setNeeded(_ needed: Bool, isKnown: Bool = true, off: Set<Feature>) {
        if off != featuresOff { featuresOff = off }
        guard needed != isNeeded || isKnown != needIsKnown else { return }
        needIsKnown = isKnown
        if needed != isNeeded { isNeeded = needed }
        settleNeed()
    }

    /// Whether it's off only because nothing needs it.
    var isResting: Bool { UserDefaults.standard.bool(forKey: Self.restingKey) }

    /// Whether Encrypt lookups, which comes with the filter, can be switched:
    /// while it runs, or while it's off only because nothing needs it, as
    /// lookups then switch it back on (#1057).
    var canCarryLookups: Bool { Self.canCarryLookups(state: state, isNeeded: isNeeded, isResting: isResting) }
    static func canCarryLookups(state: State, isNeeded: Bool, isResting: Bool) -> Bool {
        state == .on || (!isNeeded && isResting && state.canTurnOn)
    }

    /// What brings the filter to what's needed, from where it is.
    enum Settling: Equatable { case nothing, stopAsking, switchOff, switchOn, finishTurningOn }
    static func settling(state: State, isNeeded: Bool, isKnown: Bool, isResting: Bool,
                         allowedWhileUnneeded: Bool = false) -> Settling {
        if !isNeeded {
            switch state {
            case .waitingForApproval: return .stopAsking
            case .on:                 return .switchOff
            default:                  return .nothing
            }
        }
        guard isKnown, state.canTurnOn else { return .nothing }
        return isResting ? .switchOn : allowedWhileUnneeded ? .finishTurningOn : .nothing
    }

    /// Brings the filter to what's needed. While it's being switched, replaced
    /// or turned on, nothing: each of those ends by calling this.
    private func settleNeed() {
        guard Self.isBundled, hasResolved, !restarting, swap == nil, !removing else { return }
        let defaults = UserDefaults.standard
        switch Self.settling(state: state, isNeeded: isNeeded, isKnown: needIsKnown, isResting: isResting,
                              allowedWhileUnneeded: allowedWhileUnneeded) {
        case .nothing:
            return
        case .stopAsking:
            cancelWaiting()
        case .finishTurningOn:
            Self.log.notice("the filter is needed again, and already allowed; turning it on")
            allowedWhileUnneeded = false
            state = .starting
            enableFilter()
        case .switchOff:
            Self.log.notice("nothing on needs the filter; switching it off")
            defaults.set(true, forKey: Self.restingKey)
            restarting = true
            // An update still being asked for isn't waited for: the next one
            // is asked for when it's needed again.
            updating = false
            activeRequest = nil
            stopGuard()
            disconnect()
            setFilterEnabled(false) { error in
                self.restarting = false
                if let error {
                    Self.log.error("switching the filter off failed: \(error.localizedDescription, privacy: .public)")
                    defaults.removeObject(forKey: Self.restingKey)
                    self.connect()
                    return
                }
                self.state = Self.offState
                self.settleNeed()
            }
        case .switchOn:
            Self.log.notice("the filter is needed again; switching it on")
            restarting = true
            state = .starting
            setFilterEnabled(true) { error in
                self.restarting = false
                // Left set when it fails, so the next launch, or the next
                // change to what's needed, tries again.
                if let error {
                    Self.log.error("switching the filter on again failed: \(error.localizedDescription, privacy: .public)")
                    self.state = Self.state(after: error) ?? Self.offState
                    return
                }
                defaults.removeObject(forKey: Self.restingKey)
                self.state = .on
                self.update()
                self.settleNeed()
            }
        }
    }

    /// Only between on and off (off after Don't Allow or a failure too,
    /// #869): while it's being turned on, the change is the app's own.
    private func followConfiguration() {
        guard !restarting, state == .on || state.canTurnOn else { return }
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, !self.restarting, self.state == .on || self.state.canTurnOn else { return }
                if manager.isEnabled, self.state.canTurnOn {
                    UserDefaults.standard.removeObject(forKey: Self.restingKey)
                    UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey)
                    self.state = .on
                    self.connect()
                } else if !manager.isEnabled, self.state == .on {
                    // Switched off by the person: not to be undone at launch.
                    UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey)
                    self.disconnect()
                    self.state = Self.offState
                }
            }
        }
    }

    /// macOS keeps running the extension it last activated until the app
    /// asks for another (#136). The same version is a no-op; another is
    /// replaced, and the person is asked nothing.
    private func update() {
        updating = true
        activate()
    }

    private func activate() {
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: FilterIdentity.extensionIdentifier, queue: .main)
        request.delegate = self
        activeRequest = request
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    /// Switches the filter's configuration on or off; `completion` runs on
    /// the main queue.
    private func setFilterEnabled(_ enabled: Bool, completion: @escaping (Error?) -> Void) {
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { error in
            guard error == nil else { DispatchQueue.main.async { completion(error) }; return }
            manager.isEnabled = enabled
            manager.saveToPreferences { error in DispatchQueue.main.async { completion(error) } }
        }
    }

    // MARK: Switching

    /// Cancel, while macOS waits for the switch in System Settings (#869):
    /// stops waiting, and it's off again. The request stays with macOS: if
    /// the switch is turned on there anyway, that's taken up as a yes.
    public func cancelWaiting() {
        guard state == .waitingForApproval else { return }
        Self.log.notice("waiting for approval cancelled")
        cancelledRequest = activeRequest
        activeRequest = nil
        state = Self.offState
    }

    /// Not while nothing on needs it (#1045), as from the settings of a
    /// feature that's off: it would be switched off again at once.
    public func turnOn() {
        guard Self.isBundled, Self.isInApplications, isNeeded else { return }
        cancelledRequest = nil
        allowedWhileUnneeded = false
        UserDefaults.standard.removeObject(forKey: Self.restingKey)
        state = .starting
        removing = false
        updating = false
        activate()
    }

    /// For Uninstall: the filter's configuration, Encrypt lookups' and
    /// Enhanced ad blocking's (#871), and the extension all go.
    public func remove(completion: @escaping () -> Void) {
        guard Self.isBundled else { completion(); return }
        disconnect()
        restartRound += 1
        removing = true
        updating = false
        Self.removeProxyConfigurations {
        NEFilterManager.shared().loadFromPreferences { _ in
            NEFilterManager.shared().removeFromPreferences { _ in
                DispatchQueue.main.async {
                    let request = OSSystemExtensionRequest.deactivationRequest(
                        forExtensionWithIdentifier: FilterIdentity.extensionIdentifier, queue: .main)
                    request.delegate = self
                    self.activeRequest = request
                    OSSystemExtensionManager.shared.submitRequest(request)
                    // Deactivation can wait for a restart; the uninstall needn't.
                    completion()
                }
            }
        }
        }
    }

    /// The DNS proxy (Encrypt lookups) and the transparent proxy (Enhanced
    /// ad blocking) live in the same extension, each with a configuration of
    /// its own in System Settings › Network › Filters & Proxies (#871).
    private static func removeProxyConfigurations(_ done: @escaping () -> Void) {
        let lookups = NEDNSProxyManager.shared()
        lookups.loadFromPreferences { _ in
            lookups.removeFromPreferences { error in
                log.notice("lookups' configuration removed\(error.map { ": \($0.localizedDescription)" } ?? "", privacy: .public)")
                NETransparentProxyManager.loadAllFromPreferences { managers, _ in
                    let managers = managers ?? []
                    guard !managers.isEmpty else { done(); return }
                    let group = DispatchGroup()
                    for manager in managers {
                        group.enter()
                        manager.removeFromPreferences { _ in group.leave() }
                    }
                    group.notify(queue: .main) { done() }
                }
            }
        }
    }

    /// Once the extension is active, the filter's own configuration, which is
    /// what makes macOS ask to allow it.
    private func enableFilter() {
        let manager = NEFilterManager.shared()
        manager.loadFromPreferences { [weak self] _ in
            // macOS asks only about a filter it hasn't been told about.
            let asks = manager.providerConfiguration == nil
            DispatchQueue.main.async { self?.state = asks ? .confirming : .starting }
            if asks {
                let configuration = NEFilterProviderConfiguration()
                configuration.filterSockets = true
                configuration.filterPackets = false
                manager.providerConfiguration = configuration
            }
            manager.localizedDescription = "NetworkMonitor"
            manager.isEnabled = true
            manager.saveToPreferences { error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if let error {
                        self.state = Self.state(after: error) ?? Self.offState
                    } else {
                        // On by choice: a later switch-off is one too.
                        UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey)
                        self.state = .on
                        self.connect()
                        // Its feature may have been switched off meanwhile.
                        self.settleNeed()
                    }
                }
            }
        }
    }

    // MARK: OSSystemExtensionRequestDelegate

    public func request(_ request: OSSystemExtensionRequest,
                        actionForReplacingExtension existing: OSSystemExtensionProperties,
                        withExtension replacement: OSSystemExtensionProperties)
        -> OSSystemExtensionRequest.ReplacementAction {
        let versions = "\(existing.bundleShortVersion) (\(existing.bundleVersion)) with "
            + "\(replacement.bundleShortVersion) (\(replacement.bundleVersion))"
        // A new version of the app brings a new filter. While one is running,
        // switch it off first (#278): taking over a live filter's session
        // twice left macOS dropping every packet for minutes. Cancelled here,
        // and asked again once it's off.
        guard request === activeRequest, updating, swap == nil, state == .on else {
            Self.log.notice("replacing filter \(versions, privacy: .public)")
            return .replace
        }
        Self.log.notice("replacing filter \(versions, privacy: .public); switching it off first")
        activeRequest = nil
        switchOffForSwap()
        return .cancel
    }

    public func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        guard request === activeRequest else { return }
        state = .waitingForApproval
        // What it was for may have been switched off while it started (#1057).
        settleNeed()
    }

    public func request(_ request: OSSystemExtensionRequest,
                        didFinishWithResult result: OSSystemExtensionRequest.Result) {
        // Switched on in System Settings after Cancel: a yes after all.
        if request === cancelledRequest, activeRequest == nil, state.canTurnOn {
            Self.log.notice("switched on in System Settings after Cancel; taking it up")
            cancelledRequest = nil
            // Nothing on needs it any more: the filter itself isn't asked
            // for until something does (#1057).
            if isNeeded { enableFilter() } else { allowedWhileUnneeded = true }
            return
        }
        guard request === activeRequest else { return }
        activeRequest = nil
        if removing {
            removing = false
            state = Self.offState
        } else if updating {
            updating = false
            // Replaced while off: switch the new one on.
            if swap != nil { switchOnAfterSwap(); return }
            // Still on. A replaced filter dropped its connection, which
            // reconnects by itself; one that was asked to approve is back.
            state = .on
            connect()
        } else if isNeeded {
            enableFilter()
        } else {
            allowedWhileUnneeded = true
            state = Self.offState
        }
    }

    public func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        guard request === activeRequest else { return }
        activeRequest = nil
        if removing {
            removing = false
            state = Self.offState
        } else if updating, swap != nil {
            // The old filter is still installed: switch it back on.
            Self.log.error("replacing the filter failed: \(error.localizedDescription, privacy: .public)")
            updating = false
            switchOnAfterSwap()
        } else if updating {
            // The filter already running carries on.
            updating = false
            if state == .waitingForApproval { state = .on }
            connect()
        } else if let next = Self.state(after: error) {
            state = next
        }
    }

    /// Where a failed request leaves things, in the person's terms. Nil keeps
    /// the state as it is: a request replaced by a newer one isn't a failure.
    /// `off` is where it would be off, for the tests.
    public static func state(after error: Error, off: State? = nil) -> State? {
        let off = off ?? offState
        let error = error as NSError
        switch (error.domain, error.code) {
        case (OSSystemExtensionErrorDomain, OSSystemExtensionError.requestSuperseded.rawValue):
            return nil
        case (OSSystemExtensionErrorDomain, OSSystemExtensionError.unsupportedParentBundleLocation.rawValue):
            return .needsApplicationsFolder
        // Cancelled: an answer, not an error.
        case (OSSystemExtensionErrorDomain, OSSystemExtensionError.requestCanceled.rawValue):
            return off
        // Don't Allow: an answer too, and said (#869).
        case (NEFilterErrorDomain, NEFilterManagerError.configurationPermissionDenied.rawValue):
            return off == .off ? .refused : off
        default:
            return .failed(error.localizedDescription)
        }
    }

    // MARK: An update's swap (#278)

    private func switchOffForSwap() {
        swap = .switchingOff
        restarting = true
        stopGuard()
        disconnect()
        UserDefaults.standard.set(true, forKey: Self.offForUpdateKey)
        logDropAll("before the update")
        UpdateGuard.internetAnswers { answered in
            DispatchQueue.main.async {
                self.networkAnsweredBefore = answered
                Self.setLookupsEnabled(false)
                self.setFilterEnabled(false) { error in
                    if let error {
                        // Replaced while it runs, as before #278.
                        Self.log.error("switching the filter off failed: \(error.localizedDescription, privacy: .public)")
                    } else {
                        Self.log.notice("filter off for the update")
                    }
                    self.swap = .replacing
                    self.activate()
                }
            }
        }
    }

    /// After a new version of the extension has taken over: macOS stops
    /// the transparent proxy it carries while it's replaced (#702).
    public var onReplaced: (() -> Void)?

    /// Apps the filter found refusing Enhanced ad blocking's certificate
    /// (#685), on the main queue.
    public var onAppsLeftAlone: ((Set<String>) -> Void)?

    private func switchOnAfterSwap() {
        swap = .switchingOn
        logDropAll("with the new filter installed")
        Self.setLookupsEnabled(true)
        setFilterEnabled(true) { error in
            self.swap = nil
            self.restarting = false
            if let error {
                // Left set, so the next launch tries again.
                Self.log.error("switching the filter back on failed: \(error.localizedDescription, privacy: .public)")
                self.state = .failed(error.localizedDescription)
                return
            }
            UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey)
            Self.log.notice("filter back on after the update")
            self.state = .on
            self.onReplaced?()
            self.watchdog.heard()
            self.connect()
            self.startGuard()
            self.settleNeed()
        }
    }

    /// Two minutes of asking the router, if it answered before the swap.
    private func startGuard() {
        let answeredBefore = networkAnsweredBefore
        networkAnsweredBefore = nil
        guard answeredBefore == true else {
            Self.log.notice("the internet didn't answer before the update, so the network isn't checked after it")
            return
        }
        updateGuard = UpdateGuard()
        guardTimer?.invalidate()
        guardTimer = Timer.scheduledTimer(withTimeInterval: UpdateGuard.interval, repeats: true) { [weak self] _ in
            self?.checkAfterSwap()
        }
    }

    private func stopGuard() {
        guardTimer?.invalidate()
        guardTimer = nil
        updateGuard = nil
    }

    private func checkAfterSwap() {
        UpdateGuard.internetAnswers { answered in
            DispatchQueue.main.async {
                guard var check = self.updateGuard, self.state == .on, !self.restarting else { return }
                let action = check.checked(answered)
                self.updateGuard = check
                switch action {
                case .keepChecking:
                    if answered == false { Self.log.notice("the internet didn't answer after the update") }
                case .done:
                    Self.log.notice("the network kept working after the update")
                    self.stopGuard()
                case .restart:
                    Self.log.error("the internet stopped answering after the update; switching the filter off and on")
                    self.logDropAll("with the network cut off")
                    self.stopGuard()
                    self.restartFilter()
                }
            }
        }
    }

    /// Encrypted lookups off for an update, if they were on, or on again
    /// after it, if they were switched off for it. Remembered across a quit.
    static func setLookupsEnabled(_ on: Bool) {
        let defaults = UserDefaults.standard
        let manager = NEDNSProxyManager.shared()
        manager.loadFromPreferences { _ in
            if on {
                guard defaults.bool(forKey: lookupsOffForUpdateKey) else { return }
                defaults.removeObject(forKey: lookupsOffForUpdateKey)
            } else {
                guard manager.isEnabled else { return }
                defaults.set(true, forKey: lookupsOffForUpdateKey)
            }
            manager.isEnabled = on
            manager.saveToPreferences { error in
                log.notice("encrypted lookups \(on ? "on again" : "off", privacy: .public) for the update\(error.map { ": \($0.localizedDescription)" } ?? "", privacy: .public)")
            }
        }
    }

    private func logDropAll(_ when: String) {
        let level = UpdateGuard.dropAllLevel.map(String.init) ?? "unknown"
        Self.log.notice("drop-all level \(level, privacy: .public) \(when, privacy: .public)")
    }

    // MARK: The connection

    private func connect() {
        guard connection == nil else { return }
        Self.log.notice("connecting to \(Self.machServiceName, privacy: .public)")
        let connection = NSXPCConnection(machServiceName: Self.machServiceName, options: [])
        connection.setCodeSigningRequirement(FilterIdentity.extensionRequirement)
        connection.remoteObjectInterface = NSXPCInterface(with: FilterExtensionInterface.self)
        connection.exportedInterface = NSXPCInterface(with: FilterAppInterface.self)
        connection.exportedObject = self
        // The filter restarts with each new version, and when macOS stops it.
        // While it's meant to be on, keep trying to reach it.
        connection.invalidationHandler = { [weak self, weak connection] in
            DispatchQueue.main.async {
                guard let self else { return }
                Self.log.notice("connection to the filter invalidated")
                // Replaced already, by the watchdog's reconnecting (#272).
                if let current = self.connection, current !== connection { return }
                self.connection = nil
                guard self.state == .on else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    guard let self, self.state == .on, !self.restarting else { return }
                    self.connect()
                }
            }
        }
        // The filter restarted under the same connection: open it again, and
        // hand over the rules.
        connection.interruptionHandler = { [weak self, weak connection] in
            Self.log.notice("connection to the filter interrupted; reopening it")
            (connection?.remoteObjectProxyWithErrorHandler { _ in } as? FilterExtensionInterface)?.register { _ in }
            DispatchQueue.main.async {
                self?.sendPolicy(); self?.sendGeoData(); self?.sendBlocklists(); self?.sendDownloadedLists()
            }
        }
        connection.resume()
        self.connection = connection
        // The first message opens the connection the filter reports over.
        (connection.remoteObjectProxyWithErrorHandler { _ in } as? FilterExtensionInterface)?.register { _ in }
        sendPolicy()
        sendGeoData()
        sendBlocklists()
        sendDownloadedLists()
    }

    // MARK: The rules

    /// The rules, the mode and the hotspot state, for the filter to enforce
    /// (#114). It keeps its own copy, so they apply even before the app
    /// connects after a restart.
    public func apply(_ policy: FirewallPolicy) {
        guard policy != self.policy else { return }
        self.policy = policy
        sendPolicy()
    }

    private func sendPolicy() {
        (connection?.remoteObjectProxyWithErrorHandler { _ in } as? FilterExtensionInterface)?
            .applyPolicy(policy.encoded())
    }

    public func applyGeoData(at directory: URL, month: String) {
        geoData = (directory, month)
        sendGeoData()
    }

    private func sendGeoData() {
        guard let geoData, let proxy = connection?.remoteObjectProxyWithErrorHandler({ _ in })
                as? FilterExtensionInterface,
              let countries = try? FileHandle(forReadingFrom: geoData.directory.appendingPathComponent("countries.bin")),
              let owners = try? FileHandle(forReadingFrom: geoData.directory.appendingPathComponent("owners.bin"))
        else { return }
        proxy.applyGeoData(countries, owners, geoData.month)
    }

    /// Newer lists are in place (#176): the filter gets them as open files.
    public func applyBlocklists(at directory: URL, version: String) {
        blocklists = (directory, version)
        sendBlocklists()
    }

    private func sendBlocklists() {
        guard let blocklists, let proxy = connection?.remoteObjectProxyWithErrorHandler({ _ in })
                as? FilterExtensionInterface,
              let ads = try? FileHandle(forReadingFrom: blocklists.directory.appendingPathComponent(
                  BlocklistTopic.ads.fileName)),
              let malware = try? FileHandle(forReadingFrom: blocklists.directory.appendingPathComponent(
                  BlocklistTopic.malware.fileName))
        else { return }
        proxy.applyBlocklists(ads, malware, blocklists.version)
    }

    /// The downloaded lists in use changed (#254): the filter gets them as
    /// one open file.
    public func applyDownloadedLists(at file: URL, version: String) {
        downloadedLists = (file, version)
        sendDownloadedLists()
    }

    private func sendDownloadedLists() {
        guard let downloadedLists, let proxy = connection?.remoteObjectProxyWithErrorHandler({ _ in })
                as? FilterExtensionInterface,
              let handle = try? FileHandle(forReadingFrom: downloadedLists.file)
        else { return }
        proxy.applyDownloadedLists(handle, downloadedLists.version)
    }

    private func disconnect() {
        connection?.invalidate()
        connection = nil
    }

    public func filterDownloads(_ reports: Data) {
        guard let batch = try? JSONDecoder().decode([FilterDownload].self, from: reports) else {
            if UserDefaults.standard.bool(forKey: "flowBytesProbe") { Self.log.notice("download-xpc decode-failed") }
            return
        }
        DispatchQueue.main.async {
            let accepted = self.policy.creditsFilterDownloads && self.state == .on
            if UserDefaults.standard.bool(forKey: "flowBytesProbe") {
                Self.log.notice("download-xpc received count=\(batch.count, privacy: .public) accepted=\(accepted, privacy: .public)")
            }
            guard accepted else { return }
            self.downloads.send(batch)
        }
    }

    public func flowsSeen(_ reports: Data) {
        let all = FlowReport.decode(reports)
        // The watchdog's test connections are the app's own, not the person's.
        let flows = all.filter {
            !FilterWatchdog.isProbe(address: $0.address, port: $0.port, pid: $0.pid)
                && !UpdateGuard.isProbe(address: $0.address, port: $0.port, pid: $0.pid)
        }
        DispatchQueue.main.async {
            self.watchdog.heard()
            if self.isSilent {
                Self.log.notice("the filter reports again")
                self.isSilent = false
            }
            if !flows.isEmpty { self.flows.send(flows) }
        }
    }

    // MARK: The watchdog (#272)

    private func startWatching() {
        watchdog = FilterWatchdog()
        watchTimer?.invalidate()
        watchTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.watch() }
        watchTimer?.tolerance = 2
    }

    private func stopWatching() {
        watchTimer?.invalidate()
        watchTimer = nil
    }

    private func watch() {
        guard state == .on, !restarting else { return }
        switch watchdog.tick() {
        case .none:
            break
        case .probe:
            Self.log.notice("nothing heard from the filter for \(Int(FilterWatchdog.quiet))s; testing it")
            if !FilterWatchdog.startProbe() {
                Self.log.notice("the test connection couldn't start; no network to test on")
                watchdog.probeCouldNotStart()
            }
        case .reconnect:
            Self.log.error("the filter didn't report the test connection; reconnecting")
            disconnect()
            connect()
            if !FilterWatchdog.startProbe() { watchdog.probeCouldNotStart() }
        case .warn:
            Self.log.error("the filter is still silent; left as it is, and said in the app")
            if !isSilent { isSilent = true }
        }
    }

    /// How long the filter stays off before it's switched on again (#1096).
    /// macOS says the setting is saved before it has stopped the filter, which
    /// took it 9 ms, and skips an "on" that comes meanwhile.
    static let restartPause: TimeInterval = 5

    /// Off, a pause, and on again, each step only once the one before it is
    /// saved. `isWanted` false after the pause leaves it off.
    static func offThenOn(set: @escaping (Bool, @escaping (Error?) -> Void) -> Void,
                          pause: @escaping (@escaping () -> Void) -> Void,
                          isWanted: @escaping () -> Bool,
                          done: @escaping (_ isOff: Bool, Error?) -> Void) {
        set(false) { error in
            if let error { done(false, error); return }
            pause {
                guard isWanted() else { done(true, nil); return }
                set(true) { error in done(error != nil, error) }
            }
        }
    }

    /// Off and on again: macOS starts a new filter session, and with it
    /// hands the filter connections again. Only when the internet stopped
    /// answering right after an update (#278): on a network that works, it can
    /// cut the Mac off (#1096).
    private func restartFilter() {
        restarting = true
        let round = restartRound
        disconnect()
        // Remembered, so a launch after a quit during the pause switches it on.
        UserDefaults.standard.set(true, forKey: Self.offForUpdateKey)
        Self.offThenOn(set: { on, done in
            self.setFilterEnabled(on) { error in
                if error == nil { Self.log.notice("filter switched \(on ? "on" : "off", privacy: .public)") }
                done(error)
            }
        }, pause: { next in
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.restartPause, execute: next)
        }, isWanted: { self.restartRound == round }, done: { isOff, error in
            self.restarting = false
            if let error {
                Self.log.error("restarting the filter failed: \(error.localizedDescription, privacy: .public)")
            }
            if isOff {
                // Left set after a failure, so the next launch tries again.
                if let error { self.state = .failed(error.localizedDescription) }
                else { UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey) }
                return
            }
            UserDefaults.standard.removeObject(forKey: Self.offForUpdateKey)
            self.watchdog.heard()
            if self.state == .on { self.connect() }
            self.settleNeed()
        })
    }

    public func ask(_ question: Data) {
        guard let question = FlowQuestion.decode(question) else { return }
        DispatchQueue.main.async { self.questions.send(question) }
    }

    public func questionExpired(_ id: String) {
        DispatchQueue.main.async { self.expiredQuestions.send(id) }
    }

    public func appsLeftAlone(_ apps: Data) {
        guard let apps = try? JSONDecoder().decode([String].self, from: apps), !apps.isEmpty else { return }
        DispatchQueue.main.async { self.onAppsLeftAlone?(Set(apps)) }
    }

    /// The person's answer, for the filter to resume what it's holding.
    public func answer(_ id: String, _ answer: FlowAnswer) {
        (connection?.remoteObjectProxyWithErrorHandler { _ in } as? FilterExtensionInterface)?
            .answer(id, answer.rawValue)
    }
}
