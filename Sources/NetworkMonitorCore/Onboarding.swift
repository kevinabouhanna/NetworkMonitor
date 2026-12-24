import AppKit
import SwiftUI

// Setting up on first launch (#940, #956, #1045): what to use, where it
// shows, then the permissions those picks can use, and what's ready. Kevin,
// 24 Dec 2026: "I don't want to overcomplicate the onboarding, I want it to
// be seamless." Each choice is applied as it's made, and all of it is in
// Settings afterwards.

/// The welcome window's steps, and the screen that ends them.
public enum OnboardingStep: Int, CaseIterable {
    case features, placement, permissions, finish
}

/// Where the welcome window is, and what's been picked. Not `@State`; see
/// `SettingsPaneState`.
public final class OnboardingState: ObservableObject {
    @Published public var step: OnboardingStep {
        didSet { if step == .permissions { askedPermissions = true } }
    }
    /// Whether the permissions were ever on screen: a setup closed before
    /// them never asked about starting at login (#1038).
    public private(set) var askedPermissions = false
    let placement: AppPlacementSetting
    let features: FeatureSwitches
    /// A feature picked, or not any more: the model's, which starts and
    /// stops what it does.
    private let setFeature: (Feature, Bool) -> Void
    /// Whether the third step has anything to offer.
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

    public init(placement: AppPlacementSetting = .shared, features: FeatureSwitches = .shared,
                offersPermissions: Bool = true, filterCanRun: Bool = true,
                setFeature: ((Feature, Bool) -> Void)? = nil) {
        self.placement = placement
        self.features = features
        self.filterCanRun = filterCanRun
        self.offersPermissions = offersPermissions
        self.setFeature = setFeature ?? { features.set($0, $1) }
        step = .features
    }

    /// No taller than the screen, less the menu bar and the Dock.
    func fit(_ screen: NSScreen?) { fit(height: screen?.visibleFrame.height) }

    public func fit(height: CGFloat?) {
        let height = height.map { $0 - titleBar }
        if height != maxHeight { maxHeight = height }
    }

    /// The steps there are: the permissions only while one is still off.
    public var steps: [OnboardingStep] {
        OnboardingStep.allCases.filter { $0 != .permissions || offersPermissions }
    }

    public var isLast: Bool { step == steps.last }

    /// A click on a card: picked, or not any more. Ad blocking brings its
    /// shield to the menu bar: whether it's on is what you'd look for there.
    public func toggle(_ feature: Feature) {
        let on = !features.isOn(feature)
        setFeature(feature, on)
        if feature == .ads { placement.setPart(.ads, shown: on) }
    }

    /// Menu bar, Dock or Both: with the Dock, its icon shows something.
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
    public func skip() { step = offersPermissions ? .permissions : .finish }

    /// Which step, in words: "Step 1 of 3". The end isn't one.
    public var position: String? {
        guard step != .finish else { return nil }
        return L("Step %@ of %@", String((steps.firstIndex(of: step) ?? 0) + 1), String(steps.count - 1))
    }

    /// `waiting`: ad blocking was picked and macOS hasn't allowed it yet.
    public func title(waiting: Bool = false) -> String {
        switch step {
        case .features:    return L("What would you like to use?")
        case .placement:   return L("Where should it show?")
        case .permissions: return L("A few permissions")
        case .finish:      return waiting ? L("Almost there") : L("You're all set")
        }
    }

    public var about: String? {
        switch step {
        case .features:    return L("Pick any. You can turn each on or off later in Settings.")
        case .placement:   return L("Click it there any time to see more.")
        case .permissions: return SetupCopy.welcome
        case .finish:      return nil
        }
    }
}

/// Where it shows, and how each part is drawn.
enum OnboardingCopy {
    static func about(_ placement: AppPlacement, first: DockShows) -> String {
        switch placement {
        case .menuBar: return L("At the top of your screen.")
        case .dock:    return first == .live ? L("As an icon that shows your speed.")
                                             : L("As an icon that shows %@.", first.title)
        case .both:    return L("In the two places.")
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
        let first = placement.dockShown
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
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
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
        return placement.placement.showsDock ? L("%@; Dock icon: %@", bar, placement.dockShown.title) : bar
    }
}

/// Under them, what goes in the menu bar (#1045): the parts of the features
/// that are on, when there's more than one to choose from.
struct MenuBarPartChecks: View {
    @ObservedObject var placement: AppPlacementSetting

    var body: some View {
        let parts = placement.partChoices
        if placement.placement.showsMenuBar, parts.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("In the menu bar")).fontWeight(.semibold)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 18) {
                    ForEach(parts) { part in
                        Toggle(part.title, isOn: Binding(get: { placement.parts.contains(part) },
                                                         set: { placement.setPart(part, shown: $0) }))
                            .toggleStyle(.checkbox)
                            .accessibilityLabel(L("%@ in the menu bar", part.title))
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.top, 16)
        }
    }
}
