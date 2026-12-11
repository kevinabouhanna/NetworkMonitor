import Foundation
@testable import NetworkMonitorCore

// The three localhost captures for #785, in close order. The close times
// are relative to the first nettop sample. The log keeps only the lines
// the parser reads, with synthetic connection IDs, endpoints, owners and
// byte counts.
private let loopbackCloseCaptures: [[(offset: TimeInterval, message: String)]] = [
    [
        (0.0353, """
            [C2 IPv4#00000001:52000 tcp, bundle id: com.example.second, attribution: developer] cancelled
            \t[C2 127.0.0.1:51001<->IPv4#00000001:52000]
            \tConnected Path: satisfied (Path is satisfied), viable, interface: lo0
            \tDuration: 0.018s, TCP @0.000s
            \tbytes in/out: 1/0
            """),
        (0.0359, """
            [C1 IPv4#00000001:52000 tcp, bundle id: com.example.first, attribution: developer] cancelled
            \t[C1 127.0.0.1:51000<->IPv4#00000001:52000]
            \tConnected Path: satisfied (Path is satisfied), viable, interface: lo0
            \tDuration: 0.163s, TCP @0.000s
            \tbytes in/out: 1/0
            """),
    ],
    [
        (0.0430, """
            [C1 IPv4#00000001:52000 tcp, bundle id: com.example.first, attribution: developer] cancelled
            \t[C1 127.0.0.1:51000<->IPv4#00000001:52000]
            \tConnected Path: satisfied (Path is satisfied), viable, interface: lo0
            \tDuration: 0.185s, TCP @0.000s
            \tbytes in/out: 1/0
            """),
        (0.0437, """
            [C2 IPv4#00000001:52000 tcp, bundle id: com.example.second, attribution: developer] cancelled
            \t[C2 127.0.0.1:51001<->IPv4#00000001:52000]
            \tConnected Path: satisfied (Path is satisfied), viable, interface: lo0
            \tDuration: 0.019s, TCP @0.000s
            \tbytes in/out: 1/0
            """),
    ],
    [
        (0.0429, """
            [C1 IPv4#00000001:52000 tcp, bundle id: com.example.first, attribution: developer] cancelled
            \t[C1 127.0.0.1:51000<->IPv4#00000001:52000]
            \tConnected Path: satisfied (Path is satisfied), viable, interface: lo0
            \tDuration: 0.280s, TCP @0.000s
            \tbytes in/out: 1/0
            """),
        (0.0435, """
            [C2 IPv4#00000001:52000 tcp, bundle id: com.example.second, attribution: developer] cancelled
            \t[C2 127.0.0.1:51001<->IPv4#00000001:52000]
            \tConnected Path: satisfied (Path is satisfied), viable, interface: lo0
            \tDuration: 0.014s, TCP @0.000s
            \tbytes in/out: 1/0
            """),
    ],
]

