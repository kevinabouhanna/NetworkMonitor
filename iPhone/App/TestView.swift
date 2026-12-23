import SwiftUI

struct TestView: View {
    @ObservedObject var model: TestModel
    @FocusState private var typing: Bool

    var body: some View {
        let readings = model.readings
        let tally = DataTally(readings)
        NavigationStack {
            List {
                if let problem = model.problem { Text(problem).foregroundStyle(.red) }
                Section("Since the test began") {
                    row("Mobile data", amount(tally.mobile))
                    ForEach(tally.bytes.keys.filter(DataTally.isHotspot).sorted(), id: \.self) { name in
                        row("Hotspot (\(name))", amount(tally.bytes[name] ?? 0))
                    }
                    if let first = readings.first { row("Began", first.date.formatted(date: .abbreviated, time: .shortened)) }
                }
                check(readings)
                Section("Readings") {
                    ForEach(DataReading.Source.allCases, id: \.self) { source in
                        row(name(source), "\(readings.filter { $0.source == source }.count)")
                    }
                    row("Longest wait between two", minutes(tally.longestGap))
                    row("Restarts", "\(tally.unreadBeforeRestart.count)")
                    ForEach(Array(tally.unreadBeforeRestart.enumerated()), id: \.offset) { _, wait in
                        row("Not read before a restart", minutes(wait))
                    }
                    if tally.unsureDrops > 0 { row("Drops that may hide 4 GB", "\(tally.unsureDrops)") }
                    if let file = SharedLog.log?.file { ShareLink("Send the readings", item: file) }
                }
                Section("Counters now") {
                    row("Mobile data, the other way", amount(tally.mobile32))
                    ForEach(readings.last?.interfaces ?? [], id: \.name) { counter in
                        row(counter.name, amount((counter.received ?? 0) + (counter.sent ?? 0)))
                    }
                }
            }
            .navigationTitle("Data Test")
            .refreshable { model.read() }
        }
    }

    private func check(_ readings: [DataReading]) -> some View {
        Section {
            HStack {
                TextField("Current Period", text: $model.typed).keyboardType(.decimalPad).focused($typing)
                Text("GB")
                Button("Save") { model.saveTyped(); typing = false }.disabled(model.typedFigure == nil)
            }
            let saved = SettingsComparison.current(readings).compactMap(\.settingsBytes)
            row("Saved", saved.isEmpty ? "None" : saved.map { ($0 / 1e9).formatted() + " GB" }.joined(separator: ", "))
            if let comparison = SettingsComparison(readings) {
                row("Counted in between", amount(UInt64(comparison.counted)))
                row("Difference", percent(comparison.percent1000))
                row("If its GB is 1,024 MB", percent(comparison.percent1024))
                row("Settings' rounding", "± " + comparison.roundingPercent.formatted(.number.precision(.fractionLength(1))) + "%")
            }
            if !saved.isEmpty { Button("Typed wrong? Start the check again") { model.read(startsCheckAgain: true) } }
        } header: {
            Text("Check against Settings")
        } footer: {
            Text("Type what Settings › Mobile Data shows as Current Period, in GB: once at the start, once at the end.")
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        LabeledContent(name) { Text(value).monospacedDigit() }
    }

    private func name(_ source: DataReading.Source) -> String {
        switch source {
        case .app: return "With the app open"
        case .background: return "In the background"
        case .widget: return "By the widget"
        }
    }

    private func amount(_ bytes: UInt64) -> String { DataAmount.text(Int64(clamping: bytes)) }
    private func minutes(_ time: TimeInterval) -> String { Duration.seconds(time).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated)) }
    private func percent(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always())) + "%" }
}
