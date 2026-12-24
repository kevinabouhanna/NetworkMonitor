import AppKit
import SwiftUI

// Setting up on first launch (#940, #956): what to see, where the app shows,
// then the permissions the welcome window always offered. Kevin, 21 Dec
// 2026: "make it easy for new users to have the app set up seamlessly and
// onboarded with their preferences." Each choice is applied as it's made,
// so the menu bar changes behind the window, and all of it is in Settings ›
// Appearance afterwards.

/// The welcome window's steps.
public enum OnboardingStep: Int, CaseIterable {
    case parts, placement, look, permissions
}

/// Where the welcome window is, and what's been picked. Not `@State`; see
/// `SettingsPaneState`.
public final class OnboardingState: ObservableObject {
    @Published public var step: OnboardingStep {
        didSet { if step == .permissions { askedPermissions = true } }
    }
    /// Whether the last step was ever on screen: a setup closed before it
    /// never asked about starting at login (#1038).
    public private(set) var askedPermissions = false
    /// The parts picked, in the cards' order.
    @Published public private(set) var picked: [MenuBarPart]
    let placement: AppPlacementSetting
    /// Whether the last step has anything to offer.
    let offersPermissions: Bool
    /// Settings' tour once setup is done (#974): on unless it's turned off.
    @Published public var showsTour = true
    /// Whether this copy is in /Applications, the only place the content
    /// filter runs from (#1038).
    let filterCanRun: Bool
    /// The tallest the window can be on its screen (#1038).
    @Published public private(set) var maxHeight: CGFloat?
    /// The window's title bar, which it adds to what's in it.
    var titleBar: CGFloat = 0

    public init(placement: AppPlacementSetting = .shared, offersPermissions: Bool = true,
                filterCanRun: Bool = true) {
        self.placement = placement
        self.filterCanRun = filterCanRun
        self.offersPermissions = offersPermissions
        // What's on now: Live speed alone, at first.
        picked = MenuBarPart.allCases.filter { placement.parts.contains($0) }
        step = .parts
    }

    /// No taller than the screen, less the menu bar and the Dock.
    func fit(_ screen: NSScreen?) { fit(height: screen?.visibleFrame.height) }

    public func fit(height: CGFloat?) {
        let height = height.map { $0 - titleBar }
        if height != maxHeight { maxHeight = height }
    }

    /// The steps there are: the permissions only while one is still off.
    public var steps: [OnboardingStep] {
        offersPermissions ? OnboardingStep.allCases : [.parts, .placement, .look]
    }

    public var isLast: Bool { step == steps.last }

    /// A click on a card: picked, or not any more.
    public func toggle(_ part: MenuBarPart) {
        if let index = picked.firstIndex(of: part) {
            picked.remove(at: index)
        } else {
            picked = MenuBarPart.allCases.filter { picked.contains($0) || $0 == part }
        }
        apply()
    }

    /// The menu bar's parts, as picked, and the Dock icon the first of them.
    /// None picked is Live speed alone, as the app starts.
    func apply() {
        let shown = picked.isEmpty ? [MenuBarPart.live] : picked
        for part in MenuBarPart.allCases {
            placement.setPart(part, shown: shown.contains(part))
        }
        placement.dockShows = shown.first.flatMap { DockShows(rawValue: $0.rawValue) } ?? .live
    }

    /// Menu bar, Dock or Both: with the Dock, its icon shows the first pick.
    public func choose(_ where: AppPlacement) {
        placement.placement = `where`
        if `where`.showsDock { placement.dockIcon = .speeds }
    }

    public func next() {
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return }
        step = steps[index + 1]
    }

    public func back() {
        guard let index = steps.firstIndex(of: step), index > 0 else { return }
        step = steps[index - 1]
    }

    /// Skip setup: the choices as they are, straight to what's left.
    public func skip() { step = steps.last ?? .permissions }

    /// Which step, in words: "Step 1 of 3".
    public var position: String {
        L("Step %@ of %@", String((steps.firstIndex(of: step) ?? 0) + 1), String(steps.count))
    }

    public var title: String {
        switch step {
        case .parts:       return L("What would you like to see?")
        case .placement:   return L("Where should it show?")
        case .look:        return L("Make it yours")
        case .permissions: return L("A few permissions")
        }
    }

    public var about: String {
        switch step {
        case .parts:       return L("Pick any. Each gets its own place in your menu bar.")
        case .placement:   return L("You can change both in Settings › Appearance whenever you like.")
        case .look:        return L("How it looks. The preview above changes as you choose.")
        case .permissions: return SetupCopy.welcome
        }
    }
}

