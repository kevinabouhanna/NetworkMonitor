import Foundation

/// How an amount of data is written, everywhere: `489.3 MB`.
///
/// The app's `ByteFormat` writes its totals through this, so the widget and the
/// popover never write the same day two ways.
public enum DataAmount {
    private static let units = ["B", "KB", "MB", "GB", "TB", "PB"]

    /// Splits a byte count into (scaled value, unit label) using 1024-based steps.
    public static func scale(_ bytes: Double) -> (value: Double, unit: String) {
        let magnitude = abs(bytes)
        guard magnitude >= 1024 else { return (bytes, units[0]) }

        var value = bytes
        var index = 0
        // Guard on `units.count - 1` so absurd inputs saturate at PB instead of
        // running off the end of the table.
        while abs(value) >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return (value, units[index])
    }

    /// The number and its unit apart, for a figure set large with its unit
    /// beside it: ("1.8", "GB").
    public static func parts(_ count: Int64) -> (number: String, unit: String) {
        let (value, unit) = scale(Double(count))
        if unit == "B" { return ("\(Int64(value))", unit) }
        return (String(format: "%.1f", value), unit)
    }

    /// A cumulative total, e.g. `489.3 MB`. Raw bytes get no decimal: "263 B"
    /// reads better than "263.0 B" and the extra digit carries no information.
    public static func text(_ count: Int64) -> String {
        let (number, unit) = parts(count)
        return "\(number) \(unit)"
    }
}
