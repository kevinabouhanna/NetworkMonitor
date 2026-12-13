import AppKit
import DataTodayWidget
import Foundation
@testable import NetworkMonitorCore

/// The Data Today widget (#108): the figures the app takes from Usage History,
/// what the widget says with them as the clock moves, and its links.
func runDataTodayTests() {
    func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }
    let cal = calendar()
    let british = Locale(identifier: "en_GB")
    /// Monday 14 December 2026, 00:00 UTC.
    let monday = Date(timeIntervalSince1970: 1_797_206_400)
    func at(_ hour: Int, _ minute: Int = 0, daysAgo: Int = 0) -> Date {
        monday.addingTimeInterval(TimeInterval(-daysAgo * 86_400 + hour * 3_600 + minute * 60))
    }

    func temporary(_ name: String) -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(name)-\(UUID().uuidString)")
    }
    func remove(_ url: URL) {
        for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
    }
    let network = NetworkFingerprint(id: "A", kind: .wifi, gatewayMAC: "A", defaultLabel: "Net A",
                                     isExpensive: false, isConstrained: false)
    func app(_ name: String) -> AppIdentity {
        AppIdentity(key: "/Applications/\(name).app", displayName: name, bundlePath: "/Applications/\(name).app",
                    isSystem: false, parent: nil)
    }
    let xcode = app("DataTodayXcode"), chrome = app("DataTodayChrome")

    /// Some traffic in the hour holding `time`.
    func record(_ history: UsageHistory, at time: Date, _ apps: [(AppIdentity, Int64)]) {
        let total = apps.reduce(0) { $0 + $1.1 }
        history.recordInterface(bytesIn: total, bytesOut: 0, now: time)
        history.recordApps(apps.map { ($0.0, $0.1, 0) }, now: time)
    }

    WidgetText.shared.useTables(in: Check.repositoryRoot().appendingPathComponent("Resources/Localization"))

    Check.suite("Data Today — the figures") {
        Check.test("today's hours, its busiest hour and app, and the week, as Usage History counts them") {
            let url = temporary("data-today.sqlite"); defer { remove(url) }
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network, label: "A", switched: false, now: at(9, 0, daysAgo: 2))
            record(history, at: at(9, 10, daysAgo: 2), [(chrome, 5_000)])
            record(history, at: at(9, 10), [(chrome, 1_000)])
            record(history, at: at(13, 10), [(xcode, 6_000), (chrome, 500)])
            record(history, at: at(13, 40), [(xcode, 3_000)])
            let now = at(14, 30)
            let result = history.readNow {
                DataTodayFeed.figures(reader: $0, now: now, calendar: cal, language: "en", blocked: 7, pastDays: nil)
            }
            let figures = result.figures
            let report = history.report(for: HistoryPeriod(scale: .day, containing: now, calendar: cal))
            Check.expectEqual(figures.total, report.total, "the same figure as Usage History's day")
            Check.expectEqual(figures.total, 10_500)
            Check.expectEqual(figures.hours.count, 24)
            Check.expectEqual(figures.hours[9].bytes, 1_000)
            Check.expectEqual(figures.hours[3].bytes, 0, "an hour counted with nothing in it is zero")
            Check.expectNil(figures.hours[15].bytes, "an hour still to come is a dot")
            Check.expectEqual(figures.busiest?.start, at(13))
            Check.expectEqual(figures.busiest?.bytes, 9_500)
            Check.expectEqual(figures.busiest?.app, "DataTodayXcode")
            Check.expectEqual(figures.apps.map(\.name), ["DataTodayXcode", "DataTodayChrome"])
            Check.expectEqual(figures.apps.first?.bytes, 9_000)
            Check.expectEqual(figures.week.count, 7)
            Check.expectEqual(figures.week.last?.start, monday)
            Check.expectEqual(figures.week.last?.bytes, 10_500)
            Check.expectEqual(figures.week[4].bytes, 5_000, "two days ago")
            Check.expectEqual(figures.yesterday, 0)
            Check.expectNil(figures.countingSince, "counting began two days ago")
            Check.expectNil(figures.usual, "no four weeks of history yet")
            Check.expectEqual(figures.blocked, 7)
            Check.expectEqual(result.pastDays.count, 6)
        }

        Check.test("on the first day, the hours before counting began are dots, and it says since when") {
            let url = temporary("data-today.sqlite"); defer { remove(url) }
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network, label: "A", switched: false, now: at(9, 40))
            record(history, at: at(9, 45), [(chrome, 2_000)])
            let figures = history.readNow {
                DataTodayFeed.figures(reader: $0, now: at(10, 5), calendar: cal, language: "en", blocked: nil, pastDays: nil)
            }.figures
            Check.expectNil(figures.hours[8].bytes)
            Check.expectEqual(figures.hours[9].bytes, 2_000)
            Check.expectNotNil(figures.countingSince)
            Check.expectTrue((figures.countingSince ?? .distantPast) >= at(9), "\(String(describing: figures.countingSince))")
        }

        Check.test("a usual Monday: the last four, by this time, once there are four weeks") {
            let url = temporary("data-today.sqlite"); defer { remove(url) }
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network, label: "A", switched: false, now: at(8, 0, daysAgo: 28))
            for week in 1...4 {
                record(history, at: at(8, 10, daysAgo: 7 * week), [(chrome, 1_000)])
                record(history, at: at(9, 10, daysAgo: 7 * week), [(chrome, 2_000)])
                record(history, at: at(15, 10, daysAgo: 7 * week), [(chrome, 9_000)])
            }
            record(history, at: at(8, 10), [(chrome, 1_000)])
            // Half past nine: 08:00's hour whole, half of 09:00's, none of later.
            let usual = history.readNow { DataTodayFeed.usual(reader: $0, now: at(9, 30), calendar: cal, since: at(8, 0, daysAgo: 28)) }
            Check.expectEqual(usual, 2_000)
            let early = history.readNow { DataTodayFeed.usual(reader: $0, now: at(9, 30), calendar: cal, since: at(8, 0, daysAgo: 27)) }
            Check.expectNil(early, "27 days aren't four weeks")
        }

        Check.test("the figures survive the file, and another version's are left unread") {
            let folder = temporary("data-today"); defer { try? FileManager.default.removeItem(at: folder) }
            let figures = DataTodayKind.sample(now: at(14, 30), calendar: cal)
            Check.expectNil(DataTodayFigures.read(from: folder), "nothing written yet")
            try? figures.write(to: folder)
            Check.expectEqual(DataTodayFigures.read(from: folder), figures)
            var other = figures
            other.version = DataTodayFigures.version + 1
            try? other.write(to: folder)
            Check.expectNil(DataTodayFigures.read(from: folder))
        }
    }

    Check.suite("Data Today — what it says") {
        let sample = DataTodayKind.sample(now: at(14, 30), calendar: cal)

        Check.test("nothing written yet: it says how to start") {
            let content = DataTodayContent(nil, now: at(14, 30), calendar: cal, locale: british)
            Check.expectEqual(content.state, .nothing)
            Check.expectEqual(content.empty, "Today’s figures appear here while NetworkMonitor is running.")
            Check.expectNil(content.figure)
        }

        Check.test("fresh figures: the time they were taken, the total and its split, the busiest hour") {
            let content = DataTodayContent(sample, now: at(14, 40), calendar: cal, locale: british)
            Check.expectEqual(content.state, .current)
            Check.expectEqual(content.title, "Data today")
            Check.expectEqual(content.updated, "Updated 14:30")
            Check.expectEqual(content.figure?.unit, "GB")
            Check.expectEqual(content.foot, "Busiest 13:00 · Xcode")
            Check.expectEqual(content.busiestLine, "13:00 · 612.0 MB, mostly Xcode")
            Check.expectNil(content.staleLine)
            Check.expectEqual(content.bars.count, 24)
            Check.expectEqual(content.bars[13].height, 1, "the busiest hour is the chart's height")
            Check.expectNil(content.bars[20].height)
            Check.expectTrue(content.split?.hasPrefix("↓ ") == true)
            Check.expectEqual(content.ads, "Ads and trackers: 312 blocked today")
            Check.expectEqual(content.apps.map(\.name), ["Xcode", "Google Chrome", "Slack"])
            Check.expectEqual(content.week.last?.name, "Today")
            Check.expectEqual(content.week.last?.link, WidgetLink.today(app: nil).url)
            Check.expectEqual(content.week.first.flatMap { WidgetLink($0.link) }, .day(at(0, daysAgo: 6)))
            Check.expectTrue(content.spoken(.small).contains("downloaded"), content.spoken(.small))
        }

        Check.test("after half an hour without new figures, it says since when, and drops the time") {
            let content = DataTodayContent(sample, now: at(15, 1), calendar: cal, locale: british)
            Check.expectEqual(content.state, .stale)
            Check.expectNil(content.updated)
            Check.expectEqual(content.staleLine, "No new figures since 14:30")
            Check.expectNotNil(content.figure, "the figures stay, in grey")
        }

        Check.test("figures from an earlier day aren't passed off as today's") {
            let content = DataTodayContent(sample, now: at(9, 0, daysAgo: -1), calendar: cal, locale: british)
            Check.expectEqual(content.state, .stale)
            Check.expectNil(content.figure)
            Check.expectTrue(content.staleLine?.hasPrefix("No new figures since Mon") == true,
                             content.staleLine ?? "nil")
            Check.expectTrue(content.bars.allSatisfy { $0.height == nil })
        }

        Check.test("against a usual Monday: more, less, or within a fifth about the same") {
            func comparison(usual: Int64) -> String? {
                var figures = sample
                figures.usual = usual
                return DataTodayContent(figures, now: at(14, 40), calendar: cal, locale: british).comparison
            }
            let total = sample.total
            Check.expectEqual(comparison(usual: total * 9 / 10), "About the same as a usual Monday")
            Check.expectTrue(comparison(usual: total / 2)?.hasSuffix("more than a usual Monday by now") == true)
            Check.expectTrue(comparison(usual: total * 2)?.hasSuffix("less than a usual Monday by now") == true)
            var none = sample
            none.usual = nil
            Check.expectNil(DataTodayContent(none, now: at(14, 40), calendar: cal, locale: british).comparison)
        }

        Check.test("the small size's foot: counting began today, then yesterday's total in the early hours") {
            var first = sample
            first.countingSince = at(9, 40)
            let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: british, calendar: cal, timeZone: cal.timeZone)
            Check.expectEqual(DataTodayContent(first, now: at(14, 40), calendar: cal, locale: british).foot,
                              "Counting since \(at(9, 40).formatted(time))")
            var early = sample
            early.taken = at(0, 20)
            early.yesterday = 3 * 1024 * 1024 * 1024
            Check.expectEqual(DataTodayContent(early, now: at(0, 25), calendar: cal, locale: british).foot, "Yesterday 3.0 GB")
        }

        Check.test("ad blocking off says so") {
            var off = sample
            off.blocked = nil
            let content = DataTodayContent(off, now: at(14, 40), calendar: cal, locale: british)
            Check.expectEqual(content.ads, "Ad blocking is off")
            Check.expectFalse(content.adsOn)
        }

        Check.test("in the app's language, not the Mac's") {
            var chinese = sample
            chinese.language = "zh-Hans"
            let content = DataTodayContent(chinese, now: at(14, 40), calendar: cal, locale: british)
            Check.expectEqual(content.title, "今天的流量")
            Check.expectEqual(content.week.last?.name, "今天")
            _ = DataTodayContent(sample, now: at(14, 40), calendar: cal, locale: british)
            Check.expectEqual(WidgetText.shared.code, "en")
        }
    }

    Check.suite("Data Today — links and the feed") {
        Check.test("the widget's links open what they name, and nothing else is taken") {
            for link in [WidgetLink.today(app: nil), .today(app: "/Applications/A B&C.app"), .day(at(0, daysAgo: 3)), .ads] {
                Check.expectEqual(WidgetLink(link.url), link, link.url.absoluteString)
            }
            for text in ["https://usage-history", "networkmonitor://settings", "networkmonitor://usage-history?day=x",
                         "networkmonitor://usage-history?day=-5", "networkmonitor://usage-history?app="] {
                Check.expectNil(WidgetLink(URL(string: text)!), text)
            }
        }

        Check.test("the same name for an app's icon from one launch to the next") {
            Check.expectEqual(DataTodayFeed.stableHash("/Applications/Xcode.app"),
                              DataTodayFeed.stableHash("/Applications/Xcode.app"))
            Check.expectFalse(DataTodayFeed.stableHash("a") == DataTodayFeed.stableHash("b"))
            Check.expectEqual(DataTodayFeed.stableHash(""), "cbf29ce484222325")
        }

        Check.test("nothing is written until a widget is out, then each quarter hour") {
            let url = temporary("data-today.sqlite"); defer { remove(url) }
            let folder = temporary("data-today"); defer { try? FileManager.default.removeItem(at: folder) }
            let history = UsageHistory(databaseURL: url, calendar: cal)
            history.join(network, label: "A", switched: false, now: at(9))
            record(history, at: at(9, 10), [(chrome, 1_000)])
            var out = false
            var reloads = 0
            let feed = DataTodayFeed(history: { history }, blocked: { nil }, icon: { _ in NSImage() },
                                     language: { "en" }, folder: folder, calendar: cal,
                                     placed: { answer in answer(out) }, reload: { reloads += 1 })
            func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }

            feed.tick(now: at(9, 20))
            settle()
            Check.expectNil(DataTodayFigures.read(from: folder), "no widget out: nothing read or written")

            out = true
            feed.tick(now: at(9, 20).addingTimeInterval(30))
            settle()
            Check.expectEqual(reloads, 0, "asked again only after a minute")
            feed.tick(now: at(9, 21))
            settle()
            Check.expectEqual(DataTodayFigures.read(from: folder)?.total, 1_000, "written as soon as one is out")
            Check.expectEqual(reloads, 1)

            feed.tick(now: at(9, 28))
            settle()
            Check.expectEqual(reloads, 1, "not again within the quarter hour")
            feed.tick(now: at(9, 31))
            settle()
            Check.expectEqual(reloads, 2, "again in the next")
        }
    }
}
