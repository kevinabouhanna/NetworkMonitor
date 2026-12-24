import SwiftUI

/// Makes a file of an exact size, which can't be made smaller, and shares it: what
/// goes over mobile data is then known (#1036). -bytes says how big.
@main
struct DriverApp: App {
    private let file = DriverApp.makeFile()

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 24) {
                Text(file.lastPathComponent)
                ShareLink("Share the file", item: file)
            }
        }
    }

    private static func makeFile() -> URL {
        let bytes = min(max(UserDefaults.standard.integer(forKey: "bytes"), 1), 50_000_000)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NetworkMonitor test \(bytes) bytes.bin")
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, bytes) }
        try? data.write(to: url)
        return url
    }
}
