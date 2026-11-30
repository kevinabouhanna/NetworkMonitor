import CoreGraphics
import NetworkMonitorCore

func runPopoverAnchorTests() {
    Check.suite("PopoverAnchor") {

        // A 1440 × 900 main screen with a Retina one to its right, and the
        // status item 200 pt from the main screen's right edge.
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let retina = CGRect(x: 1440, y: 0, width: 1512, height: 982)
        let item = CGRect(x: 1240, y: 870, width: 80, height: 30)
        let screens = [main, retina]

        // What keeps an auto-hidden menu bar shown while it's open (#795).
        Check.test("the popover hangs from the status item itself") {
            Check.expectEqual(PopoverAnchor.choose(item: item, home: main, requested: nil,
                                                   screens: screens), .statusItem)
        }

        Check.test("asking for the item's own screen changes nothing") {
            Check.expectEqual(PopoverAnchor.choose(item: item, home: main, requested: main,
                                                   screens: screens), .statusItem)
        }

        // The website's pictures, on a Retina screen (#360).
        Check.test("another screen gets a stand-in at the same place on its menu bar") {
            Check.expectEqual(PopoverAnchor.choose(item: item, home: main, requested: retina,
                                                   screens: screens),
                              .standIn(CGRect(x: 2752, y: 952, width: 80, height: 30)))
        }

        // A hidden menu bar puts the item above the screen.
        Check.test("an item off every screen falls back on the item") {
            let hidden = CGRect(x: 1240, y: 930, width: 80, height: 30)
            Check.expectEqual(PopoverAnchor.choose(item: hidden, home: main, requested: retina,
                                                   screens: screens), .statusItem)
        }

        Check.test("an item with no screen hangs from the item") {
            Check.expectEqual(PopoverAnchor.choose(item: item, home: nil, requested: retina,
                                                   screens: screens), .statusItem)
        }
    }
}
