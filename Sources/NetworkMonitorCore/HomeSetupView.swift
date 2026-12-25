import AppKit
import HomeServer
import SwiftUI

/// Before there's a home server (#1064): this Mac as one, or one that's
/// running already, as Kevin's design has it (#1061).
struct DevicesFirstPage: View {
    @ObservedObject var home: HomeServerController

    var body: some View {
        switch home.first {
        case .choice:  choice
        case .connect: DevicesConnectPage(home: home)
        case .setUp:   HomeSetupPage(home: home, setup: home.setup)
        }
    }

    private var choice: some View {
        DevicesPage {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("See every device at home"))
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(L("See what your phones, TVs and consoles look up, and block ads and sites for all of them. It needs one computer at home that stays on, running AdGuard Home, a free blocker."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HomeCard(symbol: "desktopcomputer", title: L("Use this Mac"), text: L("For a Mac that stays home and awake. NetworkMonitor installs AdGuard Home and can remove it.")) {
                Button(L("Set Up…")) { home.first = .setUp }
                    .accessibilityLabel(L("Set up on this Mac…"))
            }
            HomeCard(symbol: "powerplug", title: L("I already have AdGuard Home"), text: L("Type its address and sign in.")) {
                Button(L("Connect…")) { home.first = .connect }
                    .accessibilityLabel(L("Connect to AdGuard Home…"))
            }
            Text(L("It can't remove ads inside YouTube videos on those devices."))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A page of its own width, in the middle.
struct DevicesPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) { content }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 28)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct HomeCard<Action: View>: View {
    let symbol: String
    let title: String
    let text: String
    var isDone = false
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : symbol)
                .font(.system(size: 18))
                .foregroundStyle(AppPalette.devices)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityValue(isDone ? L("Done") : "")
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

/// The three steps: install it, try one device, tell the router. The last two
/// open once the first is done.
struct HomeSetupPage: View {
    @ObservedObject var home: HomeServerController
    @ObservedObject var setup: HomeSetup

    private var isInstalled: Bool { home.isSetUp }
    private var address: String { home.toldAddress ?? "" }

    var body: some View {
        DevicesPage {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Set up on this Mac"))
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(L("This Mac will answer for your home, so it has to stay on and awake. When it's off or asleep, websites stop opening on the devices that use it."))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if setup.isLaptop {
                Label(L("This is a laptop. Closed or taken out, it leaves those devices without websites. Use one that always stays home, or only try it with one device."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(AppPalette.hotspot)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HomeCard(symbol: "shippingbox", title: L("1. Install AdGuard Home"),
                     text: L("Free, and a program of its own. Downloaded from its makers (12 MB) and checked. While it runs, this Mac doesn't go to sleep by itself when plugged in."),
                     isDone: isInstalled) {
                if !isInstalled { install }
            }
            if !isInstalled { HomeSetupProgress(setup: setup).padding(.leading, 54) }
            HomeCard(symbol: "iphone", title: L("2. Try it with one device"),
                     text: isInstalled ? L("On a phone, open its Wi-Fi settings, then your network's. Set DNS to manual and leave only the address below, then open a few websites.")
                         : L("Nothing else at home changes yet."),
                     isDone: isInstalled && !home.others.isEmpty) { EmptyView() }
            if isInstalled { trying }
            if isInstalled, let here = home.elsewhere {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(L("This Mac is on another network than the one it was set up on. Its address here is %@.", here.address))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(L("Use This Network")) { home.useThisNetwork() }
                        .help(L("For when you've changed your router: the steps then have the address here"))
                }
                .font(.system(size: 12))
                .padding(.leading, 54)
            }
            HomeCard(symbol: "wifi.router", title: L("3. Tell your router"),
                     text: isInstalled ? L("Once that works, every device at home can use it.") : L("One setting, and how to put it back.")) { EmptyView() }
            if isInstalled {
                steps(HomeCopy.routerSteps(address))
                Text(L("To put it back")).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                steps(HomeCopy.wayBack)
            }
            HStack {
                if isInstalled {
                    Spacer(minLength: 0)
                    Button(L("Done")) { home.showGuide(false) }.buttonStyle(.borderedProminent)
                } else {
                    Button(L("Back")) { home.first = .choice }.disabled(setup.isBusy)
                        .accessibilityLabel(L("Back to the choices"))
                }
            }
        }
    }

    @ViewBuilder private var install: some View {
        if !setup.isBusy {
            Button(L("Install")) { setup.install() }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(L("Install AdGuard Home"))
        }
    }

    private var trying: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(verbatim: address)
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .textSelection(.enabled)
                Button(L("Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(address, forType: .string)
                }
                .controlSize(.small)
                .accessibilityLabel(L("Copy the address"))
            }
            if let device = home.others.first {
                Label(L("“%@” is using it: %@ lookups today", device.name, device.lookups.formatted()), systemImage: "checkmark.circle.fill")
            } else {
                Text(L("Waiting for a device to ask…")).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .padding(.leading, 54)
    }

    private func steps(_ steps: [String]) -> some View {
        Text(verbatim: steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
            .font(.system(size: 12))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.leading, 54)
    }
}

/// Where the installing is, with what it waits for.
struct HomeSetupProgress: View {
    @ObservedObject var setup: HomeSetup

    var body: some View {
        switch setup.state {
        case .ready:             EmptyView()
        case .removing:          working(L("Removing it…"))
        case .downloading:       working(L("Downloading AdGuard Home…"))
        case .installing:        working(L("Installing and starting it…"))
        case .failed(let failure): HomeSetupTrouble(failure: failure)
        case .waitingForHelper:
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(SetupCopy.helperStep).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(L("Open System Settings")) { HelperService.openSystemSettings() }
                cancel
            }
            .font(.system(size: 12))
        }
    }

    private func working(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(text)
            if setup.canCancel { cancel }
        }
        .font(.system(size: 12))
    }

    private var cancel: some View { Button(L("Cancel")) { setup.cancel() } }
}

/// For a home server on this Mac whose password was lost.
struct SetUpAgain: View {
    @ObservedObject var setup: HomeSetup

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("AdGuard Home is on this Mac, but NetworkMonitor doesn't have its password. Setting it up again makes a new one, and keeps its settings and record."))
                .fixedSize(horizontal: false, vertical: true)
            if !setup.isBusy { Button(L("Set Up Again")) { setup.install() } }
            HomeSetupProgress(setup: setup)
        }
        .font(.system(size: 12))
    }
}

