import FilterProtocol
import Foundation
import NetworkExtension
import os

/// Enhanced ad blocking's transparent proxy, the app's side (#702): its
/// configuration, which the system extension that carries the content filter
/// carries too. Configured and started only while the switch is on; with it
/// off, any configuration left from before is removed, so nothing runs.
///
/// On while its switch in Settings › Ads is (#685), or for a run started with
/// `-enhancedAdBlockingForTesting YES`, to check a signed test build in a VM.
public final class EnhancedBlockingProxy {

    static let log = Logger(subsystem: "com.kevinabouhanna.NetworkMonitor", category: "enhanced")

    public init() {}

    /// What to do with the configurations there are, for the switch.
    public enum Action: Equatable {
        case nothing
        /// Save (or keep) one configuration, enabled, and start it.
        case configure
        /// Stop it, its configuration kept: Ads and Trackers is switched off
        /// (#1045), and coming back shouldn't ask everything again.
        case pause
        /// Remove every configuration there is.
        case remove
    }

    public static func action(isOn: Bool, configured: Int, isPaused: Bool = false) -> Action {
        if isOn, isPaused { return configured > 0 ? .pause : .nothing }
        if isOn { return .configure }
        return configured > 0 ? .remove : .nothing
    }

    /// The proxy's provider: the filter's system extension.
    public static func providerProtocol() -> NETunnelProviderProtocol {
        let proxy = NETunnelProviderProtocol()
        proxy.providerBundleIdentifier = FilterIdentity.extensionIdentifier
        proxy.serverAddress = "NetworkMonitor"
        return proxy
    }

    public static let name = "NetworkMonitor Enhanced Ad Blocking"

    /// The testing switch: a launch argument, read for that run only.
    public static var isOnForTesting: Bool {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["enhancedAdBlockingForTesting"]
            .map { ($0 as? String).map { ["yes", "true", "1"].contains($0.lowercased()) } ?? false } ?? false
    }

    /// Configures it, or removes it, as `isOn` says; stopped but kept while
    /// `isPaused`.
    public func apply(isOn: Bool, isPaused: Bool = false) {
        guard FilterController.isBundled else { return }
        NETransparentProxyManager.loadAllFromPreferences { managers, error in
            if let error {
                Self.log.error("couldn't read the proxy's configuration: \(error.localizedDescription, privacy: .public)")
                return
            }
            let managers = managers ?? []
            switch Self.action(isOn: isOn, configured: managers.count, isPaused: isPaused) {
            case .nothing:
                break
            case .pause:
                for manager in managers where manager.isEnabled {
                    manager.isEnabled = false
                    manager.isOnDemandEnabled = false
                    manager.saveToPreferences { error in
                        Self.log.notice("proxy paused\(error.map { ": \($0.localizedDescription)" } ?? "", privacy: .public)")
                    }
                }
            case .remove:
                for manager in managers {
                    manager.removeFromPreferences { error in
                        Self.log.notice("proxy configuration removed\(error.map { ": \($0.localizedDescription)" } ?? "", privacy: .public)")
                    }
                }
            case .configure:
                // One configuration: any extra ones go.
                managers.dropFirst().forEach { $0.removeFromPreferences { _ in } }
                Self.configure(managers.first ?? NETransparentProxyManager())
            }
        }
    }

    private static func configure(_ manager: NETransparentProxyManager) {
        let provider = (manager.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier
        if manager.isEnabled, manager.isOnDemandEnabled, provider == FilterIdentity.extensionIdentifier,
           [.connected, .connecting].contains(manager.connection.status) {
            return
        }
        manager.protocolConfiguration = providerProtocol()
        manager.localizedDescription = name
        manager.isEnabled = true
        // Started again by macOS whenever it stops: after the extension
        // crashes (connections go on untouched meanwhile) or is replaced by
        // an update (#702, checked in a VM).
        manager.onDemandRules = [NEOnDemandRuleConnect()]
        manager.isOnDemandEnabled = true
        manager.saveToPreferences { error in
            if let error {
                log.error("couldn't configure the proxy: \(error.localizedDescription, privacy: .public)")
                return
            }
            // Saved, then loaded again before it can start.
            manager.loadFromPreferences { error in
                if let error {
                    log.error("couldn't read the proxy's configuration back: \(error.localizedDescription, privacy: .public)")
                    return
                }
                do {
                    try manager.connection.startVPNTunnel()
                    log.notice("proxy started")
                } catch {
                    log.error("couldn't start the proxy: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
