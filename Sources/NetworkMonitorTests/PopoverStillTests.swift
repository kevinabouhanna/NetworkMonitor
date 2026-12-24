import AppKit
import Combine
import SwiftUI
import FirewallPolicy
import NetworkMonitorCore

/// Which clicks in the app's own windows close the popover, and the popover
/// standing still as it moves through its views (#728). A long list and a
/// scroll bar with a place of its own came to 333 points, and the popover, 320
/// wide, was centred on that: 6 points of its header off its left edge, and
/// everything sliding sideways to and from a list that didn't scroll.
func runPopoverStillTests() {
    Check.suite("A click outside the popover closes it (#728)") {
        Check.test("in the app's own windows, and not in the popover's or the menu bar's") {
            func window(_ level: NSWindow.Level = .normal) -> NSWindow {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                      styleMask: [.borderless], backing: .buffered, defer: true)
                window.isReleasedWhenClosed = false
                window.level = level
                return window
            }
            let popover = window()
            let info = window()           // an ⓘ's popover, from the popover
            let inInfo = window()         // and one from that
            popover.addChildWindow(info, ordered: .above)
            info.addChildWindow(inInfo, ordered: .above)
            let main = window()
            let mainsChild = window()
            main.addChildWindow(mainsChild, ordered: .above)
            defer {
                info.removeChildWindow(inInfo)
                popover.removeChildWindow(info)
                main.removeChildWindow(mainsChild)
            }
            func closes(_ window: NSWindow?) -> Bool { PopoverClicks.closes(clickIn: window, popover: popover) }

            Check.expectTrue(closes(main), "the main window")
            Check.expectTrue(closes(mainsChild), "a popover in the main window")
            Check.expectTrue(closes(window(.floating)), "a question about a connection, which floats")
            Check.expectTrue(closes(window(.modalPanel)), "an alert")

            Check.expectFalse(closes(popover), "the popover itself")
            Check.expectFalse(closes(info), "an ⓘ opened from the popover")
            Check.expectFalse(closes(inInfo), "something opened from that")
            // It toggles the popover itself (#6), on any screen's menu bar; and
            // the window the popover is anchored to is at the same level.
            Check.expectFalse(closes(window(.statusBar)), "the menu bar item")
            Check.expectFalse(closes(window(.popUpMenu)), "a menu")
            Check.expectFalse(closes(nil), "no window")
            Check.expectFalse(PopoverClicks.closes(clickIn: main, popover: nil), "no popover")

            // Which come forward with the click, so aren't kept in place (#71).
            Check.expectTrue(PopoverClicks.isIn(main, anyOf: [window(), main]), "the main window")
            Check.expectTrue(PopoverClicks.isIn(mainsChild, anyOf: [main]), "a popover in the main window")
            Check.expectFalse(PopoverClicks.isIn(window(.floating), anyOf: [main]), "a question")
            Check.expectFalse(PopoverClicks.isIn(nil, anyOf: [main]), "no window")
        }
    }

    // Reads a window, so in a VM while the screen is locked (#675).
    Check.windowSuite("The popover stands still between its views (#728)") {
        OutOfSight.startApp()
        for style in [NSScroller.Style.legacy, .overlay] {
            let named = style == .legacy ? "scroll bars with a place of their own" : "scroll bars over the list"
            Check.test("the header stays put in every view and grouping, with \(named)"
                       + (style == .overlay ? "; nothing jumps as the views change (#886)" : "")) {
                // Whatever mouse this Mac has, and its setting, which AppKit
                // reads once: the method that answers it is answered here.
                guard let method = class_getClassMethod(NSScroller.self,
                                                        #selector(getter: NSScroller.preferredScrollerStyle)) else {
                    Check.expectTrue(false, "NSScroller has no preferredScrollerStyle to answer")
                    return
                }
                let answer: @convention(block) (AnyObject) -> Int = { _ in style.rawValue }
                let own = method_setImplementation(method, imp_implementationWithBlock(answer))
                NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
                defer {
                    method_setImplementation(method, own)
                    NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification,
                                                    object: nil)
                }
                expectStill(style)
            }
        }
    }
}

