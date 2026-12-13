import AppKit
import DataTodayWidget
import Foundation
import WidgetKit

/// Keeps the Data Today widget current (#108): reads today from Usage History,
/// writes the figures where the widget reads them, and asks macOS to redraw it.
///
/// **Only while a widget is out.** Nothing is read or written until one is on
/// the desktop or in Notification Center. The app asks macOS which widgets are
/// placed every minute until there's one, then every half hour.
///
/// **A quarter of an hour at a time.** macOS rations a widget's redraws, 40 to
/// 70 a day for one people look at often (Apple's "Keeping a widget up to
/// date"), so the figures are written at each quarter hour, and at midnight.
/// The widget says when they were taken, and after half an hour without new
/// ones it says so.
public final class DataTodayFeed {
    /// How often the figures are taken while a widget is out.
    public static let interval: TimeInterval = 15 * 60

    private let history: () -> UsageHistory?
    private let blocked: () -> Int64?
    private let icon: (UsageRow) -> NSImage
    private let language: () -> String
    private let folder: URL
    private let calendar: Calendar
    private let placed: (@escaping (Bool) -> Void) -> Void
    private let reload: () -> Void

    private var widgetsOut: Bool?
    private var lastAsked: Date = .distantPast
    private var asking = false
    private var lastWritten: Date?
    private var reading = false
    /// Totals that don't change during the day: the six days before today.
    private var pastDays: (day: Date, totals: [Int64])?

    /// - Parameters:
    ///   - blocked: what ad blocking stopped today, or nil while it's off.
    ///   - placed: whether any Data Today widget is out; WidgetCenter's answer.
    ///   - reload: asks macOS to redraw the widget.
    public init(history: @escaping () -> UsageHistory?,
                blocked: @escaping () -> Int64?,
                icon: @escaping (UsageRow) -> NSImage,
                language: @escaping () -> String = { Localization.shared.code },
                folder: URL = DataTodayFigures.folder,
                calendar: Calendar = .current,
                placed: ((@escaping (Bool) -> Void) -> Void)? = nil,
                reload: (() -> Void)? = nil) {
        self.history = history
        self.blocked = blocked
        self.icon = icon
        self.language = language
        self.folder = folder
        self.calendar = calendar
        self.placed = placed ?? Self.askWidgetCenter
        self.reload = reload ?? { WidgetCenter.shared.reloadTimelines(ofKind: DataTodayKind.name) }
    }

    /// Called with every save of the usage file, about every 15 s.
    public func tick(now: Date = Date()) {
        askIfDue(now)
        guard widgetsOut == true, !reading, isDue(now) else { return }
        update(now: now)
    }

    /// Takes the figures now, whatever the time: after a widget is first
    /// placed, so it doesn't wait a quarter of an hour for its first figures.
    public func update(now: Date = Date()) {
        guard let history = history(), history.isOpen, !reading else { return }
        reading = true
        let calendar = calendar
        let language = language()
        let blocked = blocked()
        let past = pastDays.flatMap { calendar.isDate($0.day, inSameDayAs: now) ? $0.totals : nil }
        history.read({ reader in
            Self.figures(reader: reader, now: now, calendar: calendar, language: language,
                         blocked: blocked, pastDays: past)
        }, completion: { [weak self] result in
            guard let self else { return }
            self.reading = false
            self.pastDays = (calendar.startOfDay(for: now), result.pastDays)
            self.write(result.figures, rows: result.rows, now: now)
        })
    }

    // MARK: When

    private func isDue(_ now: Date) -> Bool {
        guard let last = lastWritten else { return true }
        if !calendar.isDate(last, inSameDayAs: now) { return true }
        // At each quarter hour: the figures read the same whenever they're seen.
        let quarter = { (date: Date) in Int(date.timeIntervalSince1970 / Self.interval) }
        return quarter(now) != quarter(last)
    }

    private func askIfDue(_ now: Date) {
        let wait: TimeInterval = widgetsOut == true ? 30 * 60 : 60
        guard !asking, now.timeIntervalSince(lastAsked) >= wait else { return }
        asking = true
        lastAsked = now
        placed { [weak self] out in
            DispatchQueue.main.async {
                guard let self else { return }
                self.asking = false
                let first = out && self.widgetsOut != true
                self.widgetsOut = out
                if first { self.update(now: now) }
            }
        }
    }

    private static func askWidgetCenter(_ answer: @escaping (Bool) -> Void) {
        WidgetCenter.shared.getCurrentConfigurations { result in
            answer((try? result.get())?.contains { $0.kind == DataTodayKind.name } ?? false)
        }
    }

    // MARK: Writing

