import AppKit
import SwiftUI
import WidgetKit

/// The Data Today widget (#108), in the size macOS asks for: today's figure
/// and its hours (small); with the apps that used the most (medium); with the
/// busiest hour named, the last seven days and what ad blocking stopped
/// (large). As the design on #108, example A.
public struct DataTodayView: View {
    let content: DataTodayContent
    let size: DataTodayContent.Size

    public init(_ content: DataTodayContent, size: DataTodayContent.Size) {
        self.content = content
        self.size = size
    }

    public var body: some View {
        Group {
            if let empty = content.empty {
                Nothing(title: content.title, message: empty, size: size)
            } else {
                switch size {
                case .small: Small(content: content)
                case .medium: Medium(content: content)
                case .large: Large(content: content)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(WidgetLink.today(app: nil).url)
        .monospacedDigit()
    }
}

// MARK: - Sizes

private struct Small: View {
    let content: DataTodayContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(content: content, size: .small)
            Spacer(minLength: 6)
            HourBars(bars: content.bars, height: 30, gap: 2, dim: content.state == .stale)
            Group {
                if let stale = content.staleLine {
                    StaleLine(text: stale)
                } else if let foot = content.foot {
                    Text(foot).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.top, 6)
            .accessibilityHidden(true)
        }
    }
}

private struct Medium: View {
    let content: DataTodayContent

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Heading(content: content, size: .medium)
                if let stale = content.staleLine {
                    StaleLine(text: stale).padding(.top, 6).accessibilityHidden(true)
                } else if let line = content.comparison ?? content.foot {
                    Text(line).font(.system(size: 11)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6).accessibilityHidden(true)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 140, alignment: .leading)
            Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(content.appsTitle).font(.system(size: 12, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(content.apps) { AppRow(row: $0) }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct Large: View {
    let content: DataTodayContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Heading(content: content, size: .large)
            if let comparison = content.comparison {
                Text(comparison).font(.system(size: 11)).lineLimit(1).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                if let line = content.busiestLine, let position = content.busiestPosition {
                    OverBar(position: position) {
                        Text(line).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    }
                    .frame(height: 15)
                }
                HourBars(bars: content.bars, height: 36, gap: 3, dim: content.state == .stale)
                Axis(labels: content.axis)
            }
            .padding(.top, 8)
            .accessibilityHidden(true)

            if !content.week.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text(content.weekTitle).font(.system(size: 12, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if let total = content.weekTotal {
                        Text(total).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 10)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(content.week) { DayRow(row: $0) }
                }
                .padding(.top, 5)
            }
            Spacer(minLength: 0)
            if let stale = content.staleLine {
                StaleLine(text: stale).padding(.top, 8).accessibilityHidden(true)
            } else if !content.ads.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1).accessibilityHidden(true)
                    Link(destination: WidgetLink.ads.url) {
                        HStack(spacing: 6) {
                            Image(systemName: content.adsOn ? "checkmark.shield" : "shield")
                                .font(.system(size: 12))
                                .foregroundStyle(content.adsOn ? Color.red : Color.secondary)
                                .accessibilityHidden(true)
                            Text(content.ads).font(.system(size: 11))
                                .foregroundStyle(content.adsOn ? Color.primary : Color.secondary)
                                .lineLimit(1)
                        }
                    }
                    .accessibilityLabel(content.ads)
                }
                .padding(.top, 8)
            }
        }
    }
}

/// Before NetworkMonitor has written anything.
private struct Nothing: View {
    let title: String
    let message: String
    let size: DataTodayContent.Size

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: size == .large ? 13 : 12, weight: .semibold))
            Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HourBars(bars: [], height: 30, gap: 2, dim: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(message)")  // untranslated: both parts are translated already
    }
}

// MARK: - Parts

