import Foundation
import FirewallPolicy
import NetworkMonitorCore

func runSampleSummaryTests() {
    Check.suite("SampleSummary") {

        func app(_ name: String) -> AppIdentity {
            AppIdentity(key: "/Applications/\(name).app", displayName: name,
                        bundlePath: "/Applications/\(name).app", isSystem: false)
        }

        // Chrome's helpers each have a pid; the store wants Chrome once.
        Check.test("a sample's pids fold into one entry per app, servers and all") {
            let sample = [
                NettopRow(pid: 1, processName: "Google Chrome", bytesIn: 100, bytesOut: 10,
                          servers: ["142.250.1.1": ByteCounts(bytesIn: 100, bytesOut: 10)]),
                NettopRow(pid: 2, processName: "Google Chrome H", bytesIn: 50, bytesOut: 5,
                          servers: ["142.250.1.1": ByteCounts(bytesIn: 50, bytesOut: 5)]),
                NettopRow(pid: 3, processName: "Slack", bytesIn: 7, bytesOut: 1),
            ]
            let summary = SampleSummary(sample) { $0.pid == 3 ? app("Slack") : app("Google Chrome") }
            Check.expectEqual(summary.apps.map(\.identity.displayName), ["Google Chrome", "Slack"])
            Check.expectEqual(summary.apps.first?.bytesIn, 150)
            Check.expectEqual(summary.apps.first?.bytesOut, 15)
            Check.expectEqual(summary.servers["/Applications/Google Chrome.app"]?["142.250.1.1"],
                              ByteCounts(bytesIn: 150, bytesOut: 15))
            Check.expectEqual(summary.pids, [1, 2, 3])
        }

        // Mirroring to an Apple TV crosses the Wi-Fi but costs no internet.
        Check.test("LAN bytes never make a row, and only unicast comes off the total") {
            let sample = [
                NettopRow(pid: 4, processName: "AirPlayXPCHelpe", bytesIn: 900, bytesOut: 90,
                          localBytesIn: 900, localBytesOut: 90,
                          subtractableLocalIn: 600, subtractableLocalOut: 60),
            ]
            let summary = SampleSummary(sample) { _ in app("AirPlay") }
            Check.expectTrue(summary.apps.isEmpty)
            Check.expectEqual(summary.localIn, 600)
            Check.expectEqual(summary.localOut, 60)
            Check.expectEqual(summary.pids, [4], "seen, for the cache, though quiet")
        }

        Check.test("updaters are kept by their own name, with the app they fold into") {
            let sample = [NettopRow(pid: 5, processName: "GoogleUpdater", bytesIn: 2_000, bytesOut: 100),
                          NettopRow(pid: 6, processName: "Slack", bytesIn: 2_000, bytesOut: 100)]
            let summary = SampleSummary(sample) { $0.pid == 5 ? app("GoogleUpdater") : app("Slack") }
            Check.expectEqual(summary.updaters.map(\.processName), ["GoogleUpdater"])
            Check.expectEqual(summary.updaters.first?.bytes, 2_100)
        }

        Check.test("an update's traffic is looked for at the app, or the program and its adopter") {
            Check.expectEqual(app("Slack").trafficPaths, ["/Applications/Slack.app"])
            let claude = "/Users/me/.local/share/claude/versions/2.1.314"
            let adopted = AppIdentity(key: "/Applications/iTerm.app" + String(AppKey.separator) + claude,
                                      displayName: "2.1.314", bundlePath: nil, isSystem: false,
                                      parent: ParentApp(key: "/Applications/iTerm.app", displayName: "iTerm2",
                                                        bundlePath: "/Applications/iTerm.app"))
            Check.expectEqual(adopted.trafficPaths, [claude, "/Applications/iTerm.app"])
        }
    }

    // Measured on #855 with `mac-vm ssh`: 150 MB from a VM to the Mac put
    // 110 MB in lume's row as internet and took 40 MB off Today's total, while
    // the Mac's Ethernet carried under 1 MB. Replayed here through the parser,
    // the store and the total, sample by sample.
    Check.suite("Traffic between the Mac and a virtual machine (#855)") {
        let header = "time,,interface,bytes_in,bytes_out,\n"
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        /// Each sample's rows, after a priming one, as nettop writes them, with
        /// what the counted interface (`en7`) moved over it.
        struct Replay {
            static let header = "time,,interface,bytes_in,bytes_out,\n"
            var store: UsageStore
            var unlisted = UnlistedTraffic()
            var parser = NettopParser()
            let url: URL

            init() {
                url = URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent("usage-vm-\(UUID().uuidString).json")
                store = UsageStore(storeURL: url)
                store.setCurrentNetwork(NetworkFingerprint(id: "home", kind: .ethernet, gatewayMAC: "home",
                                                           defaultLabel: "home", isExpensive: false,
                                                           isConstrained: false))
                _ = parser.consume(Self.header + "22:00:00,lume.900,,1,1,\n")
            }

            mutating func sample(_ rows: String, en7 bytesIn: Int64, at time: Date) {
                let raw = parser.consume(Self.header + rows + "\n" + Self.header).first ?? []
                let summary = SampleSummary(unlisted.apply(to: raw, now: time)) {
                    AppIdentity(key: $0.processName, displayName: $0.processName,
                                bundlePath: nil, isSystem: false)
                }
                store.recordInterface(bytesIn: bytesIn, bytesOut: 0, now: time)
                store.recordApps(summary.apps, servers: summary.servers,
                                 localBytesIn: summary.localIn, localBytesOut: summary.localOut, now: time)
            }

            func row(_ name: String) -> Int64 { store.currentBucket.apps[name]?.bytesIn ?? 0 }
            var total: Int64 { store.currentBucket.internetBytesIn }
        }
        let MB: Int64 = 1_000_000

        Check.test("a copy from a VM on its bridge is neither internet nor taken off the total") {
            var replay = Replay()
            defer { try? FileManager.default.removeItem(at: replay.url) }
            replay.sample("""
            22:00:01,lume.900,,\(40 * MB),\(MB),
            22:00:01,tcp4 192.168.64.1:50030<->192.168.64.2:22,bridge100,\(40 * MB),\(MB),
            22:00:01,Safari.300,,\(MB / 2),0,
            22:00:01,tcp4 192.168.1.7:50100<->17.253.1.1:443,en7,\(MB / 2),0,
            """, en7: MB * 7 / 10, at: start)
            Check.expectEqual(replay.row("lume"), 0)
            Check.expectEqual(replay.total, MB * 7 / 10, "the total stays what Ethernet carried")
            replay.sample("""
            22:00:02,VirtualMachin.910,,\(5 * MB),0,
            22:00:02,tcp6 fe80::1%vmenet0.50031<->fe80::2%vmenet0.22,vmenet0,\(5 * MB),0,
            22:00:02,sharingd.920,,\(3 * MB),0,
            22:00:02,tcp6 fe80::1%awdl0.50032<->fe80::3%awdl0.8770,awdl0,\(3 * MB),0,
            """, en7: 0, at: start + 1)
            Check.expectEqual(replay.total, MB * 7 / 10, "nor on a VM's own side, nor on AirDrop's")
        }

        Check.test("a copy from a NAS on a counted interface still comes off the total") {
            var replay = Replay()
            defer { try? FileManager.default.removeItem(at: replay.url) }
            replay.sample("""
            22:00:01,Finder.400,,\(50 * MB),0,
            22:00:01,tcp4 192.168.1.7:50200<->192.168.1.20:445,en7,\(50 * MB),0,
            22:00:01,Safari.300,,\(MB),0,
            22:00:01,tcp4 192.168.1.7:50100<->17.253.1.1:443,en7,\(MB),0,
            """, en7: 51 * MB, at: start)
            Check.expectEqual(replay.row("Finder"), 0)
            Check.expectEqual(replay.total, MB)
        }

        Check.test("a copy on a socket no row showed is local, as the process's rows were, up to 30 s") {
            var replay = Replay()
            defer { try? FileManager.default.removeItem(at: replay.url) }
            // The handshake, then 100 MB on the socket, which closed before the next sample.
            replay.sample("""
            22:00:01,lume.900,,280000,40000,
            22:00:01,tcp4 192.168.64.1:50030<->192.168.64.2:22,bridge100,280000,40000,
            """, en7: 0, at: start)
            replay.sample("22:00:02,lume.900,,\(100 * MB),\(MB),", en7: MB / 2, at: start + 1)
            Check.expectEqual(replay.row("lume"), 0, "100 MB from the VM isn't lume's internet")
            Check.expectEqual(replay.total, MB / 2)
            // The 150 MB copy's shape: 40 MB on a row, 110 MB on none, in one sample.
            replay.sample("""
            22:00:03,lume.900,,\(150 * MB),\(2 * MB),
            22:00:03,tcp4 192.168.64.1:50040<->192.168.64.2:22,bridge100,\(40 * MB),\(MB),
            """, en7: MB, at: start + 2)
            Check.expectTrue(replay.row("lume") < 2 * MB, "lume's row gained \(replay.row("lume"))")
            Check.expectEqual(replay.total, MB * 3 / 2, "and the total doesn't go down")
            // Half a minute after its last row, an unexplained byte is internet again.
            replay.sample("22:00:40,lume.900,,\(10 * MB),0,", en7: 10 * MB, at: start + 39)
            Check.expectEqual(replay.row("lume"), 10 * MB)
        }

        Check.test("a process whose rows went to the internet keeps its unexplained bytes as internet") {
            var replay = Replay()
            defer { try? FileManager.default.removeItem(at: replay.url) }
            replay.sample("""
            22:00:01,curl.500,,\(10 * MB),0,
            22:00:01,tcp4 192.168.1.7:50300<->78.46.170.2:443,en7,\(MB),0,
            """, en7: 10 * MB, at: start)
            Check.expectEqual(replay.row("curl"), 10 * MB)
            // A VM program that also downloads: only the share its rows had on your network is local.
            replay.sample("""
            22:00:02,lume.900,,\(8 * MB),0,
            22:00:02,tcp4 192.168.64.1:50030<->192.168.64.2:22,bridge100,\(3 * MB),0,
            22:00:02,tcp4 192.168.1.7:50301<->78.46.170.2:443,en7,\(MB),0,
            """, en7: 5 * MB, at: start + 1)
            Check.expectEqual(replay.row("lume"), 2 * MB, "1 MB on its row, and a quarter of the 4 MB no row explains")
            Check.expectEqual(replay.total, 15 * MB)
        }

        Check.test("discovery, a TV or a VPN's private network, another process with the same number or no rows leave it internet") {
            var unlisted = UnlistedTraffic()
            var parser = NettopParser()
            _ = parser.consume(header + "22:00:00,x.1,,1,1,\n")
            // Chrome casting to a TV on Wi-Fi while it browses on connections
            // too short to list (the review of #859): its bytes stay internet.
            let first = parser.consume(header + """
            22:00:01,mDNSResponder.100,,\(MB),0,
            22:00:01,udp4 *:5353<->*:*,en7,1000,0,
            22:00:01,lume.900,,1000,0,
            22:00:01,tcp4 192.168.64.1:50030<->192.168.64.2:22,bridge100,1000,0,
            22:00:01,quiet.700,,\(MB),0,
            22:00:01,Google Chrome H.800,,\(2 * MB),0,
            22:00:01,tcp4 192.168.1.7:50400<->192.168.1.30:8009,en7,\(MB),0,
            22:00:01,Slack.600,,\(MB),0,
            22:00:01,tcp4 10.8.0.2:50500<->10.20.0.5:443,utun4,1000,0,
            """ + "\n" + header).first ?? []
            let placed = unlisted.apply(to: first, now: start)
            Check.expectEqual(placed.map(\.internetBytesIn), [MB - 1000, 0, MB, MB, MB - 1000],
                              "only the bridge to the VM is evidence")
            let reused = parser.consume(header + "22:00:02,ssh.900,,\(MB),0,\n" + header).first ?? []
            Check.expectEqual(unlisted.apply(to: reused, now: start + 1).first?.internetBytesIn, MB)
            // A network change forgets it.
            let again = parser.consume(header + "22:00:03,lume.900,,\(MB),0,\n" + header).first ?? []
            unlisted.reset()
            Check.expectEqual(unlisted.apply(to: again, now: start + 2).first?.internetBytesIn, MB)
        }
    }
}
