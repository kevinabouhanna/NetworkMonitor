import AppKit
import SwiftUI

// Setting up on first launch (#940): what matters most, where the app shows,
// then the permissions the welcome window always offered. Kevin, 21 Dec
// 2026: "make it easy for new users to have the app set up seamlessly and
// onboarded with their preferences." Each choice is applied as it's made,
// so the menu bar changes behind the window, and all of it is in Settings ›
// Appearance afterwards.

/// The welcome window's steps.
public enum OnboardingStep: Int, CaseIterable {
    case priority, placement, permissions
}

/// Where the welcome window is, and what's been picked. Not `@State`; see
/// `SettingsPaneState`.
public final class OnboardingState: ObservableObject {
    @Published public var step: OnboardingStep
    /// The parts clicked, in the order they were clicked.
    @Published public private(set) var picked: [MenuBarPart]
    let placement: AppPlacementSetting
    /// Whether the last step has anything to offer.
    let offersPermissions: Bool

    public init(placement: AppPlacementSetting = .shared, offersPermissions: Bool = true) {
        self.placement = placement
        self.offersPermissions = offersPermissions
        // What's on now, in its order: Live speed alone, at first.
        picked = placement.priority.filter { placement.parts.contains($0) }
        step = .priority
    }

    /// The steps there are: the permissions only while one is still off.
    public var steps: [OnboardingStep] {
        offersPermissions ? OnboardingStep.allCases : [.priority, .placement]
    }

    public var isLast: Bool { step == steps.last }

    /// A click on a card: picked next, or taken out again.
    public func toggle(_ part: MenuBarPart) {
        if let index = picked.firstIndex(of: part) {
            picked.remove(at: index)
        } else {
            picked.append(part)
        }
        apply()
    }

    public func startOver() {
        picked = []
        apply()
    }

    /// The order and the menu bar's parts, as picked: the rest after, off.
    /// None picked is Live speed alone, as the app starts.
    func apply() {
        let order = picked.isEmpty ? [MenuBarPart.live] : picked
        placement.priority = MenuBarPart.normalized(order)
        for part in MenuBarPart.allCases {
            placement.setPart(part, shown: order.contains(part))
        }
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
        case .priority:    return L("What matters most to you?")
        case .placement:   return L("Where should it show?")
        case .permissions: return L("A few permissions")
        }
    }

    public var about: String {
        switch step {
        case .priority:    return L("Click them in order. They show in your menu bar in that order; the Dock shows the first.")
        case .placement:   return L("You can change both in Settings › Appearance whenever you like.")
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
        case .connections: return L("How many servers your apps talk to.")
        case .ads:         return L("What ad blocking stops; in the Dock, whether it's on.")
        }
    }

    static func about(_ placement: AppPlacement, first: MenuBarPart) -> String {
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
        case .connections: return AppPalette.connections
        case .ads:         return AppPalette.blocked
        }
    }

    static func symbol(_ part: MenuBarPart) -> String {
        part.symbol ?? "speedometer"
    }
}

/// Step one: a card a part, clicked in order, each with its number.
struct PriorityCards: View {
    @ObservedObject var state: OnboardingState

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 10) {
                ForEach(MenuBarPart.allCases) { part in card(part) }
            }
            Button(L("Start Over")) { state.startOver() }
                .disabled(state.picked.isEmpty)
        }
    }

    private func card(_ part: MenuBarPart) -> some View {
        let rank = state.picked.firstIndex(of: part).map { $0 + 1 }
        return Button { state.toggle(part) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: OnboardingCopy.symbol(part))
                        .font(.system(size: 18))
                        .foregroundStyle(OnboardingCopy.tint(part))
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Text(verbatim: rank.map(String.init) ?? "")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(rank == nil ? Color.clear
                                                  : rank == 1 ? Color.accentColor : Color.gray))
                        .overlay(Circle().strokeBorder(rank == nil ? Color.secondary.opacity(0.5) : .clear))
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
                .strokeBorder(rank == nil ? Color.primary.opacity(0.12) : Color.accentColor, lineWidth: rank == nil ? 1 : 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(part.title)
        .accessibilityValue(rank.map { L("Number %@", String($0)) } ?? L("Not picked"))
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
        let first = placement.firstPart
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
