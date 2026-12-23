import Combine
import Foundation
import ServerDirectory
import UserNotifications

/// Where a connection another device opened came from.
public enum IncomingPlace: Int, Equatable {
    case internet = 0
    /// The Mac's own network, whose bytes are in no figure of the app.
    case ownNetwork = 1
    /// The Mac's own network too, but at an address the internet sees (IPv6),
    /// so its bytes are counted as internet ones, as they always were.
    case ownNetworkCounted = 2

    public var isOwnNetwork: Bool { self != .internet }
    public var isCounted: Bool { self != .ownNetwork }
}

/// What another device moved over connections it opened to one app (#955).
public struct IncomingUsage: Equatable {
    public let appKey: String
    public let appName: String
    public let bundlePath: String?
    public let isSystem: Bool
    public let address: String
    public let port: Int
    public let place: IncomingPlace
    public let bytesIn: Int64
    public let bytesOut: Int64

    public init(appKey: String, appName: String, bundlePath: String? = nil, isSystem: Bool = false,
                address: String, port: Int, place: IncomingPlace,
                bytesIn: Int64, bytesOut: Int64) {
        self.appKey = appKey
        self.appName = appName
        self.bundlePath = bundlePath
        self.isSystem = isSystem
        self.address = address
        self.port = port
        self.place = place
        self.bytesIn = bytesIn
        self.bytesOut = bytesOut
    }
}

/// What was reached, in the words macOS uses in System Settings: a device
/// playing to the Mac reaches AirPlay Receiver, not Control Center, which runs
/// it. Anything else is the app, by its name.
public enum IncomingService {
    public static func name(app: String, isSystem: Bool, port: Int) -> String {
        guard isSystem else { return app }
        switch port {
        case 5000, 7000, 7100: return L("AirPlay Receiver")
        case 22:         return L("Remote Login")
        case 139, 445:   return L("File Sharing")
        case 5900:       return L("Screen Sharing")
        case 3283:       return L("Remote Management")
        case 3689:       return L("Media Sharing")
        case 631:        return L("Printer Sharing")
        default:         break
        }
        switch app {
        case "rapportd", "rapport", "Rapport": return L("Handoff and nearby devices")
        case "sharingd":                       return L("AirDrop")
        case "AssetCache":                     return L("Content Caching")
        default:                               return app
        }
    }
}

/// Which addresses are on the Mac's own network though the internet could see
/// them: IPv6 gives every device at home a public address, all sharing the
/// first half of the Mac's own.
public final class OwnNetwork {
    private let read: () -> [IPAddress]
    private let now: () -> TimeInterval
    private var prefixes = Set<UInt64>()
    private var readAt = -TimeInterval.infinity

    public init(read: @escaping () -> [IPAddress] = MacAddresses.everyPublicIPv6,
                now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.read = read
        self.now = now
    }

    /// The Mac's own addresses are read again at most every half minute, and
    /// only when something came in from a public IPv6 one.
    public func contains(_ address: String) -> Bool {
        guard address.contains(":"), let prefix = IPAddress(address).flatMap(Self.prefix) else { return false }
        if now() - readAt > 30 {
            prefixes = Set(read().compactMap(Self.prefix))
            readAt = now()
        }
        return prefixes.contains(prefix)
    }

    private static func prefix(_ address: IPAddress) -> UInt64? {
        guard case .v6(let value) = address else { return nil }
        return value.high
    }
}

/// A device that reached this Mac for the first time.
public struct IncomingArrival: Identifiable, Equatable {
    public let address: String
    public let place: IncomingPlace
    public let country: String?
    public let appKey: String
    /// AirPlay Receiver, or the app's name.
    public let reached: String

    public var id: String { address + "|" + appKey }

    public init(address: String, place: IncomingPlace, country: String?, appKey: String,
                reached: String) {
        self.address = address
        self.place = place
        self.country = country
        self.appKey = appKey
        self.reached = reached
    }

    /// "192.168.1.20", "A device in France". Never the device's name: asking it
    /// needs macOS's Local Network permission. An IPv6 address, which says
    /// nothing to a person and changes by the day, is only "A device".
    public var who: String {
        if place.isOwnNetwork { return address.contains(":") ? L("A device") : address }
        guard let country else { return L("A device on the internet") }
        return L("A device in %@", ConnectionsReport.countryName(country))
    }
}

