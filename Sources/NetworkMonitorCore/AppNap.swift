import Foundation

/// Keeps macOS from slowing the app down while its windows aren't in use (#1093).
///
/// "App Nap" puts an app whose windows are hidden or covered in the background class after
/// about 45 s. On a busy Mac it then waits seconds, or minutes, for its turn, and the menu
/// bar's speed, a data limit's pause and the alerts come late.
///
/// How often the app reads stays `PowerProfile`'s choice. That's why this is a default and
/// not a `ProcessInfo` activity marked latency critical, which would also stop macOS
/// grouping the app's wake-ups with others'; an activity without it still naps, only less.
public enum AppNap {
    static let key = "NSAppSleepDisabled"

    /// Before `NSApplication` starts. Registered, not stored: it holds for this run only.
    public static func keepOff(in defaults: UserDefaults = .standard) {
        defaults.register(defaults: [key: true])
    }

    public static func isOff(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }
}
