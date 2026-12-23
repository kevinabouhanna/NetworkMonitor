import AppKit
import ServerDirectory
import SwiftUI

/// The world, with two arcs for each country the apps reached (#979): what
/// came down, and what went up (`MapArcs`). For Blocked, which has no
/// direction, countries are shaded by how often instead (`MapSteps`).
///
/// Drawn by the app from Natural Earth's outlines in `Resources/Geo/world.bin`:
/// no map tiles and no network access. While the period includes now, dots
/// travel the arcs of the countries answering right now (#182). Only the dots
/// redraw on their own, and only while there are some.
struct ConnectionsMap: View {
    @ObservedObject var model: ConnectionsViewModel
    /// Not `@State`, which needs Xcode from the macOS 27 SDK on.
    @StateObject private var state = ConnectionsMapState()

    var body: some View {
        GeometryReader { card in
            VStack(spacing: 6) {
                map
                MapCountries(model: model, width: card.size.width)
            }
        }
        .splitCard()
        .onAppear { model.mapDidAppear() }
        .onDisappear { model.mapDidDisappear() }
    }

    private var map: some View {
        GeometryReader { geometry in
            let frame = MapFrame(size: geometry.size, zoom: state.zoom, pan: state.pan)
            ZStack {
                ZStack {
                    canvas(frame)
                    if model.isLive, let home = homeShape {
                        LivePulses(live: model.live, lines: MapArcs.lines(model.geography, model.direction, home: home.code),
                                   frame: frame, home: home)
                    }
                    homeRing(frame)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityLabel)
                // Beside the map rather than in it, so VoiceOver reaches the
                // zoom buttons Tab reaches (#455).
                overlays(frame)
            }
            .contentShape(Rectangle())
            .gesture(dragOrTap(frame))
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { state.setZoom(state.zoomAtStart * $0, size: geometry.size) }
                    .onEnded { _ in state.zoomAtStart = state.zoom })
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    state.pointer = location
                    state.hovered = WorldShapes.shared?.country(at: frame.world(location),
                                                                dotRadius: 8 / frame.scale)
                    state.overHome = homeShape.map {
                        let origin = frame.point($0.label)
                        return hypot(location.x - origin.x, location.y - origin.y) <= 8
                    } ?? false
                case .ended:
                    state.hovered = nil
                    state.overHome = false
                }
            }
        }
        .clipped()
    }

    /// Where the lines start: the Mac's country, from Location, its own
    /// internet address or its Region setting (#231).
    private var homeShape: WorldShapes.Shape? {
        model.home.flatMap { WorldShapes.shared?.byCode[$0.code] }
    }

    /// The map in a sentence, then where its lines start, which hovering the
    /// ring shows.
    private var accessibilityLabel: String {
        let map = L("World map of %@ countries your apps reached. Under it, each country has what came down and went up.",
                    String(model.geography.places.count))
        let shown = model.direction.bandLabel.map { map + " " + L("Showing only") + " " + $0 + "." } ?? map
        guard let home = model.home else { return shown }
        return shown + " " + L("%@: the lines start there.", home.description())
    }

    // MARK: Drawing

    /// Redrawn when the figures, the narrowing or the pointer change, never
    /// on a timer.
    private func canvas(_ frame: MapFrame) -> some View {
        Canvas { context, size in
            guard let shapes = WorldShapes.shared else { return }
            let geography = model.geography
            let blocked = model.measure == .blocked
            let direction = model.direction
            let transform = frame.transform
            let border = Color(nsColor: .windowBackgroundColor)
            func fill(_ place: ConnectionsPlace) -> Color {
                blocked ? MapSteps.color(MapSteps.step(place.value(.both)) ?? 0) : MapArcs.reached
            }

            // Land nothing went to is dots; the rest, its own colour.
            var quiet = Path()
            for shape in shapes.countries where !shape.isDot && geography.places[shape.code] == nil {
                quiet.addPath(shape.path)
            }
            Self.dots(in: quiet.applying(transform), size: size, context: context)
            for shape in shapes.countries where !shape.isDot {
                guard let place = geography.places[shape.code] else { continue }
                let path = shape.path.applying(transform)
                context.fill(path, with: .color(fill(place)))
                context.stroke(path, with: .color(border), lineWidth: 0.5)
            }
            for code in [model.selected[.country]?.key, state.hovered].compactMap({ $0 }) {
                guard let shape = shapes.byCode[code] else { continue }
                if shape.isDot || shape.extent * frame.scale < 4 {
                    context.stroke(Self.circle(frame.point(shape.label), 6), with: .color(AppPalette.connections), lineWidth: 1.5)
                } else {
                    context.stroke(shape.path.applying(transform), with: .color(AppPalette.connections), lineWidth: 1.5)
                }
            }

            if !blocked, let home = homeShape {
                let origin = frame.point(home.label)
                for line in MapArcs.lines(geography, direction, home: home.code) {
                    guard let shape = shapes.byCode[line.code] else { continue }
                    let there = frame.point(shape.label)
                    let arc = line.isUp ? MapArcs.arc(from: origin, to: there, isUp: true)
                                        : MapArcs.arc(from: there, to: origin, isUp: false)
                    Self.draw(arc, width: MapArcs.width(line.bytes), isUp: line.isUp, in: context)
                }
            }
            // Where each arc ends: a dot, or a diamond where another device
            // started a connection to this Mac (#955). For Blocked only the
            // countries too small to see at this zoom need one.
            for (code, place) in geography.places {
                guard let shape = shapes.byCode[code] else { continue }
                let centre = frame.point(shape.label)
                if blocked {
                    guard shape.isDot || shape.extent * frame.scale < 4 else { continue }
                    context.fill(Self.circle(centre, 3.5), with: .color(fill(place)))
                    context.stroke(Self.circle(centre, 3.5), with: .color(Color.primary.opacity(0.3)), lineWidth: 0.75)
                } else if place.cameIn {
                    var diamond = Path()
                    diamond.move(to: CGPoint(x: centre.x, y: centre.y - 5))
                    for (x, y) in [(5.0, 0.0), (0, 5), (-5, 0)] { diamond.addLine(to: CGPoint(x: centre.x + x, y: centre.y + y)) }
                    diamond.closeSubpath()
                    context.fill(diamond, with: .color(.primary))
                    context.stroke(diamond, with: .color(border), lineWidth: 1)
                } else {
                    context.fill(Self.circle(centre, 2), with: .color(.primary))
                }
            }
        }
    }

    private static func circle(_ centre: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    }

    /// A grid of dots, seen only over `land`: as far apart at every zoom.
    private static func dots(in land: Path, size: CGSize, context: GraphicsContext) {
        var context = context
        context.clip(to: land)
        let step = MapArcs.landSpacing, dot = MapArcs.landDot
        let area = land.boundingRect.intersection(CGRect(origin: .zero, size: size))
        guard !area.isNull else { return }
        var grid = Path()
        for x in stride(from: (area.minX / step).rounded(.down) * step, through: area.maxX, by: step) {
            for y in stride(from: (area.minY / step).rounded(.down) * step, through: area.maxY, by: step) {
                grid.addEllipse(in: CGRect(x: x, y: y, width: dot, height: dot))
            }
        }
        context.fill(grid, with: .color(.secondary.opacity(0.5)))
    }

    /// One arc and its arrow.
    static func draw(_ arc: MapArcs.Arc, width: CGFloat, isUp: Bool, in context: GraphicsContext) {
        let color = (isUp ? MapArcs.up : MapArcs.down).opacity(MapArcs.opacity)
        context.stroke(arc.shaft(width), with: .color(color),
                       style: StrokeStyle(lineWidth: width, lineCap: isUp ? .butt : .round, dash: isUp ? MapArcs.dash : []))
        context.fill(arc.arrow(width), with: .color(color))
    }

    /// On top of the pulses, so they leave from under it.
    private func homeRing(_ frame: MapFrame) -> some View {
        Canvas { context, _ in
            guard let home = homeShape else { return }
            let origin = frame.point(home.label)
            context.stroke(Path(ellipseIn: CGRect(x: origin.x - 4, y: origin.y - 4, width: 8, height: 8)),
                           with: .color(.primary.opacity(0.8)), lineWidth: 2)
        }
        .allowsHitTesting(false)
    }

    // MARK: Overlays

    @ViewBuilder
    private func overlays(_ frame: MapFrame) -> some View {
        VStack {
            HStack {
                Spacer()
                HStack(spacing: 2) {
                    zoomButton("minus.magnifyingglass", help: L("Zoom out")) { state.setZoom(state.zoom / 1.5, size: frame.size) }
                    zoomButton("plus.magnifyingglass", help: L("Zoom in")) { state.setZoom(state.zoom * 1.5, size: frame.size) }
                    zoomButton("arrow.down.right.and.arrow.up.left", help: L("The whole world")) { state.reset() }
                        .disabled(state.zoom == 1 && state.pan == .zero)
                }
            }
            Spacer()
            HStack(alignment: .bottom) {
                Spacer()
                // Clicks and hover go through it to the map, as the cards'.
                if model.measure == .blocked { MapKey().allowsHitTesting(false) }
            }
        }
        .padding(8)
        if state.overHome, let home = model.home {
            homeCard(home)
                .position(cardPosition(in: frame.size, height: 44))
                .allowsHitTesting(false)
        } else if let code = state.hovered {
            card(code)
                .position(cardPosition(in: frame.size, height: cardHeight(code)))
                .allowsHitTesting(false)
        }
    }

    private func zoomButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 18, height: 16) }
            .buttonStyle(.borderless)
            .help(help)
            .accessibilityLabel(help)
            .padding(.horizontal, 2)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
    }

    private func card(_ code: String) -> some View {
        let place = model.geography.places[code] ?? ConnectionsPlace()
        let companies = model.companies(inCountry: code)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if let flag = ConnectionsReport.flag(code) { Text(flag) }
                Text(ConnectionsReport.countryName(code)).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 8)
                if model.measure == .blocked || model.direction != .both {
                    Text(model.formatShown(place.value(model.direction))).font(.system(size: 11)).monospacedDigit()
                }
            }
            if model.measure == .bytes, model.direction == .both, place.value(.both) > 0 {
                HStack(spacing: 10) {
                    Text(DataDirection.down.format(place.bytesIn)).foregroundStyle(MapArcs.down)
                    Text(DataDirection.up.format(place.bytesOut)).foregroundStyle(MapArcs.up)
                }
                .font(.system(size: 11)).monospacedDigit()
            }
            if place.cameIn {
                Text(L("Another device there started a connection to this Mac"))
                    .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if companies.isEmpty {
                Text(model.measure == .blocked ? L("Nothing blocked here") : L("Nothing went here")).font(.system(size: 10)).foregroundStyle(.secondary)
            } else {
                ForEach(companies.prefix(4), id: \.item.id) { company in
                    HStack {
                        Text(company.item.title).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(model.formatShown(company.bytes)).monospacedDigit()
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
                if companies.count > 4 {
                    Text(L("and %@ more", String(companies.count - 4))).font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Text(L("Click to see only %@", ConnectionsReport.countryName(code)))
                    .font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
        .padding(8)
        .frame(width: 210)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .shadow(radius: 3, y: 1)
    }

    /// Over the starting point: which country, and where that came from, so
    /// a wrong one can be understood (#231).
    private func homeCard(_ home: HomeCountry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let flag = ConnectionsReport.flag(home.code) { Text(flag) }
            Text(home.description())
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(width: 210, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .shadow(radius: 3, y: 1)
    }

    /// About how tall `card` is, a little over, line by line.
    private func cardHeight(_ code: String) -> CGFloat {
        let place = model.geography.places[code] ?? ConnectionsPlace()
        let companies = model.companies(inCountry: code).count
        var height: CGFloat = 16 + 20
        if model.measure == .bytes, model.direction == .both, place.value(.both) > 0 { height += 18 }
        if place.cameIn { height += 30 }
        height += companies == 0 ? 17 : CGFloat(min(companies, 4)) * 17 + (companies > 4 ? 17 : 0) + 15
        return height
    }

    /// Beside the pointer, and kept inside the map.
    private func cardPosition(in size: CGSize, height: CGFloat) -> CGPoint {
        let width: CGFloat = 210
        var x = state.pointer.x + 16 + width / 2
        if x + width / 2 > size.width { x = state.pointer.x - 16 - width / 2 }
        // In a map shorter than the card, its top, with the country's name, stays.
        let y = max(min(state.pointer.y, size.height - height / 2 - 4), height / 2 + 4)
        return CGPoint(x: x, y: y)
    }

    // MARK: Gestures

    /// A drag pans; a click without one narrows to the country under it.
    private func dragOrTap(_ frame: MapFrame) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if hypot(value.translation.width, value.translation.height) > 3 {
                    state.setPan(CGSize(width: state.panAtStart.width + value.translation.width,
                                        height: state.panAtStart.height + value.translation.height),
                                 size: frame.size)
                }
            }
            .onEnded { value in
                defer { state.panAtStart = state.pan }
                guard hypot(value.translation.width, value.translation.height) <= 3,
                      let code = WorldShapes.shared?.country(at: frame.world(value.location),
                                                             dotRadius: 8 / frame.scale),
                      let item = model.countryItem(code) else { return }
                model.narrow(to: item)
            }
    }
}

/// What each of Blocked's shades means (#797): the six steps, deepest at the top.
private struct MapKey: View {
    var body: some View {
        let labels = MapSteps.labels
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(labels.enumerated().reversed()), id: \.offset) { step, label in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(MapSteps.color(step))
                        .frame(width: 14, height: 9)
                    Text(label)
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Map key, from lightest to deepest: %@",
                              labels.dropFirst().reduce(labels[0]) { L("%@, %@", $0, $1) }))
    }
}