func runBackgroundDownloadsTests() {
    let midnight = Date(timeIntervalSince1970: 1_798_761_600)
    let source = "/usr/libexec/nsurlsessiond"
    let zero = ByteCounts(bytesIn: 0, bytesOut: 0)
    let bytes = ByteCounts(bytesIn: 100, bytesOut: 10)

    func socket(_ port: Int, counts: ByteCounts) -> BackgroundSocket {
        let key = BackgroundSocket.Key(pid: 42, interface: "en0", transport: .quic,
                                       local: BackgroundSocket.Address("192.0.2.4")!, localPort: port, remotePort: 443)
        return BackgroundSocket(key: key, peer: BackgroundSocket.Address("203.0.113.8")!, counts: counts)
    }

    func close(_ port: Int, owner: String?, at time: Date, duration: Double = 9,
               interface: String = "en0", local: String = "192.0.2.4",
               peer: String = "IPv4#bead") -> BackgroundDownloads.CloseRecord? {
        let tag = owner.map { ", bundle id: \($0)" } ?? ""
        return BackgroundDownloads.CloseRecord.parse(pid: 42, time: time, message: """
            [C17 01234567-89AB-CDEF-0123-456789ABCDEF IPv4#bead:443 quic-connection\(tag), url hash: 11111111] cancelled
                [C17.1.1.1 01234567-89AB-CDEF-0123-456789ABCDEF \(local):\(port)<->\(peer):443]
                Connected Path: satisfied, viable, interface: \(interface)[802.11], ipv4
                Duration: \(duration)s, QUIC @0.000s took 0.000s
                bytes in/out: 99999/99999, packets in/out: 20/2
            """)
    }

    Check.suite("Background URLSession — sockets and ownership") {
        Check.test("nettop retains direct internet sockets for the daemon, including quiet ones") {
            var parser = NettopParser()
            _ = parser.consume("""
                time,,interface,bytes_in,bytes_out,
                11:59:59,nsurlsessiond.42,,1000,100,
                time,,interface,bytes_in,bytes_out,
                12:00:00,nsurlsessiond.42,,600,60,
                12:00:00,quic4 192.0.2.4:51000<->203.0.113.8:443,en0,100,10,
                12:00:00,tcp4 192.0.2.4:51001<->203.0.113.8:443,en0,0,0,
                12:00:00,tcp4 192.0.2.4:51002<->192.168.0.1:443,en0,100,10,
                12:00:00,tcp4 192.0.2.4:51003<->203.0.113.8:443,utun2,100,10,
                12:00:00,OtherApp.43,,600,60,
                12:00:00,quic4 192.0.2.4:52000<->203.0.113.8:443,en0,100,10,
                """ + "\n")
            let rows = parser.flush() ?? []
            Check.expectEqual(rows.first?.backgroundSockets.map(\.key.localPort), [51000, 51001])
            Check.expectEqual(rows.first?.backgroundSockets.last?.counts, zero)
            Check.expectEqual(rows.last?.backgroundSockets.count, 0)
            guard var daemon = rows.first else { return Check.expectTrue(false, "no daemon row") }
            let identity = AppIdentity(key: source, displayName: "nsurlsessiond", bundlePath: nil, isSystem: true)
            let summary = SampleSummary([daemon]) { _ in identity }
            Check.expectEqual(summary.backgroundDownloads.first?.source, source)
            daemon.localBytesIn = daemon.bytesIn - 1
            let inconsistent = SampleSummary([daemon]) { _ in identity }
            Check.expectNil(inconsistent.backgroundDownloads.first?.source, "socket credit exceeds the daemon's recorded bytes")
        }

        Check.test("two concurrent sockets get distinct owners and keep their original slots") {
            var tracker = BackgroundDownloads()
            let first = UsageHistory.AppSlot(hour: 1, session: 10, generation: 0)
            let second = UsageHistory.AppSlot(hour: 2, session: 11, generation: 0)
            let a = socket(51_000, counts: bytes)
            let b = socket(51_001, counts: ByteCounts(bytesIn: 20, bytesOut: 1))
            Check.expectTrue(tracker.update([.init(sockets: [a, b], source: source)],
                                            slot: first, now: midnight - 1).isEmpty)
            Check.expectTrue(tracker.update([.init(sockets: [a, b], source: source)],
                                            slot: second, now: midnight).isEmpty)
            let ended = tracker.update([], slot: nil, now: midnight + 1)
            let records = [close(51_000, owner: "com.example.first", at: midnight + 0.2)!,
                           close(51_001, owner: "com.example.second", at: midnight + 0.4)!]
            Check.expectEqual(ended.count, 2)
            for socket in ended {
                let index = socket.key.localPort - 51_000
                Check.expectEqual(BackgroundDownloads.owner(for: socket, in: records + records), records[index].owner)
                Check.expectEqual(Set(socket.charges.keys.map(\.slot)), Set([first, second]))
                Check.expectEqual(socket.charges[.init(slot: first, source: source)], index == 0 ? a.counts : b.counts)
            }
            Check.expectTrue(tracker.update([], slot: nil, now: midnight + 2).isEmpty)
        }

        Check.test("incorrect lifetimes, interfaces, and ambiguous owners are left under the daemon") {
            var tracker = BackgroundDownloads()
            let slot = UsageHistory.AppSlot(hour: 1, session: 10, generation: 0)
            _ = tracker.update([.init(sockets: [socket(51_000, counts: bytes)], source: source)],
                               slot: slot, now: midnight)
            let ended = tracker.update([], slot: nil, now: midnight + 1)
            guard let socket = ended.first else { return Check.expectTrue(false, "no closed socket") }
            let report = close(51_000, owner: "com.example.first", at: midnight + 0.5)!
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: []))
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [
                close(51_000, owner: "com.example.reused", at: midnight + 0.6, duration: 0.1)!]))
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [
                close(51_000, owner: "com.example.other", at: midnight + 0.5, interface: "en1")!]))
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [
                report, close(51_000, owner: "com.example.other", at: midnight + 0.6)!]))
            Check.expectEqual(BackgroundDownloads.owner(for: socket, in: [report]), "com.example.first")
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [
                close(51_000, owner: "com.example.other", at: midnight + 0.5, local: "192.0.2.5")!]))
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [
                close(51_000, owner: "com.example.other", at: midnight + 0.5, peer: "203.0.113.20")!]))
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [
                report, close(51_000, owner: nil, at: midnight + 0.5)!]))
        }

        Check.test("a socket nettop still lists after it closed is matched by when it last moved bytes") {
            var tracker = BackgroundDownloads()
            let slot = UsageHistory.AppSlot(hour: 1, session: 10, generation: 0)
            _ = tracker.update([.init(sockets: [socket(51_000, counts: bytes)], source: source)], slot: slot, now: midnight)
            for second in 1...2 {
                _ = tracker.update([.init(sockets: [socket(51_000, counts: zero)], source: source)],
                                   slot: slot, now: midnight + Double(second))
            }
            let ended = tracker.update([], slot: nil, now: midnight + 3)
            Check.expectEqual(ended.count, 1)
            let records = [close(51_000, owner: "com.example.first", at: midnight + 0.5)!]
            Check.expectEqual(ended.first.flatMap { BackgroundDownloads.owner(for: $0, in: records) }, "com.example.first")
        }

        Check.test("localhost close captures match both owners when a log start follows the first sample (#785)") {
            let slot = UsageHistory.AppSlot(hour: 1, session: 10, generation: 0)
            let localhost = BackgroundSocket.Address("127.0.0.1")!
            let owners = [51_000: "com.example.first", 51_001: "com.example.second"]
            let sockets = owners.keys.map { port in
                BackgroundSocket(key: .init(pid: 42, interface: "lo0", transport: .tcp, local: localhost,
                                            localPort: port, remotePort: 52_000),
                                 peer: localhost, counts: bytes)
            }

            for (index, capture) in loopbackCloseCaptures.enumerated() {
                var tracker = BackgroundDownloads()
                _ = tracker.update([.init(sockets: sockets, source: source)], slot: slot, now: midnight)
                let ended = tracker.update([], slot: nil, now: midnight + 1)
                let records = capture.compactMap {
                    BackgroundDownloads.CloseRecord.parse(pid: 42, time: midnight + $0.offset, message: $0.message)
                }
                Check.expectEqual(ended.count, 2, "capture \(index + 1)")
                Check.expectEqual(records.count, 2, "capture \(index + 1)")
                for socket in ended {
                    Check.expectEqual(BackgroundDownloads.owner(for: socket, in: records),
                                      owners[socket.key.localPort], "capture \(index + 1), port \(socket.key.localPort)")
                }
            }
        }

        Check.test("a socket key reused by another app inside the slack leaves the bytes under the daemon (#785)") {
            var tracker = BackgroundDownloads()
            let slot = UsageHistory.AppSlot(hour: 1, session: 10, generation: 0)
            _ = tracker.update([.init(sockets: [socket(51_000, counts: bytes)], source: source)], slot: slot, now: midnight)
            let ended = tracker.update([], slot: nil, now: midnight + 1)
            guard let socket = ended.first else { return Check.expectTrue(false, "no closed socket") }
            // One app's connection ends just after the sample, and another's
            // on the same addresses and ports starts 30 ms after it.
            let earlier = close(51_000, owner: "com.example.earlier", at: midnight + 0.02, duration: 5)!
            let later = close(51_000, owner: "com.example.later", at: midnight + 0.5, duration: 0.47)!
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [earlier, later]))
            Check.expectEqual(BackgroundDownloads.owner(for: socket, in: [later]), "com.example.later")
            Check.expectEqual(BackgroundDownloads.owner(for: socket, in: [earlier]), "com.example.earlier")
            // Past the slack, a later connection is a different socket.
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [
                close(51_000, owner: "com.example.later", at: midnight + 0.8, duration: 0.5)!]))
            Check.expectNil(BackgroundDownloads.owner(for: socket, in: [
                close(51_000, owner: "com.example.later", at: midnight + 0.5, duration: 0.35)!]))
        }

        Check.test("a QUIC request that ran over TCP is matched as TCP, as nettop shows it") {
            // A background download's close on macOS 27.2, in a VM (#767).
            let report = BackgroundDownloads.CloseRecord.parse(pid: 446, time: midnight, message: """
                [C12 7D5BDA29-E36C-4B75-A3D3-3A8022E23DF1 Hostname#002fb5f0:443 quic-connection, traffic class: 100, bundle id: com.example.bgprobe, url hash: 312b88bc, attribution: developer] cancelled
                	[C12.1.1.1 5A327167-A82A-492C-9018-C99FE984A7CD 192.168.64.4:55924<->IPv4#30eefcf3:443]
                	Connected Path: satisfied (Path is satisfied), viable, interface: en0, ipv4, dns
                	Privacy Stance: Not Eligible
                	Duration: 14.357s, DNS @0.000s took 0.004s, TCP @0.004s took 0.087s,  took 0.071s
                	bytes in/out: 15125855/2903, packets in/out: 2810/2559, rtt: 0.020s, retransmitted bytes: 0, out-of-order bytes: 504851
                	ecn packets sent/acked/marked/lost: 34/32/0/0
                """)
            Check.expectEqual(report?.key.transport, .tcp)
            Check.expectEqual(report?.key.localPort, 55924)
            Check.expectEqual(report?.key.interface, "en0")
            Check.expectEqual(report?.owner, "com.example.bgprobe")
        }

        Check.test("IPv6 spelling and zone do not change the local address's identity") {
            let report = close(51_000, owner: "com.example.first", at: midnight + 0.5,
                               local: "[2001:0db8:0:0::1%en0]", peer: "IPv6#bead")
            Check.expectEqual(report?.key.local, BackgroundSocket.Address("2001:db8::1"))
        }

        Check.test("a simultaneous collision or samples with no eligible bytes create no credit") {
            var tracker = BackgroundDownloads()
            let slot = UsageHistory.AppSlot(hour: 1, session: 10, generation: 0)
            let a = socket(51_000, counts: bytes)
            _ = tracker.update([.init(sockets: [a], source: source)], slot: slot, now: midnight)
            _ = tracker.update([.init(sockets: [a, a], source: source)], slot: slot, now: midnight + 1)
            _ = tracker.update([.init(sockets: [a], source: nil)], slot: slot, now: midnight + 2)
            Check.expectTrue(tracker.update([], slot: nil, now: midnight + 3).isEmpty)
        }

        Check.test("a socket across more hours than it may span stays whole under the daemon") {
            var tracker = BackgroundDownloads()
            let a = socket(51_000, counts: bytes)
            for hour in 0...BackgroundDownloads.maxCharges {
                _ = tracker.update([.init(sockets: [a], source: source)],
                                   slot: UsageHistory.AppSlot(hour: Int64(hour), session: 10, generation: 0),
                                   now: midnight + Double(hour))
            }
            Check.expectTrue(tracker.update([], slot: nil, now: midnight + 100).isEmpty,
                             "none of it moves, rather than the first hours only")
        }

        Check.test("an app's own copy is found by bundle ID; nsurlsessiond itself never is") {
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: "com.apple.nsurlsessiond"))
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: "com.example.no-such-app-\(UUID().uuidString)"))
            // A service with no app, by its running program and signature.
            // launchd always runs, and is signed com.apple.xpc.launchd.
            Check.expectEqual(AppIdentityResolver.runningProgram(signedAs: "com.apple.xpc.launchd"), "/sbin/launchd")
            Check.expectNil(AppIdentityResolver.runningProgram(signedAs: "com.example.launchd"),
                            "the right name with another signature")
        }

        Check.test("a completed macOS upgrade, named by its bare program name, is matched (#809)") {
            // The shape of the close in #809: the client spelled
            // `softwareupdated`, with no `com.apple.`, and a TCP handshake.
            // Addresses, IDs and hashes are made up; the bytes are the
            // report's 17.8 GB.
            let report = BackgroundDownloads.CloseRecord.parse(pid: 512, time: midnight + 3_600.5, message: """
                [C41 3F2A9C1E-7B44-4D0A-9E61-2C5B8D7A0F13 Hostname#4c1d2e3f:443 tcp, traffic class: 200, bundle id: softwareupdated, url hash: 5e8a1c07, attribution: developer] cancelled
                	[C41.1.1.1 8B0E6D52-1A3C-4F97-B2D8-6E4F1C9A3B70 192.168.1.20:61234<->IPv4#a7b8c9d0:443]
                	Connected Path: satisfied (Path is satisfied), viable, interface: en0[802.11], ipv4, dns
                	Privacy Stance: Not Eligible
                	Duration: 3600.550s, DNS @0.000s took 0.003s, TCP @0.003s took 0.021s, TLS 1.3 took 0.034s
                	bytes in/out: 17803264512/18874368, packets in/out: 12188000/2210000, rtt: 0.012s, retransmitted bytes: 0, out-of-order bytes: 0
                """)
            Check.expectEqual(report?.owner, "softwareupdated")
            Check.expectEqual(report?.key.transport, .tcp)
            Check.expectEqual(report?.key.localPort, 61234)
            Check.expectEqual(report?.key.interface, "en0")

            var tracker = BackgroundDownloads()
            let key = BackgroundSocket.Key(pid: 512, interface: "en0", transport: .tcp,
                                           local: BackgroundSocket.Address("192.168.1.20")!,
                                           localPort: 61234, remotePort: 443)
            let upgrade = BackgroundSocket(key: key, peer: BackgroundSocket.Address("17.253.1.1")!,
                                           counts: ByteCounts(bytesIn: 148_360_537, bytesOut: 157_286))
            for step in 0...120 {
                let slot = UsageHistory.AppSlot(hour: step < 60 ? 1 : 2, session: 10, generation: 0)
                _ = tracker.update([.init(sockets: [upgrade], source: source)], slot: slot, now: midnight + Double(step) * 30)
            }
            let ended = tracker.update([], slot: nil, now: midnight + 3_601)
            Check.expectEqual(ended.count, 1)
            guard let socket = ended.first, let report else { return }
            Check.expectEqual(BackgroundDownloads.owner(for: socket, in: [report]), "softwareupdated")
            Check.expectEqual(socket.charges.count, 2, "its own two hours")
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: "nsurlsessiond"))
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: "nosuchservice\(UInt32.random(in: 0...UInt32.max))"),
                            "a bare name with no program of Apple's")

            // A bare name that isn't a known service of macOS's is kept as
            // the log's label (#898): never resolved as a service, but
            // given a row of its own once matched.
            let other = BackgroundDownloads.CloseRecord.parse(pid: 512, time: midnight + 10, message: """
                [C42 3F2A9C1E-7B44-4D0A-9E61-2C5B8D7A0F14 Hostname#4c1d2e3f:443 tcp, traffic class: 200, bundle id: someclitool, url hash: 5e8a1c08, attribution: developer] cancelled
                \t[C42.1.1.1 8B0E6D52-1A3C-4F97-B2D8-6E4F1C9A3B71 192.168.1.20:61235<->IPv4#a7b8c9d0:443]
                \tConnected Path: satisfied (Path is satisfied), viable, interface: en0[802.11], ipv4, dns
                \tDuration: 10.000s, DNS @0.000s took 0.003s, TCP @0.003s took 0.021s
                \tbytes in/out: 1000/100, packets in/out: 10/2, rtt: 0.012s
                """)
            Check.expectTrue(other != nil, "the close still parses")
            Check.expectEqual(other?.owner, "someclitool", "with its label")
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: "someclitool"))
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: "launchd"),
                            "nor does a bare name of Apple's that isn't a download service")
        }

        Check.test("an asset download's bare label is kept, and only an unambiguous close names it (#898)") {
            // The shape of the closes in #898, from this Mac's log on macOS
            // 27.2: asked for as QUIC, run over TCP, the client spelled
            // `auto-asset-client`. Addresses, IDs and hashes are made up; the
            // bytes are the report's largest close. They're the log's count,
            // which nothing moves: only nettop's measured bytes do.
            let asset = BackgroundDownloads.CloseRecord.parse(pid: 37206, time: midnight + 600, message: """
                [C184 E5A5D679-9CD0-49CD-BDD2-4EAA4217A364 Hostname#392ff483:443 quic-connection, no constrained, bundle id: auto-asset-client, url hash: fd5eade7, attribution: developer] cancelled
                \t[C184.1.1.1 237B2115-5B3F-4319-A8A0-9B216E05F0AF 2001:db8::20.57288<->IPv6#3e8e78b1.443]
                \tConnected Path: satisfied (Path is satisfied), viable, interface: en0[802.11], ipv4, ipv6, dns, uses wifi, LQM: moderate
                \tPrivacy Stance: Not Eligible
                \tDuration: 540.000s, DNS @0.002s took 0.006s, TCP @0.011s took 0.152s,  took 0.075s
                \tbytes in/out: 3945227480/2045, packets in/out: 2700000/130000, rtt: 0.113s, retransmitted bytes: 0, out-of-order bytes: 0
                """)
            Check.expectEqual(asset?.owner, "auto-asset-client")
            Check.expectEqual(asset?.key.transport, .tcp)
            Check.expectEqual(asset?.key.localPort, 57288)

            let unfamiliar = "nmclient-\(UInt32.random(in: 0...UInt32.max))"
            Check.expectEqual(close(51_000, owner: unfamiliar, at: midnight)?.owner, unfamiliar,
                              "any other bare label too")
            Check.expectEqual(close(51_000, owner: "com.example.app", at: midnight)?.owner, "com.example.app")
            Check.expectNil(close(51_000, owner: "<private>", at: midnight)?.owner, "a redacted label is none")
            Check.expectNil(close(51_000, owner: nil, at: midnight)?.owner, "nor is a missing one")

            // The match is as strict as ever: two labels for one socket name
            // neither.
            var tracker = BackgroundDownloads()
            let slot = UsageHistory.AppSlot(hour: 1, session: 10, generation: 0)
            _ = tracker.update([.init(sockets: [socket(51_000, counts: bytes), socket(51_001, counts: bytes)],
                                      source: source)], slot: slot, now: midnight)
            let ended = tracker.update([], slot: nil, now: midnight + 10)
            guard ended.count == 2,
                  let alone = ended.first(where: { $0.key.localPort == 51_000 }),
                  let shared = ended.first(where: { $0.key.localPort == 51_001 }) else {
                return Check.expectTrue(false, "both sockets should have ended")
            }
            let records = [close(51_000, owner: "auto-asset-client", at: midnight + 5),
                           close(51_001, owner: "auto-asset-client", at: midnight + 5),
                           close(51_001, owner: unfamiliar, at: midnight + 5)].compactMap { $0 }
            Check.expectEqual(BackgroundDownloads.owner(for: alone, in: records), "auto-asset-client")
            Check.expectNil(BackgroundDownloads.owner(for: shared, in: records), "ambiguous")
            Check.expectNil(BackgroundDownloads.owner(for: alone, in: records + [close(51_000, owner: "<private>", at: midnight + 5)].compactMap { $0 }),
                            "a redacted close for the same socket could be another client's")
        }

        Check.test("a label nothing is found for gets a row of its own, marked as the log's name (#898)") {
            let unfamiliar = "nmclient-\(UInt32.random(in: 0...UInt32.max))"
            for label in ["auto-asset-client", unfamiliar, "com.example.no-such-app-\(UUID().uuidString)"] {
                // With the real lookups: nothing is found for any of them.
                let client = AppIdentityResolver.backgroundClient(label: label)
                Check.expectEqual(client?.key, BackgroundClient.keyPrefix + label)
                Check.expectEqual(client?.displayName, label, "the log's spelling")
                Check.expectNotNil(client, label)
                Check.expectNil(client?.bundlePath)
                Check.expectEqual(client?.isSystem, true, "beside nsurlsessiond, in the System group")
                Check.expectEqual(client.flatMap { BackgroundClient.label(ofKey: $0.key) }, label)
            }
            // What the resolver finds wins, as before.
            let app = AppIdentity(key: "/Applications/Example.app", displayName: "Example",
                                  bundlePath: "/Applications/Example.app", isSystem: false)
            Check.expectEqual(AppIdentityResolver.backgroundClient(label: "com.example.app", resolve: { _ in app }), app)
            // nsurlsessiond's own labels, and what isn't a label, stay put.
            for label in ["nsurlsessiond", "com.apple.nsurlsessiond", "<private>", "", "a b", "../x", "a..b"] {
                Check.expectNil(AppIdentityResolver.backgroundClient(label: label, resolve: { _ in nil }), label)
            }
            // A label's key is never an app's, a program's or the VMs'.
            Check.expectNil(BackgroundClient.label(ofKey: "/usr/libexec/nsurlsessiond"))
            Check.expectNil(BackgroundClient.label(ofKey: VirtualMachines.key))
        }

        Check.test("the bare name resolves to Apple's own updater, running or not (#809)") {
            // macOS's launchd job says where its updater is (in Software
            // Update.app on macOS 26 and 27).
            let job = NSDictionary(contentsOfFile: "/System/Library/LaunchDaemons/com.apple.softwareupdated.plist")
            guard let updater = job?["Program"] as? String ?? (job?["ProgramArguments"] as? [String])?.first
            else { return Check.expectTrue(false, "no softwareupdated job on this Mac") }
            Check.expectEqual(AppIdentityResolver.systemJobProgram(label: "com.apple.softwareupdated"), updater,
                              "found from its job, as when it isn't running")
            // What's running is given, not read: another test run on this
            // Mac (a CI slot, a worktree's pre-push) may have its stand-in
            // running just now, and then rightly nobody owns the name.
            Check.expectEqual(AppIdentityResolver.appleService(named: "softwareupdated", running: []), updater,
                              "with none running")
            let apple = AppIdentityResolver.runningPrograms(named: "softwareupdated")
                .filter { AppIdentityResolver.isApple(pid: $0.pid) }
            Check.expectEqual(AppIdentityResolver.appleService(named: "softwareupdated", running: apple), updater,
                              "with only Apple's running, whichever they are")
            // backgroundOwner reads the bare name only for the services listed.
            Check.expectTrue(AppIdentityResolver.bareServiceNames.contains("softwareupdated"))
            Check.expectNil(AppIdentityResolver.systemJobProgram(label: "com.apple.nosuchservice"))
        }

        Check.test("a program that isn't Apple's never owns a bare name, even signed as Apple's ID (#809)") {
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("bare-owner-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let source = work.appendingPathComponent("wait.c")
            try? "#include <unistd.h>\nint main(void) { sleep(60); return 0; }\n"
                .write(to: source, atomically: true, encoding: .utf8)

            /// A program built here, named `name` and signed (ad hoc) with
            /// Apple's identifier for it, left running. It quits by itself
            /// within a minute, and every one started is stopped below.
            var started: [Process] = []
            defer {
                for task in started where task.isRunning { task.terminate() }
                for task in started { task.waitUntilExit() }
            }
            func impostor(_ name: String) -> Process? {
                let path = work.appendingPathComponent(name).path
                guard run("/usr/bin/xcrun", ["clang", source.path, "-o", path]) == 0,
                      run("/usr/bin/codesign", ["-f", "-s", "-", "-i", "com.apple.\(name)", path]) == 0
                else { return nil }
                let task = Process()
                task.executableURL = URL(fileURLWithPath: path)
                guard (try? task.run()) != nil else { return nil }
                started.append(task)
                return task
            }
            let unique = "nmimpostor\(UInt32.random(in: 0...UInt32.max))"
            guard let updater = impostor("softwareupdated"), impostor(unique) != nil
            else { return Check.expectTrue(false, "could not build and run the stand-in programs") }
            let fake = work.appendingPathComponent("softwareupdated").path

            Check.expectEqual(AppIdentityResolver.signingIdentifier(pid: updater.processIdentifier),
                              "com.apple.softwareupdated", "the stand-in claims Apple's identifier")
            Check.expectFalse(AppIdentityResolver.isSigned(pid: updater.processIdentifier, as: "com.apple.softwareupdated"))
            Check.expectFalse(AppIdentityResolver.isApple(pid: updater.processIdentifier))
            Check.expectTrue(AppIdentityResolver.isApple(pid: 1), "launchd is Apple's")
            Check.expectTrue(AppIdentityResolver.runningProgram(signedAs: "com.apple.softwareupdated") != fake)
            // While it runs, the download could be its or Apple's updater's:
            // nobody is the owner.
            Check.expectNil(AppIdentityResolver.appleService(named: "softwareupdated"))
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: "softwareupdated"))
            // With no program of Apple's by that name at all, nothing is.
            Check.expectNil(AppIdentityResolver.runningProgram(signedAs: "com.apple.\(unique)"))
            Check.expectNil(AppIdentityResolver.appleService(named: unique))
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: unique))
            Check.expectNil(AppIdentityResolver.backgroundOwner(bundleID: "com.apple.\(unique)"))

            // A job that isn't macOS's own, starting it, isn't trusted either.
            let jobs = work.appendingPathComponent("jobs")
            try? FileManager.default.createDirectory(at: jobs, withIntermediateDirectories: true)
            (["Label": "com.apple.\(unique)", "ProgramArguments": [work.appendingPathComponent(unique).path]] as NSDictionary)
                .write(to: jobs.appendingPathComponent("com.apple.\(unique).plist"), atomically: true)
            Check.expectNil(AppIdentityResolver.systemJobProgram(label: "com.apple.\(unique)", folders: [jobs.path]))
        }
    }

    Check.suite("Background URLSession — Usage History") {
        Check.test("reassignment preserves direction totals and the exact original network and hour") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("background-history-\(UUID()).sqlite")
            defer {
                for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
            }
            let history = UsageHistory(databaseURL: url, calendar: calendar)
            let daemon = AppIdentity(key: source, displayName: "nsurlsessiond", bundlePath: nil, isSystem: true)
            let owner = AppIdentity(key: "/Applications/Example.app", displayName: "Example",
                                    bundlePath: "/Applications/Example.app", isSystem: false)
            func network(_ id: String) -> NetworkFingerprint {
                NetworkFingerprint(id: id, kind: .wifi, gatewayMAC: id, defaultLabel: id,
                                   isExpensive: false, isConstrained: false)
            }
            func record(_ time: Date) -> UsageHistory.AppSlot {
                history.recordInterface(bytesIn: 170, bytesOut: 15, now: time)
                return history.recordAppSample([(daemon, 170, 15)], servers: [:],
                                               localBytesIn: 0, localBytesOut: 0,
                                               backgroundDownloads: nil, now: time)!
            }
            func report(_ time: Date) -> HistoryReport {
                history.report(for: HistoryPeriod(scale: .day, containing: time, calendar: calendar))
            }
            let boundary = calendar.startOfDay(for: midnight)
            history.join(network("first"), label: "first", switched: false, now: boundary - 1)
            let first = record(boundary - 1)
            history.flush(now: boundary - 1)
            history.join(network("second"), label: "second", switched: true, now: boundary)
            let second = record(boundary)
            history.recordBackgroundOwner(owner, charges: [
                .init(slot: first, source: source): bytes,
                .init(slot: second, source: source): ByteCounts(bytesIn: 30, bytesOut: 4),
            ])
            let before = report(boundary - 1)
            let after = report(boundary)
            Check.expectEqual(before.appRowsForTest("Example"), ByteCounts(bytesIn: 100, bytesOut: 10))
            Check.expectEqual(after.appRowsForTest("Example"), ByteCounts(bytesIn: 30, bytesOut: 4))
            Check.expectEqual(before.systemRows.first?.total, 75)
            Check.expectEqual(after.systemRows.first?.total, 151)
            Check.expectEqual([before.total, after.total], [185, 185])
            Check.expectEqual(before.networks.map(\.id), ["first"])
            Check.expectEqual(after.networks.map(\.id), ["second"])

            history.recordBackgroundOwner(owner, charges: [
                .init(slot: second, source: source): ByteCounts(bytesIn: 160, bytesOut: 1)])
            Check.expectEqual(report(boundary).appRowsForTest("Example"), ByteCounts(bytesIn: 30, bytesOut: 4))
            history.clear(now: boundary)
            _ = record(boundary)
            history.recordBackgroundOwner(owner, charges: [.init(slot: second, source: source): bytes])
            Check.expectTrue(report(boundary).apps.isEmpty, "a correction from before Clear History was applied")
        }

        Check.test("an upgrade's bytes move to Software Update in their own hour, the total unchanged (#809)") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("background-upgrade-\(UUID()).sqlite")
            defer {
                for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
            }
            // Resolved as with none running, for the reason above.
            guard let path = AppIdentityResolver.appleService(named: "softwareupdated", running: [])
            else { return Check.expectTrue(false, "softwareupdated didn't resolve") }
            let updater = AppIdentityResolver.identity(forExecutablePath: path, fallbackName: "softwareupdated")
            Check.expectFalse(updater.key == source)
            let history = UsageHistory(databaseURL: url, calendar: calendar)
            let daemon = AppIdentity(key: source, displayName: "nsurlsessiond", bundlePath: nil, isSystem: true)
            let hour = calendar.startOfDay(for: midnight) + 3_600
            history.join(NetworkFingerprint(id: "home", kind: .wifi, gatewayMAC: "home", defaultLabel: "home",
                                            isExpensive: false, isConstrained: false),
                         label: "home", switched: false, now: hour)
            history.recordInterface(bytesIn: 9_000, bytesOut: 90, now: hour)
            let slot = history.recordAppSample([(daemon, 9_000, 90)], servers: [:], localBytesIn: 0, localBytesOut: 0,
                                               backgroundDownloads: nil, now: hour)!
            history.recordBackgroundOwner(updater, charges: [
                .init(slot: slot, source: source): ByteCounts(bytesIn: 8_900, bytesOut: 89)])
            let report = history.report(for: HistoryPeriod(scale: .day, containing: hour, calendar: calendar))
            let moved = (report.apps + report.systemRows).first { $0.id == updater.key }
            Check.expectEqual(moved.map { ByteCounts(bytesIn: $0.bytesIn, bytesOut: $0.bytesOut) },
                              ByteCounts(bytesIn: 8_900, bytesOut: 89))
            Check.expectEqual(report.total, 9_090)
            Check.expectEqual(report.networks.map(\.id), ["home"])
        }

        Check.test("labels' bytes move to rows of their own, exactly what leaves nsurlsessiond (#898)") {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("background-labels-\(UUID()).sqlite")
            defer {
                for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
            }
            // Resolved as with none running, as in #809's test.
            guard let path = AppIdentityResolver.appleService(named: "softwareupdated", running: [])
            else { return Check.expectTrue(false, "softwareupdated didn't resolve") }
            let updater = AppIdentityResolver.identity(forExecutablePath: path, fallbackName: "softwareupdated")
            let unfamiliar = "nmclient-\(UInt32.random(in: 0...UInt32.max))"
            let history = UsageHistory(databaseURL: url, calendar: calendar)
            let daemon = AppIdentity(key: source, displayName: "nsurlsessiond", bundlePath: nil, isSystem: true)
            let hour = calendar.startOfDay(for: midnight) + 7_200
            history.join(NetworkFingerprint(id: "home", kind: .wifi, gatewayMAC: "home", defaultLabel: "home",
                                            isExpensive: false, isConstrained: false),
                         label: "home", switched: false, now: hour)
            history.recordInterface(bytesIn: 10_000, bytesOut: 1_000, now: hour)
            guard let slot = history.recordAppSample([(daemon, 10_000, 1_000)], servers: [:], localBytesIn: 0,
                                                     localBytesOut: 0, backgroundDownloads: nil, now: hour)
            else { return Check.expectTrue(false, "no slot") }

            // Four of the daemon's sockets, closed: two labels nothing is
            // found for, Software Update's, and one two closes claim.
            let measured: [Int: ByteCounts] = [
                52_000: ByteCounts(bytesIn: 4_000, bytesOut: 40),
                52_001: ByteCounts(bytesIn: 2_500, bytesOut: 25),
                52_002: ByteCounts(bytesIn: 1_000, bytesOut: 10),
                52_003: ByteCounts(bytesIn: 500, bytesOut: 5),
            ]
            var tracker = BackgroundDownloads()
            _ = tracker.update([.init(sockets: measured.map { socket($0.key, counts: $0.value) }, source: source)],
                               slot: slot, now: hour)
            let ended = tracker.update([], slot: nil, now: hour + 10)
            Check.expectEqual(ended.count, 4)
            let records = [close(52_000, owner: "auto-asset-client", at: hour + 5),
                           close(52_001, owner: unfamiliar, at: hour + 5),
                           close(52_002, owner: "softwareupdated", at: hour + 5),
                           close(52_003, owner: "auto-asset-client", at: hour + 5),
                           close(52_003, owner: unfamiliar, at: hour + 5)].compactMap { $0 }
            let matched = ended.compactMap { socket in
                BackgroundDownloads.owner(for: socket, in: records).map { ($0, socket) }
            }
            Check.expectEqual(matched.map(\.1.key.localPort).sorted(), [52_000, 52_001, 52_002],
                              "the ambiguous socket isn't matched")
            history.recordBackgroundClients(matched, resolve: { label in
                AppIdentityResolver.backgroundClient(label: label, resolve: {
                    $0 == "softwareupdated" ? updater : AppIdentityResolver.backgroundOwner(bundleID: $0)
                })
            })

            let report = history.report(for: HistoryPeriod(scale: .day, containing: hour, calendar: calendar))
            func counts(_ key: String) -> ByteCounts? {
                (report.apps + report.systemRows).first { $0.id == key }
                    .map { ByteCounts(bytesIn: $0.bytesIn, bytesOut: $0.bytesOut) }
            }
            let asset = BackgroundClient.key(label: "auto-asset-client")
            let other = BackgroundClient.key(label: unfamiliar)
            Check.expectEqual(counts(asset), measured[52_000])
            Check.expectEqual(counts(other), measured[52_001])
            Check.expectEqual(counts(updater.key), measured[52_002], "Software Update's own row, as before")
            Check.expectEqual(report.systemRows.first { $0.id == asset }?.displayName, "auto-asset-client")
            // Exactly what the label rows and Software Update gained left
            // nsurlsessiond; the ambiguous socket's bytes stay with it.
            var moved = ByteCounts(bytesIn: 0, bytesOut: 0)
            for key in [asset, other, updater.key] { if let gained = counts(key) { moved += gained } }
            Check.expectEqual(moved, ByteCounts(bytesIn: 7_500, bytesOut: 75))
            Check.expectEqual(counts(source), ByteCounts(bytesIn: 10_000 - moved.bytesIn, bytesOut: 1_000 - moved.bytesOut))
            Check.expectEqual(report.total, 11_000, "the total is unchanged")
            Check.expectEqual(report.networks.map(\.id), ["home"], "on its own network")
            Check.expectEqual(report.bins.firstIndex { !$0.byKind.isEmpty }, 2, "in its own hour")

            // The CSV says which lines are labels.
            let csv = history.exportCSV(for: HistoryPeriod(scale: .day, containing: hour, calendar: calendar))
            Check.expectTrue(csv.contains(",auto-asset-client (background download),4000,40,"), csv)
            Check.expectTrue(csv.contains(",\(unfamiliar) (background download),2500,25,"), csv)
        }

        Check.test("a rolled-back sample cannot debit an earlier row in the same hour") {
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("background-rollback-\(UUID()).sqlite")
            defer {
                for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
            }
            let history = UsageHistory(databaseURL: url)
            let daemon = AppIdentity(key: source, displayName: "nsurlsessiond", bundlePath: nil, isSystem: true)
            let owner = AppIdentity(key: "/Applications/Example.app", displayName: "Example",
                                    bundlePath: "/Applications/Example.app", isSystem: false)
            let time = Calendar.current.startOfDay(for: Date()) + 60
            history.recordApps([(daemon, 170, 15)], now: time)
            history.flush(now: time)

            do {
                let connection = try SQLiteDatabase(url: url)
                try connection.execute("""
                    CREATE TRIGGER fail_sample BEFORE INSERT ON app_traffic WHEN NEW.bytes_in = 42
                    BEGIN SELECT RAISE(ABORT, 'test rollback'); END;
                    """)
                let slot = history.recordAppSample([(daemon, 42, 1)], servers: [:], localBytesIn: 0,
                                                   localBytesOut: 0, backgroundDownloads: nil, now: time + 1)
                guard let slot else { return Check.expectTrue(false, "no slot for the failed sample") }
                history.flush(now: time + 1)
                try connection.execute("DROP TRIGGER fail_sample")

                history.recordBackgroundOwner(owner, charges: [
                    .init(slot: slot, source: source): ByteCounts(bytesIn: 42, bytesOut: 1),
                ])
                let report = history.report(for: HistoryPeriod(scale: .day, containing: time))
                Check.expectEqual(report.systemRows.first?.total, 185)
                Check.expectTrue(report.apps.isEmpty, "the failed sample debited earlier traffic")
            } catch {
                Check.expectTrue(false, "could not set up rollback fixture: \(error)")
            }
        }
    }
}

private extension HistoryReport {
    func appRowsForTest(_ name: String) -> ByteCounts? {
        apps.first { $0.displayName == name }.map { ByteCounts(bytesIn: $0.bytesIn, bytesOut: $0.bytesOut) }
    }
}

private func run(_ program: String, _ arguments: [String]) -> Int32 {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: program)
    task.arguments = arguments
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    do { try task.run() } catch { return -1 }
    task.waitUntilExit()
    return task.terminationStatus
}