struct HomeSetupTrouble: View {
    let failure: HomeSetup.Failure

    var body: some View {
        Label(HomeCopy.setup(failure), systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12))
            .foregroundStyle(AppPalette.hotspot)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// This Mac has another address than the one the home's devices ask.
struct HomeMoved: View {
    @ObservedObject var home: HomeServerController
    let now: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(L("This Mac's address changed from %@ to %@. Devices that ask the old one may not open websites. Change it in your router, and reserve it for this Mac.", home.toldAddress ?? "", now),
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(AppPalette.hotspot)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(L("Show the Steps")) { home.showGuide(true) }
        }
        .font(.system(size: 12))
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppPalette.hotspot.opacity(0.12)))
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }
}

/// The home server on this Mac, in Devices' settings.
struct OwnServerSection: View {
    @ObservedObject var home: HomeServerController
    @ObservedObject var setup: HomeSetup
    let onOpen: () -> Void

    var body: some View {
        Section {
            if home.isOwn {
                LabeledContent(L("Address for your devices")) { Text(verbatim: home.movedTo ?? home.toldAddress ?? "").textSelection(.enabled) }
            }
            if home.canSetUpAgain { SetUpAgain(setup: setup) }
            if home.isOwn, let status = home.status {
                LabeledContent(L("Version")) {
                    HStack(spacing: 8) {
                        Text(verbatim: "AdGuard Home \(status.version)")
                        if home.canUpdate {
                            Button(L("Update")) { setup.install() }
                                .disabled(setup.isBusy)
                                .accessibilityLabel(L("Update AdGuard Home to %@", HomeRelease.version))
                        }
                    }
                }
            }
            if home.isOwn {
                LabeledContent(L("Try a device, or tell your router")) {
                    Button(L("Show the Steps")) { home.showGuide(true); onOpen() }
                }
            }
            LabeledContent(L("Remove AdGuard Home and its record")) {
                Button(L("Remove from This Mac…")) { home.asksToRemove = true }.disabled(home.asksToRemove || setup.isBusy)
            }
            if home.asksToRemove, !setup.isBusy {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Set your router back first. Until you do, websites stop opening on every device that uses this Mac."))
                    Text(verbatim: HomeCopy.wayBack.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
                        .foregroundStyle(.secondary)
                    HStack {
                        Button(L("Remove")) { setup.remove() }.accessibilityLabel(L("Remove AdGuard Home"))
                        Button(L("Cancel")) { home.asksToRemove = false }
                    }
                }
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            }
            if !home.canSetUpAgain, setup.state != .ready { HomeSetupProgress(setup: setup) }
        } header: {
            Text(L("Home server on this Mac"))
        } footer: {
            SettingsFootnote(L("AdGuard Home runs on its own, also when NetworkMonitor is closed, and starts with this Mac."))
        }
    }
}
