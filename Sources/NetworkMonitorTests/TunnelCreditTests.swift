import Foundation
import NetworkMonitorCore

/// Traffic through a proxy or VPN, credited to the apps behind it (#356).
/// The nettop lines are from a VM running Mihomo 1.19.34 in TUN mode (system
/// stack) while `curl` downloaded through it, from
/// `nettop -n -x -d -L 0 -s 2 -J time,interface,bytes_in,bytes_out`.
func runTunnelCreditTests() {
    let header = "time,,interface,bytes_in,bytes_out,"
    let tunSample = [
        "19:14:23.462073,mihomo.733,,2100001,2123166,",
        "19:14:23.461581,tcp6 fdfe:dcba:9876::1.49170<->*.*,utun4,,,",
        "19:14:23.461537,tcp4 127.0.0.1:7890<->*:*,lo0,,,",
        "19:14:23.460952,tcp4 198.18.0.1:49167<->198.18.0.2:10000,utun4,0,2120766,",
        "19:14:23.460919,tcp4 192.168.64.67:49173<->162.159.140.220:443,en0,2098454,0,",
        "19:14:23.462141,curl.782,,2120766,0,",
        "19:14:23.460985,tcp4 198.18.0.1:49172<->162.159.140.220:443,utun4,2120766,0,",
    ]
    // The same moment through Mihomo set as the system's proxy: the app talks
    // to 127.0.0.1:7890, and Mihomo also asks a DNS server on loopback.
    let proxySample = [
        "10:00:01.000000,mihomo.733,,5300,5600,",
        "10:00:01.000000,tcp4 127.0.0.1:7890<->127.0.0.1:51234,lo0,300,5000,",
        "10:00:01.000000,udp4 127.0.0.1:50123<->127.0.0.1:53,lo0,80,40,",
        "10:00:01.000000,tcp4 192.168.64.67:49180<->162.159.140.220:443,en0,4920,260,",
        "10:00:01.000000,Safari.900,,5000,300,",
        "10:00:01.000000,tcp4 127.0.0.1:51234<->127.0.0.1:7890,lo0,5000,300,",
        "10:00:01.000000,dnsd.40,,40,80,",
        "10:00:01.000000,udp4 127.0.0.1:53<->127.0.0.1:50123,lo0,40,80,",
    ]
    func parse(_ lines: [String]) -> [NettopRow] {
        // The first sample is a baseline, and is discarded.
        var parser = NettopParser()
        let samples = parser.consume(([header] + lines + [header] + lines + [header]).joined(separator: "\n") + "\n")
        return samples.last ?? []
    }
    // What `-t external` showed in the VM: everything as Mihomo's.
    let main = [NettopRow(pid: 733, processName: "mihomo", bytesIn: 21_525_992, bytesOut: 91_068),
                NettopRow(pid: 300, processName: "mobileassetd", bytesIn: 1000, bytesOut: 10)]
    let byName: (NettopRow) -> Bool = { TunnelCarrier.isCarrier(processName: $0.processName, path: nil) }

    Check.suite("Tunnel credit — reading nettop with interfaces (#356)") {
        Check.test("an app's bytes into a proxy's tunnel are its tunnel bytes") {
            let rows = parse(tunSample)
            let curl = rows.first { $0.processName == "curl" }
            Check.expectEqual(curl?.tunnels["utun4"], ByteCounts(bytesIn: 2_120_766, bytesOut: 0))
            Check.expectEqual(curl?.internetBytesIn, 2_120_766)
            Check.expectEqual(curl?.servers["162.159.140.220"]?.bytesIn, 2_120_766)
            let mihomo = rows.first { $0.processName == "mihomo" }
            Check.expectEqual(mihomo?.bytesIn, 2_100_001, "the process row's own figure")
        }

        Check.test("a socket on loopback is kept by its ports, and isn't LAN traffic") {
            let rows = parse(proxySample)
            let safari = rows.first { $0.processName == "Safari" }
            Check.expectEqual(safari?.loopback, [LoopbackSocket(localPort: 51234, remotePort: 7890,
                                                                bytesIn: 5000, bytesOut: 300)])
            Check.expectEqual(safari?.localBytesIn, 0)
            Check.expectEqual(safari?.subtractableLocalIn, 0)
        }

        Check.test("rows without an interface column read as before") {
            var parser = NettopParser()
            let text = ["time,,bytes_in,bytes_out,", "1,curl.7,10,20,", "time,,bytes_in,bytes_out,",
                        "2,curl.7,30,40,", "2,tcp4 10.0.0.2:5<->1.1.1.1:443,30,40,", "time,,bytes_in,bytes_out,"]
            let samples = parser.consume(text.joined(separator: "\n") + "\n")
            Check.expectEqual(samples.last?.first?.bytesIn, 30)
            Check.expectEqual(samples.last?.first?.servers["1.1.1.1"], ByteCounts(bytesIn: 30, bytesOut: 40))
            Check.expectTrue(samples.last?.first?.tunnels.isEmpty == true)
        }

        Check.test("a tunnel is utun, ipsec…, never a link") {
            Check.expectTrue(NettopParser.isTunnel("utun4") && NettopParser.isTunnel("ipsec0"))
            Check.expectFalse(NettopParser.isTunnel("en0") || NettopParser.isTunnel("lo0"))
        }
    }

    Check.suite("Tunnel credit — who carries the traffic (#356)") {
        Check.test("proxies by name") {
            for name in ["mihomo", "verge-mihomo", "Clash Verge", "sing-box", "FlClashCore", "xray"] {
                Check.expectTrue(TunnelCarrier.isCarrier(processName: name, path: nil), name)
            }
            Check.expectTrue(TunnelCarrier.isCarrier(processName: "verge-mihomo-al",
                                                     path: "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo-alpha"))
            for name in ["Safari", "curl", "Google Chrome H"] {
                Check.expectFalse(TunnelCarrier.isCarrier(processName: name, path: nil), name)
            }
        }

        Check.test("any Network Extension packet tunnel, an app extension's or a system extension's") {
            let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("carrier-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            func bundle(_ name: String, _ plist: [String: Any]) -> String {
                let contents = dir.appendingPathComponent("\(name)/Contents")
                try? FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"),
                                                         withIntermediateDirectories: true)
                let data = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try? data.write(to: contents.appendingPathComponent("Info.plist"))
                return contents.appendingPathComponent("MacOS/provider").path
            }
            let appex = bundle("VPN.app/Contents/PlugIns/Tunnel.appex",
                               ["NSExtension": ["NSExtensionPointIdentifier": "com.apple.networkextension.packet-tunnel"]])
            let sysext = bundle("Library/SystemExtensions/x/com.example.tunnel.systemextension",
                                ["NetworkExtension": ["NEProviderClasses": ["com.apple.networkextension.packet-tunnel": "Provider"]]])
            let filter = bundle("Filter.systemextension",
                                ["NetworkExtension": ["NEProviderClasses": ["com.apple.networkextension.filter-data": "Filter"]]])
            Check.expectTrue(TunnelCarrier.isCarrier(processName: "provider", path: appex))
            Check.expectTrue(TunnelCarrier.isCarrier(processName: "provider", path: sysext))
            Check.expectFalse(TunnelCarrier.isCarrier(processName: "provider", path: filter), "a content filter carries nothing")
            Check.expectFalse(TunnelCarrier.isCarrier(processName: "Safari",
                                                      path: "/Applications/Safari.app/Contents/MacOS/Safari"))
        }
    }

    Check.suite("Tunnel credit — crediting the apps (#356)") {
        Check.test("an app's bytes into a tunnel the main stream can't see are what it has hidden") {
            let hidden = TunnelCredit.hidden(in: parse(tunSample), visibleTunnels: [], isCarrier: byName)
            Check.expectEqual(hidden[782], TunnelCredit.Hidden(processName: "curl",
                                                              bytes: ByteCounts(bytesIn: 2_120_766, bytesOut: 0)))
            Check.expectNil(hidden[733], "the carrier's own tunnel rows are its copy")
            Check.expectTrue(TunnelCredit.hidden(in: parse(tunSample), visibleTunnels: ["utun4"], isCarrier: byName).isEmpty,
                             "a tunnel the main stream shows is counted there")
            Check.expectTrue(TunnelCredit.hidden(in: parse(tunSample), visibleTunnels: [], isCarrier: { _ in false }).isEmpty,
                             "with no carrier, nothing is moved")
        }

        Check.test("an app using the proxy over loopback; not a server the proxy asks") {
            let hidden = TunnelCredit.hidden(in: parse(proxySample), visibleTunnels: [], isCarrier: byName)
            Check.expectEqual(hidden[900]?.bytes, ByteCounts(bytesIn: 5000, bytesOut: 300))
            Check.expectNil(hidden[40], "the DNS server Mihomo asked isn't using the proxy")
        }

        Check.test("credited to the app, taken off the carrier, adding up to the same") {
            let hidden: [Int32: TunnelCredit.Hidden] = [
                782: .init(processName: "curl", bytes: ByteCounts(bytesIn: 20_053_748, bytesOut: 544)),
            ]
            let result = TunnelCredit.apply(to: main, hidden: hidden, isCarrier: byName)
            let curl = result.rows.first { $0.pid == 782 }
            Check.expectEqual(curl?.internetBytesIn, 20_053_748)
            Check.expectEqual(curl?.processName, "curl")
            Check.expectEqual(result.rows.first { $0.pid == 733 }?.internetBytesIn, 21_525_992 - 20_053_748)
            Check.expectEqual(result.rows.first { $0.pid == 300 }?.bytesIn, 1000)
            Check.expectEqual(result.rows.reduce(0) { $0 + $1.internetBytesIn }, main.reduce(0) { $0 + $1.internetBytesIn })
            Check.expectEqual(result.carriers, [733])
            Check.expectTrue(result.left.isEmpty)
        }

        Check.test("never more than the carrier moved; the rest waits") {
            let hidden: [Int32: TunnelCredit.Hidden] = [
                1: .init(processName: "a", bytes: ByteCounts(bytesIn: 30_000_000, bytesOut: 0)),
                2: .init(processName: "b", bytes: ByteCounts(bytesIn: 10_000_000, bytesOut: 0)),
            ]
            let result = TunnelCredit.apply(to: main, hidden: hidden, isCarrier: byName)
            let a = result.rows.first { $0.pid == 1 }?.bytesIn ?? 0
            let b = result.rows.first { $0.pid == 2 }?.bytesIn ?? 0
            Check.expectTrue(a + b <= 21_525_992 && a + b > 21_525_990, "credited \(a + b)")
            Check.expectEqual(Double(a) / Double(b), 3, accuracy: 0.001)
            Check.expectEqual(Double(result.rows.first { $0.pid == 733 }?.internetBytesIn ?? -1), 0, accuracy: 2)
            Check.expectEqual((result.left[1]?.bytes.bytesIn ?? 0) + (result.left[2]?.bytes.bytesIn ?? 0) + a + b,
                              40_000_000)
        }

        Check.test("with no carrier in the sample, nothing changes") {
            let hidden: [Int32: TunnelCredit.Hidden] = [1: .init(processName: "a", bytes: ByteCounts(bytesIn: 5, bytesOut: 5))]
            let rows = [NettopRow(pid: 9, processName: "Safari", bytesIn: 100, bytesOut: 10)]
            let result = TunnelCredit.apply(to: rows, hidden: hidden, isCarrier: byName)
            Check.expectEqual(result.rows, rows)
            Check.expectTrue(result.carriers.isEmpty)
        }

        Check.test("a VPN's tunnel the main stream shows: counted once, as the app's") {
            let rows = [NettopRow(pid: 50, processName: "sing-box", bytesIn: 1_100_000, bytesOut: 60_000),
                        NettopRow(pid: 51, processName: "Safari", bytesIn: 1_000_000, bytesOut: 50_000,
                                  tunnels: ["utun3": ByteCounts(bytesIn: 1_000_000, bytesOut: 50_000)])]
            let result = TunnelCredit.apply(to: rows, hidden: [:], isCarrier: byName)
            Check.expectEqual(result.rows.first { $0.pid == 51 }?.bytesIn, 1_000_000)
            Check.expectEqual(result.rows.first { $0.pid == 50 }?.bytesOut, 10_000)
            // The carrier's own download is held a sample, in case an app
            // reads it a moment later (#838), and then is the carrier's.
            Check.expectEqual(result.rows.first { $0.pid == 50 }?.bytesIn, 0)
            let quiet = [NettopRow(pid: 50, processName: "sing-box", bytesIn: 0, bytesOut: 0)]
            let next = TunnelCredit.apply(to: quiet, hidden: [:], isCarrier: byName, ledger: result.ledger)
            Check.expectEqual(next.rows.first { $0.pid == 50 }?.bytesIn, 100_000)
        }
    }

    Check.suite("Tunnel credit — the second nettop (#356)") {
        Check.test("runs only while a carrier moves traffic, and credits what it saw") {
            let creditor = TunnelCreditor(stream: NettopStream(executable: "/nonexistent/nettop", interfaces: .all),
                                          isCarrier: { _, name in TunnelCarrier.isCarrier(processName: name, path: nil) })
            defer { creditor.stop() }
            var active: [Int32?] = []
            creditor.onActiveCarrierChange = { active.append($0) }
            let start = Date()
            let quiet = [NettopRow(pid: 9, processName: "Safari", bytesIn: 100, bytesOut: 10)]
            _ = creditor.credit(quiet, now: start)
            Check.expectFalse(creditor.isRunning, "started with no carrier")

            _ = creditor.credit(main, now: start.addingTimeInterval(1))
            Check.expectTrue(creditor.isRunning, "didn't start for Mihomo's traffic")
            creditor.record(parse(tunSample))
            let rows = creditor.credit(main, now: start.addingTimeInterval(2))
            Check.expectEqual(rows.first { $0.pid == 782 }?.bytesIn, 2_120_766)
            Check.expectEqual(active, [733])

            // Credited once: the next sample has nothing new to give.
            let next = creditor.credit(main, now: start.addingTimeInterval(3))
            Check.expectNil(next.first { $0.pid == 782 })

            _ = creditor.credit(quiet, now: start.addingTimeInterval(70))
            Check.expectEqual(active, [733, nil], "Network still names the carrier a minute later")
            _ = creditor.credit(quiet, now: start.addingTimeInterval(130))
            Check.expectFalse(creditor.isRunning, "still running two minutes after the carrier went quiet")
        }
    }

    runShadowrocketTests()
}

