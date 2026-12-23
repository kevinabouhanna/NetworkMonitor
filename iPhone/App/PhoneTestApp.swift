import BackgroundTasks
import SwiftUI
import WidgetKit

@main
struct PhoneTestApp: App {
    nonisolated static let task = "com.kevinabouhanna.NetworkMonitor.PhoneTest.read"
    @StateObject private var model = TestModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup { TestView(model: model) }
            .onChange(of: phase) { _, now in
                if now == .active { model.read() }
                if now == .background {
                    Self.askForNext()
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
            .backgroundTask(.appRefresh(Self.task)) {
                Self.askForNext()
                _ = try? SharedLog.read(.background)
            }
    }

    nonisolated static func askForNext() {
        let request = BGAppRefreshTaskRequest(identifier: task)
        request.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }
}

final class TestModel: ObservableObject {
    @Published var readings: [DataReading] = []
    @Published var typed = ""
    @Published var problem: String?

    func read(settingsBytes: Double? = nil, margin: Double? = nil, startsCheckAgain: Bool? = nil) {
        do {
            readings = try SharedLog.read(.app, settingsBytes: settingsBytes, margin: margin, startsCheckAgain: startsCheckAgain)
            problem = nil
        } catch {
            problem = "The reading couldn't be saved: \(error.localizedDescription)"
        }
    }

    /// "12.3" typed as Settings shows it, in GB. Its last digit says how closely Settings rounds.
    var typedFigure: (bytes: Double, margin: Double)? {
        let plain = typed.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let value = Double(plain), value > 0, value.isFinite else { return nil }
        let decimals = plain.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        return (value * 1e9, pow(10, -Double(decimals)) / 2 * 1e9)
    }

    func saveTyped() {
        guard let figure = typedFigure else { return }
        read(settingsBytes: figure.bytes, margin: figure.margin)
        if problem == nil { typed = "" }
    }
}