    private func write(_ figures: DataTodayFigures, rows: [String: UsageRow], now: Date) {
        lastWritten = now
        var figures = figures
        figures.apps = figures.apps.map { app in
            var app = app
            app.icon = rows[app.key].flatMap { writeIcon(for: $0) }
            return app
        }
        // Even unchanged figures are written: the time they were taken moves
        // on, so the widget doesn't call them stale.
        guard (try? figures.write(to: folder)) != nil else { return }
        removeOldIcons(keeping: Set(figures.apps.compactMap(\.icon)))
        reload()
    }

    /// The app's icon at the widget's size, named after its key so it's drawn
    /// once.
    private func writeIcon(for row: UsageRow) -> String? {
        let name = "icon-\(Self.stableHash(row.id)).png"
        let url = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return name }
        let side = 64
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        icon(row).draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]),
              (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return name
    }

    private func removeOldIcons(keeping: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where file.hasPrefix("icon-") && !keeping.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    /// The same for the same key from one launch to the next, unlike
    /// `hashValue`: FNV-1a.
    static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }

    // MARK: The figures

    struct Result {
        let figures: DataTodayFigures
        /// Today's biggest apps by key, for their icons.
        let rows: [String: UsageRow]
        /// The six days before today, oldest first.
        let pastDays: [Int64]
    }

    /// Today's figures from Usage History, on its queue.
    static func figures(reader: HistoryReader, now: Date, calendar: Calendar, language: String,
                        blocked: Int64?, pastDays known: [Int64]?) -> Result {
        let today = HistoryPeriod(scale: .day, containing: now, calendar: calendar)
        let report = reader.report(for: today)
        let started = report.recordingSince
        // Counting began today: hours before it aren't zero, they weren't seen.
        let firstVisit = report.sessions.map(\.session.start).min()
        let countingSince = started.flatMap { today.contains($0) ? max($0, firstVisit ?? $0) : nil }

        let hours = report.bins.map { bin -> DataTodayFigures.Hour in
            let counted = bin.interval.start <= now && (started.map { bin.interval.end > $0 } ?? false)
            return .init(start: bin.interval.start, bytes: counted ? bin.total : nil)
        }

        // The busiest hour, and the app behind most of it, as the popover
        // groups apps.
        var busiest: DataTodayFigures.Busiest?
        if let bin = report.bins.max(by: { $0.total < $1.total }), bin.total > 0 {
            let hour = reader.report(for: HistoryPeriod(scale: .day, interval: bin.interval))
            let top = (hour.apps + hour.systemRows).max { $0.total < $1.total }
            busiest = .init(start: bin.interval.start, bytes: bin.total, app: top?.displayName)
        }

        let rows = (report.apps + report.systemRows).filter { $0.total > 0 }.sorted { $0.total > $1.total }.prefix(3)
        let apps = rows.map { DataTodayFigures.App(key: $0.id, name: $0.displayName, bytes: $0.total) }

        // The last seven days: the six before today don't change until midnight.
        let day = today.start
        let pastStarts = (1...6).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: day) }
        let past = known ?? pastStarts.map { start in
            reader.total(DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start) ?? start))
        }
        let week = zip(pastStarts, past).map { DataTodayFigures.Day(start: $0, bytes: $1) }
            + [.init(start: day, bytes: report.total)]

        return Result(
            figures: DataTodayFigures(
                language: language, taken: now, day: day, down: report.bytesIn, up: report.bytesOut, hours: hours,
                countingSince: countingSince, busiest: busiest, apps: apps, week: week,
                usual: usual(reader: reader, now: now, calendar: calendar, since: started),
                yesterday: past.last, blocked: blocked),
            rows: Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            pastDays: past)
    }

    /// What the same weekday used by this time, on average over the last four
    /// (#108): its whole hours before this one, and the part of this hour that
    /// has passed. Nil until there are four weeks of history.
    static func usual(reader: HistoryReader, now: Date, calendar: Calendar, since started: Date?) -> Int64? {
        let today = calendar.startOfDay(for: now)
        // Counting began on the day four weeks ago, or before.
        guard let started, let fourWeeks = calendar.date(byAdding: .day, value: -27, to: today),
              started < fourWeeks,
              let hour = calendar.dateInterval(of: .hour, for: now) else { return nil }
        let hours = calendar.dateComponents([.hour], from: today, to: hour.start).hour ?? 0
        let passed = now.timeIntervalSince(hour.start) / hour.duration
        var sum: Double = 0
        for week in 1...4 {
            guard let day = calendar.date(byAdding: .day, value: -7 * week, to: today),
                  let thisHour = calendar.date(byAdding: .hour, value: hours, to: day),
                  let next = calendar.date(byAdding: .hour, value: 1, to: thisHour) else { return nil }
            sum += Double(reader.total(DateInterval(start: day, end: thisHour)))
            sum += Double(reader.total(DateInterval(start: thisHour, end: next))) * passed
        }
        return Int64((sum / 4).rounded())
    }
}
