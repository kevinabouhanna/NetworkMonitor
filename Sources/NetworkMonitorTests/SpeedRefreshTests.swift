import Foundation
import NetworkMonitorCore

/// **Refresh speeds every** (#808): Auto as it always was, or 1–5 seconds,
/// each figure the average over the interval.
func runSpeedRefreshTests() {
    Check.suite("SpeedRefresh") {

        Check.test("the slider's positions: Auto, then 1.0 to 5.0 s in tenths") {
            Check.expectEqual(SpeedRefresh.lastPosition, 41)
            Check.expectEqual(SpeedRefresh(position: 0), .auto)
            Check.expectEqual(SpeedRefresh(position: 1), .every(1))
            Check.expectEqual(SpeedRefresh(position: 6).seconds ?? 0, 1.5, accuracy: 1e-9)
            Check.expectEqual(SpeedRefresh(position: 18).seconds ?? 0, 2.7, accuracy: 1e-9)
            Check.expectEqual(SpeedRefresh(position: 41).seconds ?? 0, 5, accuracy: 1e-9)
            for position in 0...SpeedRefresh.lastPosition {
                Check.expectEqual(SpeedRefresh(position: Double(position)).position, Double(position),
                                  "position \(position) doesn't come back")
            }
        }

        Check.test("a position between two, or past an end, goes to the nearest one") {
            Check.expectEqual(SpeedRefresh(position: 0.4), .auto)
            Check.expectEqual(SpeedRefresh(position: 0.6), .every(1))
            Check.expectEqual(SpeedRefresh(position: -3), .auto)
            Check.expectEqual(SpeedRefresh(position: 99).seconds ?? 0, 5, accuracy: 1e-9)
            Check.expectEqual(SpeedRefresh(position: 5.6).seconds ?? 0, 1.5, accuracy: 1e-9)
        }

        Check.test("seconds as kept: 0 is Auto, the rest to the nearest tenth in range") {
            Check.expectEqual(SpeedRefresh(seconds: 0), .auto)
            Check.expectEqual(SpeedRefresh(seconds: -2), .auto)
            Check.expectEqual(SpeedRefresh(seconds: .nan), .auto)
            Check.expectEqual(SpeedRefresh(seconds: .infinity), .auto)
            Check.expectEqual(SpeedRefresh(seconds: 0.2), .every(1), "never faster than once a second")
            Check.expectEqual(SpeedRefresh(seconds: 60).seconds ?? 0, 5, accuracy: 1e-9)
            Check.expectEqual(SpeedRefresh(seconds: 2.74).seconds ?? 0, 2.7, accuracy: 1e-9)
        }

        Check.test("the value beside the slider, and as VoiceOver reads it") {
            Check.expectEqual(SpeedRefresh.auto.label, L("Auto"))
            Check.expectEqual(SpeedRefresh.auto.spoken, L("Auto"))
            Check.expectEqual(SpeedRefresh(position: 16).label, L("%@ s", "2.5"))
            Check.expectEqual(SpeedRefresh(position: 16).spoken, L("%@ seconds", "2.5"))
            Check.expectEqual(SpeedRefresh(position: 1).label, L("%@ s", "1.0"), "one decimal always")
        }

        // Done when 2: Auto is the sampler as it always was.
        Check.test("Auto keeps every profile's own intervals") {
            let today: [PowerProfile: (seen: TimeInterval, unseen: TimeInterval)] = [
                .performance: (0.5, 5), .balanced: (1, 10), .saver: (2, 15),
            ]
            for profile in PowerProfile.allCases {
                for unattended in [false, true] {
                    Check.expectEqual(profile.interfaceInterval(unattended: unattended, refresh: .auto),
                                      profile.interfaceInterval(unattended: unattended),
                                      "\(profile.rawValue), unattended \(unattended)")
                }
                Check.expectEqual(profile.interfaceInterval(unattended: false, refresh: .auto), today[profile]!.seen)
                Check.expectEqual(profile.interfaceInterval(unattended: true, refresh: .auto), today[profile]!.unseen)
            }
        }

        // Done when 3: the chosen interval while someone can see it; relaxed
        // as always while nobody can.
        Check.test("a number of seconds is the interval while anyone can see the speeds") {
            let refresh = SpeedRefresh(position: 16)
            for profile in PowerProfile.allCases {
                Check.expectEqual(profile.interfaceInterval(unattended: false, refresh: refresh), 2.5, accuracy: 1e-9)
                Check.expectEqual(profile.interfaceInterval(unattended: true, refresh: refresh),
                                  profile.interfaceInterval(unattended: true))
            }
        }

        Check.test("Auto's figures are smoothed, as always") {
            var rates = LiveRates()
            var smoother = RateSmoother()
            for (bytes, elapsed) in [(Int64(1_000_000), 0.5), (0, 0.5), (4_000_000, 0.5), (250_000, 1.0)] {
                let figure = rates.update(bytesIn: bytes, bytesOut: bytes / 10, elapsed: elapsed)
                Check.expectEqual(figure.down, smoother.update(bytes: bytes, elapsed: elapsed), accuracy: 1e-9)
            }
        }

        Check.test("a number of seconds shows the average over it, a burst between included") {
            var rates = LiveRates(averaging: true)
            // 10 MB in a burst of half a second, then nothing: read 2.5 s
            // apart, the figure is 10 MB / 2.5 s, smoothed with nothing.
            let figure = rates.update(bytesIn: 10_000_000, bytesOut: 500_000, elapsed: 2.5)
            Check.expectEqual(figure.down, 4_000_000, accuracy: 1e-6)
            Check.expectEqual(figure.up, 200_000, accuracy: 1e-6)
            let next = rates.update(bytesIn: 0, bytesOut: 0, elapsed: 2.5)
            Check.expectEqual(next.down, 0, "nothing in the next interval is nothing")
            Check.expectEqual(SpeedRefresh.average(bytes: 100, over: 0), 0, "no time, no rate")
        }

        Check.test("going back to Auto smooths from where the figures are") {
            var rates = LiveRates(averaging: true)
            var smoother = RateSmoother()
            _ = rates.update(bytesIn: 2_000_000, bytesOut: 0, elapsed: 1)
            _ = smoother.update(bytes: 2_000_000, elapsed: 1)
            rates.averaging = false
            Check.expectEqual(rates.update(bytesIn: 1_000_000, bytesOut: 0, elapsed: 1).down,
                              smoother.update(bytes: 1_000_000, elapsed: 1), accuracy: 1e-9)
        }

        // Done when 4: Auto holds the Dock icon to once a second; a number of
        // seconds doesn't, so it changes with the menu bar.
        Check.test("the Dock icon's hold: a second with Auto, none with a number of seconds") {
            Check.expectEqual(SpeedRefresh.auto.dockRedrawInterval, 1)
            for position in 1...SpeedRefresh.lastPosition {
                Check.expectEqual(SpeedRefresh(position: Double(position)).dockRedrawInterval, 0)
            }
        }

        // Done when 5.
        Check.test("kept across launches, saved only while not Auto") {
            let defaults = Check.defaults("speedRefresh")
            let setting = SpeedRefreshSetting(defaults: defaults)
            Check.expectEqual(setting.refresh, .auto, "Auto by default")
            Check.expectNil(defaults.object(forKey: SpeedRefreshSetting.key))
            setting.position = 16
            Check.expectEqual(defaults.double(forKey: SpeedRefreshSetting.key), 2.5, accuracy: 1e-9)
            Check.expectEqual(SpeedRefreshSetting(defaults: defaults).refresh, setting.refresh, "not kept")
            setting.position = 0
            Check.expectNil(defaults.object(forKey: SpeedRefreshSetting.key), "Auto is saved as nothing")
            Check.expectEqual(SpeedRefreshSetting(defaults: defaults).refresh, .auto)
        }

        Check.test("an unknown or out-of-range value falls back to Auto or the nearest allowed") {
            let defaults = Check.defaults("speedRefreshOdd")
            defaults.set("often", forKey: SpeedRefreshSetting.key)
            Check.expectEqual(SpeedRefreshSetting(defaults: defaults).refresh, .auto)
            defaults.set(-1, forKey: SpeedRefreshSetting.key)
            Check.expectEqual(SpeedRefreshSetting(defaults: defaults).refresh, .auto)
            defaults.set(0.3, forKey: SpeedRefreshSetting.key)
            Check.expectEqual(SpeedRefreshSetting(defaults: defaults).refresh, .every(1))
            defaults.set(42, forKey: SpeedRefreshSetting.key)
            Check.expectEqual(SpeedRefreshSetting(defaults: defaults).refresh.seconds ?? 0, 5, accuracy: 1e-9)
        }
    }
}
