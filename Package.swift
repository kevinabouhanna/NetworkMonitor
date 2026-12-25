// swift-tools-version:5.9
//
// Tools version 5.9 is deliberate: it defaults to the Swift 5 language mode, so
// the package builds without Swift 6's strict-concurrency annotations while
// still compiling under a Swift 6 toolchain.
import PackageDescription

let package = Package(
    name: "NetworkMonitor",
    platforms: [.macOS(.v13)],
    dependencies: [
        // Updating itself (#132). An exact release, a few weeks old when
        // chosen: what ships in the app is a decision, not whatever is newest.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.0"),
        // Enhanced ad blocking's certificates (#682): Apple's X.509, so none is
        // built by hand. Apache 2.0.
        .package(url: "https://github.com/apple/swift-certificates", exact: "1.21.1"),
        // …and what it's built on, pinned too, as Package.resolved isn't kept.
        .package(url: "https://github.com/apple/swift-crypto", exact: "5.0.3"),
        .package(url: "https://github.com/apple/swift-asn1", exact: "1.7.3"),
    ],
    targets: [
        .target(name: "PacketUsage", path: "Sources/PacketUsage"),
        // The iPhone's mobile data count (#1023), built into the app in iPhone/ by Xcode.
        // Pure Foundation, and here so the test suite covers it; nothing in the Mac app uses it.
        .target(name: "MobileData", path: "Sources/MobileData"),
        // Everything testable lives in NetworkMonitorCore. The executable is a
        // thin shell so `swift test` never has to link an NSApplication main().
        .target(
            name: "NetworkMonitorCore",
            dependencies: ["LowDataMode", "ServerDirectory", "FilterProtocol", "FirewallPolicy", "PacketUsage",
                           "BrowserBridge", "DataTodayWidget", "HomeServer", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/NetworkMonitorCore"
        ),
        .executableTarget(
            name: "NetworkMonitor",
            dependencies: ["NetworkMonitorCore", "DataTodayWidget"],
            path: "Sources/NetworkMonitor",
            // Sparkle.framework sits in Contents/Frameworks (bundle.sh).
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        // The privileged half of hotspot metering: the only part that runs as
        // root, and deliberately the smallest thing in the package. It links
        // nothing from NetworkMonitorCore — a root binary should not carry a
        // menu bar app's dependencies — and its whole vocabulary is seven verbs.
        // Pure Foundation, no dependencies, so both the root helper and the
        // test suite can use it. /etc/hosts is machine-wide infrastructure and
        // the code that edits it needs tests more than it needs to be inline.
        .target(
            name: "HostsFile",
            path: "Sources/HostsFile"
        ),
        // Reading interface flags and the helper's one-line report. Shared by
        // the root helper, which sets the flags, and the app, which checks them,
        // so the two cannot disagree about what either one means. Pure
        // Foundation for the same reason as HostsFile.
        .target(
            name: "LowDataMode",
            path: "Sources/LowDataMode"
        ),
        // What the browser extension (#257) and the app say to each other (#298), through the
        // native messaging host Chrome starts: the messages, Chrome's framing, where the app
        // listens, and each browser's folder for the host's manifest. Pure Foundation, for the
        // host, the app and the tests.
        .target(
            name: "BrowserBridge",
            path: "Sources/BrowserBridge"
        ),
        // The native messaging host (#298), in the bundle's Contents/Helpers: Chrome starts it
        // for the extension, and it passes messages between the two and the app. Small, and
        // nothing of the app's: Chrome starts one per browser, for as long as it runs.
        .executableTarget(
            name: "NetworkMonitorBrowserHost",
            dependencies: ["BrowserBridge"],
            path: "Sources/NetworkMonitorBrowserHost"
        ),
        .executableTarget(
            name: "NetworkMonitorHelper",
            dependencies: ["HostsFile", "LowDataMode", "PacketUsage", "HomeServer"],
            path: "Sources/NetworkMonitorHelper"
        ),
        // Where a server is and whose network it belongs to, from DB-IP's data
        // shipped in Resources/Geo. Pure Foundation: the app and the content
        // filter both need it, and the filter none of the app's frameworks.
        .target(
            name: "ServerDirectory",
            path: "Sources/ServerDirectory"
        ),
        // What the app and its content filter agree on (#128). Pure
        // Foundation, so the system extension links none of the app.
        .target(
            name: "FilterProtocol",
            path: "Sources/FilterProtocol"
        ),
        // The blocker that answers for the whole home (#1062): its address, what
        // it's asked, its log added up into each device's day, and putting it on
        // this Mac, which the root helper does (#1064). Foundation and the
        // system's crypto.
        .target(
            name: "HomeServer",
            path: "Sources/HomeServer"
        ),
        // What may connect (#114): the rules, the mode, and the decision, for
        // the app that keeps them and the filter that applies them. Pure
        // Foundation for the same reason as FilterProtocol.
        .target(
            name: "FirewallPolicy",
            dependencies: ["HostsFile", "ServerDirectory"],
            path: "Sources/FirewallPolicy"
        ),
        // Enhanced ad blocking's certificates (#682): the one made on this Mac,
        // and one per site made from it. Security, CryptoKit and Network, no
        // AppKit, for the filter, the app and the tests.
        .target(
            name: "SiteCertificates",
            dependencies: [.product(name: "X509", package: "swift-certificates")],
            path: "Sources/SiteCertificates"
        ),
        // Enhanced ad blocking's page rewriter (#683): HTTP/1.1 exchanges read,
        // a page given its site's hiding and scriptlets, anything unexpected
        // passed through untouched. No system parts beyond Foundation,
        // Compression and Security, so it's tested on recorded exchanges.
        .target(
            name: "PageRewriter",
            dependencies: ["FirewallPolicy"],
            path: "Sources/PageRewriter"
        ),
        // Enhanced ad blocking's secure bridge (#701): TLS to the browser with
        // a site's certificate made on this Mac, TLS to the real site checked
        // as a browser would, each reply through the page rewriter. Network
        // and Security, no system extension, so it's tested on this Mac.
        .target(
            name: "SecureBridge",
            dependencies: ["PageRewriter", "SiteCertificates", "FirewallPolicy"],
            path: "Sources/SecureBridge"
        ),
        // The site a connection is for, read from its opening handshake (#196):
        // TLS's server_name, and QUIC's, from Initial packets anyone can
        // decrypt. Pure Foundation and the system's crypto, for the filter
        // and the tests.
        .target(
            name: "HandshakeName",
            path: "Sources/HandshakeName"
        ),
        // The content filter, a Network Extension system extension. bundle.sh
        // puts it in the app only for Developer ID builds, with its profile.
        .executableTarget(
            name: "NetworkMonitorFilter",
            dependencies: ["FilterProtocol", "FirewallPolicy", "ServerDirectory", "HandshakeName",
                           "SecureBridge", "SiteCertificates", "PageRewriter"],
            path: "Sources/NetworkMonitorFilter",
            linkerSettings: [.linkedFramework("NetworkExtension")]
        ),
        // The Data Today widget (#108): the figures the app writes for it, how
        // they read, and its three sizes. Shared by the app, which writes the
        // figures, the extension, which shows them, and the tests. Only what an
        // app extension may use.
        .target(
            name: "DataTodayWidget",
            path: "Sources/DataTodayWidget",
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.linkedFramework("WidgetKit")]
        ),
        // The widgets (#108): a WidgetKit extension, sandboxed, that reads the
        // figures the app writes for it. bundle.sh puts it in Contents/PlugIns.
        .executableTarget(
            name: "NetworkMonitorWidgets",
            dependencies: ["DataTodayWidget"],
            path: "Sources/NetworkMonitorWidgets",
            // As Xcode builds an app extension: only the API extensions may
            // use, and NSExtensionMain as the entry point, which starts the
            // extension and finds the widget bundle marked @main.
            swiftSettings: [.unsafeFlags(["-application-extension"])],
            linkerSettings: [
                .linkedFramework("WidgetKit"),
                .linkedFramework("SwiftUI"),
                // `main`, which NSExtensionMain calls, is kept from dead stripping.
                .unsafeFlags(["-Xlinker", "-application_extension",
                              "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain",
                              "-Xlinker", "-u", "-Xlinker", "_main"]),
            ]
        ),
        // Converts DB-IP's CSVs into Resources/Geo. Run by Scripts/geodata.sh;
        // never part of the app.
        .executableTarget(
            name: "GeoDataBuilder",
            dependencies: ["ServerDirectory"],
            path: "Sources/GeoDataBuilder"
        ),
        // Builds the ad, tracker and malware lists from their sources and
        // signs them for the weekly refresh (#176). Run by the Blocklists
        // workflow; never part of the app.
        .executableTarget(
            name: "BlocklistBuilder",
            dependencies: ["FirewallPolicy"],
            path: "Sources/BlocklistBuilder"
        ),
        // Converts Natural Earth's countries into Resources/Geo/world.bin, the
        // Connections map. Run by Scripts/mapdata.sh; never part of the app.
        .executableTarget(
            name: "MapDataBuilder",
            dependencies: ["ServerDirectory"],
            path: "Sources/MapDataBuilder"
        ),
        // Pictures of every window from a made-up dataset, for the design
        // work (#437). Built into build/DesignShots.app by `make design-shots`;
        // never part of the app.
        .executableTarget(
            name: "DesignShots",
            dependencies: ["NetworkMonitorCore", "FirewallPolicy", "ServerDirectory", "DataTodayWidget", "HomeServer"],
            path: "Sources/DesignShots"
        ),
        // An executable, not a .testTarget: neither XCTest nor swift-testing is
        // available with Command Line Tools alone (both ship inside Xcode), so
        // `swift test` cannot run here. Run with `make test`.
        .executableTarget(
            name: "NetworkMonitorTests",
            dependencies: ["NetworkMonitorCore", "HostsFile", "LowDataMode", "ServerDirectory", "FilterProtocol", "PacketUsage",
                           "FirewallPolicy", "HandshakeName", "SiteCertificates", "PageRewriter", "SecureBridge",
                           "BrowserBridge", "DataTodayWidget", "MobileData", "HomeServer", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/NetworkMonitorTests"
        ),
    ]
)
