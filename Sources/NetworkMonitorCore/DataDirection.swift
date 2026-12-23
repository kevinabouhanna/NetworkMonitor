import Combine
import SwiftUI

/// Which way the data went (#955): what came down, what went up, or both.
/// Not who opened the connection, which is another question.
public enum DataDirection: String, CaseIterable, Identifiable {
    case both, down, up

    public var id: String { rawValue }

    /// The part of a figure this direction covers.
    public func of(in bytesIn: Int64, out bytesOut: Int64) -> Int64 {
        switch self {
        case .both: return bytesIn + bytesOut
        case .down: return bytesIn
        case .up:   return bytesOut
        }
    }

    /// The same, for a figure kept as its total and what of it went up.
    public func of(total: Int64, up: Int64) -> Int64 { of(in: total - up, out: up) }

    /// "↓ 2.4 GB" while only one direction is shown, so a figure is never
    /// read as the whole.
    public func format(_ bytes: Int64) -> String {
        switch self {
        case .both: return ByteFormat.bytes(bytes)
        case .down: return "↓ " + ByteFormat.bytes(bytes)
        case .up:   return "↑ " + ByteFormat.bytes(bytes)
        }
    }

    /// The same for VoiceOver, in words rather than an arrow.
    public func spoken(_ bytes: Int64) -> String {
        switch self {
        case .both: return ByteFormat.bytes(bytes)
        case .down: return L("%@ downloaded", ByteFormat.bytes(bytes))
        case .up:   return L("%@ uploaded", ByteFormat.bytes(bytes))
        }
    }

    /// What the "Showing only" line says; nil while nothing is left out.
    public var bandLabel: String? {
        switch self {
        case .both: return nil
        case .down: return L("↓ Downloads")
        case .up:   return L("↑ Uploads")
        }
    }
}

/// The direction chosen, one for Usage History and Connections (#955): choose
/// Uploaded in one and the other follows. Not saved, so nobody opens the app
/// to half their data without having asked for it.
public final class DirectionChoice: ObservableObject {
    @Published public var value: DataDirection = .both
    public init() {}
}

/// The period's figures as the switch between them (#955): everything, what
/// came down, what went up. You see the number you're choosing.
struct DirectionSwitch: View {
    let bytesIn: Int64
    let bytesOut: Int64
    @Binding var selection: DataDirection
    /// Not `@State`; see `SettingsPaneState`.
    @StateObject private var info = RowInfoState()

    static var uploadsNote: String {
        L("Uploads Safari sends through iCloud Private Relay can't all be counted: macOS doesn't tell apps how much they are.")
    }

    var body: some View {
        HStack(spacing: 4) {
            GlassSegmented(name: L("Download or upload"), options: DataDirection.allCases, selection: $selection,
                           label: { direction in
                               switch direction {
                               case .both: return L("%@ in all", ByteFormat.bytes(bytesIn + bytesOut))
                               case .down: return L("↓ %@ downloaded", ByteFormat.bytes(bytesIn))
                               case .up:   return L("↑ %@ uploaded", ByteFormat.bytes(bytesOut))
                               }
                           },
                           help: L("Show everything, only what was downloaded, or only what was uploaded. The list, the chart and the map follow."))
            RowInfoButton(help: Self.uploadsNote, state: info, accessibilityLabel: L("About uploads")) {
                Text(Self.uploadsNote)
            }
        }
        .contentShape(Rectangle())
        .onHover { info.isHovering = $0 }
    }
}