/// How the app says something in Notification Center. A protocol, as macOS's
/// own can't be reached from a program that isn't an app, such as the tests.
public protocol IncomingNotifier: AnyObject {
    /// Shows it, asking macOS's permission first the first time ever.
    func post(title: String, body: String)
    /// Whether the person said no to macOS.
    func isRefused(_ answer: @escaping (Bool) -> Void)
    /// Asks macOS's permission now, if it was never asked, then calls back.
    func ask(_ done: @escaping () -> Void)
}

extension IncomingNotifier {
    public func ask(_ done: @escaping () -> Void) { done() }
}

/// Says when a device reaches this Mac for the first time (#955): a line in
/// Connections and the popover until it's read, and a notification. Once for
/// each device and app on the Mac's own network, and once for each app from
/// the internet, where a file-sharing app hears from hundreds of strangers a
/// day. Every time after that is only counted.
///
/// On the main thread.
public final class IncomingWatch: ObservableObject {

    /// Not read yet, oldest first.
    @Published public private(set) var arrivals: [IncomingArrival] = []
    /// Whether a notification comes with the line. On until it's turned off.
    @Published public var notifies: Bool {
        didSet { defaults.set(notifies, forKey: Self.notifiesKey) }
    }
    /// macOS was told not to let the app notify: said in the settings.
    @Published public private(set) var isRefused = false

    public static let notifiesKey = "notifiesAboutNewDevices"

    private let defaults: UserDefaults
    private let history: UsageHistory?
    /// Notification Center, given by the app; nil anywhere else.
    public var notifier: IncomingNotifier?
    private let country: (String, @escaping (String?) -> Void) -> Void
    /// Together: devices that come in within this of each other, such as at
    /// the first launch, are one notification.
    private let gather: TimeInterval
    private var known: Set<String>
    private var waiting: [IncomingArrival] = []
    private var timer: Timer?

    public init(history: UsageHistory?, defaults: UserDefaults = .standard, notifier: IncomingNotifier? = nil,
                gather: TimeInterval = 3,
                country: @escaping (String, @escaping (String?) -> Void) -> Void = IncomingWatch.lookUpCountry) {
        self.history = history
        self.defaults = defaults
        self.notifier = notifier
        self.gather = gather
        self.country = country
        notifies = defaults.object(forKey: Self.notifiesKey) as? Bool ?? true
        known = history?.knownIncoming() ?? []
    }

    /// Only the app says who, so one app hearing from the whole internet is
    /// news once. At home too when the address is one IPv6 gives a device for
    /// a day at a time: the same phone would be new every day.
    ///
    /// With the network it was on: another one's 192.168.1.20 is someone else.
    static func knownKey(who: String, place: IncomingPlace, appKey: String, network: String) -> String {
        guard place.isOwnNetwork else { return "internet|" + appKey }
        let changes = who.contains(":") && !who.lowercased().hasPrefix("fe80:")
        return network + "|" + (changes ? "ipv6" : who) + "|" + appKey
    }

    /// What one sample saw come in, on `network`.
    ///
    /// Not yet while the app doesn't know which network it's on, as in the
    /// first seconds after it opens: the device would be new again once it does.
    public func saw(_ incoming: [SampleSummary.Incoming], on network: String) {
        guard network != NetworkFingerprint.offline.id else { return }
        for item in incoming {
            let key = Self.knownKey(who: item.address, place: item.place, appKey: item.identity.key, network: network)
            guard known.insert(key).inserted else { continue }
            history?.rememberIncoming([key])
            let reached = IncomingService.name(app: item.identity.displayName, isSystem: item.identity.isSystem,
                                               port: item.port)
            func arrived(_ country: String?) {
                announce(IncomingArrival(address: item.address, place: item.place, country: country,
                                         appKey: item.identity.key, reached: reached))
            }
            if item.place.isOwnNetwork {
                arrived(nil)
            } else {
                country(item.address) { arrived($0) }
            }
        }
    }

