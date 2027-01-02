import FilterProtocol
import Foundation

/// The one place that switches the content filter off and on (#1097), one
/// change at a time.
///
/// macOS saves "off" before it has stopped the filter, skips an "on" that
/// comes meanwhile, and can go on dropping every packet (#1096). So a saved
/// setting is never taken for the filter's answer: off waits until the filter
/// has stopped, and on until a new start of it says its settings are applied.
/// No answer in time, and it's left off: unprotected is better than cut off.
///
/// Everything runs on the main queue. `System` is macOS, or a test's stand-in.
final class FilterSwitch {

    /// What the filter answered.
    enum Answer: Equatable {
        case status(FilterStatus)
        /// It's there, but from a version that can't say (before #1097).
        case older
        /// Nobody answered: gone, or not up yet.
        case none
    }

    struct System {
        /// Whether its setting is on. Nil when macOS can't say.
        var isOn: (@escaping (Bool?) -> Void) -> Void
        /// Saves the setting. May wait for the person, when macOS asks.
        var save: (Bool, @escaping (Error?) -> Void) -> Void
        /// Asks the filter itself. May never answer.
        var ask: (@escaping (Answer) -> Void) -> Void
        var after: (TimeInterval, @escaping () -> Void) -> Void
        /// Seconds, not counting the Mac's sleep.
        var now: () -> TimeInterval
        var log: (String) -> Void
    }

    enum Outcome {
        case on
        case off
        /// The person switched it off, before or meanwhile: it stays off.
        case offByHand
        /// macOS refused to save.
        case refused(Error, isOn: Bool)
        /// It never said it runs, and was switched off again.
        case leftOff
        /// It never said it runs, and macOS refused to switch it off.
        case stuck(Error)
    }

    /// Between two questions to the filter.
    static let interval: TimeInterval = 0.5
    /// An unanswered question counts as nobody there.
    static let answerWait: TimeInterval = 2
    /// How long it may take to stop.
    static let stopLimit: TimeInterval = 10
    /// After the filter says it stopped, for macOS to end its side (5 ms in #1096).
    static let settle: TimeInterval = 1
    /// When the filter can't say whether it stopped.
    static let blindPause: TimeInterval = 5
    /// How long a new start may take to say it runs.
    static let startLimit: TimeInterval = 20

    private let system: System
    private var queue: [(_ done: @escaping () -> Void) -> Void] = []
    private(set) var isBusy = false
    /// Goes up when everything under way is called off.
    private var round = 0

    /// Starts seen before "on" was asked for: never the new one.
    private var oldRuns: Set<String> = []
    private var offSavedAt: TimeInterval?

    init(_ system: System) { self.system = system }

    func off(_ done: @escaping (Outcome) -> Void) { add(done, switchOff) }
    func on(_ done: @escaping (Outcome) -> Void) { add(done, switchOn) }

    /// Off and on again, unless the person had it off.
    func offThenOn(_ done: @escaping (Outcome) -> Void) {
        add(done) { finish in
            self.switchOff { outcome in
                if case .off = outcome { self.switchOn(finish) } else { finish(outcome) }
            }
        }
    }

    /// The filter is being removed: what's waiting or under way stops where
    /// it is, and its `done` is never called.
    func cancel() {
        round += 1
        queue = []
        isBusy = false
    }

    private func add(_ done: @escaping (Outcome) -> Void, _ change: @escaping (@escaping (Outcome) -> Void) -> Void) {
        queue.append { next in change { outcome in next(); done(outcome) } }
        runNext()
    }

    private func runNext() {
        guard !isBusy, !queue.isEmpty else { return }
        isBusy = true
        let change = queue.removeFirst()
        change { [self] in
            isBusy = false
            // After `done`, which may ask for the next change itself.
            system.after(0) { [weak self] in self?.runNext() }
        }
    }

    /// `block`, unless everything was called off meanwhile.
    private func live<T>(_ block: @escaping (T) -> Void) -> (T) -> Void {
        let round = round
        return { [weak self] value in if self?.round == round { block(value) } }
    }

    private func wait(_ time: TimeInterval, _ block: @escaping () -> Void) {
        let block = live { (_: Void) in block() }
        system.after(time) { block(()) }
    }