/// What each part is, on its card.
enum OnboardingCopy {
    static func about(_ part: MenuBarPart) -> String {
        switch part {
        case .live:        return L("Your speeds, every second.")
        case .data:        return L("How much you've used today, this month, or on a hotspot.")
        case .ads:         return L("Whether ad blocking is on, and a click to turn it off.")
        }
    }

    static func about(_ placement: AppPlacement, first: DockShows) -> String {
        switch placement {
        case .menuBar: return L("Your picks in the menu bar. A Dock icon only while a window is open.")
        case .dock:    return L("Nothing in the menu bar: the Dock icon shows %@.", first.title)
        case .both:    return L("Your picks in the menu bar, and %@ on the Dock icon.", first.title)
        }
    }

    static func tint(_ part: MenuBarPart) -> Color {
        switch part {
        case .live:        return Color(nsColor: MenuBarTitle.downTint)
        case .data:        return AppPalette.data
        case .ads:         return Color(nsColor: DockFigure.onColor(dark: true))
        }
    }

    static func symbol(_ part: MenuBarPart) -> String {
        part.symbol ?? "speedometer"
    }

    static func symbol(_ shows: DockShows) -> String {
        shows.part.map(symbol) ?? "wifi"
    }

    static func tint(_ shows: DockShows) -> Color {
        shows.part.map(tint) ?? .primary
    }
}

/// Step one: a card a part, each picked or not, with a check to say so.
struct PartCards: View {
    @ObservedObject var state: OnboardingState

    var body: some View {
        HStack(spacing: 10) {
            ForEach(MenuBarPart.allCases) { part in card(part) }
        }
    }

    private func card(_ part: MenuBarPart) -> some View {
        let on = state.picked.contains(part)
        return Button { state.toggle(part) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: OnboardingCopy.symbol(part))
                        .font(.system(size: 18))
                        .foregroundStyle(OnboardingCopy.tint(part))
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    // A check while picked, an empty ring while not: the
                    // shape says it, as a checkbox does.
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(on ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                }
                Text(part.title).font(.system(size: 13, weight: .semibold))
                Text(OnboardingCopy.about(part))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(part.title)
        .accessibilityValue(on ? L("Picked") : L("Not picked"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(OnboardingCopy.about(part))
    }
}

/// Step two: Menu bar, Dock or Both, each saying what it would show.
struct PlacementCards: View {
    @ObservedObject var state: OnboardingState
    @ObservedObject var placement: AppPlacementSetting

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppPlacement.allCases, id: \.self) { choice in card(choice) }
        }
    }

    private func card(_ choice: AppPlacement) -> some View {
        let on = placement.placement == choice
        let first = placement.dockShows
        return Button { state.choose(choice) } label: {
            VStack(alignment: .leading, spacing: 8) {
                // A small picture: a bar along the top, a tile for the Dock.
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06))
                    if choice.showsMenuBar {
                        HStack(spacing: 3) {
                            Spacer(minLength: 0)
                            ForEach(placement.itemsShown.reversed()) { part in
                                Image(systemName: OnboardingCopy.symbol(part))
                                    .font(.system(size: 9))
                                    .foregroundStyle(OnboardingCopy.tint(part))
                            }
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 14)
                        .background(Color.primary.opacity(0.1))
                    }
                    if choice.showsDock {
                        VStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(Color.primary.opacity(0.12))
                                .frame(width: 24, height: 24)
                                .overlay(Image(systemName: OnboardingCopy.symbol(first))
                                    .font(.system(size: 11))
                                    .foregroundStyle(OnboardingCopy.tint(first)))
                                .padding(.bottom, 5)
                        }
                    }
                }
                .frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
                Text(choice.label).font(.system(size: 13, weight: .semibold))
                Text(OnboardingCopy.about(choice, first: first))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.label)
        .accessibilityValue(on ? L("Chosen") : "")
        .accessibilityHint(OnboardingCopy.about(choice, first: first))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Setup's picture (#974): the menu bar and the Dock as they are now, so
