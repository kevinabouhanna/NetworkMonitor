import Foundation

/// What the app becoming active means while the popover's own request to
/// activate it is still out (#233, #924).
///
/// The popover asks macOS to activate the app, and the answer comes later: 23 ms
/// after on macOS 27.2 when #233 was fixed, 1.1 seconds after on 27.2.1 in #924.
/// An answer taken for ⌘-Tab or the Dock closes the popover and brings the main
/// window forward, over the app the popover opened over.
public enum PopoverActivation: Equatable {
    /// The popover's, and it's still open: it stays, and the app's windows stay
    /// behind the windows that covered them.
    case forPopover
    /// The popover's, which closed before the answer came (a second click, or a
    /// click in another app): the windows stay behind, and focus goes back to
    /// the app the popover opened over.
    case forClosedPopover
    /// Someone choosing the app: ⌘-Tab, the Dock, or a click on its window.
    case chosen

    /// How long after asking an answer is still the popover's: far past the
    /// 1.1 seconds of #924, and later than that it's someone choosing the app.
    public static let answerWait: TimeInterval = 5
    /// How long after the popover closed a late answer is still its own.
    public static let afterClose: TimeInterval = 2

    /// `asked`: seconds since the popover asked, nil when nothing is out.
    /// `closed`: seconds since the popover closed, nil while it's open.
    public static func meaning(asked: TimeInterval?, closed: TimeInterval?) -> PopoverActivation {
        guard let asked, asked <= answerWait else { return .chosen }
        guard let closed else { return .forPopover }
        return closed <= afterClose ? .forClosedPopover : .chosen
    }
}
