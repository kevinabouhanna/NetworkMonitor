import Foundation

/// What the widget says at a given moment (#108): the figures the app wrote,
/// read against the clock. Apart from the drawing so the tests can read it.
public struct DataTodayContent: Equatable {
    /// How fresh the figures are.
    public enum State: Equatable {
        /// Nothing written yet: NetworkMonitor hasn't run since the widget was
        /// added, or never counted.
        case nothing
        /// Today's figures, taken in the last half hour.
        case current
        /// No new figures for half an hour, whatever the reason (the app quit,
        /// or crashed): they turn grey and say since when.
        case stale
    }

    /// One bar: its height as a share of the tallest the chart allows, nil for
    /// an hour that hasn't come yet or wasn't counted.
    public struct Bar: Equatable, Identifiable {
        public let id: Int
        public let height: Double?
    }

    /// A row with a share bar: an app, or a day.
    public struct Row: Equatable, Identifiable {
        public let id: String
        public let name: String
        public let amount: String
        /// For VoiceOver: "Xcode, 690.0 MB", "Thursday, 3.8 GB".
        public let spoken: String
        public let share: Double
        public let link: URL
        /// The app's icon beside the figures, or nil.
        public let icon: URL?
        public let isToday: Bool
    }

    public let state: State
    public let title: String
    /// "Updated 14:30"; nil once the figures are stale.
    public let updated: String?
    /// The day's total, set large; nil when there's no figure for today.
    public let figure: (number: String, unit: String)?
    /// "↓ 1.7 GB  ↑ 130.0 MB", and what VoiceOver reads for it.
    public let split: String?
    public let spokenSplit: String?
    /// The small size's last line: the busiest hour, or what explains the
    /// numbers (counting began today, yesterday's total after midnight).
    public let foot: String?
    /// "No new figures since 11:02", shown with a pause sign.
    public let staleLine: String?
    /// "0.6 GB more than a usual Monday by now".
    public let comparison: String?
    /// The large size's line over the chart: "13:00 · 612.0 MB, mostly Xcode".
    public let busiestLine: String?
    /// Where the busiest hour sits along the chart, 0 to 1.
    public let busiestPosition: Double?
    public let bars: [Bar]
    /// The chart's hour labels and where each sits, 0 to 1.
    public let axis: [(label: String, position: Double)]
    public let appsTitle: String
    public let apps: [Row]
    public let weekTitle: String
    public let weekTotal: String?
    public let week: [Row]
    /// "Ads and trackers: 312 blocked today", or "Ad blocking is off".
    public let ads: String
    public let adsOn: Bool
    /// The message when there's nothing to show.
    public let empty: String?

    /// How old figures may be before the widget says so.
    public static let staleAfter: TimeInterval = 30 * 60
    /// The tallest bar stands for at least this much, so a quiet morning
    /// doesn't look like a busy one.
    public static let chartFloor: Int64 = 150 * 1024 * 1024
    /// Before this hour a new day is near zero, and the small size gives
    /// yesterday's total instead of its busiest hour.
    public static let earlyHours = 6

    public static func == (a: DataTodayContent, b: DataTodayContent) -> Bool {
        a.state == b.state && a.title == b.title && a.updated == b.updated
            && a.figure?.number == b.figure?.number && a.figure?.unit == b.figure?.unit
            && a.split == b.split && a.foot == b.foot && a.staleLine == b.staleLine && a.comparison == b.comparison
            && a.busiestLine == b.busiestLine && a.bars == b.bars && a.apps == b.apps && a.week == b.week
            && a.ads == b.ads && a.empty == b.empty
    }

    /// - Parameter locale: for times and numbers; the language's, with the
    ///   Mac's region and clock, unless given.
    public init(_ figures: DataTodayFigures?, now: Date, calendar: Calendar = .current, locale: Locale? = nil,
                icons: URL? = DataTodayFigures.folder) {
        WidgetText.shared.use(figures?.language)
        let locale = locale ?? WidgetText.shared.locale
        var calendar = calendar
        calendar.locale = locale
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar,
                                    timeZone: calendar.timeZone)
        let today = calendar.startOfDay(for: now)