/// each pick shows as it's made. The parts are the menu bar's own drawings.
struct OnboardingPreview: View {
    let model: MonitorViewModel
    @ObservedObject var placement: AppPlacementSetting

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    if placement.placement.showsMenuBar {
                        ForEach(placement.itemsShown.reversed()) { part in
                            MenuBarPartPicture(part: part, model: model, placement: placement,
                                               colors: model.menuBarColors, date: context.date)
                        }
                    } else {
                        Text(L("Nothing in the menu bar"))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Text(Date.now, format: .dateTime.weekday(.abbreviated).hour().minute())
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.leading, 6)
                }
                .padding(.horizontal, 10)
                .frame(height: AppearanceMetrics.barHeight)
                .background(Color.black.opacity(0.55))
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.45)).frame(width: 34, height: 34)
                    Image(nsImage: AppearanceScene.dockImage(model: model, placement: placement))
                        .resizable()
                        .frame(width: 44, height: 44)
                        .opacity(placement.placement.showsDock ? 1 : 0.4)
                    RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.37, green: 0.5, blue: 0.47))
                        .frame(width: 34, height: 34)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.16)))
                .padding(.bottom, 8)
            }
        }
        .frame(height: 118)
        .frame(maxWidth: .infinity)
        .background(AppearanceScene.fallback)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .environment(\.colorScheme, .dark)
        // Read as a sentence: what's in the menu bar, and the Dock.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Preview of your menu bar and Dock"))
        .accessibilityValue(spoken)
    }

    private var spoken: String {
        let bar = placement.placement.showsMenuBar
            ? ListFormatter.localizedString(byJoining: placement.itemsShown.map(\.title))
            : L("Nothing in the menu bar")
        return placement.placement.showsDock ? L("%@; Dock icon: %@", bar, placement.dockShows.title) : bar
    }
}

/// Step three, Make it yours (#974): the speeds' colours, what Live speed
/// shows, what the Dock icon shows and which views the popover has, each
/// only where it shows. The rest is in Settings › Appearance.
struct LookStep: View {
    let model: MonitorViewModel
    @ObservedObject var placement: AppPlacementSetting
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var colors: MenuBarColors

    init(model: MonitorViewModel, placement: AppPlacementSetting = .shared) {
        self.model = model
        self.placement = placement
        self.layout = model.popoverLayout
        self.colors = model.menuBarColors
    }

    var body: some View {
        Form {
            if placement.drawsSpeedsInMenuBar || placement.drawsSpeedsOnDock {
                Section {
                    SpeedColorPresets(colors: colors, offersMenuBar: placement.drawsSpeedsInMenuBar)
                } header: {
                    Text(L("Speed colors"))
                }
            }
            if placement.placement.showsMenuBar && placement.parts.contains(.live) || placement.placement.showsDock {
                Section {
                    if placement.placement.showsMenuBar, placement.parts.contains(.live) {
                        LabeledContent(MenuBarPart.live.title) {
                            SettingsSwitch(L("%@: %@", MenuBarPart.live.title, L("Show")),
                                           selection: $placement.menuBarShows, options: MenuBarShows.allCases) { $0.label }
                        }
                    }
                    if placement.placement.showsDock {
                        LabeledContent(L("Dock icon shows")) {
                            SettingsSwitch(L("Dock icon shows"), selection: $placement.dockChoice,
                                           options: DockChoice.allCases) { $0.label }
                        }
                    }
                } header: {
                    Text(L("Show"))
                }
            }
            if placement.placement.showsMenuBar {
                Section {
                    HStack(spacing: 14) {
                        ForEach(layout.rows) { section in
                            Toggle(section.title, isOn: Binding(get: { layout.isShown(section) },
                                                                set: { layout.setShown(section, $0) }))
                                .toggleStyle(.checkbox)
                                .disabled(layout.isShown(section) && !layout.canHide(section))
                                .accessibilityLabel(L("Show %@ in the popover", section.title))
                        }
                        Spacer(minLength: 0)
                    }
                    // A checkbox and its name together, not spread as a
                    // form's row.
                    .labeledContentStyle(.automatic)
                } header: {
                    Text(L("In the popover"))
                }
            }
        }
        .settingsForm()
    }
}
