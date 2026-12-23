import SwiftUI

// The parts the main window's sections share (#123, #125, #436), so they read
// the same way and can't drift apart: the row under the toolbar, a control
// with its name, and the period's heading.

/// Where the row under a section's toolbar sits, the same in Usage History,
/// Connections and Ads and Trackers, so it doesn't move as you go from one
/// to the next (#436).
enum ScopeMetrics {
    static let inset: CGFloat = 20
    static let top: CGFloat = 12
    static let height: CGFloat = 24
    /// Between the row and what's under it.
    static let below: CGFloat = 14
}

/// A control with its name beside it: on its own, a segmented control
/// doesn't say what it chooses.
struct LabelledControl<Control: View>: View {
    let label: String
    @ViewBuilder let control: Control

    init(_ label: String, @ViewBuilder control: () -> Control) {
        self.label = label
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            control
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
        }
    }
}

/// When, then how much: the period's name leads, its main figure follows, and
/// the rest is one quieter line rather than more headings of the same weight.
struct PeriodHeading<Figures: View>: View {
    let title: String
    /// The figure that matters most, such as "9.8 MB".
    let figure: String
    /// What it is, such as "used".
    let caption: String
    let details: [String]
    /// The figures as a switch, in place of `figure` and `caption` (#955).
    private let figures: Figures?
    /// At the end of the title's line (#955).
    private var trailing: AnyView? = nil

    init(title: String, details: [String], trailing: AnyView? = nil, @ViewBuilder figures: () -> Figures) {
        self.title = title
        figure = ""
        caption = ""
        self.details = details
        self.figures = figures()
        self.trailing = trailing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: figures == nil ? 3 : 6) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                if let trailing {
                    Spacer(minLength: 0)
                    trailing
                }
            }
            if let figures {
                HStack(spacing: 8) {
                    figures
                    // Shortened before the switch is: its figures matter more.
                    Text(details.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(details.joined(separator: " · "))
                }
                .font(.system(size: 13))
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(figure)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                    Text(caption).foregroundStyle(.secondary)
                    if !details.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Text(details.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .font(.system(size: 13))
            }
        }
    }
}

extension PeriodHeading where Figures == EmptyView {
    init(title: String, figure: String, caption: String, details: [String] = []) {
        self.title = title
        self.figure = figure
        self.caption = caption
        self.details = details
        figures = nil
    }
}
