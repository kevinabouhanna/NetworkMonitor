import Combine
import Foundation

/// A limit on what this Mac uses on one network (#1012): an amount, and the
/// day of the month it starts again.
public struct DataLimit: Codable, Equatable {
    /// Kept with its amount and day while off, so switching it back on
    /// doesn't ask again.
    public var isOn: Bool
    /// In the app's own gigabytes (1,024 MB), as every amount it shows.
    public var gigabytes: Double
    /// 1 to 31. In a shorter month, its last day.
    public var startDay: Int
    /// The period the last warning was about, and its percentage, so each
    /// comes once a period, relaunches included.
    public var warnedPeriod: Date?
    public var warnedPercent: Int?

    public static let bytesPerGigabyte: Double = 1_073_741_824
    public static let gigabyteRange: ClosedRange<Double> = 0.1...10_000
    /// When it warns: Kevin's choice of 23 Dec 2026.
    public static let warnings = [80, 100]

    public init(isOn: Bool = true, gigabytes: Double = 10, startDay: Int = 1) {
        self.isOn = isOn
        self.gigabytes = gigabytes
        self.startDay = startDay
    }

    public var bytes: Int64 { Int64(gigabytes * Self.bytesPerGigabyte) }

    /// An amount as people type it, whatever the keyboard's digits (#1018): a
    /// point or a comma before the decimals, or between thousands where the
    /// Mac's region writes them so ("1,000"). nil when it isn't one.
    public static func gigabytes(from text: String, locale: Locale = .current) -> Double? {
        let points: Set<Character> = [".", "．", "。", "٫"], commas: Set<Character> = [",", "，", "、", "٬"]
        var plain = ""
        for character in text where !character.isWhitespace {
            if let digit = character.wholeNumberValue, (0...9).contains(digit) { plain += String(digit) }
            else if points.contains(character) { plain += "." }
            else if commas.contains(character) { plain += "," }
            else { return nil }
        }
        let parts = plain.split(omittingEmptySubsequences: false) { $0 == "." || $0 == "," }.map(String.init)
        let marks = plain.filter { $0 == "." || $0 == "," }
        guard plain.contains(where: \.isNumber) else { return nil }
        guard let last = marks.last else { return Double(plain) }
        /// "1", "000": thousands, as they're written.
        func areThousands(_ parts: [String]) -> Bool {
            (1...3).contains(parts[0].count) && !parts[0].hasPrefix("0") && parts.dropFirst().allSatisfy { $0.count == 3 }
        }
        if Set(marks).count == 1, marks.count > 1 || String(last) == locale.groupingSeparator, areThousands(parts) {
            return Double(parts.joined())
        }
        let whole = Array(parts.dropLast())
        guard marks.count == 1 || (areThousands(whole) && Set(marks.dropLast()).count == 1 && marks.first != last) else { return nil }
        return Double("0\(whole.joined()).\(parts[parts.count - 1])0")
    }

    /// "10 GB", without the decimal a whole number doesn't need.
    public var amount: String { String(format: "%g GB", gigabytes) }

    /// The month-long period `now` is in: from the start day's midnight to
    /// the next one's.
    public func period(containing now: Date, calendar: Calendar = .current) -> DateInterval {
        let month = calendar.dateInterval(of: .month, for: now)?.start ?? calendar.startOfDay(for: now)
        func start(monthsAway offset: Int) -> Date {
            guard let first = calendar.date(byAdding: .month, value: offset, to: month),
                  let days = calendar.range(of: .day, in: .month, for: first)?.count,
                  let day = calendar.date(byAdding: .day, value: min(max(startDay, 1), days) - 1, to: first)
            else { return month }
            return calendar.startOfDay(for: day)
        }
        let this = start(monthsAway: 0)
        return now >= this ? DateInterval(start: this, end: start(monthsAway: 1))
                           : DateInterval(start: start(monthsAway: -1), end: this)
    }
}

/// What's used of a limit, and what's left.
public struct DataLimitUsage: Equatable {
    public let limit: DataLimit
    public let used: Int64
    public let period: DateInterval

