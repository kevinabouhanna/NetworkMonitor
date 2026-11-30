import AppKit
import SwiftUI

/// A switch in Settings (#830): one Tab stop whose choice ← and → change, as
/// the toolbar's switches do (`ToolbarSwitch`, #524). SwiftUI's segmented
/// `Picker` is AppKit's segmented control underneath, and that moved a ring
/// from segment to segment with ← and →, with only Space choosing one, so
/// the arrows seemed to do nothing. It looks the same, and VoiceOver reads it
/// as the same radio group, named.
struct SettingsSwitch<Value: Hashable>: NSViewRepresentable {
    let name: String
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    init(_ name: String, selection: Binding<Value>, options: [Value], label: @escaping (Value) -> String) {
        self.name = name
        self._selection = selection
        self.options = options
        self.label = label
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> ToolbarSwitch {
        let control = ToolbarSwitch()
        control.trackingMode = .selectOne
        // Each choice as wide as the widest, as SwiftUI's segmented Picker
        // drew them here.
        control.segmentDistribution = .fillEqually
        control.target = context.coordinator
        control.action = #selector(Coordinator.chosen(_:))
        control.setContentHuggingPriority(.required, for: .horizontal)
        return control
    }

    func updateNSView(_ control: ToolbarSwitch, context: Context) {
        context.coordinator.parent = self
        let labels = options.map(label)
        let current = (0..<control.segmentCount).map { control.label(forSegment: $0) ?? "" }
        if labels != current {
            control.segmentCount = labels.count
            for (index, text) in labels.enumerated() { control.setLabel(text, forSegment: index) }
            control.invalidateIntrinsicContentSize()
        }
        control.selectedSegment = options.firstIndex(of: selection) ?? -1
        control.isEnabled = context.environment.isEnabled
        let size = Self.controlSize(context.environment.controlSize)
        if control.controlSize != size || control.font == nil {
            // AppKit's control keeps its font when its size changes;
            // SwiftUI's Picker took the size's.
            control.controlSize = size
            control.font = .systemFont(ofSize: NSFont.systemFontSize(for: size))
            control.invalidateIntrinsicContentSize()
        }
        control.setAccessibilityLabel(name)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView control: ToolbarSwitch, context: Context) -> CGSize? {
        control.intrinsicContentSize
    }

    private static func controlSize(_ size: SwiftUI.ControlSize) -> NSControl.ControlSize {
        switch size {
        case .mini: return .mini
        case .small: return .small
        case .large: return .large
        default: return .regular
        }
    }

    final class Coordinator: NSObject {
        var parent: SettingsSwitch

        init(_ parent: SettingsSwitch) { self.parent = parent }

        @objc func chosen(_ control: NSSegmentedControl) {
            guard parent.options.indices.contains(control.selectedSegment) else { return }
            parent.selection = parent.options[control.selectedSegment]
            // A choice that asks first (Only Where I Allow) and was
            // cancelled leaves the setting as it was: so does the switch.
            control.selectedSegment = parent.options.firstIndex(of: parent.selection) ?? -1
        }
    }
}
