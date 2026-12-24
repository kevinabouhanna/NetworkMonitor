import SwiftUI

/// A section whose feature is switched off (#1045), in place of its page:
/// what being off means, and the way to have it back. Its settings are
/// behind the gear, as ever.
struct FeatureOffPage: View {
    let feature: Feature
    let onTurnOn: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: feature.section.symbol)
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(L("%@ is off", feature.title))
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(feature.summary)
                .foregroundStyle(.secondary)
            Text(feature.whileOff)
                .foregroundStyle(.secondary)
            Button(L("Turn On"), action: onTurnOn)
                .buttonStyle(.borderedProminent)
                .padding(.top, 6)
                .accessibilityHint(L("Turns %@ on", feature.title))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The same over a feature's settings, which can be set while it's off.
struct FeatureOffNotice: View {
    @ObservedObject var features: FeatureSwitches
    let feature: Feature
    let onTurnOn: () -> Void

    var body: some View {
        if !features.isOn(feature) {
            Form {
                Section {
                    LabeledContent {
                        Button(L("Turn On"), action: onTurnOn)
                            .accessibilityHint(L("Turns %@ on", feature.title))
                    } label: {
                        Text(L("%@ is off", feature.title))
                        Text(feature.whileOff)
                    }
                }
            }
            .settingsForm()
        }
    }
}

/// Settings › General's Features (#1045): each with its switch, and its own
/// settings a click away, on the row or its arrow. Live has none to switch.
struct FeaturesSection: View {
    @ObservedObject var features: FeatureSwitches
    let setFeature: (Feature, Bool) -> Void
    let onOpenSection: (MainSection) -> Void

    var body: some View {
        Section {
            ForEach(MainSection.features) { section in
                Button { onOpenSection(section) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(section.title)
                            SettingsRowDetail(Feature.summary(of: section))
                        }
                        Spacer(minLength: Self.switchRoom)
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .wholeRow()
                .accessibilityLabel(L("%@ Settings", section.title))
                .help(L("Open the settings for %@", section.title))
                .overlay(alignment: .trailing) { control(section).padding(.trailing, Self.arrowRoom) }
            }
        } header: {
            Text(L("Features"))
        } footer: {
            SettingsFootnote(L("The arrow opens a feature's own settings, where you can also delete what it saved."))
        }
    }

    @ViewBuilder private func control(_ section: MainSection) -> some View {
        if let feature = section.feature {
            Toggle(section.title, isOn: Binding(get: { features.isOn(feature) }, set: { setFeature(feature, $0) }))
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityHint(feature.summary)
        } else {
            Text(L("Always on")).foregroundStyle(.secondary)
        }
    }

    /// The switch, over the row's button rather than in it, so each takes
    /// its own clicks.
    private static let switchRoom: CGFloat = 90
    private static let arrowRoom: CGFloat = 38
}

/// Setup's first step (#1045): what the app does, each picked or not.
struct FeatureCards: View {
    @ObservedObject var state: OnboardingState
    @ObservedObject var features: FeatureSwitches
    let colors: MenuBarColors?

    var body: some View {
        VStack(spacing: 8) {
            ForEach(MainSection.features) { section in
                if let feature = section.feature {
                    let on = features.isOn(feature)
                    Button { state.toggle(feature) } label: { card(section, on: on) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(section.title)
                        .accessibilityValue(on ? L("Picked") : L("Not picked"))
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityHint(feature.summary)
                } else {
                    card(section, on: true)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(section.title)
                        .accessibilityValue(L("Always on"))
                }
            }
        }
    }

    private func card(_ section: MainSection, on: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: section.symbol)
                .font(.system(size: 18))
                .foregroundStyle(section == .live ? colors.map(LiveTints.down) ?? section.color : section.color)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(section.title).font(.system(size: 13, weight: .semibold))
                Text(Feature.summary(of: section))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if section.feature == nil {
                Text(L("Always on")).font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                // A check while picked, an empty ring while not: the shape
                // says it, as a checkbox does.
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(on && section.feature != nil ? Color.accentColor : Color.primary.opacity(0.12),
                          lineWidth: on && section.feature != nil ? 2 : 1))
        .contentShape(Rectangle())
    }
}

/// Setup's last screen (#1045): each feature picked, ready or still waiting
/// for macOS, with the button that settles it.
struct SetupSummary: View {
    @ObservedObject var features: FeatureSwitches
    @ObservedObject var filter: FilterController
    let colors: MenuBarColors?

    var body: some View {
        let shown = MainSection.features.filter { features.isOn($0.feature) }
        VStack(alignment: .leading, spacing: 10) {
            ForEach(shown) { section in
                if section != shown.first { Divider() }
                if section == .ads, filter.state != .on {
                    WebsiteNamesRow(filter: filter, symbol: section.symbol, title: section.title,
                                    summary: SetupCopy.notBlockingYet, tint: section.color)
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: section.symbol)
                            .font(.system(size: 17))
                            .foregroundStyle(section == .live ? colors.map(LiveTints.down) ?? section.color : section.color)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                        Text(section.title).fontWeight(.semibold)
                        Spacer(minLength: 0)
                        Label(section == .ads ? L("Blocking ads") : L("Ready"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