    public init(limit: DataLimit, used: Int64, period: DateInterval) {
        self.limit = limit
        self.used = used
        self.period = period
    }

    public var fraction: Double { limit.bytes > 0 ? Double(used) / Double(limit.bytes) : 0 }
    public var isReached: Bool { used >= limit.bytes }

    /// "4.3 GB left", "Limit reached", or "1.2 GB over".
    public var left: String { left(reached: L("Limit reached"), ByteFormat.bytes) }

    /// The same for the popover's button, which is narrow: "498 MB left", with
    /// a decimal only below 10 (#1018).
    public var shortLeft: String {
        left(reached: L("At limit")) { ByteFormat.bytes($0).replacingOccurrences(of: #"^(\d{2,})[.,]\d+"#, with: "$1", options: .regularExpression) }
    }

    private func left(reached: String, _ text: (Int64) -> String) -> String {
        let left = limit.bytes - used
        if left > 0 { return L("%@ left", text(left)) }
        // Just past it isn't worth a figure such as "3 KB over".
        if Double(-left) < Double(limit.bytes) / 100 { return reached }
        return L("%@ over", text(-left))
    }

    /// The highest warning it has passed, or nil.
    public var warning: Int? { DataLimit.warnings.last { fraction * 100 >= Double($0) } }
}

/// The limit of the network in use: what's used, read from Usage History so
/// both say the same, and a warning as it nears (#1012).
///
/// Reads only while the network in use has a limit, off the main thread.
/// On the main thread.
public final class DataLimitWatch: ObservableObject {
    /// How often what's used is read again.
    public static let interval: TimeInterval = 30

    /// The limit of the network in use, on or off; nil when none was ever set.
    @Published public private(set) var limit: DataLimit?
    /// Nil with no limit, offline, or before the first reading.
    @Published public private(set) var usage: DataLimitUsage?
    /// macOS was told not to let the app notify: said under the limit.
    @Published public private(set) var isRefused = false

    /// Notification Center, given by the app; nil anywhere else.
    public var notifier: IncomingNotifier?

    /// Whether it may watch (#1045): only while Network is on, and Usage
    /// History, which it counts with. The limit is kept either way.
    public var isAllowed = true {
        didSet { if isAllowed != oldValue { networkDidChange() } }
    }

    private let store: UsageStore
    private let calendar: Calendar
    private var timer: Timer?
    private var generation = 0
    /// Set as the limit is changed: what's already passed then is on the
    /// screen, so it isn't a notification too.
    private var isQuiet = false
    private var isPreview = false

    public init(store: UsageStore, calendar: Calendar = .current) {
        self.store = store
        self.calendar = calendar
    }

    private var networkID: String { store.currentNetwork.id }
    private var isOffline: Bool { networkID == NetworkFingerprint.offline.id }
    public var isOn: Bool { limit?.isOn == true }

    /// Another network, or the first one.
    public func networkDidChange() {
        generation += 1
        isQuiet = false
        let next = isOffline || !isAllowed ? nil : store.dataLimit(for: networkID)
        if next != limit { limit = next }
        if usage != nil { usage = nil }
        // It was for the network just left.
        if typed != nil { typed = nil }
        schedule()
        refresh()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Changing it

    public func setOn(_ on: Bool) {
        change { $0.isOn = on }
        // Now, not at 80%, when the one asked may be away.
        if on { notifier?.ask { [weak self] in self?.refreshRefusal() } }
    }

    public func setGigabytes(_ value: Double, isShown: Bool = true) {
        guard value.isFinite else { return }
        change(isShown: isShown) { $0.gigabytes = min(max(value, DataLimit.gigabyteRange.lowerBound), DataLimit.gigabyteRange.upperBound) }
    }

    /// What's being typed in the limit's field, until Return or leaving it
    /// (#1018): with each key applied and the field rewritten, "0.5" became
    /// the smallest limit at its first. nil shows the limit.
    @Published public var typed: String? {
        didSet {
            pause?.invalidate()
            pause = nil
            guard typed != nil else { return }
            // Applied once typing pauses, with the field left alone: a click on
            // a switch, or ⌘Q, doesn't take the keyboard from it.
            pause = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
                guard let self, let value = self.typed.flatMap({ DataLimit.gigabytes(from: $0) }) else { return }
                self.setGigabytes(value)
            }
        }
    }
    private var pause: Timer?

    public var typedOrLimit: String {
        typed ?? (limit?.gigabytes ?? DataLimit().gigabytes)
            .formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    /// Not an amount: the limit stays, and the field shows it again.
    ///
    /// - Parameter isShown: false as the page goes: a limit passed already is
    ///   a notification then, with nothing on screen to say it.
    public func applyTyped(isShown: Bool = true) {
        guard let text = typed else { return }
        typed = nil
        if let value = DataLimit.gigabytes(from: text) { setGigabytes(value, isShown: isShown) }
    }

    public func setStartDay(_ day: Int) { change { $0.startDay = min(max(day, 1), 31) } }

    private func change(isShown: Bool = true, _ edit: (inout DataLimit) -> Void) {
        guard !isOffline, isAllowed else { return }
        var next = limit ?? DataLimit(isOn: false)
        let before = next
        edit(&next)
        guard next != before else { return }
        next.warnedPeriod = nil
        next.warnedPercent = nil
        isQuiet = isShown
        keep(next)
        usage = nil
        schedule()
        refresh()
    }

    private func keep(_ next: DataLimit) {
        limit = next
        store.setDataLimit(next, for: networkID)
    }

    // MARK: Reading

    private func schedule() {
        guard isOn else { return stop() }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func refresh(now: Date = Date()) {
        guard !isPreview, let limit, limit.isOn, let history = store.history, history.isOpen else { return }
        generation += 1
        let request = generation, id = networkID
        let period = limit.period(containing: now, calendar: calendar)
        history.read({ $0.total(period, networkID: id) }, completion: { [weak self] used in
            guard let self, request == self.generation else { return }
            self.apply(used, period: period)
        })
    }

    /// The same, at once. For tests and the design pictures.
    public func refreshNow(now: Date = Date()) {
        guard let limit, limit.isOn, let history = store.history, history.isOpen else { return }
        generation += 1
        let id = networkID
        let period = limit.period(containing: now, calendar: calendar)
        apply(history.readNow { $0.total(period, networkID: id) }, period: period)
    }

    /// Shown as it is, for the accessibility and keyboard tests and the
    /// design pictures; nil shows the real one again.
    public func preview(_ usage: DataLimitUsage?) {
        isPreview = usage != nil
        generation += 1
        self.usage = usage
        limit = usage?.limit
        if usage == nil { networkDidChange() }
    }

    private func apply(_ used: Int64, period: DateInterval) {
        guard var limit else { return }
        let next = DataLimitUsage(limit: limit, used: used, period: period)
        let quiet = isQuiet
        isQuiet = false
        if let percent = next.warning {
            let last = limit.warnedPeriod == period.start ? limit.warnedPercent ?? 0 : 0
            if percent > last {
                limit.warnedPeriod = period.start
                limit.warnedPercent = percent
                keep(limit)
                if !quiet { warn(next, percent: percent) }
            }
        }
        if next.used != usage?.used || next.period != usage?.period || next.limit != usage?.limit { usage = next }
    }

    // MARK: Warning

    private func warn(_ usage: DataLimitUsage, percent: Int) {
        let network = store.customLabel(for: networkID) ?? store.currentNetwork.wifiName ?? store.currentLabel
        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.locale = Localization.shared.locale
        day.setLocalizedDateFormatFromTemplate("MMMMd")
        let again = day.string(from: usage.period.end)
        if usage.isReached {
            notifier?.post(title: L("Data limit reached"),
                           body: L("This Mac used %@ on %@. The limit starts again on %@.",
                                   usage.limit.amount, network, again))
        } else {
            notifier?.post(title: L("%@ of your data limit used", "\(percent)%"),
                           body: L("%@ on %@. The limit starts again on %@.", usage.left, network, again))
        }
    }

    /// Asks macOS whether it lets the app notify, for the line that says no.
    public func refreshRefusal() {
        notifier?.isRefused { [weak self] refused in
            if self?.isRefused != refused { self?.isRefused = refused }
        }
    }
}
