import Foundation
import MobileData

func runMobileDataTests() {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let firstBoot = BootMark(session: "A", time: start - 86_400)
    func reading(_ minutes: Double, _ boot: BootMark, _ interfaces: [InterfaceCounter], settings: Double? = nil) -> DataReading {
        DataReading(date: start + minutes * 60, source: .widget, boot: boot, interfaces: interfaces,
                    settingsBytes: settings, settingsMargin: settings == nil ? nil : 50)
    }
    func mobile(_ received: UInt64, _ sent: UInt64 = 0) -> InterfaceCounter {
        InterfaceCounter(name: "pdp_ip0", received: received, sent: sent)
    }

    Check.suite("The iPhone's mobile data count (#1023)") {
        Check.test("counts from the first reading, not from what was there before") {
            let tally = DataTally([reading(0, firstBoot, [mobile(5_000, 100)]), reading(15, firstBoot, [mobile(5_300, 150)])])
            Check.expectEqual(tally.mobile, 350)
            Check.expectEqual(tally.longestGap, 900)
        }

        Check.test("goes on after a restart, even past the old count, and says how long went unread") {
            let secondBoot = BootMark(session: "B", time: start + 20 * 60)
            let tally = DataTally([reading(0, firstBoot, [mobile(100)]), reading(10, firstBoot, [mobile(150)]),
                                   reading(30, secondBoot, [mobile(400)])])
            Check.expectEqual(tally.mobile, 450)
            Check.expectEqual(tally.unreadBeforeRestart, [600])
        }

        Check.test("an interface that goes and comes back isn't counted twice") {
            let tally = DataTally([reading(0, firstBoot, [mobile(100)]), reading(5, firstBoot, []), reading(10, firstBoot, [mobile(130)])])
            Check.expectEqual(tally.mobile, 30)
        }

        Check.test("the hotspot, seen first after the start, counts from 0 and apart from mobile data") {
            let hotspot = InterfaceCounter(name: "bridge100", received: 40, sent: 60)
            let tally = DataTally([reading(0, firstBoot, [mobile(100)]), reading(5, firstBoot, [mobile(200), hotspot])])
            Check.expectEqual(tally.mobile, 100)
            Check.expectEqual(tally.bytes["bridge100"], 100)
        }

        Check.test("a 32-bit counter carries on past 4 GB") {
            func small(_ value: UInt32) -> InterfaceCounter { InterfaceCounter(name: "pdp_ip0", received32: value, sent32: 0) }
            let tally = DataTally([reading(0, firstBoot, [small(.max - 9)]), reading(5, firstBoot, [small(20)])])
            Check.expectEqual(tally.mobile32, 30)
        }

        Check.test("so does a 64-bit one, which passes 4 GB as well") {
            let full = UInt64(1) << 32
            let tally = DataTally([reading(0, firstBoot, [mobile(full - 10)]), reading(5, firstBoot, [mobile(20)])])
            Check.expectEqual(tally.mobile, 30)
        }

        Check.test("an interface made again counts from 0, not as another 4 GB") {
            let tally = DataTally([reading(0, firstBoot, [mobile(500_000)]), reading(5, firstBoot, [mobile(200)])])
            Check.expectEqual(tally.mobile, 200)
            Check.expectEqual(tally.unsureDrops, 1)
        }

        Check.test("a read that failed one way doesn't make the next count everything again") {
            let failed = InterfaceCounter(name: "pdp_ip0", received32: 2_000, sent32: 0)
            Check.expectEqual(DataTally([reading(0, firstBoot, [mobile(2_000)]), reading(5, firstBoot, [failed]),
                                         reading(10, firstBoot, [mobile(2_100)])]).mobile, 100)
            Check.expectEqual(DataTally([reading(0, firstBoot, [failed]), reading(5, firstBoot, [mobile(2_100)])]).mobile, 0)
        }

        Check.test("a clock put right isn't a restart when there's no session to compare") {
            Check.expectTrue(BootMark(time: start).isSameStart(as: BootMark(time: start + 30)))
            Check.expectFalse(BootMark(time: start).isSameStart(as: BootMark(time: start + 600)))
        }
    }

    Check.suite("The count beside Settings (#1023)") {
        Check.test("compares only what's between the first and last figure typed in") {
            let comparison = SettingsComparison([
                reading(0, firstBoot, [mobile(0)]), reading(1, firstBoot, [mobile(1_000)], settings: 50_000),
                reading(2, firstBoot, [mobile(3_050)], settings: 52_000), reading(3, firstBoot, [mobile(9_000)]),
            ])
            Check.expectEqual(comparison?.counted, 2_050)
            Check.expectEqual(comparison?.percent1000, 2.5)
            Check.expectEqual(comparison?.roundingPercent, 5)
        }

        Check.test("started again, leaves out a figure typed wrong") {
            var again = reading(2, firstBoot, [mobile(2_000)])
            again.startsCheckAgain = true
            let readings = [reading(1, firstBoot, [mobile(1_000)], settings: 900_000), again,
                            reading(3, firstBoot, [mobile(3_000)], settings: 52_000), reading(4, firstBoot, [mobile(4_000)], settings: 53_000)]
            Check.expectEqual(SettingsComparison(readings)?.counted, 1_000)
        }

        Check.test("says nothing with one figure, or none used between two") {
            Check.expectTrue(SettingsComparison([reading(0, firstBoot, [mobile(0)], settings: 10)]) == nil)
            Check.expectTrue(SettingsComparison([reading(0, firstBoot, [mobile(0)], settings: 10), reading(1, firstBoot, [mobile(5)], settings: 10)]) == nil)
        }
    }

    Check.suite("The readings' file (#1023)") {
        Check.test("keeps every reading and skips a line cut short") {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("readings-\(UUID().uuidString).jsonl")
            defer { try? FileManager.default.removeItem(at: file) }
            let log = ReadingLog(file: file)
            let one = reading(0, firstBoot, [mobile(1, 2)]), two = reading(1, firstBoot, [mobile(3, 4)], settings: 7)
            try? log.add { one }
            if let handle = try? FileHandle(forWritingTo: file) {
                handle.seekToEndOfFile(); handle.write(Data("{\"date\":1".utf8)); try? handle.close()
            }
            try? log.add { two }
            Check.expectEqual(log.readings(), [one, two])
        }

        Check.test("this Mac's own counters can be read both ways") {
            let counters = InterfaceCounters.read()
            Check.expectTrue(counters.contains { $0.received != nil && $0.received32 != nil })
            Check.expectTrue(BootMark.current().time < Date())
        }
    }
}
