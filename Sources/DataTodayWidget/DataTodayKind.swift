import Foundation

/// The widget as macOS lists it (#108), and what the gallery shows while
/// there's nothing of today's yet.
public enum DataTodayKind {
    /// The widget's kind: what the app names to have it redrawn.
    public static let name = "DataToday"

    /// The name in the widget gallery.
    public static var displayName: String { L("Data Today") }

    public static var description: String {
        L("Today’s data hour by hour, the apps that used the most, and the last seven days.")
    }

    /// Made-up figures for the gallery's preview: a working Monday.
    public static func sample(now: Date, calendar: Calendar = .current) -> DataTodayFigures {
        let day = calendar.startOfDay(for: now)
        let megabytes: [Int64] = [12, 4, 3, 2, 2, 3, 5, 9, 192, 238, 281, 214, 146, 612, 120]
        let mb: Int64 = 1024 * 1024
        let hours = DataTodayContent.hours(of: day, calendar).enumerated().map { index, start in
            DataTodayFigures.Hour(start: start, bytes: index < megabytes.count ? megabytes[index] * mb : nil)
        }
        let total = megabytes.reduce(0, +) * mb
        let week: [Int64] = [2410, 1120, 3860, 1470, 640, 380]
        return DataTodayFigures(
            language: WidgetText.shared.code, taken: now, day: day, down: total * 93 / 100, up: total - total * 93 / 100,
            hours: hours,
            busiest: .init(start: hours[13].start, bytes: 612 * mb, app: "Xcode"),  // untranslated: an app's name
            apps: [.init(key: "sample.xcode", name: "Xcode", bytes: 690 * mb),  // untranslated: app names
                   .init(key: "sample.chrome", name: "Google Chrome", bytes: 380 * mb),  // untranslated: app names
                   .init(key: "sample.slack", name: "Slack", bytes: 210 * mb)],  // untranslated: app names
            week: week.enumerated().map { index, size in
                .init(start: calendar.date(byAdding: .day, value: index - 6, to: day) ?? day, bytes: size * mb)
            } + [.init(start: day, bytes: total)],
            usual: total * 7 / 10, blocked: 312)
    }
}
