import SwiftUI

/// How the Connections map draws data moving (#979): two arcs for each
/// country, a solid one for what came down and a dashed one for what went up,
/// thicker for more. Chosen by Kevin over a globe and split circles in the
/// design artifact on #979.
///
/// Every shape, colour and time is here, and nothing else about the map is,
/// so the website's moving copy (#988) can be made from this file alone.
public enum MapArcs {
    // MARK: Look

    static let down = AppPalette.connections
    static let up = AppPalette.connectionsUpload
    /// A country's land once something moved there, over the dots of the rest.
    static let reached = AppPalette.connections.opacity(0.3)
    static let opacity = 0.88
    /// Up's dashes and the gaps between them, so colour is never the only sign.
    static let dash: [CGFloat] = [5, 3.5]
    /// The land nothing went to: dots this far apart, this wide.
    static let landSpacing: CGFloat = 5
    static let landDot: CGFloat = 2.4

    /// Points across: from a hair for a few kilobytes, a step more for each
    /// ten times as much, to `widest` from about 10 GB on. The same amount is
    /// the same width in every period.
    public static func width(_ bytes: Int64) -> CGFloat {
        guard bytes > 0 else { return 0 }
        let megabytes = Double(bytes) / 1_048_576
        return min(widest, 1 + CGFloat(max(0, log10(megabytes) + 1)) * 0.8)
    }
    public static let widest: CGFloat = 5

    // MARK: Shape

    /// How far each arc rises: a little, and a part of the distance. Up stays
    /// lower, so the two never lie on each other.
    static let rise: CGFloat = 12
    static let risePerDistance: CGFloat = 0.24
    static let upRise: CGFloat = 0.42
    /// Left clear at the end an arrow points to.
    static let clearance: CGFloat = 6

    /// One arc, from where the data left to where it arrived.
    struct Arc {
        let start: CGPoint
        let control: CGPoint
        let end: CGPoint

        func point(_ t: CGFloat) -> CGPoint {
            let u = 1 - t
            return CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                           y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
        }

        /// The line as far as the arrow's base.
        func shaft(_ width: CGFloat) -> Path {
            var path = Path()
            path.move(to: start)
            path.addQuadCurve(to: end, control: control)
            let length = hypot(end.x - start.x, end.y - start.y)
            guard length > 1 else { return path }
            return path.trimmedPath(from: 0, to: max(0.3, 1 - MapArcs.head(width) * 0.8 / length))
        }

        /// The arrow, pointing the way the arc arrives.
        func arrow(_ width: CGFloat) -> Path {
            let dx = end.x - control.x, dy = end.y - control.y
            let distance = max(hypot(dx, dy), 0.001)
            let along = CGPoint(x: dx / distance, y: dy / distance)
            let size = MapArcs.head(width)
            let base = CGPoint(x: end.x - along.x * size, y: end.y - along.y * size)
            var path = Path()
            path.move(to: end)
            path.addLine(to: CGPoint(x: base.x - along.y * size / 2, y: base.y + along.x * size / 2))
            path.addLine(to: CGPoint(x: base.x + along.y * size / 2, y: base.y - along.x * size / 2))
            path.closeSubpath()
            return path
        }
    }

    /// An arrow's length, and its width.
    static func head(_ width: CGFloat) -> CGFloat { max(5, width * 2.2) }

    /// The arc from `start` to `end`, bowed upwards.
    static func arc(from start: CGPoint, to end: CGPoint, isUp: Bool) -> Arc {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = max(hypot(dx, dy), 0.001)
        let height = (rise + length * risePerDistance) * (isUp ? upRise : 1)
        var normal = CGPoint(x: -dy / length, y: dx / length)
        if normal.y > 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
        let control = CGPoint(x: (start.x + end.x) / 2 + normal.x * height,
                              y: (start.y + end.y) / 2 + normal.y * height)
        // Short of its end, along the way it arrives.
        let ex = end.x - control.x, ey = end.y - control.y
        let arrival = max(hypot(ex, ey), 0.001)
        let short = min(clearance, arrival / 3)
        return Arc(start: start, control: control,
                   end: CGPoint(x: end.x - ex / arrival * short, y: end.y - ey / arrival * short))
    }

    // MARK: Which

    /// A country's arcs: what came down, what went up, or both (#955).
    public struct Line: Equatable {
        public let code: String
        public let isUp: Bool
        public let bytes: Int64
    }

    /// Every arc for what's shown, thinnest first so the thickest is on top.
    /// None to the Mac's own country: there's nowhere to go.
    public static func lines(_ geography: ConnectionsGeography, _ direction: DataDirection, home: String) -> [Line] {
        geography.ranked(direction).reversed().filter { $0.code != home }.flatMap { country -> [Line] in
            [direction == .up ? nil : Line(code: country.code, isUp: false, bytes: country.place.bytesIn),
             direction == .down ? nil : Line(code: country.code, isUp: true, bytes: country.place.bytesOut)]
                .compactMap { $0 }.filter { $0.bytes > 0 }
        }
    }

    // MARK: Movement

    /// A dot travels an arc in this long, only to countries answering now.
    static let beat: TimeInterval = 1.8
    static let framesPerSecond: Double = 20
    static let dot: CGFloat = 5

    /// How far along its arc a country's dot is: each starts at its own time,
    /// the same one every time the app opens.
    static func progress(_ code: String, isUp: Bool, at time: TimeInterval) -> CGFloat {
        let seed = code.unicodeScalars.reduce(isUp ? 37 : 0) { $0 * 31 + Int($1.value) } % 100
        return CGFloat((time / beat + Double(seed) / 100).truncatingRemainder(dividingBy: 1))
    }
}
