import FilterProtocol
import FirewallPolicy
import Foundation
import Network
import NetworkExtension
@testable import NetworkMonitorCore
@testable import ServerDirectory
import SQLite3
import SwiftUI
import SystemExtensions

func runFilterTests() {
    Check.suite("Content filter — what it reports") {

        Check.test("reports survive the trip from the filter to the app") {
            let report = FlowReport(address: "52.112.0.1", port: 443, hostname: "teams.microsoft.com",
                                    pid: 321, time: Date(timeIntervalSince1970: 1_800_000_000))
            Check.expectEqual(FlowReport.decode(FlowReport.encode([report])), [report])
            Check.expectEqual(FlowReport.decode(Data("not json".utf8)), [])
        }

        Check.test("the byte-count probe is off unless sent, and a policy from before it reads it as off (#786)") {
            Check.expectFalse(FirewallPolicy().measuresFlowBytes)
            let old = Data(#"{"mode":"anywhere","rules":[],"onHotspot":false}"#.utf8)
            Check.expectEqual(FirewallPolicy.decode(old)?.measuresFlowBytes, false)
            let on = FirewallPolicy(measuresFlowBytes: true)
            Check.expectEqual(FirewallPolicy.decode(on.encoded())?.measuresFlowBytes, true)
            Check.expectEqual(FirewallPolicy.decode(on.encoded()), on)
        }

        Check.test("downloads are credited with the filter on, with no switch, and apart from the log (#821)") {
            // Every policy the app sends credits them, the log off.
            let policy = FirewallPolicy()
            Check.expectTrue(policy.creditsFilterDownloads)
            Check.expectFalse(policy.measuresFlowBytes)
            Check.expectEqual(FirewallPolicy.decode(policy.encoded())?.creditsFilterDownloads, true)
            // An app from before them sends none, and gets none.
            let legacy = FirewallPolicy.decode(Data(#"{"mode":"anywhere","rules":[],"measuresFlowBytes":true}"#.utf8))
            Check.expectEqual(legacy?.creditsFilterDownloads, false)
            Check.expectEqual(legacy?.measuresFlowBytes, true)
        }

        Check.test("a named outbound UDP/443 placeholder can carry a download (#821)") {
            Check.expectEqual(DownloadPeer(address: "::", port: "443", hostname: "speed.cloudflare.com",
                                           outboundUDP: true), .namedPlaceholder)
            Check.expectTrue(DownloadPeer(address: "::", port: "443", hostname: "WWW.Example.CO.UK.",
                                          outboundUDP: true).isEligible)
            Check.expectTrue(DownloadPeer(address: "1.1.1.1", port: "443", hostname: nil,
                                          outboundUDP: false).isEligible)
        }

        Check.test("LAN, missing peers and unrelated placeholder flows are excluded (#821)") {
            for address in ["192.168.0.5", "10.0.0.2", "127.0.0.1", "::1", "fd00::1", "fe80::1%en0", "0.0.0.0"] {
                Check.expectEqual(DownloadPeer(address: address, port: "443", hostname: "device.example.com",
                                               outboundUDP: true, namedPlaceholderAtOpen: true), .local, address)
            }
            for name in [nil, "", "localhost", "printer.local", "router.home.arpa", "a.invalid",
                         "intranet.corp", "a.onion", "1.2.3.4", "host..com", "host-.com", "com"] {
                Check.expectFalse(DownloadPeer(address: "::", port: "443", hostname: name,
                                               outboundUDP: true).isEligible, name ?? "no name")
            }
            Check.expectFalse(DownloadPeer(address: "::", port: "443", hostname: "example.com",
                                           outboundUDP: false).isEligible)
            Check.expectFalse(DownloadPeer(address: "::", port: "53", hostname: "example.com",
                                           outboundUDP: true, namedPlaceholderAtOpen: true).isEligible)
            Check.expectFalse(DownloadPeer(address: nil, port: nil, hostname: "example.com",
                                           outboundUDP: true, namedPlaceholderAtOpen: true).isEligible)
        }

        Check.test("a report omitting its name can use evidence from the same opening flow (#821)") {
            Check.expectTrue(DownloadPeer(address: "::", port: "443", hostname: nil,
                                          outboundUDP: true, namedPlaceholderAtOpen: true).isEligible)
            // An empty name is no name: the name seen at opening still holds.
            Check.expectTrue(DownloadPeer(address: "::", port: "443", hostname: "",
                                          outboundUDP: true, namedPlaceholderAtOpen: true).isEligible)
            Check.expectFalse(DownloadPeer(address: "::", port: "443", hostname: "",
                                           outboundUDP: true).isEligible)
            Check.expectFalse(DownloadPeer(address: "::", port: "443", hostname: "router.home.arpa",
                                           outboundUDP: true, namedPlaceholderAtOpen: true).isEligible)
        }

        // audit_token_t is eight 32-bit words; the process ID is the sixth.
        Check.test("reads the process ID from an audit token") {
            var words: [UInt32] = [1, 2, 3, 4, 5, 4242, 7, 8]
            let token = Data(bytes: &words, count: words.count * 4)
            Check.expectEqual(FlowReport.pid(fromAuditToken: token), 4242)
            Check.expectEqual(FlowReport.pid(fromAuditToken: Data([1, 2, 3])), 0)
            Check.expectEqual(FlowReport.pid(fromAuditToken: nil), 0)
        }

        Check.test("only NetworkMonitor's team may connect to the filter") {
            Check.expectTrue(FilterIdentity.appRequirement.contains("GRQKG7M8CL"))
            Check.expectTrue(FilterIdentity.machServiceName.hasPrefix(FilterIdentity.teamIdentifier + "."))
        }

        // #142: a name per build, under the app group, as both ends read it.
        Check.test("each build's filter has a service name of its own") {
            let name = FilterIdentity.machServiceName(build: "89")
            Check.expectEqual(name, "GRQKG7M8CL.com.kevinabouhanna.NetworkMonitor.Filter.89")
            Check.expectTrue(name.hasPrefix(FilterIdentity.appGroup + "."), "under the app group")
            Check.expectTrue(FilterIdentity.machServiceName(build: "89") != FilterIdentity.machServiceName(build: "90"))
            let info: [String: Any] = ["NetworkExtension": ["NEMachServiceName": name]]
            Check.expectEqual(FilterIdentity.machServiceName(inInfo: info), name)
            Check.expectEqual(FilterIdentity.machServiceName(inInfo: nil), FilterIdentity.machServiceName,
                              "a filter without a stamped name")
        }
    }

    Check.suite("Content filter — noticing it has gone quiet (#272)") {

        Check.test("tests only after two quiet minutes, and not while reports come") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var watchdog = FilterWatchdog(now: start)
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(119)), .none)
            watchdog.heard(at: start.addingTimeInterval(100))
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(200)), .none)
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(220)), .probe)
        }

        Check.test("a report after the test ends it") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var watchdog = FilterWatchdog(now: start)
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(120)), .probe)
            watchdog.heard(at: start.addingTimeInterval(121))
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(140)), .none)
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(240)), .none)
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(241)), .probe)
        }

        Check.test("silence: reconnect, then a warning, and it goes on testing (#1096)") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var watchdog = FilterWatchdog(now: start)
            var now = start
            for _ in 0..<10 {
                now += 120
                Check.expectEqual(watchdog.tick(at: now), .probe)
                Check.expectEqual(watchdog.tick(at: now.addingTimeInterval(5)), .none)
                now += 10
                Check.expectEqual(watchdog.tick(at: now), .reconnect)
                now += 10
                Check.expectEqual(watchdog.tick(at: now), .warn)
            }
        }

        Check.test("a refused test connection isn't \"no network\" on a Mac with an address (#1097)") {
            Check.expectEqual(FilterWatchdog.failed(EHOSTUNREACH, hasAddress: true), .refused)
            Check.expectEqual(FilterWatchdog.failed(EHOSTUNREACH, hasAddress: false), .noNetwork)
            Check.expectEqual(FilterWatchdog.failed(ENETUNREACH, hasAddress: true), .noNetwork)
            Check.expectEqual(FilterWatchdog.failed(ENETDOWN, hasAddress: true), .noNetwork)
        }

        Check.test("a test that can't start, with no network, counts for nothing") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var watchdog = FilterWatchdog(now: start)
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(120)), .probe)
            watchdog.probeCouldNotStart(at: start.addingTimeInterval(120))
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(135)), .none)
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(240)), .probe)
        }

        // Refused every time, as in #1096, with the filter's answer to each.
        func refuse(_ watchdog: inout FilterWatchdog, at now: Date, run: String = "7.1",
                    phase: FilterStatus.Phase = .running, lastReport: Date? = nil) {
            Check.expectEqual(watchdog.tick(at: now), .probe)
            watchdog.refused(watchdog.test, status: FilterStatus(run: run, phase: phase, lastReport: lastReport), at: now)
        }

        Check.test("refused three times in a row while the filter runs, it's said, until a report (#1106)") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var watchdog = FilterWatchdog(now: start)
            var said = 0
            for time in 1...30 {
                let before = watchdog.isRefused
                refuse(&watchdog, at: start.addingTimeInterval(Double(time) * 120))
                Check.expectEqual(watchdog.isRefused, time >= 3, "refusal \(time)")
                if watchdog.isRefused, !before { said += 1 }
            }
            Check.expectEqual(said, 1, "said once, not at every test")
            watchdog.heard(at: start.addingTimeInterval(3601))
            Check.expectFalse(watchdog.isRefused, "a report ends it")
        }

        Check.test("no network, another start or a long sleep: the count starts again (#1106)") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            func afterTwo(_ change: (inout FilterWatchdog) -> Void, run: String = "7.1", third: Double = 360) -> Bool {
                var watchdog = FilterWatchdog(now: start)
                refuse(&watchdog, at: start.addingTimeInterval(120))
                refuse(&watchdog, at: start.addingTimeInterval(240))
                change(&watchdog)
                refuse(&watchdog, at: start.addingTimeInterval(third), run: run)
                return watchdog.isRefused
            }
            Check.expectTrue(afterTwo { _ in })
            Check.expectFalse(afterTwo { $0.probeCouldNotStart(at: start.addingTimeInterval(240)) }, "no network")
            Check.expectFalse(afterTwo({ _ in }, run: "7.2"), "another start")
            Check.expectFalse(afterTwo({ _ in }, third: 4000), "asleep in between")
        }

        Check.test("an answer about an earlier test changes nothing (#1106)") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let running = FilterStatus(run: "7.1", phase: .running)
            var watchdog = FilterWatchdog(now: start)
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(120)), .probe)
            let first = watchdog.test
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(130)), .reconnect)
            watchdog.refused(first, status: running, at: start.addingTimeInterval(135))
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(140)), .warn, "it goes on as if it hadn't come")
            let before = watchdog
            watchdog.refused(first, status: running, at: start.addingTimeInterval(141))
            watchdog.refused(nil, status: running, at: start.addingTimeInterval(141))
            Check.expectEqual(watchdog, before, "with no test under way")
        }

        Check.test("not running, or its reports lost: reconnect, then a warning (#1106)") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            for (phase, flow) in [(FilterStatus.Phase.stopped, nil), (.running, start.addingTimeInterval(100))] as [(FilterStatus.Phase, Date?)] {
                var watchdog = FilterWatchdog(now: start)
                refuse(&watchdog, at: start.addingTimeInterval(120), phase: phase, lastReport: flow)
                Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(130)), .reconnect, "\(phase)")
                watchdog.refused(watchdog.test, status: FilterStatus(run: "7.1", phase: phase, lastReport: flow),
                                 at: start.addingTimeInterval(130))
                Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(140)), .warn, "\(phase)")
                Check.expectFalse(watchdog.isRefused, "\(phase)")
            }
            // One the app did hear of isn't missing.
            var watchdog = FilterWatchdog(now: start)
            refuse(&watchdog, at: start.addingTimeInterval(120), lastReport: start.addingTimeInterval(-1))
            Check.expectEqual(watchdog.tick(at: start.addingTimeInterval(130)), .none)
        }

        Check.test("one test starts unreported and its retry is refused: still a warning, every time (#1106)") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var watchdog = FilterWatchdog(now: start)
            for round in 0..<3 {
                let now = start.addingTimeInterval(Double(round) * 140 + 120)
                Check.expectEqual(watchdog.tick(at: now), .probe)
                watchdog.probeStarted()
                Check.expectEqual(watchdog.tick(at: now.addingTimeInterval(10)), .reconnect)
                watchdog.refused(watchdog.test, status: FilterStatus(run: "7.1", phase: .running), at: now.addingTimeInterval(10))
                Check.expectEqual(watchdog.tick(at: now.addingTimeInterval(20)), .warn, "round \(round)")
            }
        }

        Check.test("the test connection is the app's own, never the person's") {
            Check.expectTrue(FilterWatchdog.isProbe(address: "192.0.2.1", port: 9, pid: getpid()))
            Check.expectFalse(FilterWatchdog.isProbe(address: "192.0.2.1", port: 9, pid: 1))
            Check.expectFalse(FilterWatchdog.isProbe(address: "192.0.2.1", port: 443, pid: getpid()))
            Check.expectFalse(FilterWatchdog.isProbe(address: "1.1.1.1", port: 9, pid: getpid()))
        }
    }

    Check.suite("Content filter — the network after an update (#278)") {

        Check.test("three unanswered checks in a row switch the filter off and on") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var check = UpdateGuard(now: start)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(5)), .keepChecking)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(10)), .keepChecking)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(15)), .restart)
        }

        Check.test("an answer in between starts the count over") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var check = UpdateGuard(now: start)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(5)), .keepChecking)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(10)), .keepChecking)
            Check.expectEqual(check.checked(true, at: start.addingTimeInterval(15)), .keepChecking)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(20)), .keepChecking)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(25)), .keepChecking)
        }

        Check.test("no network to ask counts for nothing, and two quiet minutes end it") {
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            var check = UpdateGuard(now: start)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(5)), .keepChecking)
            Check.expectEqual(check.checked(false, at: start.addingTimeInterval(10)), .keepChecking)
            Check.expectEqual(check.checked(nil, at: start.addingTimeInterval(15)), .keepChecking)
            Check.expectEqual(check.checked(true, at: start.addingTimeInterval(119)), .keepChecking)
            Check.expectEqual(check.checked(true, at: start.addingTimeInterval(120)), .done)
        }

        Check.test("its own probes stay out of its lists (#871)") {
            Check.expectTrue(UpdateGuard.isProbe(address: "9.9.9.9", port: 443, pid: getpid()))
            Check.expectFalse(UpdateGuard.isProbe(address: "9.9.9.9", port: 443, pid: 1), "another app's")
            Check.expectFalse(UpdateGuard.isProbe(address: "9.9.9.9", port: 53, pid: getpid()))
        }

        Check.test("tells no network from broken lookups without the local network (#871)") {
            // Public addresses by number: no lookup needed, and nothing macOS
            // counts as the local network, so it never asks about it.
            Check.expectFalse(UpdateGuard.probes.isEmpty)
            for probe in UpdateGuard.probes {
                Check.expectNotNil(Network.IPv4Address(probe.address), "\(probe.address) isn't an address")
                let first = probe.address.split(separator: ".").first.flatMap { Int($0) } ?? 0
                Check.expectFalse([10, 127, 169, 172, 192].contains(first), "\(probe.address) is local")
            }
        }

        if !Check.skipsLiveTests {
            Check.test("the internet answers on this Mac, by number (#871)") {
                let done = DispatchSemaphore(value: 0)
                let answer = Box<Bool>()
                UpdateGuard.internetAnswers { answer.set($0); done.signal() }
                guard done.wait(timeout: .now() + 6) == .success else {
                    Check.expectTrue(false, "no answer in 6 s")
                    return
                }
                Check.expectEqual(answer.value, true)
            }
        }
    }

    Check.suite("Content filter — companies from server names") {

        func company(_ hostname: String) -> Company? { Company.named(byHostname: hostname) }

        // The point of #128: a name says whose server it is, wherever it's hosted.
        Check.test("a name says whose server it is") {
            Check.expectEqual(company("api.slack.com")?.name, "Slack")
            Check.expectEqual(company("edge-star-mini-shv-01.facebook.com")?.name, "Meta")
            Check.expectEqual(company("scontent.cdninstagram.com")?.name, "Meta")
            Check.expectEqual(company("www.googleapis.com")?.name, "Google")
            Check.expectEqual(company("api.figma.com")?.name, "Figma", "an unknown domain names itself")
            Check.expectEqual(company("api.figma.com")?.isHost, false)
            Check.expectEqual(company("dns.google")?.name, "Google", "a brand's own top-level domain")
            Check.expectEqual(company("http-intake.logs.us5.datadoghq.com")?.name, "Datadog")
            // Seen on Kevin's Mac in 1.14.0, each under a domain's name of its own.
            Check.expectEqual(company("slackb.com")?.name, "Slack")
            Check.expectEqual(company("x.raycast-releases.com")?.name, "Raycast")
            Check.expectEqual(company("a-cdn.claudeusercontent.com")?.name, "Anthropic")
            Check.expectEqual(company("proxy.googlezip.net")?.name, "Google")
        }

        Check.test("well-known sites are called what they call themselves (#1041)") {
            for (host, name) in ["edition.cnn.com": "CNN", "www.bbc.co.uk": "BBC", "static.files.bbc.com": "BBC",
                                 "i.guim.theguardian.com": "The Guardian", "cdn.nytimes.com": "The New York Times",
                                 "ebay.de": "eBay", "figma.com": "Figma", "notcnn.com": "Notcnn",
                                 "ing.dk": "Ing", "www.ft.dk": "Ft"] {
                Check.expectEqual(company(host)?.name, name, host)
            }
            let names = Array(SiteNames.written.values)
            Check.expectEqual(Set(names).count, names.count, "two sites with one name")
            for (label, name) in SiteNames.written {
                Check.expectEqual(label, label.lowercased())
                Check.expectTrue(name != SiteNames.plain(label), "\(name) needs no entry")
            }
        }

        Check.test("a rule made when CNN was called Cnn still holds (#1041)") {
            let old = Data(#"{"subject":"company","key":"Cnn","title":"Cnn","action":"block"}"#.utf8)
            let rule = try? JSONDecoder().decode(FirewallRule.self, from: old)
            Check.expectEqual(rule?.key, company("cnn.com")?.key)
            Check.expectEqual(rule?.title, "CNN")
            Check.expectEqual(rule?.action, .block)
            Check.expectNil(rule?.appKey)
            if let rule, let again = try? JSONDecoder().decode(FirewallRule.self, from: JSONEncoder().encode(rule)) {
                Check.expectEqual(again, rule)
            } else { Check.expectTrue(false, "didn't read back") }
            let app = Data(#"{"subject":"app","key":"Cnn","title":"Cnn","action":"block"}"#.utf8)
            Check.expectEqual((try? JSONDecoder().decode(FirewallRule.self, from: app))?.key, "Cnn", "an app's is its own")
        }

        Check.test("a company has one key, by its site's name or its network's owner (#1047)") {
            for owner in ["NVIDIA Corporation", "Nvidia Corporation"] {
                Check.expectEqual(Company.owning(asn: 398037, registeredName: owner).key, company("nvidia.com")?.key, owner)
            }
            Check.expectEqual(Company.owning(asn: 1, registeredName: "PayPal, Inc.").key, company("paypal.com")?.key)
        }

        Check.test("two rules that became one keep the newest, in the app and the filter (#1047)") {
            let rules = #"[{"subject":"company","key":"PayPal","title":"PayPal","action":"block"},{"subject":"company","key":"Paypal","title":"Paypal","action":"allow"}]"#
            let suite = "NetworkMonitorTests.merged-rules"
            guard let defaults = UserDefaults(suiteName: suite) else { return Check.expectTrue(false, "no defaults") }
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(Data(rules.utf8), forKey: FirewallRules.rulesKey)
            Check.expectEqual(FirewallRules(defaults: defaults).rules.map(\.action), [.block])
            let policy = try? JSONDecoder().decode(FirewallPolicy.self, from: Data(#"{"mode":"anywhere","rules":\#(rules)}"#.utf8))
            Check.expectEqual(policy?.rules.map(\.action), [.block])
        }

        Check.test("a host's own domain leaves it to the network's owner") {
            Check.expectNil(company("d2x8p0abc.cloudfront.net"))
            Check.expectNil(company("e1234.a.akamaiedge.net"))
            Check.expectNil(company("myapp.appspot.com"))
        }

        Check.test("addresses and bare words aren't names") {
            Check.expectNil(company("142.250.180.14"))
            Check.expectNil(company("localhost"))
        }

        Check.test("country domains keep their second level") {
            Check.expectEqual(company("www.bbc.co.uk")?.name, "BBC")
        }

        Check.test("Connections uses the name over the network's owner") {
            let amazon = NetworkOwner(asn: 16509, registeredName: "Amazon.com, Inc.",
                                      company: Company(name: "Amazon", isHost: true))
            let usage = ServerUsage(appKey: "Slack", address: "3.65.102.105", bytesIn: 10, bytesOut: 0,
                                    firstSeen: Date(), appName: "Slack", name: "wss-primary.slack.com")
            let named = Connection(usage: usage, country: "DE", owner: amazon)
            let groups = ConnectionsReport.groups([named])
            Check.expectEqual(groups.first?.item.title, "Slack")
            Check.expectEqual(groups.first?.item.isHost, false)
            let server = groups.first?.sections.first { $0.dimension == .server }?.items.first
            Check.expectEqual(server?.title, "wss-primary.slack.com")
            Check.expectTrue(server?.subtitle?.contains("3.65.102.105") ?? false, "the address underneath")
            Check.expectEqual(ConnectionsReport.groups([named], search: "wss-primary").count, 1)
        }
    }

    Check.suite("Content filter — names in Usage History") {

        let calendar: Calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar
        }()
        let now = Date(timeIntervalSince1970: 1_792_573_800)
        let day = HistoryPeriod(scale: .day, containing: now, calendar: calendar)
        func app(_ key: String) -> AppIdentity {
            AppIdentity(key: key, displayName: key, bundlePath: nil, isSystem: false)
        }
        func seen(_ key: String, _ address: String, _ name: String, blocked: Bool = false) -> UsageHistory.NameSighting {
            UsageHistory.NameSighting(identity: app(key), address: address, name: name, blocked: blocked)
        }
        func withHistory(_ body: (UsageHistory, URL) -> Void) {
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("filter-names-\(UUID().uuidString).sqlite")
            defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
            let history = UsageHistory(databaseURL: url, calendar: calendar)
            history.join(NetworkFingerprint(id: "A", kind: .wifi, gatewayMAC: "A", defaultLabel: "A",
                                            isExpensive: false, isConstrained: false),
                         label: "A", switched: false, now: now)
            body(history, url)
        }
        func bytes(_ history: UsageHistory, _ key: String, _ address: String, _ count: Int64 = 10) {
            history.recordApps([(app(key), count, 0)],
                               servers: [key: [address: ByteCounts(bytesIn: count, bytesOut: 0)]], now: now)
        }

        Check.test("a name the filter saw is stored with its app and server, and read back") {
            withHistory { history, url in
                history.recordServerNames([seen("Slack", "3.65.102.105", "wss-primary.slack.com")], now: now)
                bytes(history, "Slack", "3.65.102.105")
                Check.expectEqual(history.servers(in: day).first?.name, "wss-primary.slack.com")

                history.flush(now: now)
                let reopened = UsageHistory(databaseURL: url, calendar: calendar)
                Check.expectEqual(reopened.servers(in: day).first?.name, "wss-primary.slack.com")
            }
        }

        // #247: a CDN address showed an updater's 23 MB under an ad SDK's name,
        // because another app had last reached it by that name.
        Check.test("two apps reaching one address by different names each keep their own") {
            withHistory { history, _ in
                history.recordServerNames([seen("Chrome", "18.66.1.1", "sdk-api-v1.singular.net", blocked: true),
                                           seen("Updater", "18.66.1.1", "download.example.com")], now: now)
                bytes(history, "Updater", "18.66.1.1", 23_000_000)
                bytes(history, "Teams", "18.66.1.1")
                let rows = Dictionary(uniqueKeysWithValues: history.servers(in: day).map { ($0.appKey, $0) })
                Check.expectEqual(rows["Updater"]?.name, "download.example.com")
                Check.expectNil(rows["Teams"]?.name, "Teams named nothing there, so it shows the address")
            }
        }

        Check.test("a name that was only blocked never labels traffic, and Blocked shows it") {
            withHistory { history, _ in
                history.recordServerNames([seen("Chrome", "142.250.74.66", "www.google.com"),
                                           seen("Chrome", "142.250.74.66", "pagead2.googlesyndication.com",
                                                blocked: true)], now: now)
                history.recordBlocked([(app("Chrome"), "142.250.74.66")], now: now)
                bytes(history, "Chrome", "142.250.74.66")
                let traffic = history.servers(in: day).first
                Check.expectEqual(traffic?.name, "www.google.com")
                Check.expectEqual(traffic?.otherNames, [])
                let blocked = history.servers(from: day.start, to: day.end, measure: .blocked).first
                Check.expectEqual(blocked?.name, "pagead2.googlesyndication.com")
            }
        }

        Check.test("several names: the busiest is the title, the rest are listed and searchable") {
            withHistory { history, _ in
                history.recordServerNames([seen("Chrome", "142.250.74.66", "fonts.gstatic.com"),
                                           seen("Chrome", "142.250.74.66", "www.google.com"),
                                           seen("Chrome", "142.250.74.66", "www.google.com"),
                                           seen("Chrome", "142.250.74.66", "apis.google.com")], now: now)
                bytes(history, "Chrome", "142.250.74.66")
                let row = history.servers(in: day).first
                Check.expectEqual(row?.name, "www.google.com")
                Check.expectEqual(row?.otherNames, ["apis.google.com", "fonts.gstatic.com"])

                guard let row else { return }
                let groups = ConnectionsReport.groups([Connection(usage: row, country: nil, owner: nil)])
                let server = groups.first?.sections.first { $0.dimension == .server }?.items.first
                Check.expectTrue(server?.subtitle?.hasPrefix("Also apis.google.com and 1 more") ?? false,
                                 server?.subtitle ?? "no subtitle")
                Check.expectEqual(ConnectionsReport.groups([Connection(usage: row, country: nil, owner: nil)],
                                                           search: "gstatic").count, 1)
            }
        }

        Check.test("a row from before names were kept per app keeps its old name") {
            withHistory { history, url in
                bytes(history, "Slack", "3.65.102.105")
                history.flush(now: now)
                var database: OpaquePointer?
                sqlite3_open(url.path, &database)
                sqlite3_exec(database, "UPDATE servers SET name = 'app.slack.com'", nil, nil, nil)
                sqlite3_close(database)
                Check.expectEqual(history.servers(in: day).first?.name, "app.slack.com")

                // Once the app has a name of its own there, the old one is gone.
                history.recordServerNames([seen("Slack", "3.65.102.105", "wss-primary.slack.com")], now: now)
                Check.expectEqual(history.servers(in: day).first?.name, "wss-primary.slack.com")
            }
        }

        // #250: the Ads window's record.
        Check.test("what the lists blocked is kept by app, name and list, and read back most first") {
            withHistory { history, url in
                history.recordListBlocks([(app("Chrome"), "pagead2.googlesyndication.com", "ads"),
                                          (app("Chrome"), "pagead2.googlesyndication.com", "ads"),
                                          (app("Chrome"), "evil.example", "malware"),
                                          (app("Slack"), "pagead2.googlesyndication.com", "ads")], now: now)
                let blocks = history.listBlocks(from: day.start, to: day.end)
                let hour = calendar.dateInterval(of: .hour, for: now)!.start
                Check.expectEqual(blocks.first, ListBlock(appKey: "Chrome", appName: "Chrome",
                                                          name: "pagead2.googlesyndication.com", list: "ads", count: 2,
                                                          last: hour))
                Check.expectEqual(blocks.count, 3)
                Check.expectEqual(history.listBlockCount(from: day.start, to: day.end), 4)

                history.flush(now: now)
                let reopened = UsageHistory(databaseURL: url, calendar: calendar)
                Check.expectEqual(reopened.listBlockCount(from: day.start, to: day.end), 4)
                Check.expectEqual(reopened.listBlocks(from: day.end, to: day.end.addingTimeInterval(86_400)), [],
                                  "nothing the next day")

                reopened.clear(now: now)
                Check.expectEqual(reopened.listBlockCount(from: day.start, to: day.end), 0, "Clear History clears it")
            }
        }

        // #536: a row chosen in Ads and Trackers' list shows its share of
        // each bar: an app's blocks, a site's (its names, not another site's
        // that ends the same), or a site's in one app.
        Check.test("the Ads chart's hours narrow to an app, a site, or a site in an app") {
            withHistory { history, _ in
                let later = now.addingTimeInterval(3600)
                history.recordListBlocks([(app("Chrome"), "ad.doubleclick.net", "ads"),
                                          (app("Chrome"), "doubleclick.net", "ads"),
                                          (app("Chrome"), "notdoubleclick.net", "ads"),
                                          (app("Slack"), "ad.doubleclick.net", "ads")], now: now)
                history.recordListBlocks([(app("Slack"), "stats.doubleclick.net", "ads")], now: later)
                let span = (day.start, day.end)
                func counts(_ hours: [(hour: Date, count: Int64)]) -> [Int64] { hours.map(\.count) }
                Check.expectEqual(counts(history.listBlockHours(from: span.0, to: span.1)), [4, 1])
                Check.expectEqual(counts(history.listBlockHours(from: span.0, to: span.1, appKey: "Chrome")), [3])
                Check.expectEqual(counts(history.listBlockHours(from: span.0, to: span.1, site: "doubleclick.net")),
                                  [3, 1], "the site and the names under it, not notdoubleclick.net")
                Check.expectEqual(counts(history.listBlockHours(from: span.0, to: span.1, appKey: "Slack",
                                                                site: "doubleclick.net")), [1, 1])
            }
        }

        Check.test("the popover's count takes History's when it's higher, and starts again each day") {
            let defaults = Check.defaults("list-block-count")
            let count = ListBlockCount(defaults: defaults, calendar: calendar, now: now)
            count.add(3, now: now)
            count.seed(10, now: now)
            Check.expectEqual(count.today, 10)
            count.seed(4, now: now)
            Check.expectEqual(count.today, 10, "never lower than what was counted live")
            count.seed(2, now: now.addingTimeInterval(86_400))
            Check.expectEqual(count.today, 2, "a new day")
        }

        // #251: the Ads and Trackers window.
        Check.test("the Ads window groups blocks by site and by app, most first") {
            let report = AdsReport([
                ListBlock(appKey: "/Applications/Google Chrome.app", appName: "Google Chrome",
                          name: "pagead2.googlesyndication.com", list: "ads", count: 6),
                ListBlock(appKey: "/Applications/Google Chrome.app", appName: "Google Chrome",
                          name: "googleads.g.doubleclick.net", list: "ads", count: 3),
                ListBlock(appKey: "/Applications/Google Chrome.app", appName: "Google Chrome",
                          name: "ad.doubleclick.net", list: "ads", count: 2),
                ListBlock(appKey: "/Applications/Slack.app", appName: "Slack",
                          name: "evil.example", list: "malware", count: 1),
            ])
            Check.expectEqual(report.total, 12)
            Check.expectEqual(report.lists.map(\.list), ["ads", "malware"])
            Check.expectEqual(report.lists.map(\.count), [11, 1])
            Check.expectEqual(report.sites.map(\.title), ["googlesyndication.com", "doubleclick.net", "evil.example"])
            Check.expectEqual(report.sites[1].count, 5)
            Check.expectEqual(report.sites[1].detail, "googleads.g.doubleclick.net, ad.doubleclick.net")
            Check.expectEqual(report.apps.map(\.title), ["Google Chrome", "Slack"])
            Check.expectEqual(report.apps[0].detail, "googlesyndication.com, doubleclick.net")
            Check.expectEqual(report.apps[1].lists, ["malware"])
            Check.expectEqual(AdsReport.listed(["a", "b", "c", "d"]), "a, b and 2 more")
        }

        // #536: a site's chevron opens the apps that tried it, an app's the
        // sites it tried, each with its count, lists and last hour.
        Check.test("each Ads row has what's inside it, most first, with when it was last blocked") {
            let early = day.start.addingTimeInterval(2 * 3600)
            let late = day.start.addingTimeInterval(9 * 3600)
            let report = AdsReport([
                ListBlock(appKey: "chrome", appName: "Chrome", name: "ad.doubleclick.net", list: "ads", count: 5,
                          last: late),
                ListBlock(appKey: "safari", appName: "Safari", name: "doubleclick.net", list: "ads", count: 2,
                          last: early),
                ListBlock(appKey: "safari", appName: "Safari", name: "evil.example", list: "malware", count: 1,
                          last: late),
            ]) { key in key == "safari" ? "/Applications/Safari.app" : nil }
            let site = report.sites[0]
            Check.expectEqual(site.id, "doubleclick.net")
            Check.expectEqual(site.children.map(\.title), ["Chrome", "Safari"])
            Check.expectEqual(site.children.map(\.count), [5, 2])
            Check.expectEqual(site.children[1].bundlePath, "/Applications/Safari.app")
            Check.expectEqual(site.children[1].last, early)
            Check.expectEqual(site.last, late)
            let safari = report.apps.first { $0.id == "safari" }!
            Check.expectEqual(safari.children.map(\.title), ["doubleclick.net", "evil.example"])
            Check.expectEqual(safari.children[1].lists, ["malware"])
            Check.expectEqual(safari.last, late)
        }

        // #536: a bar clicked narrows the list, a row chosen shows its share;
        // Escape lets go of the bar first, then the row. A chosen row belongs
        // to its list, and Sites and Apps keep their own open rows.
        Check.test("the Ads window's bar, row and Escape go back in the order they were added") {
            let dir = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("ads-choose-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let defaults = Check.defaults("ads-choose")
            let ads = AdsViewModel(monitor: MonitorViewModel(store: UsageStore(storeURL: dir.appendingPathComponent("usage.json"))),
                                   defaults: defaults)
            let row = AdsViewModel.Selection(grouping: .sites, parent: "doubleclick.net", title: "doubleclick.net")
            ads.select(row)
            Check.expectEqual(ads.selection, row)
            ads.pick(binStarting: day.start)
            Check.expectEqual(ads.spanStart, day.start)
            Check.expectTrue(ads.canGoBack)
            ads.goBack()
            Check.expectNil(ads.spanStart, "the bar goes first")
            Check.expectEqual(ads.selection, row)
            ads.goBack()
            Check.expectNil(ads.selection)
            Check.expectTrue(!ads.canGoBack)

            ads.select(row)
            ads.select(row)
            Check.expectNil(ads.selection, "choosing it again lets it go")
            ads.pick(binStarting: day.start)
            ads.pick(binStarting: day.start)
            Check.expectNil(ads.spanStart, "so does clicking the bar again")

            ads.select(row)
            ads.setExpanded("doubleclick.net", true)
            ads.grouping = .apps
            Check.expectNil(ads.selection, "a chosen row belongs to its list")
            Check.expectTrue(!ads.isExpanded("doubleclick.net"))
            ads.grouping = .sites
            Check.expectTrue(ads.isExpanded("doubleclick.net"))
            Check.expectEqual(AdsViewModel.Selection(grouping: .apps, parent: "safari", child: "doubleclick.net",
                                                     title: "").site, "doubleclick.net")
        }

        Check.test("the Ads chart's gridlines are whole connections, past the busiest bar") {
            Check.expectEqual(AdsAxis.ticks(forMaximum: 0), [0, 1])
            Check.expectEqual(AdsAxis.ticks(forMaximum: 1), [0, 1])
            Check.expectEqual(AdsAxis.ticks(forMaximum: 7), [0, 5, 10])
            Check.expectEqual(AdsAxis.ticks(forMaximum: 70), [0, 25, 50, 75])
            Check.expectEqual(AdsAxis.ticks(forMaximum: 1_200), [0, 500, 1_000, 1_500])
        }

        // #402: the header shows one total; its ⓘ lists each list's share,
        // marking one that's switched off now, whose earlier blocks still count.
        Check.test("the header's breakdown adds up to the total, and knows which lists are off") {
            let report = AdsReport([
                ListBlock(appKey: "a", appName: "A", name: "x.example", list: "ads", count: 4),
                ListBlock(appKey: "a", appName: "A", name: "y.example", list: "peter-lowe", count: 1),
                ListBlock(appKey: "b", appName: "B", name: "z.example", list: BlockReason.ownList, count: 2),
            ])
            Check.expectEqual(report.lists.map(\.count).reduce(0, +), report.total)
            Check.expectEqual(report.lists.map(\.list), ["ads", BlockReason.ownList, "peter-lowe"])

            let dir = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("ads-lists-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            let ads = AdsViewModel(monitor: MonitorViewModel(store: UsageStore(storeURL: dir.appendingPathComponent("usage.json"))))
            // Read only: the firewall's lists are the Mac's own settings.
            Check.expectTrue(ads.isListOn(BlockReason.ownList), "your own rules are always on")
            for topic in BlocklistTopic.allCases {
                Check.expectEqual(ads.isListOn(topic.rawValue), ads.isShippedOn(topic))
            }
            Check.expectEqual(ads.isListOn("peter-lowe"), ads.library.isEnabled("peter-lowe"))
            Check.expectTrue(!ads.isListOn("not-a-list-\(UUID().uuidString)"), "a list that isn't chosen is off")
        }

        // #311: the log has no period; Lists counts today's blocks. Rules
        // says what each did in the period, as Overview does (#592).
        Check.test("the Ads window's Overview and Rules show the period, not the log") {
            Check.expectEqual(AdsViewModel.Tab.allCases.filter(\.hasPeriod), [.overview, .rules])
            let today = AdsViewModel.byList([
                ListBlock(appKey: "a", appName: "A", name: "x.example", list: "ads", count: 4),
                ListBlock(appKey: "b", appName: "B", name: "y.example", list: "ads", count: 2),
                ListBlock(appKey: "b", appName: "B", name: "z.example", list: "malware", count: 1),
            ])
            Check.expectEqual(today, ["ads": 6, "malware": 1])
        }

        Check.test("the Ads chart puts each hour's blocks in its bar") {
            let hour = day.start.addingTimeInterval(3 * 3600)
            let bins = AdsViewModel.chart(for: day, hours: [(hour, 4), (hour.addingTimeInterval(3600), 2)],
                                          calendar: calendar)
            Check.expectEqual(bins.count, 24)
            Check.expectEqual(bins[3].count, 4)
            Check.expectEqual(bins[4].count, 2)
            Check.expectEqual(bins.reduce(0) { $0 + $1.count }, 6)
        }

        Check.test("paused, the filter is sent no lists until the time comes, and it's kept across a relaunch") {
            let lists = Set(BlocklistTopic.allCases)
            Check.expectEqual(FirewallRules.activeLists(lists, pausedUntil: nil), lists)
            Check.expectEqual(FirewallRules.activeLists(lists, pausedUntil: now.addingTimeInterval(60), now: now), [])
            Check.expectEqual(FirewallRules.activeLists(lists, pausedUntil: now.addingTimeInterval(-60), now: now), lists)

            let defaults = Check.defaults("ads-pause")
            let rules = FirewallRules(defaults: defaults, teamOf: { _ in nil })
            let later = Date().addingTimeInterval(3600)
            rules.pauseLists(until: later)
            Check.expectEqual(FirewallRules(defaults: defaults, teamOf: { _ in nil }).listsPausedUntil, later)
            rules.pauseLists(until: nil)
            Check.expectNil(FirewallRules(defaults: defaults, teamOf: { _ in nil }).listsPausedUntil)
            rules.pauseLists(until: Date().addingTimeInterval(-1))
            Check.expectNil(rules.listsPausedUntil, "a time already past isn't a pause")
        }

        // #252: the live log.
        func logged(_ name: String?, blockedBy: String? = nil, lists: [String] = [], app: String = "Google Chrome")
            -> (time: Date, appKey: String?, appName: String, bundlePath: String?, address: String, port: Int,
                name: String?, blockedBy: String?, lists: [String]) {
            (now, "/Applications/\(app).app", app, nil, "142.250.74.66", 443, name, blockedBy, lists)
        }

        Check.test("the log keeps the newest first, and only so many") {
            let log = AdsLog(limit: 3)
            log.append([logged("a.example"), logged("b.example")])
            log.append([logged("c.example"), logged("d.example")])
            Check.expectEqual(log.entries.map(\.name), ["d.example", "c.example", "b.example"])
            log.clear()
            Check.expectEqual(log.entries, [])
        }

        Check.test("the log narrows to blocked, listed or unnamed, and searches") {
            let log = AdsLog()
            log.append([logged("www.google.com"),
                        logged("pagead2.googlesyndication.com", blockedBy: "list:ads", lists: ["ads"]),
                        logged("stats.example", lists: ["ads"], app: "Slack"),
                        logged(nil)])
            let reason: (AdsLogEntry) -> String = { AdsLog.reason(for: $0, rules: []) }
            func names(_ show: AdsLog.Show, _ search: String = "") -> [String] {
                AdsLog.filtered(log.entries, show: show, search: search, reason: reason).map { $0.name ?? "-" }
            }
            Check.expectEqual(names(.blocked), ["pagead2.googlesyndication.com"])
            Check.expectEqual(names(.listed), ["stats.example", "pagead2.googlesyndication.com"])
            Check.expectEqual(names(.unnamed), ["-"])
            Check.expectEqual(names(.all, "slack"), ["stats.example"])
            Check.expectEqual(names(.all, "ads and trackers"), ["pagead2.googlesyndication.com"], "by its reason")
        }

        Check.test("the log says why, in plain words") {
            let entry = { (blockedBy: String?, lists: [String]) in
                AdsLogEntry(id: 0, time: now, appKey: nil, appName: "Chrome", bundlePath: nil, address: "1.2.3.4",
                            port: 443, name: "ads.example", blockedBy: blockedBy, lists: lists)
            }
            let rule = FirewallRule(subject: .site, key: "example.com", title: "*.example.com", action: .block,
                                    appKey: "/Applications/Slack.app", appTitle: "Slack")
            Check.expectEqual(AdsLog.reason(for: entry(nil, []), rules: []), "Let through")
            Check.expectEqual(AdsLog.reason(for: entry(nil, ["ads"]), rules: []), "Let through, though it's on a list")
            Check.expectEqual(AdsLog.reason(for: entry("list:ads", ["ads"]), rules: []), "On the ads and trackers list")
            Check.expectEqual(AdsLog.reason(for: entry(rule.id, []), rules: [rule]), "Your rule: *.example.com in Slack")
            Check.expectEqual(AdsLog.reason(for: entry("mode", []), rules: []), "Only where you allow")

            let text = AdsLog.text([entry("list:ads", ["ads"])], reason: { AdsLog.reason(for: $0, rules: []) })
            Check.expectTrue(text.contains("\tads.example\t1.2.3.4\t443\tblocked\tOn the ads and trackers list\tads"),
                             text)
        }
    }
}

func runSetupTests() {
    Check.suite("Welcome window and permissions (#134)") {

        Check.test("shown once, on the first launch, whatever is on (#940)") {
            Check.expectTrue(Welcome.shouldShow(shown: false))
            Check.expectFalse(Welcome.shouldShow(shown: true), "never twice")
        }

        Check.test("setting up: what to use, where it shows, its permissions, then what's ready (#940, #1045)") {
            let defaults = Check.defaults("onboarding")
            let features = FeatureSwitches(defaults: defaults)
            features.set(.ads, false)
            let placement = AppPlacementSetting(defaults: defaults, features: features)
            let state = OnboardingState(placement: placement, features: features)
            Check.expectEqual(state.steps, OnboardingStep.allCases)
            Check.expectEqual(state.position, L("Step %@ of %@", "1", "3"), "the end isn't a step")
            state.toggle(.ads)
            Check.expectTrue(features.isOn(.ads))
            Check.expectEqual(placement.partsShown, [.live, .ads], "its shield comes to the menu bar")
            state.toggle(.ads)
            Check.expectEqual(placement.partsShown, [.live], "and goes with it")
            state.toggle(.connections)
            Check.expectEqual(features.off, [.ads, .connections])
            Check.expectEqual(placement.parts, [.live], "the rest leave the menu bar alone")
            state.next()
            Check.expectEqual(state.step, .placement)
            state.choose(.dock)
            Check.expectEqual(placement.placement, .dock)
            Check.expectTrue(placement.drawsOnDock && placement.dockShown == .live)
            state.choose(.both)
            Check.expectEqual(placement.dockIcon, .speeds, "Both's Dock icon shows the speeds too")
            Check.expectFalse(state.askedPermissions)
            state.next()
            Check.expectTrue(state.step == .permissions && state.askedPermissions && !state.isLast)
            state.next()
            Check.expectTrue(state.isLast && state.step == .finish)
            Check.expectNil(state.position)
            Check.expectTrue(state.title(waiting: true) != state.title(), "ad blocking not allowed yet isn't all set")
            Check.expectTrue(state.showsTour, "Settings' tour after setup, unless it's turned off (#974)")
            state.back()
            Check.expectEqual(state.step, .permissions)
            state.back()
            state.back()
            Check.expectEqual(state.step, .features)
            state.skip()
            Check.expectEqual(state.step, .permissions, "Skip Setup goes to what's left")
            let nothingToAllow = OnboardingState(placement: placement, features: features, offersPermissions: false)
            Check.expectEqual(nothingToAllow.steps, [.features, .placement, .finish])
            nothingToAllow.skip()
            Check.expectTrue(nothingToAllow.isLast, "Done at once, with nothing to allow")
        }

        Check.test("Settings' tour takes clicks only where it dims: what it points at still answers (#992)") {
            let hole = CGRect(x: 100, y: 40, width: 600, height: 30)
            // Filled the ordinary way: older macOS doesn't honour even-odd
            // in a hit test (#1001).
            let clickable = AppearanceTour.clickable(size: CGSize(width: 1200, height: 800), hole: hole)
            Check.expectFalse(clickable.contains(CGPoint(x: 300, y: 55)),
                              "a click on a name the tour points at was taken by the dimmed page")
            for point in [CGPoint(x: 300, y: 400), CGPoint(x: 300, y: 10), CGPoint(x: 50, y: 55),
                          CGPoint(x: 900, y: 55)] {
                Check.expectTrue(clickable.contains(point), "the page at \(point) took no click during the tour")
            }
        }

        Check.test("Settings' tour leaves the names bright and clickable on every step (#1003)") {
            let size = CGSize(width: 1200, height: 800)
            // The names' row ends at 40; the tour points at the menu bar, under it.
            let menuBar = CGRect(x: 20, y: 60, width: 1160, height: 30)
            let clickable = AppearanceTour.clickable(size: size, hole: menuBar, from: 40)
            for name in [CGPoint(x: 300, y: 20), CGPoint(x: 1100, y: 20)] {
                Check.expectFalse(clickable.contains(name), "a click on a name at \(name) was taken by the tour")
                Check.expectFalse(AppearanceTour.dimmed(size: size, hole: menuBar, from: 40)
                                    .contains(name, eoFill: true), "the names were dimmed")
            }
            Check.expectFalse(clickable.contains(CGPoint(x: 300, y: 75)), "what the tour points at took no click")
            for point in [CGPoint(x: 300, y: 50), CGPoint(x: 300, y: 400), CGPoint(x: 10, y: 75)] {
                Check.expectTrue(clickable.contains(point), "the page at \(point) took no click during the tour")
            }
            // Pointing at the names themselves: nothing over them at all.
            let names = AppearanceTour.clickable(size: size, hole: CGRect(x: 14, y: 2, width: 900, height: 44), from: 40)
            Check.expectFalse(names.contains(CGPoint(x: 300, y: 20)))
            Check.expectTrue(names.contains(CGPoint(x: 300, y: 400)))
        }

        Check.test("Settings' tour starts by itself once, in the app only, and Done or Skip ends it for good (#974)") {
            let defaults = Check.defaults("appearance-tour")
            let tour = AppearanceTour(defaults: defaults)
            let before = AppearanceTour.startsByItself
            defer { AppearanceTour.startsByItself = before }
            AppearanceTour.startsByItself = false
            tour.startIfFirstTime()
            Check.expectFalse(tour.isOn, "started by itself in a test")
            AppearanceTour.startsByItself = true
            tour.startIfFirstTime()
            Check.expectEqual(tour.stop, .names)
            let stops = AppearanceTourStop.allCases
            tour.back(among: stops)
            Check.expectEqual(tour.stop, .names, "no Back from the first stop")
            for _ in 1..<stops.count { tour.next(among: stops) }
            Check.expectEqual(tour.stop, .again)
            tour.next(among: stops)
            Check.expectFalse(tour.isOn, "Done on the last stop")
            tour.startIfFirstTime()
            Check.expectFalse(tour.isOn, "started by itself a second time")
            tour.start()
            Check.expectTrue(tour.isOn, "Take the Tour starts it again")
            // A stop not on the page (the popover with nothing in the menu
            // bar) is skipped.
            tour.next(among: [.names, .settings, .dock, .again])
            Check.expectEqual(tour.stop, .settings)
            // Its part gone from the page: on to the next there, or the end.
            tour.skipMissing(among: [.names, .dock, .again])
            Check.expectEqual(tour.stop, .dock)
            tour.skipMissing(among: [.names])
            Check.expectFalse(tour.isOn, "a tour on with nothing to point at")
            tour.finish()
            let setup = Check.defaults("appearance-tour-setup")
            let fresh = AppearanceTour(defaults: setup)
            AppearanceTour.markSeen(setup)
            fresh.startIfFirstTime()
            Check.expectFalse(fresh.isOn, "setup's Show me around off still started it")
        }

        Check.test("seen only once it's closed, so a quit while it's open brings it back (#870)") {
            let defaults = Check.defaults("welcome-seen")
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("welcome-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: url) }
            let model = MonitorViewModel(store: UsageStore(storeURL: url))
            let welcome = WelcomeWindowController(filter: model.filter, wifiNames: model.wifiNames,
                                                  updates: model.updates, inApplications: true, defaults: defaults)
            Check.expectFalse(defaults.bool(forKey: Welcome.shownKey), "seen before it's been closed")
            // Quitting closes it too, after saying the app will end (#1038).
            let quit = WelcomeWindowController(filter: model.filter, wifiNames: model.wifiNames,
                                               updates: model.updates, inApplications: true, defaults: defaults)
            quit.isQuitting = true
            quit.window.close()
            Check.expectFalse(defaults.bool(forKey: Welcome.shownKey), "seen by quitting")
            welcome.window.close()
            Check.expectTrue(defaults.bool(forKey: Welcome.shownKey), "not seen after Done or its close button")
        }

        Check.test("the shield ticks only while the filter blocks (#1038)") {
            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shield-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: url) }
            let model = MonitorViewModel(store: UsageStore(storeURL: url))
            let lists = model.firewall.lists
            defer { model.firewall.lists = lists }
            model.firewall.lists = [.ads]
            let figures = model.menuBarFigures
            model.filter.showForPictures(.waitingForApproval)
            Check.expectEqual(figures.adsState, .notOn(waiting: true))
            for state: FilterController.State in [.off, .confirming, .refused, .failed("x")] {
                model.filter.showForPictures(state)
                Check.expectEqual(figures.adsState, .notOn(waiting: false), "\(state)")
            }
            model.filter.showForPictures(.unavailable)
            Check.expectEqual(figures.adsState, .off)
            model.filter.showForPictures(.on)
            Check.expectEqual(figures.adsState, .blocking)
            model.filter.showForPictures(.on, silent: true)
            Check.expectEqual(figures.adsState, .notOn(waiting: false), "silent (#1096)")
            model.firewall.lists = []
            model.filter.showForPictures(.waitingForApproval)
            Check.expectEqual(figures.adsState, .off)
        }

        Check.test("Start at login is only a choice until setup is closed (#1038)") {
            for (keeps, asked) in [(true, true), (false, true), (true, false)] {
                var added = false, changes = 0
                let login = LoginItemSwitch(asksFirst: true, read: { added }, change: { added = $0; changes += 1 })
                Check.expectTrue(login.isEnabled, "on to begin with")
                login.set(false)
                login.set(keeps)
                login.refresh()
                Check.expectEqual(login.isEnabled, keeps)
                Check.expectEqual(changes, 0, "asked macOS before setup was closed")
                let defaults = Check.defaults("welcome-login-\(keeps)-\(asked)")
                let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("login-\(UUID().uuidString).json")
                defer { try? FileManager.default.removeItem(at: url) }
                let model = MonitorViewModel(store: UsageStore(storeURL: url))
                let welcome = WelcomeWindowController(filter: model.filter, wifiNames: model.wifiNames,
                                                      updates: model.updates, login: login, inApplications: true,
                                                      defaults: defaults)
                if asked { welcome.onboarding.skip() }
                Check.expectFalse(defaults.bool(forKey: LoginItem.setUpKey))
                welcome.window.close()
                Check.expectEqual(added, keeps && asked, "added without asking, or not as chosen")
                Check.expectEqual(changes, keeps && asked ? 1 : 0)
                Check.expectEqual(login.isEnabled, added)
                Check.expectTrue(defaults.bool(forKey: LoginItem.setUpKey), "set up again at the next launch")
                login.set(!keeps)
                Check.expectEqual(added, !keeps, "a switch like any other afterwards")
            }
        }

        Check.test("setup closed outside Applications comes once more from there (#1038)") {
            let defaults = Check.defaults("welcome-outside")
            Check.expectTrue(Welcome.isDue(defaults, inApplications: false))
            Welcome.markSeen(defaults, inApplications: false)
            Check.expectFalse(Welcome.isDue(defaults, inApplications: false), "again at each launch")
            Check.expectTrue(Welcome.isDue(defaults, inApplications: true), "never asked about starting at login")
            Welcome.markSeen(defaults, inApplications: true)
            Check.expectFalse(Welcome.isDue(defaults, inApplications: true))
            Check.expectFalse(Welcome.isDue(defaults, inApplications: false))
        }

        Check.test("a setup window that grew past the bottom moves up, and only then (#1038)") {
            let visible = NSRect(x: 0, y: 80, width: 1280, height: 690)
            Check.expectEqual(WelcomeWindowController.kept(NSRect(x: 300, y: -20, width: 680, height: 600), in: visible).minY, 80)
            let fits = NSRect(x: 300, y: 100, width: 680, height: 600)
            Check.expectEqual(WelcomeWindowController.kept(fits, in: visible), fits)
        }

        Check.test("Finish setting up lists only what's still off, and goes once all is on (#870)") {
            Check.expectTrue(SetupChecklist.hasAny(filter: .off, wifi: .allowed, helper: nil))
            Check.expectTrue(SetupChecklist.hasAny(filter: .on, wifi: .denied, helper: nil))
            Check.expectTrue(SetupChecklist.hasAny(filter: .on, wifi: .allowed, helper: .allow))
            Check.expectFalse(SetupChecklist.hasAny(filter: .on, wifi: .allowed, helper: .on))
            Check.expectFalse(SetupChecklist.hasAny(filter: .unavailable, wifi: .allowed, helper: nil))
        }

        Check.test("offered until it's on, then nothing to manage (#181)") {
            for state: FilterController.State in [.off, .needsApplicationsFolder, .starting,
                                                  .waitingForApproval, .confirming, .failed("x")] {
                Check.expectTrue(state.isOffered, "\(state)")
            }
            Check.expectFalse(FilterController.State.on.isOffered)
            Check.expectTrue(FilterController.State.refused.isOffered, "offered again after Don't Allow (#869)")
            for state: FilterController.State in [.off, .failed("x"), .refused] {
                Check.expectTrue(state.canTurnOn, "a feature chosen asks again, \(state)")
            }
            for state: FilterController.State in [.on, .unavailable, .needsApplicationsFolder, .starting,
                                                  .waitingForApproval, .confirming] {
                Check.expectFalse(state.canTurnOn, "\(state)")
            }
            Check.expectFalse(FilterController.State.unavailable.isOffered, "a build that can't have it")
        }

        // The point of #134: what you get, never how it works.
        Check.test("says what you get, in plain words") {
            let jargon = ["filter", "extension", "server", "ssid", "content", "permission", "dns", "socket"]
            for text in SetupCopy.plain {
                for word in jargon {
                    Check.expectFalse(text.lowercased().contains(word), "“\(word)” in: \(text)")
                }
            }
        }

        Check.test("a newer request isn't a failure, and no isn't an error") {
            let superseded = NSError(domain: OSSystemExtensionErrorDomain,
                                     code: OSSystemExtensionError.requestSuperseded.rawValue)
            Check.expectNil(FilterController.state(after: superseded))

            let outsideApplications = NSError(domain: OSSystemExtensionErrorDomain,
                                              code: OSSystemExtensionError.unsupportedParentBundleLocation.rawValue)
            Check.expectEqual(FilterController.state(after: outsideApplications), .needsApplicationsFolder)

            let declined = NSError(domain: NEFilterErrorDomain,
                                   code: NEFilterManagerError.configurationPermissionDenied.rawValue)
            let cancelled = NSError(domain: OSSystemExtensionErrorDomain,
                                    code: OSSystemExtensionError.requestCanceled.rawValue)
            for answer in [declined, cancelled] {
                let state = FilterController.state(after: answer)
                Check.expectNotNil(state)
                if case .failed = state { Check.expectTrue(false, "an answer shown as a failure") }
            }
            // Don't Allow is said (#869); cancelled is only off. In a build
            // that can't have the filter, both are what off is there.
            Check.expectEqual(FilterController.state(after: declined, off: .off), .refused)
            Check.expectEqual(FilterController.state(after: cancelled, off: .off), .off)
            Check.expectEqual(FilterController.state(after: declined, off: .needsApplicationsFolder), .needsApplicationsFolder)

            let broken = NSError(domain: OSSystemExtensionErrorDomain,
                                 code: OSSystemExtensionError.validationFailed.rawValue)
            if case .failed = FilterController.state(after: broken) {} else {
                Check.expectTrue(false, "a real failure is shown as one")
            }
        }
    }
}

/// A value written on one queue and read on another, behind a lock.
private final class Box<T> {
    private let lock = NSLock()
    private var stored: T?
    func set(_ value: T) { lock.lock(); stored = value; lock.unlock() }
    var value: T? { lock.lock(); defer { lock.unlock() }; return stored }
}