/// Every view of the popover and every grouping, with a list that scrolls in
/// some and not in others: the header's frames, and each list's.
private func expectStill(_ style: NSScroller.Style) {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("still-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let history = UsageHistory(databaseURL: dir.appendingPathComponent("history.sqlite"))
    let now = Date()
    func app(_ i: Int) -> AppIdentity {
        AppIdentity(key: "/Applications/App \(i).app", displayName: "App \(i)",
                    bundlePath: "/Applications/App \(i).app", isSystem: false)
    }
    // Twenty apps, on two networks: more apps and servers than fit, blocked
    // from many sites, but only three of them blocked from any. All but
    // nothing on the first network, so its bar is as long as a bar gets.
    for n in 0..<2 {
        history.join(NetworkFingerprint(id: "net\(n)", kind: .wifi, gatewayMAC: "net\(n)", defaultLabel: "Net \(n)",
                                        isExpensive: false, isConstrained: false),
                     label: "Net \(n)", switched: n > 0, now: now)
        var servers: [String: [String: ByteCounts]] = [:]
        var entries: [(identity: AppIdentity, bytesIn: Int64, bytesOut: Int64)] = []
        var blocks: [(identity: AppIdentity, name: String, list: String)] = []
        for i in 0..<20 {
            entries.append((app(i), n == 0 ? Int64(15_000_000 - i * 1_000) : 1_000, 0))
            servers[app(i).key] = ["198.51.100.\(i)": ByteCounts(bytesIn: 900_000_000, bytesOut: 0)]
            blocks.append((app(i % 3), "ads\(i).example\(i).com", "ads"))
        }
        history.recordInterface(bytesIn: n == 0 ? 312_400_000 : 1_000, bytesOut: 0, now: now)
        history.recordApps(entries, servers: servers, now: now)
        history.recordListBlocks(blocks, now: now)
        history.flush(now: now)
    }
    let store = UsageStore(storeURL: dir.appendingPathComponent("usage.json"), history: history)
    let metering = MeteringController(store: store,
                                      journal: SuppressionJournal(url: dir.appendingPathComponent("journal.json")),
                                      suppressors: [], defaults: Check.defaults("popover-still"))
    let model = MonitorViewModel(store: store, metering: metering)
    let glance = model.glance
    let saved = (model.firewall.lists, glance.period, glance.dataGrouping, glance.adsGrouping)
    model.firewall.lists = [.ads]
    glance.period = .today
    defer {
        model.firewall.lists = saved.0
        (glance.period, glance.dataGrouping, glance.adsGrouping) = (saved.1, saved.2, saved.3)
    }
    glance.refresh()
    let deadline = Date() + 5
    while (!glance.hasLoaded || glance.report == nil || glance.ads.sites.isEmpty) && Date() < deadline {
        RunLoop.main.run(until: Date() + 0.05)
    }

    let hosting = NSHostingView(rootView: MenuBarPopoverView(
        model: model, onSettings: {}, onHistory: {}, onConnections: {}, onAds: {}))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
                          styleMask: [.titled], backing: .buffered, defer: false)
    window.title = "Popover still"
    window.contentView = hosting
    window.placeOutOfSight()
    defer { window.orderOut(nil) }

    func scrollViews(in view: NSView) -> [NSScrollView] {
        (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
    }

    /// The header's controls, and where each is in the popover.
    func header() -> [(name: String, frame: CGRect)] {
        let origin = CGPoint(x: window.frame.minX, y: NSScreen.screens[0].frame.maxY - window.frame.maxY)
        // The period is in the views it changes (#812), so not up here.
        let wanted = [L("Data"), L("Connections"), L("Ad blocking"), L("Network"), L("Settings")]
        let elements = AccessibilityAudit.framesOwnWindow(titled: window.title)
        var found: [(name: String, frame: CGRect)] = []
        for name in wanted {
            // "Data, Today, 18 GB": the button says its figure with its name.
            guard let element = elements.first(where: { $0.name == name || $0.name.hasPrefix(name + ", ") })
            else { continue }
            found.append((name, element.frame.offsetBy(dx: -origin.x, dy: -origin.y)))
        }
        return found
    }

    /// The switch at the top of the view: the period's, or Live's 1 · 5 · 15
    /// min, in one place (#892): a little lower in Live, it seemed to jump as
    /// one faded into the other. Every element of its name, widest first: some
    /// versions of macOS name a part of it too, or only that (GitHub's
    /// runner, #895).
    func topSwitches() -> [CGRect] {
        let origin = CGPoint(x: window.frame.minX, y: NSScreen.screens[0].frame.maxY - window.frame.maxY)
        return AccessibilityAudit.framesOwnWindow(titled: window.title)
            .filter { $0.name == L("Period") || $0.name == L("Graph") }
            .map { $0.frame.offsetBy(dx: -origin.x, dy: -origin.y) }
            .sorted { $0.width > $1.width }
    }

    var first: [(name: String, frame: CGRect)] = []
    var firstSwitch: CGRect?
    var scrolled: Set<Bool> = []
    func check(_ view: String, hasSwitch: Bool = true) {
        RunLoop.main.run(until: Date() + 0.7)
        if hasSwitch {
            let found = topSwitches()
            if let frame = found.first {
                if firstSwitch == nil { firstSwitch = frame }
                if let was = firstSwitch {
                    // Their middles: a part of a switch, all some macOS
                    // names (#895), is in the middle of it too.
                    Check.expectTrue(abs(frame.midY - was.midY) <= 0.75,
                                     "\(view): the switch at its top is at \(frame), in Data \(was); "
                                     + "of that name: \(found)")
                }
            } else {
                Check.expectTrue(false, "\(view): no switch at its top")
            }
        }
        let now = header()
        Check.expectEqual(now.map(\.name).count, 5, "\(view): the header's controls found: \(now.map(\.name))")
        if first.isEmpty { first = now }
        for (was, is_) in zip(first, now) {
            let moved = max(abs(was.frame.minX - is_.frame.minX), abs(was.frame.minY - is_.frame.minY),
                            abs(was.frame.width - is_.frame.width), abs(was.frame.height - is_.frame.height))
            Check.expectTrue(moved <= 0.5, "\(view): \(is_.name) is at \(is_.frame), in Data \(was.frame)")
        }
        for scroll in scrollViews(in: hosting) {
            let frame = scroll.convert(scroll.bounds, to: hosting)
            Check.expectTrue(abs(frame.minX) <= 0.5 && abs(frame.width - hosting.bounds.width) <= 0.5,
                             "\(view): the list is at \(frame), in a popover \(hosting.bounds.width) wide")
            let scrolls = (scroll.documentView?.frame.height ?? 0) > frame.height
            scrolled.insert(scrolls)
            if scrolls {
                Check.expectEqual(scroll.scrollerStyle, style, "\(view): the scroll bar's style")
            }
            // The rows end at one place, whether or not there's a bar.
            let bar = style == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
            let rows = scroll.documentView?.frame.width ?? 0
            Check.expectTrue(abs(rows - (scrolls ? PopoverMetrics.width - bar : PopoverMetrics.width)) <= 0.5,
                             "\(view): the list's content is \(rows) wide")
        }
        Check.expectTrue(abs(hosting.fittingSize.width - PopoverMetrics.width) <= 0.5,
                         "\(view): the popover is \(hosting.fittingSize.width) wide")
    }

    for grouping in PopoverDataGrouping.allCases {
        model.popoverSection = .today
        glance.dataGrouping = grouping
        check("Data › \(grouping.label)")
        // A full bar leaves the figure after it whole.
        if grouping == .networks {
            let figure = ByteFormat.bytes(glance.report?.networks.first?.bytes ?? 0)
            let ideal = (figure as NSString).size(withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: PopoverMetrics.totalFontSize, weight: .medium)]).width
            let seen = AccessibilityAudit.framesOwnWindow(titled: window.title)
                .filter { $0.name == figure }.map(\.frame)
            Check.expectTrue(seen.contains { $0.width >= ideal - 1 && $0.height < 20 },
                             "\(figure) beside a full bar is at \(seen), \(ideal) wide whole")
        }
    }
    model.popoverSection = .companies
    check("Connections")
    // Ad blocking is its switch, with no list (#974).
    model.popoverSection = .blocked
    check("Ad blocking", hasSwitch: false)
    store.setCurrentNetwork(NetworkFingerprint(id: "net0", kind: .wifi, gatewayMAC: "net0", defaultLabel: "Net 0",
                                               isExpensive: false, isConstrained: false))
    // Drawn again with it, as the app does on joining one.
    model.objectWillChange.send()
    expectSwitchStill(model, title: window.title)
    model.popoverSection = .connection
    check("Network", hasSwitch: false)
    model.popoverSection = .live
    check("Live")
    // Without both, it would pass checking nothing.
    Check.expectEqual(scrolled, [true, false], "a list that scrolls, and one that doesn't")
    // Whichever view is on top, the popover keeps its height (#994).
    if style == .legacy {
        let layout = model.popoverLayout
        defer { layout.restoreArrangement() }
        var heights: [PopoverSection: CGFloat] = [:]
        for top in PopoverSection.allCases {
            layout.setTop(top)
            model.popoverSection = top
            RunLoop.main.run(until: Date() + 0.4)
            heights[top] = hosting.fittingSize.height
        }
        Check.expectEqual(Set(heights.values).count, 1, "the popover's height with each view on top: \(heights)")
    }
    if style == .overlay { expectNoJump(model, hosting) }
}

