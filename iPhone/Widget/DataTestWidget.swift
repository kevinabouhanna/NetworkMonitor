import SwiftUI
import WidgetKit

struct DataEntry: TimelineEntry {
    let date: Date
    let mobile: UInt64?
}

/// Each refresh takes a reading: how often iOS lets that happen is part of the test (#1022).
struct DataProvider: TimelineProvider {
    func placeholder(in context: Context) -> DataEntry { DataEntry(date: Date(), mobile: nil) }

    func getSnapshot(in context: Context, completion: @escaping (DataEntry) -> Void) {
        let readings = SharedLog.log?.readings() ?? []
        completion(DataEntry(date: readings.last?.date ?? Date(), mobile: DataTally(readings).mobile))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DataEntry>) -> Void) {
        let readings = try? SharedLog.read(.widget)
        let entry = DataEntry(date: Date(), mobile: readings.map { DataTally($0).mobile })
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

struct DataTestView: View {
    let entry: DataEntry

    var body: some View {
        VStack(alignment: .leading) {
            Text("Mobile data").font(.caption)
            Text(entry.mobile.map { DataAmount.text(Int64(clamping: $0)) } ?? "No reading")
                .font(.title3.bold()).minimumScaleFactor(0.6).lineLimit(1)
            Text("at \(entry.date, style: .time)").font(.caption).foregroundStyle(.secondary)
        }
        .containerBackground(.background, for: .widget)
    }
}

@main
struct DataTestWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DataTest", provider: DataProvider()) { DataTestView(entry: $0) }
            .configurationDisplayName("Data Test")
            .description("Counts mobile data while the app is closed.")
            .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}