        title = L("Data today")
        appsTitle = L("Most used today")
        weekTitle = L("Last 7 days")

        guard let figures else {
            state = .nothing
            updated = nil; figure = nil; split = nil; spokenSplit = nil; foot = nil; staleLine = nil
            comparison = nil; busiestLine = nil; busiestPosition = nil; apps = []; weekTotal = nil; week = []
            bars = Self.emptyBars(today, calendar)
            axis = Self.axis(today, calendar, locale)
            ads = L("Ad blocking is off"); adsOn = false
            empty = L("Today’s figures appear here while NetworkMonitor is running.")
            return
        }
        empty = nil

        let isToday = calendar.isDate(figures.day, inSameDayAs: now)
        let fresh = isToday && now.timeIntervalSince(figures.taken) < Self.staleAfter
        state = fresh ? .current : .stale
        updated = fresh ? L("Updated %@", figures.taken.formatted(time)) : nil
        // From an earlier day: since when, with the weekday, and no figure
        // that would pass for today's.
        let since = isToday ? figures.taken.formatted(time)
            : figures.taken.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .weekday(.abbreviated).hour().minute())
        staleLine = fresh ? nil : L("No new figures since %@", since)

        guard isToday else {
            figure = nil; split = nil; spokenSplit = nil; foot = nil; comparison = nil
            busiestLine = nil; busiestPosition = nil; apps = []; weekTotal = nil; week = []
            bars = Self.emptyBars(today, calendar)
            axis = Self.axis(today, calendar, locale)
            ads = figures.blocked == nil ? L("Ad blocking is off") : ""
            adsOn = figures.blocked != nil
            return
        }

        figure = DataAmount.parts(figures.total)
        let down = DataAmount.text(figures.down), up = DataAmount.text(figures.up)
        split = "↓ \(down)\u{00A0}\u{00A0}↑ \(up)"  // untranslated: arrows and amounts
        spokenSplit = L("%@ downloaded, %@ uploaded", down, up)

        // The chart: today's hours, the tallest at least `chartFloor`.
        let tallest = max(Self.chartFloor, figures.hours.compactMap(\.bytes).max() ?? 0)
        bars = figures.hours.enumerated().map { index, hour in
            Bar(id: index, height: hour.bytes.map { Double($0) / Double(tallest) })
        }
        axis = Self.axis(figures.day, calendar, locale, hours: figures.hours.map(\.start))

        let hourText = { (date: Date) in date.formatted(time) }
        if let busiest = figures.busiest {
            let index = figures.hours.firstIndex { $0.start == busiest.start }
            busiestPosition = index.map { (Double($0) + 0.5) / Double(max(figures.hours.count, 1)) }
            busiestLine = busiest.app.map {
                L("%@ · %@, mostly %@", hourText(busiest.start), DataAmount.text(busiest.bytes), $0)
            } ?? L("%@ · %@", hourText(busiest.start), DataAmount.text(busiest.bytes))
        } else {
            busiestPosition = nil
            busiestLine = nil
        }
        let busiestFoot = figures.busiest.map { busiest in
            busiest.app.map { L("Busiest %@ · %@", hourText(busiest.start), $0) }
                ?? L("Busiest %@", hourText(busiest.start))
        }

        // The small size's foot: what most needs saying.
        let hour = calendar.component(.hour, from: now)
        if let started = figures.countingSince {
            foot = L("Counting since %@", started.formatted(time))
        } else if hour < Self.earlyHours, let yesterday = figures.yesterday {
            foot = L("Yesterday %@", DataAmount.text(yesterday))
        } else {
            foot = busiestFoot
        }

        // Against a usual day of the same name, by this hour: within a fifth
        // either way it's about the same.
        let weekday = figures.day.formatted(Date.FormatStyle(locale: locale, calendar: calendar,
                                                              timeZone: calendar.timeZone).weekday(.wide))
        if let usual = figures.usual, usual > 0 {
            let difference = figures.total - usual
            if abs(Double(difference)) <= Double(usual) * 0.2 {
                comparison = L("About the same as a usual %@", weekday)
            } else if difference > 0 {
                comparison = L("%@ more than a usual %@ by now", DataAmount.text(difference), weekday)
            } else {
                comparison = L("%@ less than a usual %@ by now", DataAmount.text(-difference), weekday)
            }
        } else {
            comparison = nil
        }

        // Each app's bar is its share of the day.
        let total = max(figures.total, 1)
        apps = figures.apps.prefix(3).map { app in
            Row(id: app.key, name: app.name, amount: DataAmount.text(app.bytes),
                spoken: "\(app.name), \(DataAmount.text(app.bytes))",  // untranslated: a name and an amount
                share: min(1, Double(app.bytes) / Double(total)), link: WidgetLink.today(app: app.key).url,
                icon: app.icon.flatMap { name in icons?.appendingPathComponent(name) }, isToday: false)
        }

        // Each day's bar against the week's biggest.
        let biggest = max(figures.week.map(\.bytes).max() ?? 0, 1)
        let short = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated)
        let long = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide)
        week = figures.week.map { day in
            let isToday = calendar.isDate(day.start, inSameDayAs: figures.day)
            let name = isToday ? L("Today") : day.start.formatted(short)
            let spokenName = isToday ? L("Today") : day.start.formatted(long)
            return Row(id: String(Int64(day.start.timeIntervalSince1970)), name: name,
                       amount: DataAmount.text(day.bytes),
                       spoken: "\(spokenName), \(DataAmount.text(day.bytes))",  // untranslated: a day and an amount
                       share: Double(day.bytes) / Double(biggest),
                       link: isToday ? WidgetLink.today(app: nil).url : WidgetLink.day(day.start).url,
                       icon: nil, isToday: isToday)
        }
        weekTotal = figures.week.isEmpty ? nil : DataAmount.text(figures.week.reduce(0) { $0 + $1.bytes })

        if let blocked = figures.blocked {
            ads = L("Ads and trackers: %@ blocked today", blocked.formatted(.number.locale(locale)))
            adsOn = true
        } else {
            ads = L("Ad blocking is off")
            adsOn = false
        }
    }

    /// What VoiceOver reads for the widget as a whole, by size.
    public func spoken(_ size: Size) -> String {
        guard empty == nil else { return [title, empty].compactMap { $0 }.joined(separator: ". ") }
        var parts = [title]
        if let figure {
            parts.append("\(figure.number) \(figure.unit)")  // untranslated: an amount
        }
        if let spokenSplit { parts.append(spokenSplit) }
        switch size {
        case .small: if let foot { parts.append(foot) }
        case .medium: if let line = comparison ?? foot { parts.append(line) }
        case .large:
            if let comparison { parts.append(comparison) }
            if let busiestLine { parts.append(busiestLine) }
        }
        if let updated { parts.append(updated) }
        if let staleLine { parts.append(staleLine) }
        return parts.joined(separator: ". ")
    }

    public enum Size { case small, medium, large }

    private static func emptyBars(_ day: Date, _ calendar: Calendar) -> [Bar] {
        hours(of: day, calendar).indices.map { Bar(id: $0, height: nil) }
    }

    /// The day's hours, by the calendar: 23 or 25 on a day the clocks change.
    static func hours(of day: Date, _ calendar: Calendar) -> [Date] {
        var hours: [Date] = []
        var hour = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: hour) ?? hour.addingTimeInterval(86_400)
        while hour < end {
            hours.append(hour)
            guard let next = calendar.date(byAdding: .hour, value: 1, to: hour), next > hour else { break }
            hour = next
        }
        return hours
    }

    /// Labels at midnight, 06, 12 and 18, placed at their hour's start.
    private static func axis(_ day: Date, _ calendar: Calendar, _ locale: Locale,
                             hours: [Date]? = nil) -> [(label: String, position: Double)] {
        let hours = hours ?? Self.hours(of: day, calendar)
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour()
        return hours.enumerated().compactMap { index, hour in
            guard calendar.component(.hour, from: hour) % 6 == 0,
                  calendar.component(.minute, from: hour) == 0 else { return nil }
            return (hour.formatted(style), Double(index) / Double(max(hours.count, 1)))
        }
    }
}