/// Ad blocking's switch and its pauses stay where they are, whatever they're
/// set to (#991): the parts drawn only while it was on moved the rest.
private func expectSwitchStill(_ model: MonitorViewModel, title: String) {
    let firewall = model.firewall
    guard let network = model.currentNetwork else { return Check.expectTrue(false, "Ad blocking: on no network") }
    let names = [L("Ad blocking"), L("Pause for 1 Hour"), L("Pause Until Tomorrow"),
                 L("Pause whenever on %@", network.name)]
    func frames() -> [String: [CGRect]] {
        RunLoop.main.run(until: Date() + 0.6)
        return Dictionary(grouping: AccessibilityAudit.framesOwnWindow(titled: title).filter { names.contains($0.name) },
                          by: \.name).mapValues { $0.map(\.frame) }
    }
    // As a build with the filter: this one may have none.
    let filter = model.filter, was = filter.state
    filter.showForPictures(.on)
    defer {
        firewall.lists = [.ads]
        firewall.setAdBlocking(true, network: network)
        filter.showForPictures(was)
    }
    let on = frames()
    Check.expectEqual(Set(on.keys), Set(names), "Ad blocking, on: its controls")
    let states: [(String, () -> Void)] = [
        ("paused for an hour", { firewall.pause(.hour, on: network) }),
        ("paused until tomorrow", { firewall.pause(.tomorrow, on: network) }),
        ("off on this network", { firewall.pause(.network, on: network) }),
        ("off", { firewall.setAdBlocking(false, network: network) }),
        ("on, waiting for System Settings", {
            firewall.setAdBlocking(true, network: network)
            filter.showForPictures(.waitingForApproval)
        }),
        ("on, the filter off", { filter.showForPictures(.off) }),
        ("on again", { filter.showForPictures(.on) }),
        ("on once more", { firewall.setAdBlocking(true, network: network) }),
    ]
    for (state, set) in states {
        set()
        Check.expectEqual(frames(), on, "Ad blocking, \(state): its controls moved")
        if state == "on, waiting for System Settings" {
            // The way there (#1038), and the switch as it was left: on.
            let all = AccessibilityAudit.framesOwnWindow(titled: title).map(\.name)
            Check.expectTrue(all.contains(L("Allow in System Settings…")), "no way to System Settings: \(all)")
        }
    }
}

