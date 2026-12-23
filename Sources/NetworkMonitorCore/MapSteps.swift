import SwiftUI

/// How the Connections map shades a country under Blocked (#797): six fixed
/// steps of how often, each ten times the last, with a key. A shade means the
/// same in every period, and countries far apart land on different steps.
/// Traffic is drawn as arcs instead (`MapArcs`, #979).
public enum MapSteps {
    public static let count = 6

    /// How many times starts each step from the second on.
    public static let edges: [Int64] = [10, 100, 1_000, 10_000, 100_000]

    /// The step from 0 (lightest) to 5 (deepest); `nil` for nothing at all.
    public static func step(_ times: Int64) -> Int? {
        guard times > 0 else { return nil }
        return edges.filter { times >= $0 }.count
    }

    /// The key's words for each step, lightest first.
    public static var labels: [String] {
        [L("Under 10 times"), L("10–100 times"), L("100–1,000 times"), L("1,000–10,000 times"),
         L("10,000–100,000 times"), L("100,000 times or more")]
    }

    /// The shades, evenly spaced (in OKLCH) from the palette's palest to its
    /// deepest teal; in Dark Mode from dark to bright. Opaque, so a step
    /// reads the same over any background.
    public static let light: [UInt32] = [0xD4F0F4, 0xAFD5DB, 0x8BBBC2, 0x66A0AB, 0x408793, 0x066E7D]
    public static let dark: [UInt32] = [0x12434C, 0x20606B, 0x2F7E8B, 0x3E9DAC, 0x4EBECF, 0x5FE0F2]

    private static let colors: [Color] = (0..<count).map { AppPalette.dynamic(light: light[$0], dark: dark[$0]) }

    static func color(_ step: Int) -> Color { colors[min(max(step, 0), count - 1)] }
}
