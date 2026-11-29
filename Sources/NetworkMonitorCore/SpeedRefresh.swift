import Foundation

/// How often the live speeds refresh (#808): in the menu bar, on the Dock
/// icon when it shows them, and in the popover's Live line and graph.
///
/// **Auto** is how it always was: the interface sampler's interval from the
/// power profile (`PowerProfile.interfaceInterval`), each figure smoothed
/// with the ones before it, and the Dock icon held to once a second.
///
/// **A number of seconds** reads the counters at that interval while someone
/// can see the screen, and shows the bytes counted since the reading before,
/// divided by the time between the two: the average over the interval, a
/// burst between refreshes included, with nothing smoothed. The menu bar and
/// the Dock icon take that one figure on the same signal, so they agree.
public enum SpeedRefresh: Equatable, Sendable {
    case auto
    /// Seconds, 1.0 to 5.0 in tenths.
    case every(TimeInterval)

    /// The manual range, and its step.
    public static let shortest: TimeInterval = 1
    public static let longest: TimeInterval = 5
    public static let step: TimeInterval = 0.1

    /// The slider's positions: 0 is Auto, 1 is 1.0 s, and each after it a
    /// tenth more, to 5.0 s at `lastPosition`.
    public static let lastPosition = Int(((longest - shortest) / step).rounded()) + 1

    /// Seconds as they're kept, or 0 for Auto. Anything else is taken to the
    /// nearest tenth in range, so a value written by hand can't make it run
    /// faster than once a second.
    public init(seconds: TimeInterval) {
        guard seconds.isFinite, seconds > 0 else {
            self = .auto
            return
        }
        let tenths = (min(max(seconds, Self.shortest), Self.longest) * 10).rounded()
        // Divided rather than multiplied by the step: 27 / 10 is the Double
        // nearest 2.7, and 27 × 0.1 isn't, which kept two equal settings
        // from comparing equal.
        self = .every(tenths / 10)
    }

    /// The slider's position, as the slider gives it: rounded to the nearest
    /// position, and kept between the two ends.
    public init(position: Double) {
        let index = Int(position.rounded())
        if index <= 0 {
            self = .auto
        } else {
            self.init(seconds: Self.shortest + Double(min(index, Self.lastPosition) - 1) * Self.step)
        }
    }

    public var position: Double {
        guard let seconds else { return 0 }
        return ((seconds - Self.shortest) / Self.step).rounded() + 1
    }

    /// The interval, or nil for Auto.
    public var seconds: TimeInterval? {
        if case .every(let seconds) = self { return seconds }
        return nil
    }

    /// Beside the slider: "Auto", or "2.5 s".
    public var label: String {
        guard let seconds else { return L("Auto") }
        return L("%@ s", Self.figure(seconds))
    }

    /// As VoiceOver reads the slider's value: "Auto", or "2.5 seconds".
    public var spoken: String {
        guard let seconds else { return L("Auto") }
        return L("%@ seconds", Self.figure(seconds))
    }

    /// One decimal always, so the figure beside the slider keeps its width.
    static func figure(_ seconds: TimeInterval) -> String {
        String(format: "%.1f", seconds)  // untranslated: a number
    }

    /// The fewest seconds between two Dock icon redraws. Each is drawn by the
    /// Dock, in another process, so with Auto it's held to once a second even
    /// when the menu bar's readout updates twice a second (plugged in). With a
    /// number of seconds there's no hold: the interval is a second or more
    /// already, and the Dock icon changes with the menu bar, from the same
    /// figure (#808).
    public var dockRedrawInterval: TimeInterval { seconds == nil ? 1 : 0 }

    /// The average rate, in bytes per second, of `bytes` counted over
    /// `elapsed` seconds: what a number of seconds shows.
    public static func average(bytes: Int64, over elapsed: TimeInterval) -> Double {
        guard elapsed > 0, bytes > 0 else { return 0 }
        return Double(bytes) / elapsed
    }
}

/// The live speeds from each reading of the interface counters (#808): with
/// Auto, smoothed with the ones before, as always (`RateSmoother`); with a
/// number of seconds, the bytes since the reading before over the time
/// between them. The smoothers keep up either way, so going back to Auto
/// starts from where they are.
public struct LiveRates {
    /// Whether each figure is the average since the reading before. False
    /// with Auto.
    public var averaging: Bool
    private var downSmoother = RateSmoother()
    private var upSmoother = RateSmoother()

    public init(averaging: Bool = false) {
        self.averaging = averaging
    }

    /// The download and upload rates, in bytes per second, for what was
    /// counted over `elapsed` seconds.
    public mutating func update(bytesIn: Int64, bytesOut: Int64,
                                elapsed: TimeInterval) -> (down: Double, up: Double) {
        let down = downSmoother.update(bytes: bytesIn, elapsed: elapsed)
        let up = upSmoother.update(bytes: bytesOut, elapsed: elapsed)
        guard averaging else { return (down, up) }
        return (SpeedRefresh.average(bytes: bytesIn, over: elapsed),
                SpeedRefresh.average(bytes: bytesOut, over: elapsed))
    }

    /// After a wake or a new network: nothing to smooth with.
    public mutating func reset() {
        downSmoother.reset()
        upSmoother.reset()
    }
}

/// **Refresh speeds every**, in Settings › General (#808). Takes effect at
/// once: `MonitorViewModel` and `AppDelegate` follow it.
public final class SpeedRefreshSetting: ObservableObject {
    public static let key = "speedRefreshInterval"
    public static let shared = SpeedRefreshSetting()

    private let defaults: UserDefaults

    @Published public var refresh: SpeedRefresh {
        didSet {
            guard refresh != oldValue else { return }
            // Saved only while it differs from Auto, as the other settings
            // are, so a future default reaches everyone who never chose.
            if let seconds = refresh.seconds {
                defaults.set(seconds, forKey: Self.key)
            } else {
                defaults.removeObject(forKey: Self.key)
            }
        }
    }

    /// The slider's binding: its position, taken to the nearest step.
    public var position: Double {
        get { refresh.position }
        set {
            let next = SpeedRefresh(position: newValue)
            if next != refresh { refresh = next }
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refresh = SpeedRefresh(seconds: defaults.double(forKey: Self.key))
    }
}

extension PowerProfile {
    /// The interface sampler's interval with **Refresh speeds every** (#808):
    /// the chosen seconds while someone can see the screen, the profile's own
    /// otherwise, and with Auto always.
    public func interfaceInterval(unattended: Bool, refresh: SpeedRefresh) -> TimeInterval {
        if !unattended, let seconds = refresh.seconds { return seconds }
        return interfaceInterval(unattended: unattended)
    }
}
