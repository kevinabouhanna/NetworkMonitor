import FilterProtocol
import Foundation
@testable import NetworkMonitorCore

/// macOS and the filter, as #1096's trace shows them, on a clock of its own:
/// "off" is saved before the filter has stopped, and an "on" that comes
/// meanwhile is saved and skipped, with every packet dropped from then on.
private final class StandInMac {
    struct Refused: Error {}

    private(set) var time: TimeInterval = 0
    private var due: [(at: TimeInterval, order: Int, run: () -> Void)] = []
    private var order = 0

    var isOn = true
    private var runs = FilterRuns(process: 7)
    private var count = 1
    private var isStopping = false
    /// How many times macOS can't say whether it's on.
    var unreadable = 0
    /// From the save of this number on, "off" is refused.
    var refusesOffFrom = Int.max
    private(set) var dropsEverything = false
    private(set) var saves: [Bool] = []
    private(set) var skipped = 0

    /// How long it takes to stop, and to start. Nil: it never does.
    var stopTime: TimeInterval? = 3
    var startTime: TimeInterval? = 1
    var refuses: Bool?
    /// What the filter answers in place of its own status.
    var answers: ((FilterStatus) -> FilterSwitch.Answer?)?
    /// How long an answer takes to arrive.
    var answerDelay: (TimeInterval) -> TimeInterval = { _ in 0.01 }

    init() { runs.settled(runs.started(), failed: false) }

    var status: FilterStatus { runs.status }
    /// Really running, whatever its setting says.
    var runsNow: Bool { runs.status.phase == .running && !isStopping && !dropsEverything }

    func after(_ wait: TimeInterval, _ run: @escaping () -> Void) {
        order += 1
        due.append((time + wait, order, run))
    }

    func run(until end: TimeInterval = 120) {
        while let next = due.filter({ $0.at <= end }).min(by: { ($0.at, $0.order) < ($1.at, $1.order) }) {
            due.removeAll { $0.order == next.order }
            time = next.at
            next.run()
        }
        time = max(time, end)
    }

    func save(_ on: Bool) {
        let was = isOn
        isOn = on
        guard was != on else { return }
        if on {
            if isStopping { skipped += 1; dropsEverything = true; return }
            guard let startTime else { dropsEverything = true; return }
            let number = runs.started()
            count = number
            after(startTime) { self.runs.settled(number, failed: false) }
        } else {
            dropsEverything = false
            guard runs.status.phase != .stopped, let stopTime else { return }
            isStopping = true
            let number = count
            after(stopTime) { self.runs.stopped(number); self.isStopping = false }
        }
    }

    lazy var filterSwitch = FilterSwitch(.init(
        isOn: { done in
            self.after(0.001) {
                self.unreadable -= 1
                done(self.unreadable >= 0 ? nil : self.isOn)
            }
        },
        save: { on, done in
            self.after(0.01) {
                self.saves.append(on)
                if self.refuses == on || (!on && self.saves.count >= self.refusesOffFrom) { return done(Refused()) }
                self.save(on)
                done(nil)
            }
        },
        ask: { done in
            let status = self.runs.status
            guard let answer = self.answers.map({ $0(status) }) ?? .status(status) else { return }
            self.after(self.answerDelay(self.time)) { done(answer) }
        },
        after: { self.after($0, $1) }, now: { self.time }, log: { _ in }))
}

private extension FilterSwitch.Outcome {
    var name: String {
        switch self {
        case .on: return "on"
        case .off: return "off"
        case .offByHand: return "by hand"
        case .refused(_, let isOn): return "refused, \(isOn ? "on" : "off")"
        case .leftOff: return "left off"
        case .stuck: return "stuck"
        }
    }
}