/// A dot travelling the arcs of the countries answering right now, each on
/// its own beat (#182). A layer of its own over the arcs, so only this redraws
/// each frame, and only while one of the countries drawn answers. With Reduce
/// Motion on, nothing moves.
private struct LivePulses: View {
    @ObservedObject var live: LiveCountries
    let lines: [MapArcs.Line]
    let frame: MapFrame
    let home: WorldShapes.Shape
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let moving = lines.filter { live.countries[$0.code] != nil }
        if !moving.isEmpty, !reduceMotion {
            TimelineView(.periodic(from: .now, by: 1 / MapArcs.framesPerSecond)) { timeline in
                Canvas { context, _ in
                    guard let shapes = WorldShapes.shared else { return }
                    let now = timeline.date
                    let origin = frame.point(home.label)
                    for line in moving {
                        guard let shape = shapes.byCode[line.code], let seen = live.countries[line.code] else { continue }
                        let there = frame.point(shape.label)
                        let arc = line.isUp ? MapArcs.arc(from: origin, to: there, isUp: true)
                                            : MapArcs.arc(from: there, to: origin, isUp: false)
                        let fade = max(0, 1 - now.timeIntervalSince(seen) / ConnectionsViewModel.liveWindow)
                        let place = arc.point(MapArcs.progress(line.code, isUp: line.isUp,
                                                               at: now.timeIntervalSinceReferenceDate))
                        let size = max(MapArcs.dot, MapArcs.width(line.bytes) + 1)
                        context.fill(Path(ellipseIn: CGRect(x: place.x - size / 2, y: place.y - size / 2,
                                                            width: size, height: size)),
                                     with: .color(.primary.opacity(fade)))
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// Where the map is looking, and what's under the pointer.
final class ConnectionsMapState: ObservableObject {
    @Published var zoom: CGFloat = 1
    @Published var pan: CGSize = .zero
    @Published var hovered: String?
    /// Over the ring where the lines start.
    @Published var overHome = false
    @Published var pointer: CGPoint = .zero
    var zoomAtStart: CGFloat = 1
    var panAtStart: CGSize = .zero

    static let maximumZoom: CGFloat = 8

    func setZoom(_ zoom: CGFloat, size: CGSize) {
        self.zoom = min(max(zoom, 1), Self.maximumZoom)
        setPan(pan, size: size)
    }

    /// Never so far that the world leaves the map.
    func setPan(_ pan: CGSize, size: CGSize) {
        let limitX = size.width * (zoom - 1) / 2 + size.width / 4
        let limitY = size.height * (zoom - 1) / 2 + size.height / 4
        self.pan = CGSize(width: min(max(pan.width, -limitX), limitX),
                          height: min(max(pan.height, -limitY), limitY))
    }

    func reset() {
        zoom = 1
        zoomAtStart = 1
        pan = .zero
        panAtStart = .zero
    }
}

/// From the projection's coordinates to the view's and back.
struct MapFrame {
    let size: CGSize
    let zoom: CGFloat
    let pan: CGSize

    var scale: CGFloat {
        min(size.width / (2 * EqualEarth.maxX), size.height / (2 * EqualEarth.maxY)) * 0.96 * zoom
    }

    private var centre: CGPoint { CGPoint(x: size.width / 2 + pan.width, y: size.height / 2 + pan.height) }

    /// North up: the projection's y grows northwards, the view's downwards.
    var transform: CGAffineTransform {
        CGAffineTransform(translationX: centre.x, y: centre.y).scaledBy(x: scale, y: -scale)
    }

    func point(_ point: WorldMap.Point) -> CGPoint {
        CGPoint(x: centre.x + point.x * scale, y: centre.y - point.y * scale)
    }

    func world(_ point: CGPoint) -> WorldMap.Point {
        WorldMap.Point(x: (point.x - centre.x) / scale, y: (centre.y - point.y) / scale)
    }
}

/// The outlines as paths, built once from the bundled map.
final class WorldShapes {
    struct Shape {
        let code: String
        let label: WorldMap.Point
        let rings: [[WorldMap.Point]]
        let path: Path
        let bounds: CGRect
        var isDot: Bool { rings.isEmpty }
        /// The larger side, in projected units: under a few points across, it's a dot.
        var extent: CGFloat { max(bounds.width, bounds.height) }
    }

    static let shared: WorldShapes? = {
        guard let url = Bundle.main.url(forResource: "Geo", withExtension: nil)?
                .appendingPathComponent("world.bin"),
              let map = try? WorldMap(contentsOf: url) else { return nil }
        return WorldShapes(map)
    }()

    let map: WorldMap
    let countries: [Shape]
    let byCode: [String: Shape]

    init(_ map: WorldMap) {
        self.map = map
        countries = map.countries.map { country in
            var path = Path()
            for ring in country.rings {
                guard let first = ring.first else { continue }
                path.move(to: CGPoint(x: first.x, y: first.y))
                for point in ring.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
                path.closeSubpath()
            }
            return Shape(code: country.code, label: country.label, rings: country.rings,
                         path: path, bounds: path.boundingRect)
        }
        byCode = Dictionary(countries.filter { !$0.code.isEmpty }.map { ($0.code, $0) },
                            uniquingKeysWith: { first, _ in first })
    }

    /// The country under `point`: an outline, or else the nearest dot within
    /// `dotRadius`, both in projected units.
    func country(at point: WorldMap.Point, dotRadius: Double) -> String? {
        let location = CGPoint(x: point.x, y: point.y)
        for shape in countries where !shape.isDot && !shape.code.isEmpty
        && shape.bounds.contains(location) && WorldMap.contains(point, rings: shape.rings) {
            return shape.code
        }
        return countries
            .filter { !$0.code.isEmpty && ($0.isDot || $0.extent < dotRadius * 2) }
            .map { ($0.code, hypot($0.label.x - point.x, $0.label.y - point.y)) }
            .filter { $0.1 <= dotRadius }
            .min { $0.1 < $1.1 }?.0
    }
}