/// Nothing jumps as the views change (#886): filmed through every move, in
/// light and dark, each frame under the header is what a cross-fade makes of
/// the view before and the view after. A view rising into place, its period's
/// switch and grouping drawn twice, one still and one moving, isn't, and fails.
private func expectNoJump(_ model: MonitorViewModel, _ hosting: NSView) {
    guard let window = hosting.window else {
        Check.expectTrue(false, "the popover has no window to film")
        return
    }
    let appearance = window.appearance
    defer { window.appearance = appearance }
    for name in [NSAppearance.Name.aqua, .darkAqua] {
        window.appearance = NSAppearance(named: name)
        // Drawn again in it before the first picture.
        hosting.needsDisplay = true
        RunLoop.main.run(until: Date() + 0.5)
        expectNoJump(model, hosting, name == .aqua ? "light" : "dark")
    }
}

/// Until the popover's period has stopped changing: what a read brings in
/// lands a moment later, more on a slower Mac (#889).
private func settle(_ glance: TodayGlance) {
    var last = Date()
    let watch = glance.objectWillChange.sink { _ in last = Date() }
    defer { watch.cancel() }
    let deadline = Date() + 6
    repeat {
        RunLoop.main.run(until: Date() + 0.1)
    } while Date().timeIntervalSince(last) < 0.6 && Date() < deadline
}