/// Shadowrocket, a VPN app's packet tunnel whose utun the main stream shows
/// (#838). Reported: with its VPN on, a day of Codex 1.7 GB and Shadowrocket
/// 1.8 GB, the same traffic under both. The lines are shaped like
/// `nettop -t external`'s for a Network Extension tunnel: its utun has the
/// Wi-Fi interface as its delegate, so the app's own socket on it is shown,
/// while the extension's socket to its server is on `en0`.
private func runShadowrocketTests() {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shadowrocket-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    func write(_ plist: [String: Any], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try? data.write(to: url)
    }
    let tunnel: [String: Any] = ["CFBundleIdentifier": "com.liguangming.Shadowrocket.PacketTunnel",
                                 "NSExtension": ["NSExtensionPointIdentifier": "com.apple.networkextension.packet-tunnel",
                                                 "NSExtensionPrincipalClass": "PacketTunnelProvider"]]
    // As a Mac app (Mac Catalyst): a Mac bundle, its Info.plist in Contents.
    let mac = dir.appendingPathComponent("Mac/Shadowrocket.app/Contents")
    write(tunnel, to: mac.appendingPathComponent("PlugIns/PacketTunnel.appex/Contents/Info.plist"))
    let macTunnel = mac.appendingPathComponent("PlugIns/PacketTunnel.appex/Contents/MacOS/PacketTunnel").path
    // As the iPad app on an Apple silicon Mac: the iOS bundle inside a
    // wrapper, flat, its Info.plist beside its executable.
    let ipad = dir.appendingPathComponent("iPad/Shadowrocket.app/Wrapper/Shadowrocket.app")
    write(tunnel, to: ipad.appendingPathComponent("PlugIns/PacketTunnel.appex/Info.plist"))
    write(["CFBundleIdentifier": "com.liguangming.Shadowrocket"], to: ipad.appendingPathComponent("Info.plist"))
    let ipadTunnel = ipad.appendingPathComponent("PlugIns/PacketTunnel.appex/PacketTunnel").path
    let ipadApp = ipad.appendingPathComponent("Shadowrocket").path

    let header = "time,,interface,bytes_in,bytes_out,"
    /// One sample of the main stream: the tunnel's extension (pid 610) and
    /// Codex (700) through it, each way.
    func sample(carrier: (Int64, Int64), codex: (Int64, Int64), codexSockets: (Int64, Int64)? = nil) -> [String] {
        let sockets = codexSockets ?? codex
        return [
            "10:00:01.000000,PacketTunnel.610,,\(carrier.0),\(carrier.1),",
            "10:00:01.000000,tcp4 192.168.1.20:50001<->203.0.113.7:443,en0,\(carrier.0),\(carrier.1),",
            "10:00:01.000000,Codex.700,,\(codex.0),\(codex.1),",
            "10:00:01.000000,tcp4 198.18.0.1:50002<->198.18.0.9:443,utun4,\(sockets.0),\(sockets.1),",
        ]
    }
    func parse(_ lines: [String]) -> [NettopRow] {
        var parser = NettopParser()
        let samples = parser.consume(([header] + lines + [header] + lines + [header]).joined(separator: "\n") + "\n")
        return samples.last ?? []
    }
    func creditor(tunnelPath: String) -> TunnelCreditor {
        TunnelCreditor(stream: NettopStream(executable: "/nonexistent/nettop", interfaces: .all),
                       isCarrier: { pid, name in
                           TunnelCarrier.isCarrier(processName: name, path: pid == 610 ? tunnelPath : nil)
                       })
    }
    /// The samples, credited one after another, each way: what each pid was
    /// counted for in all.
    func replay(_ samples: [[String]], tunnelPath: String = macTunnel, every seconds: TimeInterval = 2)
        -> [Int32: ByteCounts] {
        let creditor = creditor(tunnelPath: tunnelPath)
        defer { creditor.stop() }
        var counted: [Int32: ByteCounts] = [:]
        let start = Date()
        // A quiet sample at the end, for what's held to go back.
        for (index, lines) in (samples + [sample(carrier: (0, 0), codex: (0, 0))]).enumerated() {
            for row in creditor.credit(parse(lines), now: start.addingTimeInterval(Double(index) * seconds)) {
                counted[row.pid, default: ByteCounts(bytesIn: 0, bytesOut: 0)]
                    += ByteCounts(bytesIn: row.internetBytesIn, bytesOut: row.internetBytesOut)
            }
        }
        return counted
    }
    func total(_ counted: [Int32: ByteCounts]) -> ByteCounts {
        counted.values.reduce(ByteCounts(bytesIn: 0, bytesOut: 0)) { var sum = $0; sum += $1; return sum }
    }

    Check.suite("Tunnel credit — Shadowrocket (#838)") {
        Check.test("its packet tunnel is a carrier, as a Mac app and as the iPad app; the app itself isn't") {
            Check.expectTrue(TunnelCarrier.isCarrier(processName: "PacketTunnel", path: macTunnel), "Mac Catalyst")
            Check.expectTrue(TunnelCarrier.isCarrier(processName: "PacketTunnel", path: ipadTunnel), "iPad app on a Mac")
            Check.expectFalse(TunnelCarrier.isCarrier(processName: "Shadowrocket", path: ipadApp),
                              "the app's own traffic goes through the tunnel like any other app's")
        }

        Check.test("the reported shape: a day through the tunnel is counted once, as Codex's") {
            // Codex's 2 MB a sample, and the extension's 2.15 MB carrying it.
            let day = Array(repeating: sample(carrier: (2_150_000, 108_000), codex: (2_000_000, 100_000)), count: 10)
            for path in [macTunnel, ipadTunnel] {
                let counted = replay(day, tunnelPath: path)
                Check.expectEqual(counted[700], ByteCounts(bytesIn: 20_000_000, bytesOut: 1_000_000), path)
                Check.expectEqual(counted[610], ByteCounts(bytesIn: 1_500_000, bytesOut: 80_000),
                                  "only its own overhead stays the tunnel's")
                Check.expectEqual(total(counted), ByteCounts(bytesIn: 21_500_000, bytesOut: 1_080_000),
                                  "what the Wi-Fi carried, once")
            }
        }

        Check.test("an upload the tunnel sends on later is still taken off it") {
            // Codex hands 5 MB to the tunnel at once; the extension sends it
            // to its server over the next two samples.
            // Before it, the tunnel's own overhead: not taken for the upload.
            let counted = replay([sample(carrier: (10_000, 8_000), codex: (10_000, 0)),
                                  sample(carrier: (10_000, 1_000_000), codex: (10_000, 5_000_000)),
                                  sample(carrier: (10_000, 3_000_000), codex: (0, 0)),
                                  sample(carrier: (10_000, 1_100_000), codex: (0, 0))])
            Check.expectEqual(counted[700]?.bytesOut, 5_000_000)
            Check.expectEqual(counted[610]?.bytesOut, 108_000)
            Check.expectEqual(total(counted).bytesOut, 5_108_000, "never more than the tunnel sent")
        }

        Check.test("a download the app reads a sample after the tunnel got it is counted once") {
            let counted = replay([sample(carrier: (3_100_000, 50_000), codex: (2_000_000, 50_000)),
                                  sample(carrier: (0, 0), codex: (1_000_000, 0))])
            Check.expectEqual(counted[700]?.bytesIn, 3_000_000, "all of it Codex's")
            Check.expectEqual(counted[610]?.bytesIn, 100_000, "the tunnel's own")
            Check.expectEqual(total(counted).bytesIn, 3_100_000, "never more than the tunnel received")
        }

        Check.test("what the tunnel owes waits ten seconds, no longer") {
            let counted = replay([sample(carrier: (0, 0), codex: (0, 1_000_000)),
                                  sample(carrier: (0, 1_000_000), codex: (0, 0))], every: 45)
            Check.expectEqual(counted[610]?.bytesOut, 1_000_000, "its later traffic is its own")
        }

        Check.test("a connection that closed between two samples is still the tunnel's") {
            // Codex's row has 1 MB; its socket rows only 600 KB: the rest was
            // a connection that opened and closed in between.
            let counted = replay([sample(carrier: (1_050_000, 55_000), codex: (1_000_000, 50_000),
                                         codexSockets: (600_000, 30_000))])
            Check.expectEqual(counted[700], ByteCounts(bytesIn: 1_000_000, bytesOut: 50_000))
            Check.expectEqual(counted[610], ByteCounts(bytesIn: 50_000, bytesOut: 5_000))
        }

        Check.test("an app's own traffic outside the tunnel isn't taken for the tunnel's") {
            // Codex also talks to a server straight over Wi-Fi (a route the
            // VPN leaves out): only its tunnel's share of the rest is.
            var lines = sample(carrier: (1_050_000, 55_000), codex: (1_400_000, 70_000), codexSockets: (600_000, 30_000))
            lines.append("10:00:01.000000,tcp4 192.168.1.20:50003<->17.253.144.10:443,en0,200000,10000,")
            let counted = replay([lines])
            // Sockets: 600 KB on the tunnel, 200 KB not; 600 KB unexplained, 3/4 the tunnel's.
            Check.expectEqual(counted[610]?.bytesIn, 0, "all of it relayed for Codex")
            Check.expectEqual(counted[700]?.bytesIn, 1_400_000)
            Check.expectEqual(total(counted).bytesIn, 1_400_000)
        }

        Check.test("a socket with no fixed peer counts once, and what's beside the tunnel isn't the tunnel's") {
            // Codex: 1 MB on a UDP socket on the tunnel with a wildcard peer,
            // 1 MB straight over Wi-Fi; the tunnel moved 1.5 MB, 0.5 its own.
            let lines = [
                "10:00:01.000000,PacketTunnel.610,,1500000,0,",
                "10:00:01.000000,tcp4 192.168.1.20:50001<->203.0.113.7:443,en0,1500000,0,",
                "10:00:01.000000,Codex.700,,2000000,0,",
                "10:00:01.000000,udp4 198.18.0.1:50002<->*:*,utun4,1000000,0,",
                "10:00:01.000000,tcp4 192.168.1.20:50003<->17.253.144.10:443,en0,1000000,0,",
            ]
            let counted = replay([lines])
            Check.expectEqual(counted[610]?.bytesIn, 500_000)
            Check.expectEqual(counted[700]?.bytesIn, 2_000_000)
        }

        Check.test("a pid used again isn't taken for the app on the tunnel") {
            // Codex (700) used the tunnel; then another program gets 700 and
            // its 2 MB, with no socket rows, isn't the tunnel's.
            let other = [
                "10:00:01.000000,PacketTunnel.610,,2000000,0,",
                "10:00:01.000000,tcp4 192.168.1.20:50001<->203.0.113.7:443,en0,2000000,0,",
                "10:00:01.000000,softwareupdated.700,,2000000,0,",
            ]
            let counted = replay([sample(carrier: (1_000_000, 0), codex: (1_000_000, 0)), other])
            Check.expectEqual(counted[610]?.bytesIn, 2_000_000)
        }

        Check.test("what's owed comes after the apps behind the proxy's port") {
            let now = Date()
            var ledger = TunnelCredit.Ledger()
            ledger.owed = [TunnelCredit.Owed(bytesOut: 4_000_000, at: now)]
            let rows = [NettopRow(pid: 50, processName: "sing-box", bytesIn: 0, bytesOut: 3_000_000)]
            let hidden: [Int32: TunnelCredit.Hidden] = [
                900: .init(processName: "Safari", bytes: ByteCounts(bytesIn: 0, bytesOut: 2_000_000)),
            ]
            let byName: (NettopRow) -> Bool = { TunnelCarrier.isCarrier(processName: $0.processName, path: nil) }
            let result = TunnelCredit.apply(to: rows, hidden: hidden, isCarrier: byName, ledger: ledger, now: now)
            Check.expectEqual(result.rows.first { $0.pid == 900 }?.bytesOut, 2_000_000, "Safari's upload is credited first")
            Check.expectEqual(result.rows.first { $0.pid == 50 }?.bytesOut, 0)
            Check.expectEqual(result.ledger.owed.map(\.bytesOut), [3_000_000])
        }
    }
}
