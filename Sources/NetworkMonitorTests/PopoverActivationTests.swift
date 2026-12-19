import Foundation
import NetworkMonitorCore

/// What the app becoming active means while the popover's request to activate
/// it is still out (#924). On macOS 27.2.1 the answer came 1.1 seconds after
/// the click, past the second the main window was kept off screen for, and was
/// taken for ⌘-Tab: the popover closed and the main window came forward.
func runPopoverActivationTests() {
    Check.suite("A late activation is still the popover's (#924)") {
        Check.test("while it's open, up to five seconds after it asked") {
            Check.expectEqual(PopoverActivation.meaning(asked: 0.023, closed: nil), .forPopover, "23 ms (#233)")
            Check.expectEqual(PopoverActivation.meaning(asked: 1.1, closed: nil), .forPopover,
                              "1.1 s, past the second the windows stay off screen (#924)")
            Check.expectEqual(PopoverActivation.meaning(asked: 5, closed: nil), .forPopover, "5 s")
            Check.expectEqual(PopoverActivation.meaning(asked: 6, closed: nil), .chosen, "6 s: someone chose the app")
        }
        Check.test("closed before the answer came, for two seconds after") {
            Check.expectEqual(PopoverActivation.meaning(asked: 1.2, closed: 0.4), .forClosedPopover,
                              "a second click before the answer")
            Check.expectEqual(PopoverActivation.meaning(asked: 4, closed: 2.5), .chosen, "long after it closed")
        }
        Check.test("with nothing asked, it's someone choosing the app") {
            Check.expectEqual(PopoverActivation.meaning(asked: nil, closed: nil), .chosen, "⌘-Tab or the Dock")
        }
    }
}