/// The title, when the figures were taken, the figure and its split: one
/// element for VoiceOver, read as a sentence.
private struct Heading: View {
    let content: DataTodayContent
    let size: DataTodayContent.Size

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(content.title).font(.system(size: size == .large ? 13 : 12, weight: .semibold)).lineLimit(1)
            if let updated = content.updated {
                Text(updated).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            if let figure = content.figure {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(figure.number).font(.system(size: size == .large ? 32 : 30, weight: .semibold))
                    Text(figure.unit).font(.system(size: size == .large ? 19 : 18, weight: .semibold))
                }
                .foregroundStyle(content.state == .stale ? Color.secondary : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 3)
            } else {
                Text("—").font(.system(size: 30, weight: .semibold)).foregroundStyle(.secondary)  // untranslated: a dash
                    .padding(.top, 3)
            }
            if let split = content.split {
                Text(split).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spoken(size))
    }
}

/// "No new figures since 11:02", with a pause sign.
private struct StaleLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "pause.circle").font(.system(size: 11))
            Text(text).font(.system(size: 11)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Today's hours, bottom-aligned; an hour to come, or not counted, is a dot.
struct HourBars: View {
    let bars: [DataTodayContent.Bar]
    let height: CGFloat
    let gap: CGFloat
    let dim: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: gap) {
            ForEach(bars) { bar in
                if let share = bar.height {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(dim ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                        .frame(height: max(2, (height * min(share, 1)).rounded()))
                } else {
                    RoundedRectangle(cornerRadius: 1).fill(.quaternary).frame(height: 2)
                }
            }
        }
        .frame(height: height, alignment: .bottom)
        .widgetAccentable()
        .accessibilityHidden(true)
    }
}

/// Hour labels under the chart, each centred on its hour's start, the first
/// and last kept inside.
private struct Axis: View {
    let labels: [(label: String, position: Double)]

    var body: some View {
        GeometryReader { geometry in
            ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                Text(label.label).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
                    .position(x: geometry.size.width * label.position + (label.position == 0 ? 8 : 0),
                              y: geometry.size.height / 2)
            }
        }
        .frame(height: 14)
    }
}

/// A label over the chart at `position`, kept inside near the ends.
private struct OverBar<Label: View>: View {
    let position: Double
    @ViewBuilder let label: Label

    var body: some View {
        GeometryReader { geometry in
            HStack {
                if position > 0.78 { Spacer(minLength: 0) }
                label.fixedSize()
                if position < 0.22 { Spacer(minLength: 0) }
            }
            .frame(width: geometry.size.width,
                   alignment: position < 0.22 ? .leading : position > 0.78 ? .trailing : .center)
            .offset(x: position < 0.22 || position > 0.78 ? 0 : geometry.size.width * (position - 0.5))
        }
    }
}

/// An app among today's biggest, with its icon; a click opens it in Usage
/// History.
private struct AppRow: View {
    let row: DataTodayContent.Row

    var body: some View {
        Link(destination: row.link) {
            HStack(spacing: 7) {
                AppIcon(name: row.name, file: row.icon)
                Text(row.name).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text(row.amount).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    .frame(minWidth: 44, alignment: .trailing)
            }
            .frame(height: 20)
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(row.spoken)
    }
}

private struct AppIcon: View {
    let name: String
    let file: URL?

    var body: some View {
        Group {
            if let file, let image = NSImage(contentsOf: file) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                    .overlay(Text(name.prefix(1)).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary))
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

/// One of the last seven days, its bar against the week's biggest; a click
/// opens that day in Usage History.
private struct DayRow: View {
    let row: DataTodayContent.Row

    var body: some View {
        Link(destination: row.link) {
            HStack(spacing: 10) {
                Text(row.name).font(.system(size: 11, weight: row.isToday ? .semibold : .regular))
                    .foregroundStyle(row.isToday ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .frame(width: 40, alignment: .leading)
                ShareBar(share: row.share)
                Text(row.amount).font(.system(size: 11, weight: row.isToday ? .semibold : .regular))
                    .foregroundStyle(row.isToday ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .frame(width: 58, alignment: .trailing)
            }
            .frame(height: 13)
        }
        .accessibilityLabel(row.spoken)
    }
}

private struct ShareBar: View {
    let share: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(.tint).frame(width: max(2, geometry.size.width * min(max(share, 0), 1)))
            }
        }
        .frame(height: 8)
        .widgetAccentable()
        .accessibilityHidden(true)
    }
}
