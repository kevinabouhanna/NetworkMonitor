import SwiftUI

/// Under the map (#979): what its lines mean, then the Mac's own network and
/// every country with what came down and went up. It's the map for the
/// keyboard and VoiceOver, which can't point at a country.
struct MapCountries: View {
    @ObservedObject var model: ConnectionsViewModel
    /// The card's: whether two countries fit side by side, names whole.
    let width: CGFloat
    @StateObject private var cursor = ListCursor()

    private static let rowHeight: CGFloat = 22
    /// Rows in sight before it scrolls, the last cut so it's seen to.
    private static let mostRows: CGFloat = 5.5
    /// A name, both figures and the funnel, none cut short.
    private static let columnWidth: CGFloat = 300

    /// One line: the Mac's own network, or a country.
    private struct Entry: Identifiable {
        let id: String
        let name: String
        let flag: String?
        let place: ConnectionsPlace
    }

    private var entries: [Entry] {
        let own = model.geography.ownNetwork.map {
            Entry(id: ConnectionsReport.ownNetworkKey, name: L("Your own network"), flag: nil, place: $0)
        }
        return [own].compactMap { $0 } + model.geography.ranked(model.direction).map {
            Entry(id: $0.code, name: ConnectionsReport.countryName($0.code), flag: ConnectionsReport.flag($0.code),
                  place: $0.place)
        }
    }

    var body: some View {
        let entries = entries
        VStack(alignment: .leading, spacing: 5) {
            // Without a country to start from there are no arcs to explain.
            if model.measure == .bytes, model.home != nil, !entries.isEmpty {
                MapLegend(direction: model.direction, showsCameIn: entries.contains(where: \.place.cameIn))
            }
            if !entries.isEmpty {
                Divider()
                let columns = max(1, Int(width / Self.columnWidth))
                let rows = (entries.count + columns - 1) / columns
                list(entries, columns: columns)
                    .frame(height: min(CGFloat(rows), Self.mostRows) * Self.rowHeight)
            }
            if model.geography.everywhere > 0 {
                Text(everywhereNote)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(L("These networks answer each address from whichever of their data centres is nearest, so no one country is where it went."))
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func list(_ entries: [Entry], columns: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 0) {
                    ForEach(entries) { entry in
                        MapCountryRow(name: entry.name, flag: entry.flag, place: entry.place, model: model,
                                      isChosen: isChosen(entry), isCurrent: cursor.marks(entry.id)) {
                            cursor.id = entry.id
                            filter(entry.id)
                        }
                        .frame(height: Self.rowHeight)
                        .id(entry.id)
                    }
                }
            }
            // One stop, the arrow keys moving through it, as every list (#546).
            .listKeys(entries.map {
                KeyRow(id: $0.id, spoken: L("%@, %@", $0.name, Self.spoken($0.place, model)), name: $0.name,
                       isFiltered: isChosen($0))
            }, cursor: cursor, name: L("Countries on the map"), proxy: proxy, open: { _, _ in },
                      filter: { filter($0.id) })
        }
    }

    private func isChosen(_ entry: Entry) -> Bool { model.selected[.country]?.key == entry.id }

    private func filter(_ key: String) {
        if let item = model.countryItem(key) { model.narrow(to: item) }
    }

    /// "3 MB downloaded, 41 MB uploaded, another device started a connection".
    static func spoken(_ place: ConnectionsPlace, _ model: ConnectionsViewModel) -> String {
        guard model.measure == .bytes else { return model.format(place.value(.both)) }
        var parts: [String] = []
        if model.direction != .up { parts.append(DataDirection.down.spoken(place.bytesIn)) }
        if model.direction != .down { parts.append(DataDirection.up.spoken(place.bytesOut)) }
        if place.cameIn { parts.append(L("another device started a connection")) }
        return parts.dropFirst().reduce(parts[0]) { L("%@, %@", $0, $1) }
    }

    private var everywhereNote: String {
        let names = model.geography.everywhereCompanies
        let shown: String
        switch names.count {
        case 0:  shown = ""
        case 1:  shown = names[0]
        case 2:  shown = L("%@ and %@", names[0], names[1])
        default: shown = L("%@ and %@ and others", names[0], names[1])
        }
        if model.measure == .blocked {
            return L("%@: %@ blocked, not placed on the map: they answer from many places at once.",
                     shown, model.format(model.geography.everywhere))
        }
        return L("%@: %@ answered from nearby data centres, so not placed on the map.",
                 shown, model.formatShown(model.geography.everywhere))
    }
}

private struct MapCountryRow: View {
    let name: String
    let flag: String?
    let place: ConnectionsPlace
    @ObservedObject var model: ConnectionsViewModel
    let isChosen: Bool
    let isCurrent: Bool
    let onFilter: () -> Void
    @StateObject private var hover = HistoryRowHover()

    var body: some View {
        HStack(spacing: 5) {
            Group {
                if let flag { Text(flag).font(.system(size: 11)) } else {
                    Image(systemName: "house").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 16)
            .accessibilityHidden(true)
            Text(name).lineLimit(1).truncationMode(.tail)
            if place.cameIn {
                Text("◆").font(.system(size: 8)).foregroundStyle(.secondary)
                    .help(L("Another device there started a connection to this Mac"))
            }
            Spacer(minLength: 4)
            if model.measure == .bytes {
                if model.direction != .up { figure(.down, place.bytesIn, MapArcs.down) }
                if model.direction != .down { figure(.up, place.bytesOut, MapArcs.up) }
            } else {
                Text(model.format(place.value(.both))).monospacedDigit().foregroundStyle(.secondary)
            }
            Image(systemName: isChosen ? "xmark" : "line.3.horizontal.decrease")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isChosen || hover.isHovering ? .primary : .tertiary)
                .frame(width: 12)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 4)
        .frame(maxHeight: .infinity)
        .listRow(isFiltered: isChosen, isCurrent: isCurrent, hover: hover,
                 help: isChosen ? L("Show everything again") : L("Filter to %@", name), onClick: onFilter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("%@, %@", name, MapCountries.spoken(place, model)))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onFilter)
    }

    private func figure(_ direction: DataDirection, _ bytes: Int64, _ color: Color) -> some View {
        Text(direction.format(bytes))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(color)
            .fixedSize()
            .frame(minWidth: 72, alignment: .trailing)
    }
}

/// What the arcs mean, in the arcs' own strokes (#979).
private struct MapLegend: View {
    let direction: DataDirection
    let showsCameIn: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { arcs; rest }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 12) { arcs }
                HStack(spacing: 12) { rest }
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var arcs: some View {
        if direction != .up { line(L("Down, to your Mac"), isUp: false) }
        if direction != .down { line(L("Up, from your Mac"), isUp: true) }
    }

    @ViewBuilder private var rest: some View {
        if showsCameIn { Text("◆ " + L("Started by another device")).fixedSize() }
        Text(L("Thicker is more")).fixedSize()
    }

    private func line(_ text: String, isUp: Bool) -> some View {
        HStack(spacing: 4) {
            Canvas { context, size in
                let arc = MapArcs.Arc(start: CGPoint(x: 0, y: size.height / 2),
                                      control: CGPoint(x: size.width / 2, y: size.height / 2),
                                      end: CGPoint(x: size.width, y: size.height / 2))
                ConnectionsMap.draw(arc, width: 2.5, isUp: isUp, in: context)
            }
            .frame(width: 26, height: 8)
            .accessibilityHidden(true)
            Text(text).fixedSize()
        }
    }
}
