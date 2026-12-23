import Foundation
import NetworkMonitorCore

/// Notification Center's place, keeping what it was given.
private final class FakeNotifier: IncomingNotifier {
    var posts: [(title: String, body: String)] = []
    func post(title: String, body: String) { posts.append((title, body)) }
    func isRefused(_ answer: @escaping (Bool) -> Void) { answer(false) }
}

func runDataLimitTests() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    let gigabyte = Int64(DataLimit.bytesPerGigabyte)

    Check.suite("A data limit's period (#1012)") {
        func period(_ day: Int, _ now: Date) -> DateInterval {
            DataLimit(startDay: day).period(containing: now, calendar: calendar)
        }

        Check.test("runs from the start day to the next one, across a year's end") {
            Check.expectEqual(period(1, date(2026, 12, 23, 15)), DateInterval(start: date(2026, 12, 1), end: date(2027, 1, 1)))
            Check.expectEqual(period(15, date(2027, 1, 3)), DateInterval(start: date(2026, 12, 15), end: date(2027, 1, 15)))
        }

        Check.test("begins at the start day's midnight") {
            Check.expectEqual(period(15, date(2026, 12, 15)).start, date(2026, 12, 15))
            Check.expectEqual(period(15, date(2026, 12, 15) - 1).start, date(2026, 11, 15))
        }

        Check.test("a day the month doesn't have is its last: 28, 29, 30 and 31 days") {
            Check.expectEqual(period(31, date(2027, 2, 10)), DateInterval(start: date(2027, 1, 31), end: date(2027, 2, 28)))
            Check.expectEqual(period(31, date(2027, 2, 28, 9)), DateInterval(start: date(2027, 2, 28), end: date(2027, 3, 31)))
            Check.expectEqual(period(30, date(2028, 2, 29, 9)).start, date(2028, 2, 29))
            Check.expectEqual(period(31, date(2027, 4, 30, 1)), DateInterval(start: date(2027, 4, 30), end: date(2027, 5, 31)))
        }

        Check.test("every hour of two years is in one period, each starting where the last ended") {
            for day in [1, 28, 29, 30, 31] {
                var now = date(2027, 1, 1)
                var last: DateInterval?
                while now < date(2029, 1, 1) {
                    let next = period(day, now)
                    guard now >= next.start, now < next.end else {
                        return Check.expectTrue(false, "day \(day): \(now) isn't in \(next)")
                    }
                    if let last, next != last { Check.expectEqual(next.start, last.end) }
                    last = next
                    now += 3600 * 5
                }
            }
        }
    }

    Check.suite("A data limit's words (#1012)") {
        func left(_ used: Double) -> String {
            DataLimitUsage(limit: DataLimit(gigabytes: 10), used: Int64(used * Double(gigabyte)),
                           period: DateInterval(start: date(2026, 12, 1), duration: 1)).left
        }
        Check.test("what's left, reached, and over") {
            Check.expectEqual(left(5.7), "4.3 GB left")
            Check.expectEqual(left(10), "Limit reached")
            Check.expectEqual(left(10.05), "Limit reached")
            Check.expectEqual(left(11.2), "1.2 GB over")
            Check.expectEqual(DataLimit(gigabytes: 10).amount, "10 GB")
            Check.expectEqual(DataLimit(gigabytes: 2.5).amount, "2.5 GB")
        }
    }

    Check.suite("A data limit on a network (#1012)") {
        let phone = NetworkFingerprint(id: "gw:phone", kind: .hotspot, gatewayMAC: "phone", defaultLabel: "Personal Hotspot",
                                       isExpensive: true, isConstrained: false)
        let home = NetworkFingerprint(id: "gw:home", kind: .wifi, gatewayMAC: "home", defaultLabel: "Wi-Fi",
                                      isExpensive: false, isConstrained: false)

        func world(_ body: (UsageStore, UsageHistory, DataLimitWatch, FakeNotifier, URL) -> Void) {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("limit-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: dir) }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let history = UsageHistory(databaseURL: dir.appendingPathComponent("history.sqlite"), calendar: calendar)
            let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"), history: history)
            store.setCurrentNetwork(phone)
            let watch = DataLimitWatch(store: store, calendar: calendar)
            let notifier = FakeNotifier()
            watch.notifier = notifier
            watch.networkDidChange()
            body(store, history, watch, notifier, dir)
            watch.stop()
        }
        func use(_ history: UsageHistory, _ network: NetworkFingerprint, _ bytes: Int64, at now: Date) {
            history.join(network, label: network.defaultLabel, switched: true, now: now)
            history.recordInterface(bytesIn: bytes, bytesOut: 0, now: now)
        }

        Check.test("counts this network in this period, as Usage History does") {
            world { _, history, watch, _, _ in
                use(history, phone, 3 * gigabyte, at: date(2026, 12, 14, 23))
                use(history, home, 7 * gigabyte, at: date(2026, 12, 16, 9))
                use(history, phone, 2 * gigabyte, at: date(2026, 12, 16, 12))
                use(history, phone, gigabyte / 2, at: date(2026, 12, 23, 10))
                watch.setOn(true)
                watch.setStartDay(15)
                watch.refreshNow(now: date(2026, 12, 23, 11))
                Check.expectEqual(watch.usage?.used, 2 * gigabyte + gigabyte / 2)
                let period = DataLimit(startDay: 15).period(containing: date(2026, 12, 23), calendar: calendar)
                let report = history.report(for: HistoryPeriod(scale: .month, interval: period),
                                            filter: HistoryFilter(networkID: phone.id))
                Check.expectEqual(watch.usage?.used, report.total)
                Check.expectEqual(watch.usage?.left, "7.5 GB left")
            }
        }

        Check.test("is kept for its network, with its amount while off, and survives a relaunch") {
            world { store, _, watch, _, dir in
                watch.setOn(true)
                watch.setGigabytes(25)
                watch.setStartDay(9)
                watch.setOn(false)
                Check.expectFalse(watch.isOn)
                Check.expectNil(watch.usage)
                store.setCurrentNetwork(home)
                watch.networkDidChange()
                Check.expectNil(watch.limit)
                let again = UsageStore(storeURL: dir.appendingPathComponent("usage.json"))
                again.setCurrentNetwork(phone)
                let next = DataLimitWatch(store: again, calendar: calendar)
                next.networkDidChange()
                next.setOn(true)
                Check.expectEqual(next.limit?.gigabytes, 25)
                Check.expectEqual(next.limit?.startDay, 9)
                next.stop()
            }
        }

        Check.test("an amount or a day that makes no sense is held to one that does") {
            world { _, _, watch, _, _ in
                watch.setOn(true)
                watch.setGigabytes(-3)
                Check.expectEqual(watch.limit?.gigabytes, DataLimit.gigabyteRange.lowerBound)
                watch.setGigabytes(.infinity)
                Check.expectEqual(watch.limit?.gigabytes, DataLimit.gigabyteRange.lowerBound)
                watch.setStartDay(40)
                Check.expectEqual(watch.limit?.startDay, 31)
            }
        }

        Check.test("nothing can be set offline") {
            world { store, _, watch, _, _ in
                store.setCurrentNetwork(.offline)
                watch.networkDidChange()
                watch.setOn(true)
                Check.expectNil(watch.limit)
            }
        }

        Check.test("warns once at 80% and once at the limit, and again the next period") {
            world { store, history, watch, notifier, dir in
                store.setLabel("My phone", for: phone.id)
                watch.setOn(true)
                watch.refreshNow(now: date(2026, 12, 2))
                use(history, phone, 79 * gigabyte / 10, at: date(2026, 12, 3, 9))
                watch.refreshNow(now: date(2026, 12, 3, 10))
                Check.expectEqual(notifier.posts.count, 0)
                use(history, phone, gigabyte / 10 + 1000, at: date(2026, 12, 4, 9))
                for hour in 10...12 { watch.refreshNow(now: date(2026, 12, 4, hour)) }
                Check.expectEqual(notifier.posts.map(\.title), ["80% of your data limit used"])
                // The date's own order follows the Mac's region.
                let body = notifier.posts.first?.body ?? ""
                Check.expectTrue(body.hasPrefix("2.0 GB left on My phone. The limit starts again on ") && body.contains("January"), body)

                // A relaunch doesn't say it again.
                store.save()
                let again = UsageStore(storeURL: dir.appendingPathComponent("usage.json"), history: history)
                again.setCurrentNetwork(phone)
                let next = DataLimitWatch(store: again, calendar: calendar)
                next.notifier = notifier
                next.networkDidChange()
                next.refreshNow(now: date(2026, 12, 4, 13))
                Check.expectEqual(notifier.posts.count, 1)
                next.stop()

                use(history, phone, 2 * gigabyte, at: date(2026, 12, 5, 9))
                for hour in 10...12 { watch.refreshNow(now: date(2026, 12, 5, hour)) }
                Check.expectEqual(notifier.posts.map(\.title), ["80% of your data limit used", "Data limit reached"])

                use(history, phone, 9 * gigabyte, at: date(2027, 1, 2, 9))
                watch.refreshNow(now: date(2027, 1, 2, 10))
                Check.expectEqual(notifier.posts.count, 3)
                Check.expectEqual(notifier.posts.last?.title, "80% of your data limit used")
            }
        }

        Check.test("going past both at once is one warning, the limit's") {
            world { _, history, watch, notifier, _ in
                watch.setOn(true)
                watch.refreshNow(now: date(2026, 12, 2))
                use(history, phone, 12 * gigabyte, at: date(2026, 12, 3, 9))
                for hour in 10...12 { watch.refreshNow(now: date(2026, 12, 3, hour)) }
                Check.expectEqual(notifier.posts.map(\.title), ["Data limit reached"])
            }
        }

        Check.test("an amount is taken as it's typed, once it's finished (#1018)") {
            for (text, value) in [("0.5", 0.5), ("0,5", 0.5), (".5", 0.5), ("50", 50), ("1.5", 1.5), (" 20 ", 20),
                                  ("1,000", 1000), ("1.125", 1.125), ("2.500", 2.5), ("0.125", 0.125), ("0,125", 0.125),
                                  ("5.", 5), ("1,000.5", 1000.5), ("５０", 50), ("１．５", 1.5), ("١٥", 15)] {
                Check.expectEqual(DataLimit.gigabytes(from: text, locale: Locale(identifier: "en_US")), value)
            }
            let german = Locale(identifier: "de_DE")
            Check.expectEqual(DataLimit.gigabytes(from: "1.000", locale: german), 1000)
            Check.expectEqual(DataLimit.gigabytes(from: "1,125", locale: german), 1.125)
            for text in ["", " ", ".", ",", "ten", "-5", "5 GB", "1.5.", "0.5.", "10.5.2", "1,5,2"] {
                Check.expectTrue(DataLimit.gigabytes(from: text) == nil, text)
            }
            world { store, _, watch, _, _ in
                watch.setOn(true)
                watch.typed = "0"
                Check.expectEqual(watch.limit?.gigabytes, 10)
                watch.typed = "0.5"
                watch.applyTyped()
                Check.expectEqual(watch.limit?.gigabytes, 0.5)
                watch.typed = "ten"
                watch.applyTyped()
                Check.expectEqual(watch.limit?.gigabytes, 0.5)
                // Left half typed as the Mac moves to another network.
                watch.typed = "99"
                watch.networkDidChange()
                watch.applyTyped()
                Check.expectEqual(watch.limit?.gigabytes, 0.5)
            }
            // Applied once typing pauses, with the field as it was typed.
            world { _, _, watch, _, _ in
                watch.setOn(true)
                watch.typed = "0"
                watch.typed = "0.5"
                RunLoop.main.run(until: Date().addingTimeInterval(1.4))
                Check.expectEqual(watch.limit?.gigabytes, 0.5)
                Check.expectEqual(watch.typedOrLimit, "0.5")
            }
        }

        Check.test("the popover's button has room for what's left: no decimal from 10 up (#1018)") {
            func short(_ used: Double) -> String {
                DataLimitUsage(limit: DataLimit(gigabytes: 100), used: Int64(used * Double(gigabyte)),
                               period: DateInterval(start: date(2026, 12, 1), duration: 86_400)).shortLeft
            }
            Check.expectEqual(short(95.7), "4.3 GB left")
            Check.expectEqual(short(53.75), "46 GB left")
            Check.expectEqual(short(99.51), "501 MB left")
            Check.expectEqual(short(100.5), "At limit")
            Check.expectEqual(short(112.5), "12 GB over")
        }

        Check.test("a limit typed below what's used as the page goes is a notification (#1018)") {
            world { _, history, watch, notifier, _ in
                watch.setOn(true)
                use(history, phone, 6 * gigabyte, at: date(2026, 12, 3, 9))
                watch.refreshNow(now: date(2026, 12, 3, 10))
                watch.typed = "5"
                watch.applyTyped(isShown: false)
                watch.refreshNow(now: date(2026, 12, 3, 11))
                Check.expectEqual(notifier.posts.map(\.title), ["Data limit reached"])
            }
        }

        Check.test("a limit set below what's already used says so on the page, not in a notification") {
            world { _, history, watch, notifier, _ in
                use(history, phone, 9 * gigabyte, at: date(2026, 12, 3, 9))
                watch.setOn(true)
                watch.refreshNow(now: date(2026, 12, 3, 10))
                Check.expectEqual(watch.usage?.warning, 80)
                Check.expectEqual(notifier.posts.count, 0)
                // Raised, it warns again as that one nears.
                watch.setGigabytes(20)
                watch.refreshNow(now: date(2026, 12, 3, 11))
                use(history, phone, 8 * gigabyte, at: date(2026, 12, 4, 9))
                watch.refreshNow(now: date(2026, 12, 4, 10))
                Check.expectEqual(notifier.posts.count, 1)
            }
        }
    }
}
