import DataTodayWidget
import SwiftUI
import WidgetKit

/// NetworkMonitor's widgets (#108). The extension only reads: the app writes
/// the figures and asks macOS to redraw when they change.
@main
struct NetworkMonitorWidgets: WidgetBundle {
    var body: some Widget {
        DataToday()
    }
}

/// Today's data hour by hour, the apps that used the most, and the last seven
/// days.
struct DataToday: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DataTodayKind.name, provider: Figures()) { entry in
            Entry.View(entry: entry)
        }
        .configurationDisplayName(DataTodayKind.displayName)
        .description(DataTodayKind.description)
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let figures: DataTodayFigures?

    struct View: SwiftUI.View {
        let entry: Entry
        @Environment(\.widgetFamily) private var family

        var body: some SwiftUI.View {
            let size: DataTodayContent.Size = switch family {
            case .systemLarge, .systemExtraLarge: .large
            case .systemMedium: .medium
            default: .small
            }
            let view = DataTodayView(DataTodayContent(entry.figures, now: entry.date), size: size)
            if #available(macOS 14, *) {
                view.containerBackground(.background, for: .widget)
            } else {
                view.padding()
            }
        }
    }
}

/// Reads what the app wrote. The timeline holds the figures as they are and
/// the moment they turn stale, so "No new figures" shows on time even if the
/// app stops writing; macOS asks again a quarter of an hour on, as its budget
/// allows, and sooner when the app writes.
struct Figures: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), figures: DataTodayKind.sample(now: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let now = Date()
        // The gallery shows a sample until there are figures of today's.
        let figures = DataTodayFigures.read()
        let today = figures.flatMap { Calendar.current.isDate($0.day, inSameDayAs: now) ? $0 : nil }
        completion(Entry(date: now, figures: context.isPreview ? today ?? DataTodayKind.sample(now: now) : figures))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date()
        let figures = DataTodayFigures.read()
        var entries = [Entry(date: now, figures: figures)]
        if let figures {
            let stale = figures.taken.addingTimeInterval(DataTodayContent.staleAfter)
            if stale > now { entries.append(Entry(date: stale, figures: figures)) }
        }
        // Midnight: a new day starts empty, whether or not the app has written.
        if let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0),
                                                    matchingPolicy: .nextTime) {
            entries.append(Entry(date: midnight, figures: figures))
        }
        entries.sort { $0.date < $1.date }
        // New figures come from the app, which asks for a new timeline each
        // time it writes them: the widget asks again only after midnight's.
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}
