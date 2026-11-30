import AppKit

/// What the virtual machines on this Mac used of the internet: one row,
/// *Virtual machines*, among the apps (#856).
///
/// A VM on Apple's virtual networking (lume, UTM's shared network, Tart,
/// Parallels') reaches the internet through this Mac's own Wi-Fi or Ethernet,
/// so the total counts it, but no program on the Mac makes its connections and
/// nettop gives it no row. Measured on #738: in one hour, 392 of 423 MB had no
/// app, nearly all of it two VMs.
///
/// Each running VM has a `vmenet` interface on the Mac, whose counters the
/// total leaves out (they'd count the VM's bytes twice). What it sent the VM is
/// the VM's download; what it received, its upload. Not all of it is internet:
/// copies between the Mac and the VM, and between two VMs, cross it too. Those
/// never reach a counted interface, so each tick takes only what the counted
/// interfaces carried in the same tick (`internet(virtualMachines:counted:)`).
/// And the row is never more than the bytes no app was counted for, worked out
/// when it's shown (`NetworkBucket.virtualMachines`, Usage History's
/// `vm_credit`), so the total and what the rows add up to stay as they were.
public enum VirtualMachines {
    /// The row's key, in the store, in Usage History and as the popover's and
    /// History's row id. Not a path or a bundle, so no app's key can be it.
    public static let key = "virtual-machines"

    public static var name: String { L("Virtual machines") }

    /// Its icon: a computer, in the app's blue.
    static let symbol = "desktopcomputer"

    /// The ⓘ beside the row's name in the popover.
    public static var explanation: String {
        L("Virtual machines running on this Mac, in UTM, lume, Tart and others. What they used of the internet, counted at their connection to your Mac. Copying files between your Mac and a VM isn't counted. It comes only from bytes no app was counted for, so the total doesn't change.")
    }

    /// The line under its name in History.
    public static var historyLine: String { L("On this Mac, counted at their connection to it") }

    /// Stored in Usage History under its English name; shown in the app's
    /// language wherever it's read back (`displayName(key:stored:)`).
    static let identity = AppIdentity(key: key, displayName: "Virtual machines", bundlePath: nil, isSystem: false)

    /// The name to show for a stored row: the VMs' in the app's language, any
    /// other as stored.
    static func displayName(key: String, stored: String) -> String {
        key == Self.key ? name : stored
    }

    /// One tick's VM internet bytes: what the VMs' interfaces moved, each way,
    /// up to what the counted interfaces carried that way in the same tick.
    /// The Mac's `vmenet` sends the VM its downloads, so its bytes out are the
    /// VM's in.
    public static func internet(virtualMachines: InterfaceDeltaTracker.Delta,
                                counted: InterfaceDeltaTracker.Delta) -> ByteCounts {
        ByteCounts(bytesIn: max(0, min(virtualMachines.bytesOut, counted.bytesIn)),
                   bytesOut: max(0, min(virtualMachines.bytesIn, counted.bytesOut)))
    }

    /// A computer, in the app's blue on a faint square of it: as the popover
    /// draws a symbol for a network, so it reads as not an app. For whatever
    /// asks the resolver; the popover and History draw `symbol` themselves.
    static func icon() -> NSImage {
        let blue = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex: UInt32 = isDark ? 0x5AA9FF : 0x1A6BD8
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let size = NSSize(width: 32, height: 32)
        let image = NSImage(size: size, flipped: false) { rect in
            // In proportion: the resolver hands every icon out at 16 pt, and
            // the rows draw them at 18 to 32.
            let unit = rect.width / 32
            blue.withAlphaComponent(0.15).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 2 * unit, dy: 2 * unit), xRadius: 7 * unit, yRadius: 7 * unit).fill()
            let configuration = NSImage.SymbolConfiguration(pointSize: 13.5 * unit, weight: .medium)
                .applying(.init(paletteColors: [blue]))
            if let symbol = NSImage(systemSymbolName: Self.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                let box = symbol.size
                symbol.draw(in: NSRect(x: (rect.width - box.width) / 2, y: (rect.height - box.height) / 2,
                                       width: box.width, height: box.height))
            }
            return true
        }
        // Beside its name, which says it all.
        image.accessibilityDescription = nil
        return image
    }
}