private func expectNoJump(_ model: MonitorViewModel, _ hosting: NSView, _ look: String) {
    hosting.layoutSubtreeIfNeeded()
    // The period's row and the grouping's, what all but Network share. The
    // lists under them may still be filling in as they come.
    // Under the top (#994), as tall as it is now, more than Live's line was.
    let header = 100 + PopoverMetrics.topHeight - PopoverMetrics.liveLineHeight
    let top = hosting.isFlipped ? header : hosting.bounds.height - header - 80
    let band = NSRect(x: 0, y: top, width: hosting.bounds.width, height: 80)
    var wide = 0
    func frame() -> [Double] {
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: band) else { return [] }
        hosting.cacheDisplay(in: band, to: rep)
        wide = rep.pixelsWide
        // Read as 8-bit red, green and blue first; anything else is said.
        guard rep.bitsPerSample == 8, rep.samplesPerPixel >= 3, !rep.isPlanar,
              !rep.bitmapFormat.contains(.alphaFirst), !rep.bitmapFormat.contains(.floatingPointSamples),
              let data = rep.bitmapData else {
            Check.expectTrue(false, "the popover's picture is \(rep.bitsPerSample)-bit, \(rep.bitmapFormat)")
            return []
        }
        var out: [Double] = []
        out.reserveCapacity(rep.pixelsHigh * rep.pixelsWide * 3)
        for y in 0..<rep.pixelsHigh {
            let row = data + y * rep.bytesPerRow
            for x in 0..<rep.pixelsWide {
                let pixel = row + x * (rep.bitsPerPixel / 8)
                out.append(Double(pixel[0])); out.append(Double(pixel[1])); out.append(Double(pixel[2]))
            }
        }
        return out
    }
    let moves: [(PopoverSection, PopoverSection)] = [
        (.today, .companies), (.companies, .blocked), (.blocked, .today), (.today, .live),
        // Ad blocking's switch sits lower than this band, as Network's
        // rows do (#974): from Live, so the two views differ in it.
        (.live, .companies), (.live, .blocked), (.connection, .today)]
    var filmed = 0
    for (from, to) in moves {
        model.popoverSection = from
        // The period read again first, as the move does, so what it reads is
        // in before the move rather than arriving in the middle of it, on a
        // slower Mac (#889): figures changing aren't what this films.
        model.glance.refresh()
        settle(model.glance)
        let before = frame()
        // As a click on the header's button does it.
        withAnimation(.smooth(duration: 0.26)) { model.popoverSection = to }
        if to == .companies || to == .blocked { model.glance.refresh() }
        var frames: [[Double]] = []
        for _ in 0..<10 {
            RunLoop.main.run(until: Date() + 1.0 / 40)
            frames.append(frame())
        }
        RunLoop.main.run(until: Date() + 0.8)
        let after = frame()
        guard !before.isEmpty, before.count == after.count else {
            Check.expectTrue(false, "\(look), \(from.rawValue) → \(to.rawValue): no picture of the popover")
            continue
        }
        let change = zip(before, after).map { $0 - $1 }
        let size = change.reduce(0) { $0 + $1 * $1 }
        guard size > 0 else {
            Check.expectTrue(false, "\(look), \(from.rawValue) → \(to.rawValue): the two views look the same")
            continue
        }
        // The window's background, from the band's top-right corner, under
        // the header's buttons, where no view draws (#889): the same before
        // and after, or it isn't the background.
        let corner = 3 * (2 * wide + wide - 3)
        let ground = Array(before[corner..<corner + 3])
        guard zip(ground, after[corner..<corner + 3]).allSatisfy({ abs($0 - $1) <= 2 }) else {
            Check.expectTrue(false, "\(look), \(from.rawValue) → \(to.rawValue): the background is \(ground) "
                             + "before and \(Array(after[corner..<corner + 3])) after")
            continue
        }
        // Where both views draw the same thing, a cross-fade dims it toward the
        // background at mid-move, each half-faded (#889): a cross-fade is the
        // view after, plus some of the change, plus some of that dimming.
        let dim = after.enumerated().map { ground[$0.offset % 3] - $0.element }
        var cd = 0.0, dd = 0.0
        for k in 0..<after.count { cd += change[k] * dim[k]; dd += dim[k] * dim[k] }
        var checked = 0
        for (i, seen) in frames.enumerated() where seen.count == after.count {
            var fc = 0.0, fd = 0.0
            for k in 0..<seen.count {
                let off = seen[k] - after[k]
                fc += off * change[k]; fd += off * dim[k]
            }
            // The nearest such mix, by least squares, and what's left. Only
            // what a cross-fade can make: the change from none to all of it,
            // and the dimming from none to a quarter, at mid-move (#890).
            let det = size * dd - cd * cd
            var (mix, dimmed) = det > 1e-9 * size * dd
                ? ((fc * dd - fd * cd) / det, (fd * size - fc * cd) / det)
                : (fc / size, 0.0)
            if mix < 0 || mix > 1 || dimmed < 0 || dimmed > 0.25 {
                mix = min(max(mix, 0), 1)
                dimmed = dd > 0 ? min(max((fd - mix * cd) / dd, 0), 0.25) : 0
                mix = min(max((fc - dimmed * cd) / size, 0), 1)
            }
            var left = 0.0
            for k in 0..<seen.count {
                let off = seen[k] - after[k] - mix * change[k] - dimmed * dim[k]
                left += off * off
            }
            let share = (left / size).squareRoot()
            // Measured in a VM (#889), the worst frame of each move: in dark,
            // 6% at most as it is, 30–48% with the old rise; in light, where
            // the switches stand out less, 17% at most, 21–37% with the rise
            // on all but two moves. Dark decides; light catches what's gross,
            // with room over its 17%, as GitHub's runner draws a little apart.
            let most = look == "dark" ? 0.15 : 0.25
            Check.expectTrue(share < most, "\(look), \(from.rawValue) → \(to.rawValue), frame \(i + 1): "
                             + "\(Int(share * 100))% of it isn't a cross-fade of the two views: something moved")
            filmed += 1
            checked += 1
        }
        Check.expectTrue(checked >= 5, "\(look), \(from.rawValue) → \(to.rawValue): only \(checked) frames filmed")
    }
    Check.expectTrue(filmed >= 30, "\(look): only \(filmed) frames filmed")
}