    private func announce(_ arrival: IncomingArrival) {
        arrivals.append(arrival)
        waiting.append(arrival)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: gather, repeats: false) { [weak self] _ in self?.notify() }
    }

    private func notify() {
        let new = waiting
        waiting = []
        guard notifies, let notifier, !new.isEmpty else { return }
        notifier.post(title: Self.title(new), body: Self.detail(new))
        refreshRefusal()
    }

    /// Read: gone from Connections and the popover together.
    public func dismiss() { arrivals = [] }

    /// History was cleared: what came before it is new again.
    public func forget() {
        known = []
        arrivals = []
    }

    public func refreshRefusal() {
        notifier?.isRefused { [weak self] refused in self?.isRefused = refused }
    }

    /// Shown as they are, for the tests and the pictures.
    public func preview(_ arrivals: [IncomingArrival]) { self.arrivals = arrivals }

    // MARK: Words

    /// "192.168.1.20 reached AirPlay Receiver", or "2 new devices reached your Mac".
    public static func title(_ arrivals: [IncomingArrival]) -> String {
        if arrivals.count == 1, let one = arrivals.first { return L("%@ reached %@", one.who, one.reached) }
        let devices = Set(arrivals.map(\.address)).count
        if devices == 1, let one = arrivals.first {
            return L("%@ reached %@ apps on your Mac", one.who, String(Set(arrivals.map(\.appKey)).count))
        }
        return L("%@ new devices reached your Mac", String(devices))
    }

    public static func detail(_ arrivals: [IncomingArrival]) -> String {
        guard arrivals.count == 1, let one = arrivals.first else {
            return arrivals.map { L("%@ reached %@", $0.who, $0.reached) }.joined(separator: "\n")
        }
        return one.place.isOwnNetwork ? L("The first time, from your own network.")
                                      : L("The first time, from the internet.")
    }

    // MARK: Looking up

    private static let queue = DispatchQueue(label: "com.networkmonitor.incoming", qos: .utility)  // untranslated: queue label
    private static var directory: ServerDirectory??

    public static func lookUpCountry(_ address: String, _ answer: @escaping (String?) -> Void) {
        queue.async {
            if directory == nil {
                directory = .some(ServerDirectory.newest(downloaded: GeoDataUpdater.downloadedDirectory)?.directory)
            }
            let country = directory??.lookup(address).country
            DispatchQueue.main.async { answer(country) }
        }
    }
}

/// Notification Center's. Made only by the app: macOS stops any other program
/// that asks for it.
public final class SystemIncomingNotifier: NSObject, IncomingNotifier, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    /// A click on it: where what it says is shown.
    private let onOpen: () -> Void
    /// A click on a data limit's: Network (#1012).
    private let onOpenLimit: () -> Void
    /// The data limit's warnings, through this one: Notification Center tells
    /// one object of the app about clicks.
    public private(set) lazy var limits: IncomingNotifier = LimitNotifier(system: self)
    private static let limitKind = "dataLimit"

    public init(onOpen: @escaping () -> Void, onOpenLimit: @escaping () -> Void = {}) {
        self.onOpen = onOpen
        self.onOpenLimit = onOpenLimit
        super.init()
        center.delegate = self
    }

    private final class LimitNotifier: IncomingNotifier {
        private unowned let system: SystemIncomingNotifier
        init(system: SystemIncomingNotifier) { self.system = system }
        func post(title: String, body: String) { system.post(title: title, body: body, kind: limitKind) }
        func isRefused(_ answer: @escaping (Bool) -> Void) { system.isRefused(answer) }
        func ask(_ done: @escaping () -> Void) { system.ask(done) }
    }

    public func post(title: String, body: String) { post(title: title, body: body, kind: nil) }

    public func ask(_ done: @escaping () -> Void) {
        center.requestAuthorization(options: [.alert]) { _, _ in DispatchQueue.main.async(execute: done) }
    }

    private func post(title: String, body: String, kind: String?) {
        // Asks the first time ever; afterwards it's the answer given then.
        center.requestAuthorization(options: [.alert]) { [center] allowed, _ in
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if let kind { content.categoryIdentifier = kind }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    public func isRefused(_ answer: @escaping (Bool) -> Void) {
        center.getNotificationSettings { settings in
            DispatchQueue.main.async { answer(settings.authorizationStatus == .denied) }
        }
    }

    /// Shown while the app is in front too: the line may be in another section.
    public func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                       withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                       withCompletionHandler done: @escaping () -> Void) {
        let isLimit = response.notification.request.content.categoryIdentifier == Self.limitKind
        DispatchQueue.main.async { isLimit ? self.onOpenLimit() : self.onOpen() }
        done()
    }
}