    // MARK: Off

    private func switchOff(_ finish: @escaping (Outcome) -> Void) {
        system.isOn(live { [self] isOn in
            if isOn == false { return finish(.offByHand) }
            system.save(false, live { [self] error in
                if let error { return finish(.refused(error, isOn: true)) }
                system.log("off saved")
                offSavedAt = system.now()
                waitUntilStopped { finish(.off) }
            })
        })
    }

    /// Until the filter says it has stopped, and a little longer for macOS.
    /// One that can't say gets the blind pause; one that never stops is logged,
    /// and what comes next finds out.
    private func waitUntilStopped(_ then: @escaping () -> Void) {
        let began = system.now()
        func look() {
            ask { [self] answer in
                let now = system.now()
                switch answer {
                case .status(let status) where status.phase == .stopped:
                    system.log("the filter has stopped (\(status.run))")
                    guard let saved = offSavedAt, now - saved < Self.blindPause else { return then() }
                    // Waited for once: an "on" that follows needn't again.
                    offSavedAt = nil
                    return wait(Self.settle, then)
                case .status(let status):
                    oldRuns.insert(status.run)
                case .older, .none:
                    guard let saved = offSavedAt, now - saved < Self.blindPause else {
                        system.log("the filter doesn't say whether it stopped; going on")
                        return then()
                    }
                }
                guard now - began < Self.stopLimit else {
                    system.log("the filter still hadn't stopped after \(Int(Self.stopLimit)) s")
                    return then()
                }
                wait(Self.interval, look)
            }
        }
        look()
    }

    // MARK: On

    private func switchOn(_ finish: @escaping (Outcome) -> Void) { switchOn(tries: 5, finish) }

    private func switchOn(tries: Int, _ finish: @escaping (Outcome) -> Void) {
        system.isOn(live { [self] isOn in
            if isOn == false { return waitUntilStopped { self.save(finish) } }
            // macOS can't say: asked again, as a filter that runs already
            // would otherwise wait for a new start that never comes.
            if isOn == nil, tries > 1 {
                return wait(Self.interval) { self.switchOn(tries: tries - 1, finish) }
            }
            // On already: the start that runs is the one that counts.
            oldRuns = []
            save(finish)
        })
    }

    private func save(_ finish: @escaping (Outcome) -> Void) {
        system.save(true, live { [self] error in
            if let error { return finish(.refused(error, isOn: false)) }
            system.log("on saved; waiting for the filter to say it runs")
            waitUntilRunning(finish)
        })
    }

    private func waitUntilRunning(_ finish: @escaping (Outcome) -> Void) {
        let began = system.now()
        func look() {
            system.isOn(live { [self] isOn in
                if isOn == false {
                    system.log("switched off by hand meanwhile; left off")
                    oldRuns = []
                    return finish(.offByHand)
                }
                ask { [self] answer in
                    switch answer {
                    case .status(let status) where status.phase == .running && !oldRuns.contains(status.run):
                        system.log("the filter runs (\(status.run))")
                        oldRuns = []
                        return finish(.on)
                    case .older:
                        system.log("the filter answers, but is too old to say that it runs")
                        oldRuns = []
                        return finish(.on)
                    case .status, .none:
                        break
                    }
                    guard system.now() - began < Self.startLimit else {
                        system.log("the filter didn't say it runs in \(Int(Self.startLimit)) s (\(answer)); switching it off")
                        return giveUp(finish)
                    }
                    wait(Self.interval, look)
                }
            })
        }
        look()
    }

    private func giveUp(_ finish: @escaping (Outcome) -> Void) {
        oldRuns = []
        system.save(false, live { [self] error in
            if let error { return finish(.stuck(error)) }
            offSavedAt = system.now()
            finish(.leftOff)
        })
    }

    /// One question, answered once: a late answer is nobody's.
    private func ask(_ answered: @escaping (Answer) -> Void) {
        var isOpen = true
        let take = live { (answer: Answer) in
            guard isOpen else { return }
            isOpen = false
            answered(answer)
        }
        system.ask(take)
        system.after(Self.answerWait) { take(.none) }
    }
}
