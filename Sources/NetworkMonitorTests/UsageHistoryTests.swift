import Combine
import FilterProtocol
import Foundation
@testable import NetworkMonitorCore

func runUsageHistoryTests() {
    func temporaryURL() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("history-test-\(UUID().uuidString).sqlite")
    }

    func remove(_ url: URL) {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(atPath: url.path + suffix)
        }
    }

    func calendar(_ zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.firstWeekday = 2   // Monday, so week tests do not depend on locale
        return calendar
    }

    /// 2026-10-21 09:10 UTC, a Wednesday.
    let reference = Date(timeIntervalSince1970: 1_792_573_800)

    func network(_ id: String, kind: NetworkFingerprint.Kind = .wifi) -> NetworkFingerprint {
        NetworkFingerprint(id: id, kind: kind, gatewayMAC: id, defaultLabel: "Net \(id)",
                           isExpensive: kind == .hotspot, isConstrained: false)
    }

    func app(_ name: String, parent: String? = nil, isSystem: Bool = false) -> AppIdentity {
        AppIdentity(key: name, displayName: name,
                    bundlePath: isSystem || parent != nil ? nil : "/Applications/\(name).app",
                    isSystem: isSystem,
                    parent: parent.map { ParentApp(key: $0, displayName: $0,
                                                   bundlePath: "/Applications/\($0).app") })
    }

    func day(_ date: Date, _ calendar: Calendar) -> HistoryPeriod {
        HistoryPeriod(scale: .day, containing: date, calendar: calendar)
    }

    Check.suite("UsageHistory — filter downloads") {
        let browser = AppIdentityResolver.identity(forKey: "/Applications/HistoryTestBrowser.app")
        let other = AppIdentityResolver.identity(forKey: "/Applications/HistoryTestOther.app")
        func received(_ identity: AppIdentity, _ bytes: Int64, _ from: Date, _ through: Date) -> FilterDownload {
            FilterDownload(appKey: identity.key, from: from, through: through, bytes: bytes)
        }

        Check.test("a later nettop report replaces credit and leaves the interface total unchanged") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_400, bytesOut: 20, now: reference)
            history.recordApps([(browser, 200, 10), (other, 250, 0)], localBytesIn: 100, now: reference)
            history.recordFilterDownloads([received(browser, 900, reference, reference + 1)], now: reference + 2)
            let period = day(reference, cal)
            let filter = HistoryFilter(appKey: browser.key)
            Check.expectEqual(history.report(for: period, filter: filter).bytesIn, 900)
            Check.expectEqual(history.report(for: period, filter: filter).bytesOut, 10)
            Check.expectTrue(history.exportCSV(for: period).contains("Not attributed to an app,150,10,"))
            history.recordApps([(browser, 700, 0)], now: reference + 3)
            Check.expectEqual(history.report(for: period, filter: filter).bytesIn, 900)
            Check.expectEqual(history.report(for: period).bytesIn, 1_300)
            Check.expectTrue(history.exportCSV(for: period).contains("Not attributed to an app,150,10,"))
            history.recordApps([(browser, 100, 0)], now: reference + 4)
            Check.expectEqual(history.report(for: period, filter: filter).bytesIn, 1_000)
            Check.expectEqual(history.report(for: period).bytesIn, 1_300)
        }

        Check.test("all credits share the unattributed download budget") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 20, now: reference)
            history.recordApps([], localBytesIn: 300, now: reference)
            history.recordFilterDownloads([received(other, 800, reference, reference + 1),
                                           received(browser, 500, reference, reference + 1)], now: reference + 2)
            let period = day(reference, cal)
            let report = history.report(for: period)
            Check.expectEqual(report.bytesIn, 700)
            Check.expectEqual(report.apps.map { $0.bytesIn }.reduce(0, +), 700)
            Check.expectEqual(report.apps.map { $0.bytesOut }.reduce(0, +), 0)
            Check.expectEqual(report.bytesOut, 20)
            Check.expectTrue(history.exportCSV(for: period).contains("Not attributed to an app,0,20,"))
        }

        Check.test("only a report from the current hour and visit earns credit") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            let hour = cal.dateInterval(of: .hour, for: reference)!.end
            history.join(network("A"), label: "A", switched: false, now: hour - 10)
            history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: hour - 4)
            history.recordFilterDownloads([received(browser, 100, hour - 4, hour - 3)], now: hour - 2)
            history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: hour + 1)
            history.recordFilterDownloads([received(browser, 700, hour - 2, hour + 1)], now: hour + 2)
            history.join(network("B"), label: "B", switched: true, now: hour + 3)
            history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: hour + 4)
            history.recordFilterDownloads([received(browser, 600, hour + 1, hour + 3),
                                           received(browser, 500, hour + 4, hour + 5)], now: hour + 6)
            let period = day(hour, cal)
            Check.expectEqual(history.report(for: period, filter: HistoryFilter(networkID: "A")).apps.first?.bytesIn, 100)
            Check.expectEqual(history.report(for: period, filter: HistoryFilter(networkID: "B")).apps.first?.bytesIn, 500)
            Check.expectEqual(history.report(for: period).bytesIn, 3_000)
        }

        // A report waits a nettop interval before it's recorded, so the last
        // seconds of an hour arrive once the next has begun.
        Check.test("a report recorded after the hour turns counts in its own hour") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            let hour = cal.dateInterval(of: .hour, for: reference)!.end
            history.join(network("A"), label: "A", switched: false, now: hour - 10)
            history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: hour - 1)
            history.recordInterface(bytesIn: 100, bytesOut: 0, now: hour + 2)
            history.recordFilterDownloads([received(browser, 400, hour - 5, hour - 1)], now: hour + 3)
            let period = day(hour, cal)
            // In the hour after, only 100 bytes were left to credit.
            Check.expectEqual(history.report(for: period, filter: HistoryFilter(appKey: browser.key)).bytesIn, 400)
            Check.expectEqual(history.report(for: period).bytesIn, 1_100)
        }

        Check.test("a file with an older credit view gets the current one") {
            let url = temporaryURL(); defer { remove(url) }
            _ = UsageHistory(databaseURL: url, calendar: calendar())
            let database = try? SQLiteDatabase(url: url)
            Check.expectNotNil(database)
            guard let database else { return }
            try? database.execute("""
                DROP VIEW history_app_traffic; DROP VIEW download_credit;
                CREATE VIEW download_credit AS SELECT 0 AS hour, 0 AS session_id, '' AS app_key, 0 AS bytes_in;
                CREATE VIEW history_app_traffic AS SELECT hour, session_id, app_key, bytes_in, bytes_out FROM app_traffic;
                """)
            Check.expectNotNil(try? UsageHistory.makeCreditViews(database))
            for view in UsageHistory.creditViews {
                let query = try? database.prepare("SELECT sql FROM sqlite_master WHERE name = ?1")
                query?.bind([.text(view.name)])
                Check.expectEqual((try? query?.step()) == true ? query?.string(0) : nil, view.sql)
            }
        }
    }

    // #856: what a VM downloads is in the total, under no app. Its row comes
    // from the VMs' own interfaces, and only from what no app was counted for.
    Check.suite("The Virtual machines row (#856)") {
        func delta(_ bytesIn: Int64, _ bytesOut: Int64) -> InterfaceDeltaTracker.Delta {
            .init(bytesIn: bytesIn, bytesOut: bytesOut)
        }
        let MB: Int64 = 1_000_000

        Check.test("only a vmenet is read as a VM's, and only while it's up") {
            let up = Int32(IFF_UP), ether = Int32(IFT_ETHER)
            Check.expectTrue(InterfaceCounters.isVirtualMachine(name: "vmenet0", ifiType: ether, flags: up))
            Check.expectFalse(InterfaceCounters.isVirtualMachine(name: "vmenet0", ifiType: ether, flags: 0))
            for name in ["bridge100", "en0", "awdl0", "utun3"] {
                Check.expectFalse(InterfaceCounters.isVirtualMachine(name: name, ifiType: ether, flags: up), name)
            }
            Check.expectFalse(InterfaceCounters.isCountable(name: "vmenet0", ifiType: ether, flags: up),
                              "the total still leaves it out")
        }

        // Measured on #738: during a 200 MB download inside a VM, its vmenet0
        // sent it 243 MB while Ethernet carried 302 MB. Replayed a tick at a
        // time: a second of the download, then a second of a copy from the VM
        // to the Mac, which crosses vmenet0 and never Ethernet.
        Check.test("a VM's download is its row, within 5% of its vmenet bytes; a copy between the Mac and the VM isn't") {
            let url = temporaryURL(); defer { remove(url) }
            let store = UsageStore(storeURL: url.appendingPathExtension("json"))
            defer { try? FileManager.default.removeItem(at: url.appendingPathExtension("json")) }
            store.setCurrentNetwork(network("home", kind: .ethernet))
            var vmenet: Int64 = 0
            for _ in 0..<20 {
                // Ethernet: the VM's 10 MB and the Mac's own 0.4 MB; its app counted 0.38.
                let counted = delta(10_400_000, 200_000)
                let vm = VirtualMachines.internet(virtualMachines: delta(150_000, 10_000_000), counted: counted)
                vmenet += 10_000_000
                store.recordInterface(bytesIn: counted.bytesIn, bytesOut: counted.bytesOut)
                store.recordVirtualMachines(vm)
                store.recordApps([(app("Safari"), 380_000, 20_000)])
            }
            for _ in 0..<5 {
                // The copy: 150 MB in five seconds over vmenet0, under 1 MB on Ethernet.
                let counted = delta(150_000, 60_000)
                store.recordInterface(bytesIn: counted.bytesIn, bytesOut: counted.bytesOut)
                store.recordVirtualMachines(VirtualMachines.internet(
                    virtualMachines: delta(30 * MB, 50_000), counted: counted))
            }
            let row = store.currentBucket.virtualMachines.bytesIn
            Check.expectTrue(abs(row - vmenet) * 20 <= vmenet, "the row is \(row) for \(vmenet) on vmenet0")
            Check.expectTrue(row <= vmenet + 5 * 150_000, "the copy added \(row - vmenet)")
        }

        Check.test("the row is never more than what no app was counted for, and the total doesn't change") {
            let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
            let store = UsageStore(storeURL: url)
            store.setCurrentNetwork(network("home"))
            store.recordInterface(bytesIn: 12 * MB, bytesOut: MB)
            store.recordApps([(app("Safari"), 5 * MB, MB / 2)], localBytesIn: MB)
            let total = store.currentBucket.internetTotal
            store.recordVirtualMachines(ByteCounts(bytesIn: 10 * MB, bytesOut: 2 * MB))
            let bucket = store.currentBucket
            Check.expectEqual(bucket.internetTotal, total, "the total moved")
            Check.expectEqual(bucket.virtualMachines, ByteCounts(bytesIn: 6 * MB, bytesOut: MB / 2))
            let rows = UsageRow.partition(apps: bucket.appsWithVirtualMachines(), lastActivity: [:], now: Date())
            Check.expectEqual(rows.apps.map(\.id), [VirtualMachines.key, "Safari"])
            Check.expectEqual(rows.apps.reduce(0) { $0 + $1.total }, bucket.internetTotal,
                              "the rows add up to the total, no more")
            // An app's bytes counted later come out of the row, not on top of it.
            store.recordApps([(app("Safari"), 4 * MB, 0)])
            Check.expectEqual(store.currentBucket.virtualMachines.bytesIn, 2 * MB)
            Check.expectEqual(store.currentBucket.internetTotal, total)
        }

        Check.test("no row with nothing left over, and none on a bucket saved before it") {
            let url = temporaryURL(); defer { try? FileManager.default.removeItem(at: url) }
            let store = UsageStore(storeURL: url)
            store.setCurrentNetwork(network("home"))
            store.recordInterface(bytesIn: MB, bytesOut: 0)
            store.recordApps([(app("Safari"), MB, 0)])
            store.recordVirtualMachines(ByteCounts(bytesIn: MB, bytesOut: 0))
            Check.expectNil(store.currentBucket.appsWithVirtualMachines()[VirtualMachines.key])
            let old = try? JSONDecoder().decode(NetworkBucket.self, from: Data(#"{"interfaceBytesIn": 5}"#.utf8))
            Check.expectEqual(old?.virtualMachineBytesIn, 0)
        }

        Check.test("History and the CSV keep it per hour as Virtual machines, out of Not attributed to an app") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 100, now: reference)
            history.recordApps([(app("Safari"), 200, 20)], localBytesIn: 100, now: reference)
            history.recordVirtualMachines(ByteCounts(bytesIn: 500, bytesOut: 30), now: reference)
            // The next hour: more VM bytes than the hour has left over.
            let later = reference + 3600
            history.recordInterface(bytesIn: 400, bytesOut: 0, now: later)
            history.recordApps([(app("Safari"), 300, 0)], now: later)
            history.recordVirtualMachines(ByteCounts(bytesIn: 900, bytesOut: 0), now: later)
            let period = day(reference, cal)
            let report = history.report(for: period)
            let row = report.apps.first { $0.id == VirtualMachines.key }
            Check.expectEqual(row?.displayName, "Virtual machines")
            Check.expectEqual(row?.bytesIn, 500 + 100, "capped at the second hour's 100 left over")
            Check.expectEqual(row?.bytesOut, 30)
            Check.expectEqual(report.bytesIn, 1_300, "the total is the same")
            Check.expectTrue(report.apps.reduce(0) { $0 + $1.bytesIn } <= report.bytesIn)
            let csv = history.exportCSV(for: period)
            Check.expectTrue(csv.contains("2026-10-21 09:00,A,Wi-Fi,No,Virtual machines,500,30,"), csv)
            Check.expectTrue(csv.contains("2026-10-21 09:00,A,Wi-Fi,No,Not attributed to an app,200,50,"), csv)
            Check.expectTrue(csv.contains("2026-10-21 10:00,A,Wi-Fi,No,Virtual machines,100,0,"), csv)
            Check.expectFalse(csv.contains("2026-10-21 10:00,A,Wi-Fi,No,Not attributed"), csv)
            // Filtered to it, as to any app.
            Check.expectEqual(history.report(for: period, filter: HistoryFilter(appKey: VirtualMachines.key)).bytesIn, 600)
        }

        Check.test("a prune keeps its name while it has hours, and Clear History takes it") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: reference)
            history.recordVirtualMachines(ByteCounts(bytesIn: 400, bytesOut: 0), now: reference)
            let period = day(reference, cal)
            history.prune(now: reference + 60)
            Check.expectEqual(history.report(for: period).apps.first?.displayName, "Virtual machines")
            history.clear(now: reference + 120)
            Check.expectTrue(history.report(for: period).apps.isEmpty)
        }
    }

    Check.suite("UsageHistory — recording") {

        // The figure the popover shows: the kernel's count, less what nettop
        // proved stayed on the LAN, clamped to what the app rows account for.
        Check.test("an hour reads back as the same internet figure the popover shows") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 200, now: reference)
            history.recordApps([(app("Safari"), 600, 100)],
                               localBytesIn: 300, localBytesOut: 50, now: reference)

            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.bytesIn, 700)
            Check.expectEqual(report.bytesOut, 150)
            Check.expectEqual(report.apps.map(\.displayName), ["Safari"])
            Check.expectEqual(report.apps.first?.total, 700)
        }

        // A mirrored screen is LAN, and must not turn into a day of internet.
        Check.test("LAN-only traffic never counts") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 5_000, bytesOut: 5_000, now: reference)
            history.recordApps([], localBytesIn: 5_000, localBytesOut: 5_000, now: reference)
            Check.expectEqual(history.report(for: day(reference, cal)).total, 0)
        }

        // #883: every figure Usage History shows splits into what went down
        // and what went up, the hours already recorded included.
        Check.test("downloads and uploads stay apart in bars, networks, sessions and apps") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 200, now: reference)
            history.recordApps([(app("Safari"), 900, 150)], now: reference)
            let later = reference + 3_600
            history.join(network("B", kind: .hotspot), label: "Net B", switched: true, now: later)
            history.recordInterface(bytesIn: 500, bytesOut: 300, now: later)
            history.recordApps([(app("Zoom"), 500, 300)], now: later)

            for period in [day(reference, cal), HistoryPeriod(scale: .week, containing: reference, calendar: cal)] {
                let report = history.report(for: period)
                Check.expectEqual(report.bytesIn, 1_500)
                Check.expectEqual(report.bytesOut, 500)
                Check.expectEqual(report.bins.map(\.upload).reduce(0, +), 500)
                Check.expectEqual(report.bins.map(\.download).reduce(0, +), 1_500)
                let byName = Dictionary(uniqueKeysWithValues: report.networks.map { ($0.defaultLabel, $0) })
                Check.expectEqual(byName["Net A"]?.bytes, 1_200)
                Check.expectEqual(byName["Net A"]?.bytesOut, 200)
                Check.expectEqual(byName["Net B"]?.bytesOut, 300)
                Check.expectEqual(report.sessions.map(\.bytesOut).sorted(), [200, 300])
                let apps = Dictionary(uniqueKeysWithValues: report.apps.map { ($0.displayName, $0) })
                Check.expectEqual(apps["Safari"]?.totalOut, 150)
                Check.expectEqual(apps["Zoom"]?.totalOut, 300)
            }

            let hours = history.report(for: day(reference, cal)).bins
            Check.expectEqual(hours[9].upByKind[.wifi], 200)
            Check.expectEqual(hours[9].download, 1_000)
            Check.expectEqual(hours[10].upByKind[.hotspot], 300)
            Check.expectEqual(hours[10].download, 500)
            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.peakDownload, 1_000)
            Check.expectEqual(report.peakUpload, 300)
        }

        Check.test("traffic lands in the hour it happened") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 100, bytesOut: 0, now: reference)               // 09:10
            history.recordInterface(bytesIn: 40, bytesOut: 0, now: reference + 5 * 60)       // 09:15
            history.recordInterface(bytesIn: 7, bytesOut: 0, now: reference + 20 * 60)      // 09:30

            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.bins.count, 24)
            Check.expectEqual(report.bins[9].total, 147)
            Check.expectEqual(report.bins.filter { $0.total > 0 }.count, 1)
            Check.expectEqual(report.peakBin, 147)
        }

        Check.test("a week's bars are its days, Monday first") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 10, bytesOut: 0, now: reference)
            history.recordInterface(bytesIn: 20, bytesOut: 0, now: reference + 10 * 60)

            let report = history.report(for: HistoryPeriod(scale: .week, containing: reference,
                                                           calendar: cal))
            Check.expectEqual(report.bins.count, 7)
            Check.expectEqual(cal.component(.weekday, from: report.bins[0].interval.start), 2)
            Check.expectEqual(report.bins[2].total, 30, "Wednesday")
        }

        Check.test("what was written survives a relaunch") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            do {
                let history = UsageHistory(databaseURL: url, calendar: cal)
                history.join(network("A"), label: "Net A", switched: false, now: reference)
                history.recordInterface(bytesIn: 900, bytesOut: 100, now: reference)
                history.recordApps([(app("Mail"), 900, 100)], now: reference)
                history.flush()
            }
            let reopened = UsageHistory(databaseURL: url, calendar: cal)
            let report = reopened.report(for: day(reference, cal))
            Check.expectEqual(report.total, 1_000)
            Check.expectEqual(report.apps.first?.displayName, "Mail")
            Check.expectEqual(report.recordingSince,
                              cal.dateInterval(of: .hour, for: reference)?.start)
        }

        Check.test("an unreadable file is moved aside, not deleted") {
            let url = temporaryURL(); defer { remove(url) }
            try? Data("not a database".utf8).write(to: url)
            let history = UsageHistory(databaseURL: url, calendar: calendar())
            Check.expectTrue(history.isAvailable)
            let directory = url.deletingLastPathComponent()
            let stem = url.deletingPathExtension().lastPathComponent
            let aside = (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?
                .filter { $0.hasPrefix(stem + ".unreadable-") } ?? []
            Check.expectEqual(aside.count, 1)
            for name in aside {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
        }
    }

    Check.suite("UsageHistory — sessions") {

        Check.test("joining a different network starts a new session") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 100, bytesOut: 0, now: reference)
            history.join(network("B", kind: .hotspot), label: "Net B", switched: true,
                         now: reference + 60)
            history.recordInterface(bytesIn: 30, bytesOut: 0, now: reference + 61)

            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.sessions.map(\.session.networkID), ["B", "A"])
            Check.expectEqual(report.sessions.map(\.bytes), [30, 100])
            Check.expectEqual(report.byKind[.wifi], 100)
            Check.expectEqual(report.byKind[.hotspot], 30)
            Check.expectEqual(report.networks.map(\.id), ["A", "B"])
        }

        // #70: with the router's address unreadable, home Wi-Fi and a hotspot
        // came in as one network that changed kind. Relabelling the visit made
        // the hour on Wi-Fi read as Hotspot.
        Check.test("a network that changes kind starts a new session") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 300, bytesOut: 0, now: reference)
            history.join(network("A", kind: .hotspot), label: "Net A", switched: false,
                         now: reference + 60)
            history.recordInterface(bytesIn: 40, bytesOut: 0, now: reference + 61)

            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.sessions.count, 2)
            Check.expectEqual(report.byKind[.wifi], 300)
            Check.expectEqual(report.byKind[.hotspot], 40)
        }

        // Offline is a gap, not a place — the store's rule, §4.2.
        Check.test("an offline blip and a rejoin continue the same session") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 100, bytesOut: 0, now: reference)
            history.join(.offline, label: "No Connection", switched: false, now: reference + 10)
            history.recordInterface(bytesIn: 5, bytesOut: 0, now: reference + 11)
            history.join(network("A"), label: "Net A", switched: false, now: reference + 20)
            history.recordInterface(bytesIn: 50, bytesOut: 0, now: reference + 21)

            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.sessions.count, 1)
            Check.expectEqual(report.sessions.first?.bytes, 155)
        }

        // A lid closed for lunch and opened on the same hotspot is a new visit.
        Check.test("a long silence makes the next traffic a new visit") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 100, bytesOut: 0, now: reference)
            history.recordInterface(bytesIn: 20, bytesOut: 0, now: reference + 31 * 60)

            let sessions = history.report(for: day(reference, cal)).sessions
            Check.expectEqual(sessions.count, 2)
            Check.expectEqual(sessions.map(\.session.networkID), ["A", "A"])
            Check.expectEqual(sessions.map(\.bytes), [20, 100])
        }

        // Woken somewhere new: the first packets arrive before the path monitor
        // names the network, and belong to the network it then names.
        Check.test("a visit opened by traffic adopts the network joined right after") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 100, bytesOut: 0, now: reference)
            let wake = reference + 2 * 3600
            history.recordInterface(bytesIn: 7, bytesOut: 0, now: wake)
            history.join(network("B"), label: "Net B", switched: true, now: wake + 3)
            history.recordInterface(bytesIn: 3, bytesOut: 0, now: wake + 4)

            let sessions = history.report(for: day(reference, cal)).sessions
            Check.expectEqual(sessions.map(\.session.networkID), ["B", "A"])
            Check.expectEqual(sessions.map(\.bytes), [10, 100])
        }

        Check.test("adoption is only for the first moments of a visit") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 100, bytesOut: 0, now: reference)
            let wake = reference + 2 * 3600
            history.recordInterface(bytesIn: 7, bytesOut: 0, now: wake)
            history.join(network("B"), label: "Net B", switched: true, now: wake + 120)

            let sessions = history.report(for: day(reference, cal)).sessions
            Check.expectEqual(sessions.map(\.session.networkID), ["A", "A"])
        }

        Check.test("a relaunch on the same network continues the session") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            do {
                let history = UsageHistory(databaseURL: url, calendar: cal)
                history.join(network("A"), label: "Net A", switched: false, now: reference)
                history.recordInterface(bytesIn: 100, bytesOut: 0, now: reference)
                history.flush()
            }
            let relaunched = UsageHistory(databaseURL: url, calendar: cal)
            // Traffic during the path monitor's debounce, then the network.
            relaunched.recordInterface(bytesIn: 1, bytesOut: 0, now: reference + 300)
            relaunched.join(network("A"), label: "Net A", switched: false, now: reference + 302)
            relaunched.recordInterface(bytesIn: 9, bytesOut: 0, now: reference + 303)

            let sessions = relaunched.report(for: day(reference, cal)).sessions
            Check.expectEqual(sessions.count, 1)
            Check.expectEqual(sessions.first?.bytes, 110)
        }

        Check.test("a session ends at its last traffic, not at the next join") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1, bytesOut: 0, now: reference + 600)
            history.join(network("B"), label: "Net B", switched: true, now: reference + 1_200)

            let a = history.report(for: day(reference, cal)).sessions.first?.session
            Check.expectEqual(a?.start, reference)
            Check.expectEqual(a?.end, reference + 600)
        }

        // The store reports the new network before metering re-evaluates, so at
        // the moment of the join the verdict still describes the session ending.
        Check.test("each session keeps the metered verdict of its own network") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            var metered = true
            history.isMetered = { metered }
            history.join(network("H", kind: .hotspot), label: "Hotspot", switched: false,
                         now: reference)
            history.recordInterface(bytesIn: 500, bytesOut: 0, now: reference)
            history.join(network("W"), label: "Wi-Fi", switched: true, now: reference + 60)
            metered = false
            history.recordInterface(bytesIn: 80, bytesOut: 0, now: reference + 61)

            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.meteredBytes, 500)
            Check.expectEqual(report.sessions.map(\.session.isMetered), [false, true])
            Check.expectEqual(report.networks.first { $0.id == "H" }?.isMetered, true)
        }
    }

    Check.suite("UsageHistory — filters") {

        /// Two networks, two apps, one of which launched a child.
        func populated(_ url: URL, _ cal: Calendar) -> UsageHistory {
            let history = UsageHistory(databaseURL: url, calendar: cal)
            var metered = false
            history.isMetered = { metered }
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: reference)
            history.recordApps([(app("Terminal"), 100, 0),
                                (app("node", parent: "Terminal"), 300, 0),
                                (app("Safari"), 600, 0)], now: reference)
            // In the order the app sees them: the store joins the hotspot, then
            // metering re-evaluates.
            history.join(network("B", kind: .hotspot), label: "Net B", switched: true,
                         now: reference + 60)
            metered = true
            history.recordInterface(bytesIn: 50, bytesOut: 0, now: reference + 61)
            history.recordApps([(app("Safari"), 50, 0)], now: reference + 61)
            history.flush()
            return history
        }

        Check.test("a network filter narrows everything to that network") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let report = populated(url, cal).report(for: day(reference, cal),
                                                    filter: HistoryFilter(networkID: "B"))
            Check.expectEqual(report.total, 50)
            Check.expectEqual(report.apps.map(\.displayName), ["Safari"])
            Check.expectEqual(report.sessions.count, 1)
        }

        Check.test("an app filter counts the app and everything it launched") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let report = populated(url, cal).report(for: day(reference, cal),
                                                    filter: HistoryFilter(appKey: "Terminal"))
            Check.expectEqual(report.total, 400)
            Check.expectEqual(report.apps.map(\.displayName), ["Terminal"])
            Check.expectEqual(report.apps.first?.children.map(\.displayName), ["node"])
            Check.expectEqual(report.bins[9].total, 400)
        }

        Check.test("an app filter splits that app's bytes by network") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let report = populated(url, cal).report(for: day(reference, cal),
                                                    filter: HistoryFilter(appKey: "Safari"))
            Check.expectEqual(report.total, 650)
            Check.expectEqual(report.networks.map(\.bytes), [600, 50])
        }

        // The All / Wi-Fi / Hotspot switch (#70).
        Check.test("a kind filter keeps only that kind of network") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = populated(url, cal)
            let hotspot = history.report(for: day(reference, cal),
                                         filter: HistoryFilter(kind: .hotspot))
            Check.expectEqual(hotspot.total, 50)
            Check.expectEqual(hotspot.networks.map(\.id), ["B"])
            Check.expectEqual(hotspot.apps.map(\.displayName), ["Safari"])
            let wifi = history.report(for: day(reference, cal), filter: HistoryFilter(kind: .wifi))
            Check.expectEqual(wifi.total, 1_000)
            Check.expectEqual(wifi.byKind[.hotspot], nil)
        }

        Check.test("History opens on Hotspot while the Mac is on one") {
            Check.expectEqual(HistoryFilter.opening(on: .hotspot), HistoryFilter(kind: .hotspot))
            Check.expectEqual(HistoryFilter.opening(on: .wifi), HistoryFilter())
            Check.expectEqual(HistoryFilter.opening(on: .offline), HistoryFilter())
        }

        // Each app's bar is split into the chart's colours (#70).
        Check.test("an app's bytes are split by the kind of network they used") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let report = populated(url, cal).report(for: day(reference, cal))
            let safari = report.apps.first { $0.displayName == "Safari" }
            Check.expectEqual(safari?.kinds, [.wifi: 600, .hotspot: 50])
            Check.expectEqual(safari?.total, 650)
            let terminal = report.apps.first { $0.displayName == "Terminal" }
            Check.expectEqual(terminal?.kinds, [.wifi: 400], "its own 100 and node's 300")
        }

        Check.test("a session filter is that one visit") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = populated(url, cal)
            let all = history.report(for: day(reference, cal))
            let first = all.sessions.last!.session
            let report = history.report(for: day(reference, cal),
                                        filter: HistoryFilter(sessionID: first.id))
            Check.expectEqual(report.total, 1_000)
            Check.expectEqual(report.apps.map(\.displayName), ["Safari", "Terminal"])
        }

        Check.test("app rows nest children and group system processes as the popover does") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 0, now: reference)
            history.recordApps([(app("mDNSResponder", isSystem: true), 200, 0),
                                (app("Code"), 10, 0),
                                (app("claude", parent: "Code"), 90, 0)], now: reference)
            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.apps.map(\.displayName), ["Code"])
            Check.expectEqual(report.apps.first?.total, 100)
            Check.expectEqual(report.systemRows.map(\.displayName), ["mDNSResponder"])
            Check.expectEqual(report.systemTotal, 200)
        }
    }

    Check.suite("UsageHistory — retention, clearing, export") {

        Check.test("retention deletes what is older than the window, and nothing newer") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let now = Date()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.retention = .oneMonth
            let old = now - 40 * 86_400, recent = now - 2 * 86_400
            history.join(network("A"), label: "Net A", switched: false, now: old)
            history.recordInterface(bytesIn: 111, bytesOut: 0, now: old)
            history.recordApps([(app("Old"), 111, 0)], now: old)
            history.join(network("B"), label: "Net B", switched: true, now: recent)
            history.recordInterface(bytesIn: 222, bytesOut: 0, now: recent)
            history.flush(now: old)
            history.prune(now: now)

            let year = HistoryPeriod(scale: .year, containing: now, calendar: cal)
            let lastYear = year.shifted(by: -1, calendar: cal)
            let total = history.report(for: year).total + history.report(for: lastYear).total
            Check.expectEqual(total, 222)
            Check.expectEqual(history.report(for: year).apps.count, 0)
        }

        Check.test("clearing deletes everything, and the current visit carries on") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 500, bytesOut: 0, now: reference)
            history.flush()
            history.clear(now: reference + 60)
            Check.expectEqual(history.report(for: day(reference, cal)).total, 0)
            Check.expectNil(history.report(for: day(reference, cal)).recordingSince)

            history.recordInterface(bytesIn: 9, bytesOut: 0, now: reference + 61)
            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.total, 9)
            Check.expectEqual(report.sessions.first?.session.start, reference + 60)
            Check.expectEqual(report.sessions.first?.session.networkID, "A")
        }

        Check.test("CSV adds up to the window's total, with the unattributed rest") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 100, now: reference)
            history.recordApps([(app("Safari"), 600, 60), (app("Mail, Calendar"), 100, 10)],
                               now: reference)
            let csv = history.exportCSV(for: day(reference, cal),
                                        networkName: { $0 == "A" ? "Home" : nil })
            let lines = csv.split(separator: "\n").map(String.init)
            Check.expectEqual(lines.count, 4)
            Check.expectEqual(lines[0], "Hour,Network,Network Type,Metered,App,Downloaded (bytes),"
                                        + "Uploaded (bytes),Update That Got Through")
            Check.expectEqual(lines[1], "2026-10-21 09:00,Home,Wi-Fi,No,Safari,600,60,")
            Check.expectEqual(lines[2], "2026-10-21 09:00,Home,Wi-Fi,No,\"Mail, Calendar\",100,10,")
            Check.expectEqual(lines[3], "2026-10-21 09:00,Home,Wi-Fi,No,Not attributed to an app,300,30,")
        }

        Check.test("CSV quotes only what needs quoting") {
            Check.expectEqual(UsageHistory.csvField("Safari"), "Safari")
            Check.expectEqual(UsageHistory.csvField("a,b"), "\"a,b\"")
            Check.expectEqual(UsageHistory.csvField("say \"hi\""), "\"say \"\"hi\"\"\"")
        }
    }

    Check.suite("UsageHistory — updates that got through") {
        func hotspotWithTraffic(_ history: UsageHistory) {
            history.join(network("H", kind: .hotspot), label: "Net H", switched: false, now: reference)
            history.recordInterface(bytesIn: 1_000, bytesOut: 100, now: reference)
            history.recordApps([(app("Slack"), 600, 60)], now: reference)
        }

        Check.test("an update is kept with its visit, once per report, its figures kept current") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            hotspotWithTraffic(history)
            let slack = UpdateWatch.Sighting(name: "Slack", source: .download, bytes: 100_000_000,
                                             lastSeen: reference.addingTimeInterval(60))
            history.recordUpdates([slack], report: reference, networkID: "H")
            history.flush(now: reference)

            var grown = slack
            grown.bytes = 120_000_000
            grown.version = "4.41"
            history.recordUpdates([grown], report: reference, networkID: "H")

            let report = history.report(for: day(reference, cal))
            Check.expectEqual(report.updates.count, 1)
            Check.expectEqual(report.updates.first?.label, "Slack updated to 4.41")
            Check.expectEqual(report.updates.first?.bytes, 120_000_000)
            Check.expectEqual(report.sessions.first.map { report.updates(in: $0.id).count }, 1)
        }

        Check.test("updates are named for their app, and say when they're the most it could be") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            hotspotWithTraffic(history)
            history.recordUpdates([UpdateWatch.Sighting(name: "GoogleUpdater", app: "Google Chrome",
                                                        source: .traffic, bytes: 5_000_000, lastSeen: reference),
                                   UpdateWatch.Sighting(name: "Granola", source: .download, bytes: 3_000_000,
                                                        lastSeen: reference, isSizeOnDisk: true)],
                                  report: reference, networkID: "H")
            let updates = history.report(for: day(reference, cal)).updates
            Check.expectEqual(Set(updates.map(\.appName)), ["Google Chrome", "Granola"])
            Check.expectTrue(updates.first { $0.appName == "Granola" }?.amount.hasPrefix("up to ") ?? false)
        }

        Check.test("Clear History takes its updates with it") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            hotspotWithTraffic(history)
            history.recordUpdates([UpdateWatch.Sighting(name: "Slack", source: .download, bytes: 5_000_000,
                                                        lastSeen: reference)],
                                  report: reference, networkID: "H")
            history.flush(now: reference)
            history.clear(now: reference)
            Check.expectTrue(history.report(for: day(reference, cal)).updates.isEmpty)
            Check.expectEqual(history.exportCSV(for: day(reference, cal)).split(separator: "\n").count, 1)
        }

        Check.test("CSV puts each update on its app's line, or a line of its own with no bytes") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            hotspotWithTraffic(history)
            history.recordUpdates([UpdateWatch.Sighting(name: "Slack", source: .download, bytes: 120_000_000,
                                                        lastSeen: reference, version: "4.41"),
                                   UpdateWatch.Sighting(name: "GoogleUpdater", app: "Google Chrome",
                                                        source: .traffic, bytes: 5_000_000, lastSeen: reference)],
                                  report: reference, networkID: "H")
            let lines = history.exportCSV(for: day(reference, cal)).split(separator: "\n").map(String.init)
            Check.expectEqual(lines[1], "2026-10-21 09:00,Net H,Hotspot,No,Slack,600,60,"
                                        + UsageHistory.csvField("Slack updated to 4.41, "
                                                                + ByteFormat.bytes(120_000_000)))
            Check.expectTrue(lines.contains("2026-10-21 09:00,Net H,Hotspot,No,Google Chrome,0,0,"
                                            + UsageHistory.csvField("Google Chrome downloaded an update, "
                                                                    + ByteFormat.bytes(5_000_000))),
                             lines.joined(separator: "\n"))
        }
    }

    Check.suite("UsageStore → history") {

        Check.test("the store forwards every byte and every network change") {
            let historyURL = temporaryURL(); defer { remove(historyURL) }
            let storeURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("usage-history-test-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: storeURL) }
            let history = UsageHistory(databaseURL: historyURL)
            let store = UsageStore(storeURL: storeURL, history: history)
            let now = Date()

            store.setCurrentNetwork(network("A"), now: now)
            store.recordInterface(bytesIn: 400, bytesOut: 40, now: now)
            store.recordApps([(app("Safari"), 400, 40)], now: now)
            store.setCurrentNetwork(network("B"), now: now + 1)
            store.recordInterface(bytesIn: 10, bytesOut: 0, now: now + 2)
            store.save()

            let report = history.report(for: HistoryPeriod(scale: .day, containing: now))
            Check.expectEqual(report.total, 450)
            Check.expectEqual(report.sessions.count, 2)
            // Reset Now clears the counter, never the history.
            store.resetCurrentNetwork(now: now + 3)
            Check.expectEqual(history.report(for: HistoryPeriod(scale: .day, containing: now)).total,
                              450)
        }
    }

    Check.suite("Usage History window — calendar rollover") {
        let url = temporaryURL()
        defer { remove(url) }
        let cal = calendar("Europe/Belgrade")
        let midnight = cal.startOfDay(for: reference)
        let beforeMidnight = midnight.addingTimeInterval(-1)
        var present = beforeMidnight
        let defaults = Check.defaults("history-rollover")
        let history = UsageHistory(databaseURL: url, calendar: cal)
        let earlier = cal.date(byAdding: .day, value: -1, to: beforeMidnight)!
        history.join(network("A"), label: "Net A", switched: false, now: earlier)
        history.recordInterface(bytesIn: 50, bytesOut: 0, now: earlier)
        history.recordApps([(app("Notes"), 50, 0)], now: earlier)
        history.recordInterface(bytesIn: 600, bytesOut: 0, now: beforeMidnight)
        history.recordApps([(app("Safari"), 600, 0)], now: beforeMidnight)
        history.recordInterface(bytesIn: 200, bytesOut: 0, now: midnight)
        history.recordApps([(app("Mail"), 200, 0)], now: midnight)

        let store = UsageStore(storeURL: url.appendingPathExtension("json"), calendar: cal, history: history)
        let metering = MeteringController(store: store,
                                          journal: SuppressionJournal(url: url.appendingPathExtension("journal")),
                                          suppressors: [], defaults: defaults)
        let model = HistoryViewModel(monitor: MonitorViewModel(store: store, metering: metering),
                                     calendar: cal, defaults: defaults, now: { present })

        func waitUntil(_ condition: () -> Bool) {
            let deadline = Date() + 2
            while !condition() && Date() < deadline { RunLoop.main.run(until: Date() + 0.01) }
            Check.expectTrue(condition(), "the window did not refresh")
        }

        Check.test("Today switches to the new day's report and Yesterday keeps its bytes") {
            present = beforeMidnight
            Check.expectFalse(model.hasRead, "No history yet, before anyone looked (#1041)")
            model.windowDidOpen()
            defer { model.windowDidClose() }
            model.kind = .wifi
            waitUntil { model.report.total == 600 }
            Check.expectTrue(model.hasRead)
            Check.expectEqual(model.title, "Today")
            Check.expectEqual(model.report.apps.map(\.displayName), ["Safari"])

            present = midnight
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
            waitUntil { model.report.total == 200 }
            Check.expectEqual(model.title, "Today")
            Check.expectEqual(model.period.start, midnight)
            Check.expectEqual(model.report.apps.map(\.displayName), ["Mail"])
            Check.expectEqual(model.filter.kind, .wifi)
            waitUntil { model.todayTotal == 200 }

            model.step(-1)
            waitUntil { model.report.total == 600 }
            Check.expectEqual(model.title, "Yesterday")
            Check.expectEqual(model.report.apps.map(\.displayName), ["Safari"])
        }

        Check.test("midnight updates a relative title while leaving a past day selected") {
            present = beforeMidnight
            model.windowDidOpen()
            defer { model.windowDidClose() }
            model.step(-1)
            let selected = model.period
            Check.expectEqual(model.title, "Yesterday")
            waitUntil { model.report.total == 50 }

            var refreshed = false
            let observation = model.objectWillChange.sink { refreshed = true }
            defer { observation.cancel() }
            present = midnight
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
            waitUntil { refreshed }
            Check.expectEqual(model.period, selected)
            Check.expectTrue(model.title != "Yesterday")
            Check.expectTrue(model.canStepForward)
        }

        Check.test("returning to the section catches up after a missed week boundary") {
            present = beforeMidnight
            model.windowDidOpen()
            model.scale = .week
            let previousWeek = model.period
            waitUntil { model.report.total == 850 }
            model.windowDidClose()

            present = previousWeek.end.addingTimeInterval(60)
            history.recordInterface(bytesIn: 300, bytesOut: 0, now: present)
            var loaded = false
            let observation = model.$report.dropFirst().sink { loaded = $0.total == 300 }
            defer { observation.cancel() }
            model.windowDidOpen(reset: false)
            defer { model.windowDidClose() }
            Check.expectEqual(model.period.start, previousWeek.end)
            Check.expectEqual(model.report.period, model.period)
            Check.expectEqual(model.report.total, 0, "the previous week's bytes stayed visible")
            Check.expectTrue(model.canStepBack, "the earlier week cannot be reached while loading")
            waitUntil { loaded }
        }
    }

    Check.suite("The period follows the calendar (#776)") {
        let cal = calendar("Europe/Belgrade")
        let midnight = cal.startOfDay(for: reference)
        let beforeMidnight = midnight.addingTimeInterval(-1)

        Check.test("Today moves on at midnight; a day someone chose stays, its heading to change") {
            var present = beforeMidnight
            let follower = PeriodFollower(calendar: cal, now: { present })
            let today = HistoryPeriod(scale: .day, containing: present, calendar: cal)
            follower.shown(today, changed: true)
            Check.expectEqual(follower.check(today), .reload)
            present = midnight
            Check.expectEqual(follower.check(today), .moveOn(HistoryPeriod(scale: .day, containing: midnight, calendar: cal)))

            present = beforeMidnight
            let yesterday = today.shifted(by: -1, calendar: cal)
            follower.shown(yesterday, changed: true)
            Check.expectEqual(follower.check(yesterday), .none)
            Check.expectEqual(follower.check(yesterday, reopening: true), .reload)
            present = midnight
            Check.expectEqual(follower.check(yesterday), .retitle)
            Check.expectEqual(follower.check(yesterday), .none)
        }

        Check.test("the same period shown again with another filter still moves on once it has passed") {
            var present = beforeMidnight
            let follower = PeriodFollower(calendar: cal, now: { present })
            let today = HistoryPeriod(scale: .day, containing: present, calendar: cal)
            follower.shown(today, changed: true)
            present = midnight + 10
            follower.shown(today, changed: false)
            Check.expectEqual(follower.check(today), .moveOn(HistoryPeriod(scale: .day, containing: midnight, calendar: cal)))
        }

        func waitUntil(_ what: String, _ condition: () -> Bool) {
            let deadline = Date() + 3
            while !condition() && Date() < deadline { RunLoop.main.run(until: Date() + 0.01) }
            Check.expectTrue(condition(), what)
        }

        func setUp(_ name: String) -> (URL, UsageHistory, MonitorViewModel, UserDefaults) {
            let url = temporaryURL()
            let defaults = Check.defaults(name)
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: beforeMidnight - 3_600)
            let store = UsageStore(storeURL: url.appendingPathExtension("json"), calendar: cal, history: history)
            let metering = MeteringController(store: store,
                                              journal: SuppressionJournal(url: url.appendingPathExtension("journal")),
                                              suppressors: [], defaults: defaults)
            return (url, history, MonitorViewModel(store: store, metering: metering), defaults)
        }

        Check.test("Connections left on Today shows the new day's servers after midnight") {
            let (url, history, monitor, defaults) = setUp("connections-rollover")
            defer { remove(url) }
            let teams = app("Teams")
            history.recordApps([(teams, 600, 0)],
                               servers: [teams.key: ["52.112.0.1": ByteCounts(bytesIn: 600, bytesOut: 0)]],
                               now: beforeMidnight)
            history.recordApps([(teams, 200, 0)],
                               servers: [teams.key: ["52.112.0.2": ByteCounts(bytesIn: 200, bytesOut: 0)]],
                               now: midnight)
            var present = beforeMidnight
            let model = ConnectionsViewModel(monitor: monitor, calendar: cal, defaults: defaults, now: { present })
            model.windowDidOpen()
            defer { model.windowDidClose() }
            model.measure = .bytes
            model.setKind(.wifi)
            func total() -> Int64 { model.bins.reduce(0) { $0 + $1.bytes } }
            waitUntil("today's servers before midnight") { total() == 600 }

            // What's on screen the moment the period moves on.
            var shownWhenMoved: Int64?
            var loadingWhenMoved = false
            let moved = model.$period.dropFirst().sink { _ in
                shownWhenMoved = total()
                loadingWhenMoved = !model.hasLoaded && model.rulesActivity.traffic.isEmpty
            }
            defer { moved.cancel() }
            present = midnight
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
            waitUntil("the period moves on") { model.period.start == midnight }
            Check.expectEqual(shownWhenMoved, 0, "yesterday's servers stayed under the new day")
            Check.expectTrue(loadingWhenMoved, "it says it's loading, not that the day is empty")
            waitUntil("the new day's servers") { total() == 200 }
            Check.expectEqual(model.title, "Today")
            Check.expectEqual(model.kind, .wifi)

            model.step(-1)
            waitUntil("Yesterday keeps its servers") { total() == 600 }
            Check.expectEqual(model.title, "Yesterday")
        }

        Check.test("Ads & Trackers left on Today shows the new day's blocks; a day chosen stays") {
            let (url, history, monitor, defaults) = setUp("ads-rollover")
            defer { remove(url) }
            history.recordListBlocks([(app("Chrome"), "ad.doubleclick.net", "ads")], now: beforeMidnight)
            history.recordListBlocks([(app("Chrome"), "ad.doubleclick.net", "ads"),
                                      (app("Chrome"), "stats.doubleclick.net", "ads")], now: midnight)
            var present = beforeMidnight
            let ads = AdsViewModel(monitor: monitor, calendar: cal, defaults: defaults, now: { present })
            ads.windowDidOpen()
            defer { ads.windowDidClose() }
            Check.expectEqual(ads.periodTotal, 1)

            present = midnight
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
            waitUntil("the new day's blocks") { ads.periodTotal == 2 }
            Check.expectEqual(ads.title, "Today")
            Check.expectEqual(ads.listsToday["ads"], 2)

            ads.step(-1)
            Check.expectEqual(ads.periodTotal, 1)
            Check.expectEqual(ads.title, "Yesterday")
            let chosen = ads.period
            present = midnight + 86_400
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
            RunLoop.main.run(until: Date() + 0.05)
            Check.expectEqual(ads.period, chosen, "a day chosen by hand stays")
            Check.expectTrue(ads.title != "Yesterday")
        }
    }

    Check.suite("HistoryPeriod") {

        Check.test("a day has 24 hourly bars, 23 and 25 at the daylight saving changes") {
            let york = calendar("America/New_York")
            let ordinary = york.date(from: DateComponents(year: 2026, month: 10, day: 21, hour: 12))!
            let spring = york.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))!
            let autumn = york.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 12))!
            Check.expectEqual(day(ordinary, york).bins(calendar: york).count, 24)
            Check.expectEqual(day(spring, york).bins(calendar: york).count, 23)
            Check.expectEqual(day(autumn, york).bins(calendar: york).count, 25)
        }

        Check.test("months have a bar per day, years a bar per month") {
            let cal = calendar()
            let february = cal.date(from: DateComponents(year: 2026, month: 2, day: 10))!
            Check.expectEqual(HistoryPeriod(scale: .month, containing: february, calendar: cal)
                .bins(calendar: cal).count, 28)
            Check.expectEqual(HistoryPeriod(scale: .year, containing: february, calendar: cal)
                .bins(calendar: cal).count, 12)
        }

        Check.test("stepping back crosses the year") {
            let cal = calendar()
            let january = cal.date(from: DateComponents(year: 2026, month: 1, day: 5))!
            let previous = HistoryPeriod(scale: .month, containing: january, calendar: cal)
                .shifted(by: -1, calendar: cal)
            Check.expectEqual(previous.start, cal.date(from: DateComponents(year: 2025, month: 12, day: 1)))
            Check.expectEqual(previous.end, cal.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        }

        Check.test("titles name the period the way a person would") {
            let cal = calendar()
            let english = Locale(identifier: "en_US")
            func title(_ scale: HistoryScale, _ steps: Int) -> String {
                HistoryPeriod(scale: scale, containing: reference, calendar: cal)
                    .shifted(by: steps, calendar: cal)
                    .title(now: reference, calendar: cal, locale: english)
            }
            Check.expectEqual(title(.day, 0), "Today")
            Check.expectEqual(title(.day, -1), "Yesterday")
            Check.expectEqual(title(.day, -2), "Monday, Oct 19")
            Check.expectEqual(title(.day, -365), "Oct 21, 2025")
            Check.expectEqual(title(.week, 0), "This Week")
            Check.expectEqual(title(.week, -1), "Last Week")
            // DateIntervalFormatter sets the dash between thin spaces.
            Check.expectEqual(title(.week, -2).replacingOccurrences(of: "\u{2009}", with: " "),
                              "Oct 5 – 11")
            Check.expectEqual(title(.month, 0), "October 2026")
            Check.expectEqual(title(.year, -1), "2025")
        }

        Check.test("a daily average divides by the days that have happened") {
            let cal = calendar()
            let month = HistoryPeriod(scale: .month, containing: reference, calendar: cal)
            Check.expectEqual(month.elapsedDays(now: reference, calendar: cal), 21)
            Check.expectEqual(month.shifted(by: -1, calendar: cal)
                .elapsedDays(now: reference, calendar: cal), 30)
            Check.expectEqual(month.shifted(by: 1, calendar: cal)
                .elapsedDays(now: reference, calendar: cal), 0)
        }
    }

    Check.suite("HistoryAxis") {

        Check.test("gridlines fall on round 1024-based values") {
            let gib: Int64 = 1 << 30
            let ticks = HistoryAxis.ticks(forMaximum: gib * 335 / 100)
            Check.expectEqual(ticks, [0, gib, 2 * gib, 3 * gib, 4 * gib])
            Check.expectEqual(ticks.map { HistoryAxis.label($0, inUnitOf: ticks.last!) },
                              ["0", "1 GB", "2 GB", "3 GB", "4 GB"])
        }

        Check.test("every label on an axis uses the top value's unit") {
            let gib: Int64 = 1 << 30
            let ticks = HistoryAxis.ticks(forMaximum: gib * 3 / 2)
            Check.expectEqual(ticks.map { HistoryAxis.label($0, inUnitOf: ticks.last!) },
                              ["0", "0.5 GB", "1 GB", "1.5 GB"])
        }

        Check.test("an empty period still has an axis") {
            Check.expectEqual(HistoryAxis.ticks(forMaximum: 0), [0, 1024])
        }

        // #883: downloads above the line, uploads below it, on one scale.
        Check.test("a mirrored axis: small uploads take their room, with no line crowding the 0") {
            let gib: Int64 = 1 << 30, mib: Int64 = 1 << 20
            let axis = HistoryAxis.mirrored(down: gib * 335 / 100, up: 30 * mib)
            Check.expectEqual(axis.top, 4 * gib)
            Check.expectTrue(axis.bottom >= 30 * mib && axis.bottom < 40 * mib)
            Check.expectEqual(axis.ticks, [0, gib, 2 * gib, 3 * gib, 4 * gib])
        }

        Check.test("a mirrored axis prints both sides in the top's unit") {
            let gib: Int64 = 1 << 30
            let axis = HistoryAxis.mirrored(down: gib * 335 / 100, up: gib * 3 / 2)
            Check.expectEqual(axis.ticks, [-gib, 0, gib, 2 * gib, 3 * gib, 4 * gib])
            Check.expectEqual(axis.ticks.map { HistoryAxis.label(abs($0), inUnitOf: max(axis.top, axis.bottom)) },
                              ["1 GB", "0", "1 GB", "2 GB", "3 GB", "4 GB"])
        }

        Check.test("a mirrored axis with nothing uploaded has nothing below the line") {
            let gib: Int64 = 1 << 30
            let axis = HistoryAxis.mirrored(down: gib * 3 / 2, up: 0)
            Check.expectEqual(axis.bottom, 0)
            Check.expectEqual(axis.ticks, HistoryAxis.ticks(forMaximum: gib * 3 / 2))
            Check.expectEqual(HistoryAxis.mirrored(down: 0, up: 0).ticks, [0, 1024])
        }

        Check.test("uploads bigger than downloads still fit below the line") {
            let gib: Int64 = 1 << 30
            let axis = HistoryAxis.mirrored(down: gib / 4, up: gib * 3)
            Check.expectTrue(axis.bottom >= gib * 3)
            Check.expectTrue(axis.top >= gib / 4)
            Check.expectEqual(axis.ticks.first, -axis.bottom)
            Check.expectEqual(axis.ticks.last, axis.top)
        }

        Check.test("the bar a moment falls in is found at the edges too") {
            let starts = (0..<4).map { Date(timeIntervalSince1970: TimeInterval($0 * 10)) }
            Check.expectNil(UsageHistory.binIndex(of: Date(timeIntervalSince1970: -1), in: starts))
            Check.expectEqual(UsageHistory.binIndex(of: Date(timeIntervalSince1970: 0), in: starts), 0)
            Check.expectEqual(UsageHistory.binIndex(of: Date(timeIntervalSince1970: 19), in: starts), 1)
            Check.expectEqual(UsageHistory.binIndex(of: Date(timeIntervalSince1970: 99), in: starts), 3)
        }
    }

    Check.suite("UsageHistory — servers") {

        func bytes(_ bytesIn: Int64, _ bytesOut: Int64) -> ByteCounts {
            ByteCounts(bytesIn: bytesIn, bytesOut: bytesOut)
        }

        Check.test("records which servers each app talked to, summed by the hour") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordApps([(app("Teams"), 700, 70)],
                               servers: ["Teams": ["52.112.0.1": bytes(500, 50),
                                                   "13.107.6.1": bytes(200, 20)]],
                               now: reference)
            history.flush()
            history.recordApps([(app("Teams"), 100, 10)],
                               servers: ["Teams": ["52.112.0.1": bytes(100, 10)]],
                               now: reference + 60)

            let servers = history.servers(in: day(reference, cal))
            Check.expectEqual(servers.map(\.address), ["52.112.0.1", "13.107.6.1"], "biggest first")
            Check.expectEqual(servers.first?.bytesIn, 600, "across a flush, into one row")
            Check.expectEqual(servers.first?.appKey, "Teams")
            Check.expectEqual(servers.first?.firstSeen,
                              cal.dateInterval(of: .hour, for: reference)?.start)
        }

        Check.test("keeps two apps on one server apart") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordApps([(app("Chrome"), 300, 0), (app("Spotlight"), 100, 0)],
                               servers: ["Chrome": ["142.250.0.1": bytes(300, 0)],
                                         "Spotlight": ["142.250.0.1": bytes(100, 0)]],
                               now: reference)
            let servers = history.servers(in: day(reference, cal))
            Check.expectEqual(servers.map(\.appKey), ["Chrome", "Spotlight"])
            Check.expectEqual(Set(servers.map(\.address)), ["142.250.0.1"])
        }

        // The window's All / Wi-Fi / Hotspot switch and its app filter use the
        // same filter as History.
        Check.test("filters by kind of network and by app") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordApps([(app("Chrome"), 300, 0)],
                               servers: ["Chrome": ["142.250.0.1": bytes(300, 0)]], now: reference)
            history.join(network("P", kind: .hotspot), label: "Phone", switched: true,
                         now: reference + 60)
            history.recordApps([(app("Mail"), 50, 0)],
                               servers: ["Mail": ["17.42.0.1": bytes(50, 0)]], now: reference + 61)

            Check.expectEqual(history.servers(in: day(reference, cal),
                                              filter: HistoryFilter(kind: .hotspot)).map(\.address),
                              ["17.42.0.1"])
            Check.expectEqual(history.servers(in: day(reference, cal),
                                              filter: HistoryFilter(appKey: "Chrome")).map(\.address),
                              ["142.250.0.1"])
        }

        // A flush can hold two hours, written in no particular order.
        Check.test("first seen is the earliest hour, whichever is written first") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            history.recordApps([(app("Teams"), 10, 0)],
                               servers: ["Teams": ["52.112.0.1": bytes(10, 0)]], now: reference + 3_600)
            history.recordApps([(app("Teams"), 10, 0)],
                               servers: ["Teams": ["52.112.0.1": bytes(10, 0)]], now: reference)
            let servers = history.servers(in: day(reference, cal))
            Check.expectEqual(servers.first?.firstSeen, cal.dateInterval(of: .hour, for: reference)?.start)
            Check.expectEqual(servers.first?.bytesIn, 20)
        }

        // A BitTorrent client can reach thousands of peers an hour.
        Check.test("an app's servers past the hourly limit are added up as one") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network("A"), label: "Net A", switched: false, now: reference)
            let limit = UsageHistory.serversPerAppPerHour
            var peers: [String: ByteCounts] = [:]
            for index in 0..<(limit + 20) { peers["10.\(index / 256).\(index % 256).1"] = bytes(1, 0) }
            history.recordApps([(app("Torrent"), Int64(limit + 20), 0)], servers: ["Torrent": peers],
                               now: reference)

            let servers = history.servers(in: day(reference, cal))
            Check.expectEqual(servers.count, limit + 1)
            Check.expectEqual(servers.first(where: { $0.address == UsageHistory.otherServers })?.bytesIn, 20)
            Check.expectEqual(servers.reduce(0) { $0 + $1.bytesIn }, Int64(limit + 20), "no byte is lost")

            // A server already kept stays itself, and the next hour starts afresh.
            let kept = servers.first { $0.address != UsageHistory.otherServers }!.address
            history.recordApps([(app("Torrent"), 2, 0)],
                               servers: ["Torrent": [kept: bytes(1, 0), "192.0.2.1": bytes(1, 0)]],
                               now: reference + 60)
            history.recordApps([(app("Torrent"), 1, 0)], servers: ["Torrent": ["192.0.2.1": bytes(1, 0)]],
                               now: reference + 3_600)
            let after = history.servers(in: day(reference, cal))
            Check.expectEqual(after.first { $0.address == kept }?.bytesIn, 2)
            Check.expectEqual(after.first { $0.address == "192.0.2.1" }?.bytesIn, 1,
                              "only the next hour's sighting is kept by address")
            Check.expectEqual(after.first { $0.address == UsageHistory.otherServers }?.bytesIn, 21)
        }

        Check.test("retention and clearing reach the servers too") {
            let url = temporaryURL(); defer { remove(url) }
            let cal = calendar()
            let now = Date()
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.retention = .oneMonth
            let old = now - 40 * 86_400, recent = now - 2 * 86_400
            history.join(network("A"), label: "Net A", switched: false, now: old)
            history.recordApps([(app("Old"), 10, 0)],
                               servers: ["Old": ["198.51.100.1": bytes(10, 0)]], now: old)
            history.join(network("B"), label: "Net B", switched: true, now: recent)
            history.recordApps([(app("New"), 20, 0)],
                               servers: ["New": ["203.0.113.1": bytes(20, 0)]], now: recent)
            history.flush(now: old)
            history.prune(now: now)

            let year = HistoryPeriod(scale: .year, containing: now, calendar: cal)
            let both = history.servers(in: year) + history.servers(in: year.shifted(by: -1, calendar: cal))
            Check.expectEqual(both.map(\.address), ["203.0.113.1"])

            history.clear(now: now)
            Check.expectEqual(history.servers(in: year).count, 0)
        }
    }
}
