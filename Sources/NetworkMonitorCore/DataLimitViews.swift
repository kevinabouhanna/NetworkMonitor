import SwiftUI

/// How much of a limit is used, as a bar (#1012). Said in words beside it, so
/// it's hidden from VoiceOver.
struct DataLimitBar: View {
    let usage: DataLimitUsage

    static func color(_ usage: DataLimitUsage) -> Color {
        usage.isReached ? .red : PopoverPalette.hotspot
    }

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(Self.color(usage))
                    .frame(width: usage.used > 0 ? max(space.size.width * min(usage.fraction, 1), 5) : 0)
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// The Network page's limit for the network in use: a switch, what's used and
/// left, the amount and the day it starts again.
struct DataLimitSection: View {
    @ObservedObject var limits: DataLimitWatch
    /// Usage History counts what's used: without it, no limit (#1045).
    var countsData = true
    var onTurnOnHistory: () -> Void = {}
    @FocusState private var isTyping: Bool

    var body: some View {
        if countsData {
            settings
        } else {
            Section {
                LabeledContent {
                    Button(L("Turn On Usage History"), action: onTurnOnHistory)
                } label: {
                    Text(L("Limits need Usage History on."))
                }
            } header: {
                Text(L("Data limit for this network"))
            }
        }
    }

    private var settings: some View {
        Section {
            Toggle(L("Set a limit"), isOn: Binding(get: { limits.isOn }, set: limits.setOn))
                .toggleStyle(.switch)
            if limits.isOn, let limit = limits.limit {
                if let usage = limits.usage {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L("%@ used", ByteFormat.bytes(usage.used))).fontWeight(.semibold)
                            Spacer(minLength: 10)
                            Text(usage.left).foregroundStyle(usage.isReached ? Color.red : Color.secondary)
                        }
                        .monospacedDigit()
                        DataLimitBar(usage: usage)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L("%@, %@", L("%@ used", ByteFormat.bytes(usage.used)), usage.left))
                }
                LabeledContent(L("Limit")) {
                    HStack(spacing: 6) {
                        TextField(L("Limit in gigabytes a month"),
                                  text: Binding(get: { limits.typedOrLimit }, set: { limits.typed = $0 }))
                            .focused($isTyping)
                            .onSubmit { limits.applyTyped() }
                            .onChange(of: isTyping) { typing in if !typing { limits.applyTyped() } }
                            .onDisappear { limits.applyTyped(isShown: false) }
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 72)
                            .accessibilityLabel(L("Limit in gigabytes a month"))
                        Text(L("GB a month")).accessibilityHidden(true)
                    }
                }
                Picker(L("Starts again on day"),
                       selection: Binding(get: { limit.startDay }, set: limits.setStartDay)) {
                    ForEach(1...31, id: \.self) { Text(String($0)).tag($0) }
                }
                if limits.isRefused {
                    LabeledContent {
                        Button(L("Open System Settings")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    } label: {
                        Text(L("macOS isn't letting NetworkMonitor notify you.")).foregroundStyle(.orange)
                    }
                }
            }
        } header: {
            Text(L("Data limit for this network"))
        } footer: {
            SettingsFootnote(L("Counts what this Mac uses here, the same as Usage History. What your phone and other devices use isn't in it. A notification comes at 80% and at the limit; nothing is stopped."))
        }
        .onAppear {
            limits.refresh()
            limits.refreshRefusal()
        }
    }
}

/// The popover's line for it, under the switch.
struct PopoverDataLimit: View {
    let usage: DataLimitUsage

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(usage.left)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(usage.isReached ? Color.red : Color.primary)
                Spacer(minLength: 8)
                Text(L("%@ used of %@", ByteFormat.bytes(usage.used), usage.limit.amount))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
            DataLimitBar(usage: usage)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("%@, %@", usage.left, L("%@ used of %@", ByteFormat.bytes(usage.used), usage.limit.amount)))
    }
}
