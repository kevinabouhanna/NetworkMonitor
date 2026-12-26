import CryptoKit
import Foundation

/// The AdGuard Home that is installed (#1064): one release, chosen and tried
/// with each version of NetworkMonitor, from its makers' own page on GitHub.
///
/// The checksums are the ones published with it (its checksums.txt), written
/// here rather than downloaded beside it: whoever could change one there could
/// change the other. The helper checks them again before it installs anything.
public enum HomeRelease {
    public static let version = "1.0.3"

    /// Whether a server's version is before this one. A PC's can be after it: its
    /// command always installs the newest (#1065).
    public static func isNewer(than version: String) -> Bool {
        String(version.drop { $0 == "v" }).compare(Self.version, options: .numeric) == .orderedAscending
    }

    static let checksums = [
        "arm64": "50f5f09d8779ec8330ccd5a2070e398ef848fe35fe25b975d4873d1e977ccbe7",
        "amd64": "48d33be494af730cd79f774ab45c8e77a77c10f91bc7a81cc5fad186253e890a",
    ]

    /// More than any release is: nothing bigger is read.
    public static let mostBytes = 64 * 1024 * 1024

    public static func url(isAppleSilicon: Bool) -> URL {
        URL(string: "https://github.com/AdguardTeam/AdGuardHome/releases/download/v\(version)/AdGuardHome_darwin_\(isAppleSilicon ? "arm64" : "amd64").zip")!
    }

    /// The Mac's own chip, also for an app running under Rosetta.
    public static var isAppleSilicon: Bool {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    /// Whether it's this Mac's download, byte for byte as published.
    public static func isPublished(_ archive: Data, isAppleSilicon: Bool = isAppleSilicon) -> Bool {
        guard archive.count <= mostBytes else { return false }
        let sum = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        return sum == checksums[isAppleSilicon ? "arm64" : "amd64"]
    }
}
