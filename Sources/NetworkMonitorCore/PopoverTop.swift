import AppKit
import SwiftUI
import UniformTypeIdentifiers

// What's on top of the popover, and its buttons dragged into order (#994).
//
// Kevin, 23 Dec 2026: "if I drag Data on top, I have an expanded view of
// Data with more information. Same for Connections and Ad Blocking", and on
// the design: "if I hover over the item in the preview, the cursor becomes a
// grab … do it in an accessible way." The popover's top shows one view big;
// in Settings › Appearance's preview its buttons are dragged into order or
// onto the top. Show on Top, Move Left and Move Right do the same from the
// keyboard and VoiceOver.

extension PopoverMetrics {
    /// The top, whichever view is there, so the popover keeps its height
    /// when another is put on top. Two lines, as tall as the window and
    /// Settings buttons beside it (#1004): at 84 points the popover grew by
    /// 44 over Live's old line, and Kevin found it "too much height".
    public static let topHeight: CGFloat = 56
}

/// Whether the popover is the one in Settings' preview, where its buttons
/// can be dragged (#994). The popover from the menu bar keeps them still.
private struct PopoverArrangesKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    public var popoverArranges: Bool {
        get { self[PopoverArrangesKey.self] }
        set { self[PopoverArrangesKey.self] = newValue }
    }
}

/// The view being dragged, and the one it's over.
final class PopoverDragState: ObservableObject {
    @Published var dragged: PopoverSection?
    @Published var over: PopoverSection?
    /// The view the open hand was pushed for, so it's popped once, even when
    /// that view goes before the pointer leaves it (a drop rebuilds them).
    var hovered: PopoverSection?

    func hover(_ section: PopoverSection, _ inside: Bool) {
        if inside {
            // A drag that ended anywhere but on a view leaves nothing behind:
            // the pointer back over a view with no button down.
            if NSEvent.pressedMouseButtons == 0, dragged != nil || over != nil {
                dragged = nil
                over = nil
            }
            if hovered == nil { NSCursor.openHand.push() }
            hovered = section
        } else if hovered == section {
            leave()
        }
    }

    func leave() {
        guard hovered != nil else { return }
        NSCursor.pop()
        hovered = nil
    }
}

/// A drop on a button, or on the top.
private struct PopoverDrop: DropDelegate {
    let target: PopoverSection
    let layout: PopoverLayout
    let drag: PopoverDragState

    /// Only one of the popover's own views, dragged from here.
    func validateDrop(info: DropInfo) -> Bool {
        drag.dragged != nil && drag.dragged != target && info.hasItemsConforming(to: [UTType.plainText])
    }

    func dropEntered(info: DropInfo) {
        guard validateDrop(info: info) else { return }
        withAnimation(Motion.choice) { drag.over = target }
    }

    func dropExited(info: DropInfo) {
        if drag.over == target { withAnimation(Motion.choice) { drag.over = nil } }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    /// Moves only when what's dropped is the view dragged from here: text
    /// from another app, dropped after a drag that ended elsewhere, isn't.
    func performDrop(info: DropInfo) -> Bool {
        guard let dragged = drag.dragged, dragged != target,
              let item = info.itemProviders(for: [UTType.plainText]).first else { return false }
        let (layout, drag, target) = (layout, drag, target)
        _ = item.loadObject(ofClass: NSString.self) { object, _ in
            let name = object as? String
            DispatchQueue.main.async {
                if name == dragged.rawValue {
                    withAnimation(Motion.content) { layout.drop(dragged, on: target) }
                }
                drag.dragged = nil
                drag.over = nil
            }
        }
        return true
    }
}

extension View {
    /// In Settings' preview, a button or the top that can be dragged: an open
    /// hand over it, a dashed ring while something is dragged over it, and
    /// the same moves as actions for VoiceOver.
    @ViewBuilder
    func popoverArrangeable(_ section: PopoverSection, layout: PopoverLayout?,
                            drag: PopoverDragState) -> some View {
        if let layout {
            modifier(PopoverArrangeable(section: section, layout: layout, drag: drag))
        } else {
            self
        }
    }
}

private struct PopoverArrangeable: ViewModifier {
    let section: PopoverSection
    @ObservedObject var layout: PopoverLayout
    @ObservedObject var drag: PopoverDragState

    func body(content: Content) -> some View {
        let isTop = layout.top == section
        content
            .overlay {
                if drag.over == section {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(0.10)))
                        .allowsHitTesting(false)
                }
            }
            .opacity(drag.dragged == section ? 0.45 : 1)
            .onHover { inside in drag.hover(section, inside) }
            .onDisappear { if drag.hovered == section { drag.leave() } }
            .onDrag {
                drag.dragged = section
                return NSItemProvider(object: section.rawValue as NSString)
            }
            .onDrop(of: [UTType.plainText], delegate: PopoverDrop(target: section, layout: layout, drag: drag))
            .accessibilityAction(named: Text(L("Show on Top"))) {
                withAnimation(Motion.content) { layout.setTop(section) }
            }
            .accessibilityAction(named: Text(L("Move Left"))) {
                guard !isTop else { return }
                withAnimation(Motion.content) { layout.move(section, by: -1) }
            }
            .accessibilityAction(named: Text(L("Move Right"))) {
                guard !isTop else { return }
                withAnimation(Motion.content) { layout.move(section, by: 1) }
            }
            .help(isTop ? L("Drag onto a button to swap them")
                        : L("Drag onto the top to show it there, or sideways to change the order"))
    }
}

/// The top of the popover: one view, big, at one height (#994). A click
/// shows its view below, as a button does, and it's raised while that's
/// shown.
struct PopoverTopCard<Content: View>: View {
    let section: PopoverSection
    let isSelected: Bool
    let tint: Color
    /// Ad blocking's top holds its own switch: the card can't be a button.
    var isButton = true
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            if isButton {
                Button(action: action) { card }
                    .buttonStyle(.plain)
            } else {
                card
            }
        }
    }

    private var card: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(height: PopoverMetrics.topHeight)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tint.opacity(isSelected ? 0.14 : 0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(tint.opacity(isSelected ? 0.35 : 0.18), lineWidth: 1)
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// The small line over a big figure on top: what it is.
/// The top's second line: what it is, small capitals, then more of it.
struct PopoverTopLine: View {
    let caption: String
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            PopoverTopCaption(text: caption)
                .layoutPriority(1)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

struct PopoverTopCaption: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .lineLimit(1)
    }
}