func runFilterSwitchTests() {
    Check.suite("Content filter — really stopped, really started (#1097)") {

        func outcome(_ mac: StandInMac, offThenOn: Bool = true, meanwhile: (() -> Void)? = nil) -> [String] {
            var ended: [String] = []
            let done: (FilterSwitch.Outcome) -> Void = { ended.append($0.name) }
            offThenOn ? mac.filterSwitch.offThenOn(done) : mac.filterSwitch.on(done)
            meanwhile?()
            mac.run()
            return ended
        }

        Check.test("the stand-in cuts the Mac off when \"on\" comes while it's stopping, as in #1096") {
            let mac = StandInMac()
            mac.save(false)
            mac.save(true)
            mac.run()
            Check.expectTrue(mac.dropsEverything && !mac.runsNow && mac.isOn)
        }

        Check.test("however slow to stop or start, \"on\" is never said of a filter that doesn't run") {
            for stop in [0, 0.1, 0.9, 1, 3, 6, 9.5, 11, 30, nil] as [TimeInterval?] {
                for start in [0, 1, 10, 19, 25, nil] as [TimeInterval?] {
                    let mac = StandInMac()
                    mac.stopTime = stop
                    mac.startTime = start
                    let ended = outcome(mac)
                    let what = "stops in \(stop.map { "\($0)" } ?? "never"), starts in \(start.map { "\($0)" } ?? "never")"
                    Check.expectEqual(ended.count, 1, what)
                    Check.expectTrue(ended.first != "on" || (mac.runsNow && mac.isOn), what)
                    Check.expectTrue(ended.first == "on" || (ended.first == "left off" && !mac.isOn), what)
                    Check.expectFalse(mac.dropsEverything, what)
                    if let stop, stop < 10 {
                        Check.expectEqual(mac.skipped, 0, what)
                        if let start, start < 20 { Check.expectEqual(ended, ["on"], what) }
                    }
                }
            }
        }

        Check.test("no answer from the new start: off in the end, and said") {
            let mac = StandInMac()
            mac.answers = { _ in nil }
            Check.expectEqual(outcome(mac), ["left off"])
            Check.expectEqual(mac.saves, [false, true, false])
            Check.expectFalse(mac.isOn)
        }

        Check.test("a filter that can't say whether it stopped is given 5 s") {
            let mac = StandInMac()
            mac.stopTime = 4
            mac.answers = { $0.run == "7.1" ? FilterSwitch.Answer.none : .status($0) }
            Check.expectEqual(outcome(mac), ["on"])
            Check.expectEqual(mac.skipped, 0)
            Check.expectTrue(FilterSwitch.blindPause >= 5)
        }

        Check.test("one from before #1097, left in place by a failed update, is taken at its word") {
            let mac = StandInMac()
            mac.answers = { _ in .older }
            Check.expectEqual(outcome(mac), ["on"])
        }

        Check.test("an old start's answer, late or repeated, doesn't count") {
            let mac = StandInMac()
            mac.startTime = nil
            let old = mac.status
            // It says it runs, as before, once "on" is asked for.
            mac.answers = { mac.isOn ? .status(old) : .status($0) }
            Check.expectEqual(outcome(mac), ["left off"])

            // Asked while it ran, answered after the new one was switched on.
            let late = StandInMac()
            late.startTime = nil
            late.answerDelay = { $0 < 0.5 ? 8 : 0.01 }
            Check.expectEqual(outcome(late), ["left off"])
            Check.expectFalse(late.isOn)
        }

        Check.test("switched off by hand in the middle, it stays off") {
            // "on" is saved about 4 s in, and the new start takes 15.
            for moment in [5, 6, 12, 18] as [TimeInterval] {
                let mac = StandInMac()
                mac.startTime = 15
                let ended = outcome(mac) {
                    mac.after(moment) { Check.expectTrue(mac.isOn, "\(moment) s"); mac.save(false) }
                }
                Check.expectEqual(ended, ["by hand"], "\(moment) s")
                Check.expectFalse(mac.isOn, "\(moment) s")
                Check.expectEqual(mac.saves, [false, true], "\(moment) s")
            }
            let off = StandInMac()
            off.save(false)
            Check.expectEqual(outcome(off), ["by hand"], "off before it began")
            Check.expectEqual(off.saves, [])
        }

        Check.test("refused by macOS: it says so, and which way it was left") {
            let off = StandInMac()
            off.refuses = false
            Check.expectEqual(outcome(off), ["refused, on"])
            Check.expectEqual(off.saves, [false])
            let on = StandInMac()
            on.refuses = true
            Check.expectEqual(outcome(on), ["refused, off"])
        }

        Check.test("it never ran and can't be switched off: not the same as never switched off") {
            let mac = StandInMac()
            mac.startTime = nil
            mac.refusesOffFrom = 3
            Check.expectEqual(outcome(mac), ["stuck"])
            Check.expectEqual(mac.saves, [false, true, false])
        }

        Check.test("macOS can't say whether it's on: a filter that runs isn't switched off for it") {
            for times in [1, 3, 5, 9] {
                let mac = StandInMac()
                mac.unreadable = times
                Check.expectEqual(outcome(mac, offThenOn: false), ["on"], "\(times) times")
                Check.expectTrue(mac.runsNow, "\(times) times")
            }
        }

        Check.test("one change at a time, in order") {
            let mac = StandInMac()
            var ended: [String] = []
            mac.filterSwitch.off { ended.append($0.name) }
            mac.filterSwitch.on { ended.append($0.name) }
            mac.filterSwitch.offThenOn { ended.append($0.name) }
            mac.run()
            Check.expectEqual(ended, ["off", "on", "on"])
            Check.expectEqual(mac.saves, [false, true, false, true])
            Check.expectEqual(mac.skipped, 0)
            Check.expectTrue(mac.runsNow)
        }

        Check.test("switched on already, the start that runs is the one that counts") {
            let mac = StandInMac()
            Check.expectEqual(outcome(mac, offThenOn: false), ["on"])
        }

        Check.test("removed meanwhile, nothing more is asked of macOS") {
            let mac = StandInMac()
            let ended = outcome(mac) { mac.after(2) { mac.filterSwitch.cancel() } }
            Check.expectEqual(ended, [])
            Check.expectEqual(mac.saves, [false])
        }
    }

    Check.suite("Content filter — what it says about itself (#1097)") {

        Check.test("each start has a number of its own, and a late answer from macOS is about its own start") {
            var runs = FilterRuns(process: 7)
            Check.expectEqual(runs.status.phase, .stopped)
            let first = runs.started()
            let firstRun = runs.status.run
            runs.stopped(first)
            runs.settled(first, failed: false)
            Check.expectEqual(runs.status.phase, .stopped, "stopped meanwhile")
            let second = runs.started()
            Check.expectTrue(runs.status.run != firstRun)
            runs.settled(first, failed: false)
            Check.expectEqual(runs.status.phase, .starting)
            runs.settled(second, failed: false)
            runs.stopped(first)
            Check.expectEqual(runs.status.phase, .running, "an earlier start's stop, late")
            runs.stopped(second)
            Check.expectEqual(runs.status.phase, .stopped)
        }

        Check.test("a silence says where it started: how many connections macOS handed over, and when") {
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            var runs = FilterRuns(process: 7)
            runs.settled(runs.started(), failed: false)
            Check.expectEqual(runs.status.summary(now: now), "start 7.1, running, 0 connections from macOS, none yet")
            runs.flow(at: now.addingTimeInterval(-130))
            Check.expectEqual(runs.status.summary(now: now),
                              "start 7.1, running, 1 connections from macOS, the last 130 s ago")
            Check.expectNil(runs.status.lastReport, "handed over, not yet reported (#1106)")
            runs.reported(at: now)
            Check.expectEqual(runs.status.lastReport, now)
            Check.expectEqual(FilterStatus.decode(runs.status.encoded()), runs.status)
            Check.expectNil(FilterStatus.decode(Data()))
        }
    }
}
