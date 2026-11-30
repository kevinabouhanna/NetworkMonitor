import CoreGraphics

/// What the popover hangs from (#795).
///
/// The status item itself, always but for the website's pictures. macOS treats
/// a popover anchored to its status item as that item's open menu: with
/// "Automatically hide and show the menu bar" on, the bar stays shown until the
/// popover closes, as it does for Wi-Fi and Sound, then hides again by itself.
/// Nothing of the bar's settings is changed, so nothing has to be put back,
/// whether the popover closes by a click, Esc, sleep or the screen locking.
///
/// Measured in a VM on macOS 27.2 with auto-hide on, the pointer moved down
/// into the popover: anchored to the item, the bar stayed for as long as the
/// popover was open; anchored to an invisible window over the item, as it was
/// from 1 Aug 2026, the bar hid at once and left the popover under an empty
/// strip. Neither the app's presentation options (`[]` was refused: they read
/// back as auto-hide) nor keeping the item highlighted kept it.
///
/// The invisible window was there because the bar hid while the popover was
/// open: the hidden item resolved to a rect off screen, and every re-anchor as
/// the popover changed height threw it to the far left of the display. With
/// the bar held, the item stays where it was clicked.
public enum PopoverAnchor: Equatable {
    /// The status item's button.
    case statusItem
    /// An invisible window at this rect, in screen coordinates.
    case standIn(CGRect)

    /// - Parameters:
    ///   - item: the status item's rect on screen.
    ///   - home: the frame of the screen it's on.
    ///   - requested: the frame of the screen asked for with `-popoverScreen
    ///     retina`, for the website's pictures (#360), if any.
    ///   - screens: every screen's frame.
    public static func choose(item: CGRect, home: CGRect?, requested: CGRect?,
                              screens: [CGRect]) -> PopoverAnchor {
        guard let requested, let home, requested != home else { return .statusItem }
        // The same place on the other screen's menu bar, measured from its
        // top-right corner.
        let rect = CGRect(x: requested.maxX - (home.maxX - item.minX),
                          y: requested.maxY - (home.maxY - item.minY),
                          width: item.width, height: item.height)
        // A menu bar that is already hidden gives a rect off every screen; with
        // nothing trustworthy to anchor to, the item it is.
        guard screens.contains(where: { $0.intersects(rect) }) else { return .statusItem }
        return .standIn(rect)
    }
}
