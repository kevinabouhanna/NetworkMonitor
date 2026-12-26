import HomeServer
import SwiftUI

/// Devices (#1062): every device at home, what each one looks up and what was
/// blocked, read from the home's own blocker. A list with the chosen one's day
/// beside it, as Kevin chose (#1061). It counts lookups, never data: a lookup
/// says a device asked for a site, not how much it then used.
struct DevicesView: View {
    @ObservedObject var home: HomeServerController

    var body: some View {
        Group {
            if home.isSetUp, home.first != .linux { day } else { DevicesFirstPage(home: home) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var day: some View {
        VStack(spacing: 0) {
            if case .failing(let error, let since) = home.state {
                DevicesTrouble(home: home, error: error, since: since)
            }
            if home.state == .away, home.isPaired { PairedAway(home: home) }
            if let now = home.movedTo { HomeMoved(home: home, now: now) }
            if home.showsGuide {
                if home.isPaired { HomePCPage(home: home) } else { HomeSetupPage(home: home, setup: home.setup) }
            } else if home.state == .away, home.report == nil {
                DevicesMessage(symbol: "house", title: L("Your home server is on another network"),
                               text: L("Its devices show here when this Mac is back on the network you connected it on."))
            } else if home.logIsOff {
                DevicesMessage(symbol: "text.badge.xmark", title: L("The home server keeps no record"),
                               text: L("Turn on its query log, in AdGuard Home's General settings, to see your devices here."))
            } else if let report = home.report {
                header(report)
                Divider()
                if report.devices.isEmpty {
                    DevicesMessage(symbol: "house", title: L("No device has asked it yet today"),
                                   text: L("Devices show here once your router, or the device itself, uses the home server for DNS."))
                        .overlay(alignment: .bottom) {
                            if home.isOwn || home.isPaired { Button(L("Show the Steps")) { home.showGuide(true) }.padding(.bottom, 40) }
                        }
                } else {
                    split(report)
                }
            } else if case .failing = home.state {
                Spacer(minLength: 0)
            } else {
                ProgressView(L("Reading today's lookups…"))
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func header(_ report: HomeReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                figures(report)
                if home.rules != nil {
                    let isPaused = home.status?.isBlocking == false
                    Button(isPaused ? L("Resume Blocking") : L("Pause for 10 Minutes")) { home.setPaused(!isPaused) }
                        .disabled(!home.canChange)
                        .fixedSize()
                }
            }
            if let error = home.changeError {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(HomeCopy.change(error), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppPalette.hotspot)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L("OK")) { home.dismissChangeError() }.controlSize(.small)
                }
                .font(.system(size: 12))
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func figures(_ report: HomeReport) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L("%@ blocked", report.blocked.formatted()))
                .font(.system(size: 22, weight: .semibold))
                .monospacedDigit()
                .accessibilityAddTraits(.isHeader)
            Text(caption(report))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ report: HomeReport) -> String {
        var parts = [report.since.map { L("%@ lookups since %@", report.lookups.formatted(), DevicesText.time($0)) }
                        ?? L("%@ lookups today", report.lookups.formatted()),
                     report.devices.count == 1 ? L("1 device") : L("%@ devices", report.devices.count.formatted())]
        if let status = home.status, !status.isBlocking {
            parts.append(status.pausedUntil.map { L("Blocking is paused until %@", DevicesText.time($0)) } ?? L("Blocking is paused on the server"))
        }
        if home.state == .away { parts.append(L("You're away from home")) }
        return parts.joined(separator: " · ")
    }

    private func split(_ report: HomeReport) -> some View {
        let most = max(1, report.devices.map(\.blocked).max() ?? 1)
        return GeometryReader { space in HStack(spacing: 0) {
            DeviceList(home: home, devices: report.devices, most: most)
                .frame(width: DevicesMetrics.list(of: space.size.width))
            Divider()
            if let device = report.devices.first(where: { $0.id == home.chosen }) ?? report.devices.first {
                Group {
                    if home.panel == .services, device.origin != .machines { DeviceServices(home: home, device: device) } else { DeviceDay(home: home, device: device) }
                }
                    .id(device.id)
                    .frame(maxWidth: .infinity)
            }
        } }
    }
}

enum DevicesMetrics {
    static let listWidth: CGFloat = 250
    static let listMaxWidth: CGFloat = 420
    static let dayWidth: CGFloat = 330
    static let minWidth: CGFloat = listWidth + dayWidth
    /// The list's share of the page; the day has the rest.
    static func list(of width: CGFloat) -> CGFloat { min(listMaxWidth, max(listWidth, width * 0.38)) }
    /// The longest a device's list of sites is drawn.
    static let mostSites = 300
}

enum DevicesText {
    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: Localization.shared.locale))
    }

    /// A name found for a device that nobody named (#1089).
    static func name(_ name: HomeFacts.Name) -> String {
        switch name {
        case .own(let name):    return name
        case .maker(let maker): return L("%@ device", maker)
        case .kind(let kind):
            switch kind {
            case .playStation: return "PlayStation"
            case .nintendo:    return L("%@ device", "Nintendo")
            case .samsungTV:   return L("%@ TV", "Samsung")
            case .lgTV:        return L("%@ TV", "LG")
            case .roku:        return L("%@ device", "Roku")
            case .amazon:      return L("%@ device", "Amazon")
            case .smartHome:   return L("Smart home device")
            case .windows:     return L("Windows PC")
            case .android:     return L("%@ device", "Android")
            case .apple:       return L("%@ device", "Apple")
            }
        }
    }

    static func symbol(_ device: HomeDevice) -> String {
        device.origin == .machines ? "square.on.square" : symbol(device.name)
    }

    /// A guess from its name, for the eye only; the name says which it is.
    static func symbol(_ name: String) -> String {
        let name = name.lowercased()
        let kinds: [(String, [String])] = [
            ("iphone", ["iphone", "phone", "galaxy", "pixel", "android"]),
            ("ipad", ["ipad", "tablet"]),
            ("gamecontroller", ["playstation", "ps4", "ps5", "xbox", "nintendo", "switch"]),
            ("tv", ["tv", "chromecast", "roku", "bravia"]),
            ("laptopcomputer", ["macbook", "laptop", "notebook"]),
            ("printer", ["printer", "epson", "canon", "laserjet"]),
            ("video", ["camera", "cam-"]),
            ("hifispeaker", ["homepod", "speaker", "sonos", "echo"]),
            ("desktopcomputer", ["imac", "mac", "desktop", "pc", "server"]),
        ]
        return kinds.first { $0.1.contains(where: name.contains) }?.0 ?? "dot.radiowaves.left.and.right"
    }
}

/// The devices, one stop for Tab (#546): ↑ and ↓ choose, as in the sidebar.
private struct DeviceList: View {
    @ObservedObject var home: HomeServerController
    let devices: [HomeDevice]
    let most: Int
    /// A property wrapper, not a macro like `@State`.
    @FocusState private var isFocused: Bool

    var body: some View {
        // Two of a kind are told apart by their addresses.
        let shared = Dictionary(grouping: devices, by: \.name).filter { $0.value.count > 1 }
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(devices) { device in
                        DeviceRow(device: device, most: most, showsAddress: shared[device.name] != nil, isChosen: device.id == home.chosen,
                                  isMarked: isFocused && device.id == home.chosen) { home.chosen = device.id }
                    }
                }
                .padding(10)
            }
            .focusable()
            .focused($isFocused)
            .modifier(NoFocusRing())
            .onMoveCommand { direction in
                let index = devices.firstIndex { $0.id == home.chosen } ?? 0
                switch direction {
                case .down: home.chosen = devices[min(index + 1, devices.count - 1)].id
                case .up:   home.chosen = devices[max(index - 1, 0)].id
                default:    return
                }
                if let chosen = home.chosen { proxy.scrollTo(chosen) }
            }
            .accessibilityLabel(L("Devices"))
            .accessibilityValue(devices.first { $0.id == home.chosen }?.name ?? "")
        }
    }
}

private struct DeviceRow: View {
    let device: HomeDevice
    let most: Int
    let showsAddress: Bool
    let isChosen: Bool
    /// The keyboard is on the list, and this is its row.
    let isMarked: Bool
    let onChoose: () -> Void

    var body: some View {
        Button(action: onChoose) {
            HStack(spacing: 10) {
                Image(systemName: DevicesText.symbol(device))
                    .font(.system(size: 15))
                    .foregroundStyle(AppPalette.devices)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: device.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if showsAddress {
                        Text(verbatim: device.address)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    GeometryReader { space in
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule().fill(AppPalette.blocked)
                            .frame(width: device.blocked == 0 ? 0 : max(4, space.size.width * CGFloat(device.blocked) / CGFloat(most)))
                    }
                    .frame(height: 4)
                }
                // One width, so every bar is drawn to the same scale.
                Text(device.blocked.formatted())
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(width: 52, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(isChosen ? 0.08 : 0)))
            .modifier(CursorMark(isOn: isMarked))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsAddress ? "\(device.name), \(device.address)" : device.name)
        .accessibilityValue(L("%@ blocked of %@ lookups", device.blocked.formatted(), device.lookups.formatted()))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onChoose() }
    }
}

/// The chosen device's day: its hours, then its sites.
private struct DeviceDay: View {
    @ObservedObject var home: HomeServerController
    let device: HomeDevice

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: DevicesText.symbol(device))
                        .font(.system(size: 20))
                        .foregroundStyle(AppPalette.devices)
                        .frame(width: 30)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: device.name)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .accessibilityAddTraits(.isHeader)
                        Text(verbatim: ([device.name, ""].contains(device.address) ? [] : [device.address])
                            .appending(L("%@ blocked of %@ lookups", device.blocked.formatted(), device.lookups.formatted()))
                            .joined(separator: " · "))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                if device.origin == .guess {
                    Text(home.rules == nil ? L("This name is a guess, from its maker or what it looks up.")
                         : L("This name is a guess, from its maker or what it looks up. If it's wrong, rename it."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if home.rules != nil, device.origin != .machines {
                    if home.panel == .naming { naming } else {
                        HStack(spacing: 8) {
                            Button(device.origin == .none ? L("Name…") : L("Rename…")) { home.beginNaming(device) }
                                .accessibilityLabel(device.origin == .none ? L("Name “%@”…", device.name) : L("Rename “%@”…", device.name))
                            Button(L("Block Services…")) { home.panel = .services }
                                .help(L("Block YouTube, Roblox and others whole"))
                        }
                        .disabled(!home.canChange)
                    }
                }
                DeviceHours(hours: device.hours)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(device.sites.prefix(DevicesMetrics.mostSites)) { site in
                        SiteRow(home: home, device: device, site: site)
                        Divider()
                    }
                }
                if device.sites.count > DevicesMetrics.mostSites {
                    Text(L("And %@ more sites", (device.sites.count - DevicesMetrics.mostSites).formatted()))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var naming: some View {
        HStack(spacing: 8) {
            TextField(L("Name"), text: $home.typedName, prompt: Text(L("Living room TV")))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)
                .accessibilityLabel(L("Name"))
                .onSubmit { home.setName(of: device) }
            Button(L("Save")) { home.setName(of: device) }
                .disabled(!home.canChange || home.typedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(L("Cancel")) { home.panel = .day }
        }
    }
}

/// Block or Allow, which asks where, as Kevin chose (#1061).
private struct WhereMenu: View {
    let isBlocked: Bool
    /// What it's about, for VoiceOver.
    let subject: String
    let device: HomeDevice
    let isBusy: Bool
    let isEnabled: Bool
    let choose: (HomeChoice, HomeWho) -> Void

    var body: some View {
        if isBusy {
            ProgressView().controlSize(.small).frame(width: 72).accessibilityLabel(L("Changing"))
        } else {
            let choice: HomeChoice = isBlocked ? .allow : .block
            Menu(isBlocked ? L("Allow") : L("Block")) {
                Button(L("On “%@”", device.name)) { choose(choice, .device(device.id)) }
                Button(L("On Every Device")) { choose(choice, .everyDevice) }
            }
            .controlSize(.small)
            .frame(width: 72)
            .disabled(!isEnabled)
            .accessibilityLabel(isBlocked ? L("Allow “%@”", subject) : L("Block “%@”", subject))
        }
    }
}

/// Every service the server knows, to block whole.
private struct DeviceServices: View {
    @ObservedObject var home: HomeServerController
    let device: HomeDevice

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button { home.panel = .day } label: { Label(L("Back"), systemImage: "chevron.left") }
                    .accessibilityLabel(L("Back to the device's day"))
                Text(L("Services on “%@”", device.name))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
            }
            TextField(L("Search services"), text: $home.serviceSearch, prompt: Text(L("Search services")))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(L("Search services"))
            if let services = home.services {
                let shown = home.serviceSearch.isEmpty ? services.all
                    : services.all.filter { $0.name.localizedStandardContains(home.serviceSearch) }
                if shown.isEmpty {
                    Text(L("No service of that name")).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(shown) { service in
                            row(service, isBlocked: services.isBlocked(service.id, on: device.id), isEverywhere: services.everywhere.contains(service.id))
                            Divider()
                        }
                    }
                }
            } else {
                ProgressView(L("Reading the services…")).controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ service: HomeService, isBlocked: Bool, isEverywhere: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: service.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(!isBlocked ? L("Allowed") : isEverywhere ? L("Blocked on every device") : L("Blocked on this device"))
                    .font(.system(size: 11))
                    .foregroundStyle(isBlocked ? AppPalette.blocked : .secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            WhereMenu(isBlocked: isBlocked, subject: service.name, device: device, isBusy: home.changing == .service(service.id),
                      isEnabled: home.canChange) { choice, who in
                home.setService(service, blocked: choice == .block, for: who, on: device)
            }
        }
        .padding(.vertical, 6)
    }
}

private struct SiteRow: View {
    @ObservedObject var home: HomeServerController
    let device: HomeDevice
    let site: HomeSite

    private var isBlocked: Bool { home.isBlocked(site, on: device) }
    private var outcome: String {
        guard let (choice, who) = home.rules?.choice(site.name, on: device.id) else { return isBlocked ? L("Blocked") : L("Opened") }
        switch (choice, who) {
        case (.block, .everyDevice): return L("Blocked by you on every device")
        case (.block, .device):      return L("Blocked by you on this device")
        case (.allow, .everyDevice): return L("Allowed by you on every device")
        case (.allow, .device):      return L("Allowed by you on this device")
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            words
            // The virtual machines' row isn't a device the server knows.
            if home.rules != nil, device.origin != .machines, HomeRules.isSite(site.name) {
                WhereMenu(isBlocked: isBlocked, subject: site.name, device: device, isBusy: home.changing == .site(site.name),
                          isEnabled: home.canChange) { choice, who in
                    home.choose(choice, site.name, for: who, on: device)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var words: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: site.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(Text(verbatim: site.name))
                Text(outcome)
                    .font(.system(size: 11))
                    .foregroundStyle(isBlocked ? AppPalette.blocked : .secondary)
            }
            Spacer(minLength: 0)
            Text(site.lookups.formatted())
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(site.name)
        .accessibilityValue(Text(verbatim: [outcome,
                                            site.lookups == 1 ? L("1 lookup") : L("%@ lookups", site.lookups.formatted())]
                .joined(separator: ", ")))
    }
}

/// The day's hours: what opened, and what was blocked under it.
private struct DeviceHours: View {
    let hours: [HomeHour]

    var body: some View {
        let most = max(1, hours.map { $0.opened + $0.blocked }.max() ?? 1)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(hours.indices, id: \.self) { hour in
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        Rectangle().fill(AppPalette.devices.opacity(0.55)).frame(height: height(hours[hour].opened, most))
                        Rectangle().fill(AppPalette.blocked).frame(height: height(hours[hour].blocked, most))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: Self.tall)
            HStack(spacing: 14) {
                key(L("Opened"), AppPalette.devices.opacity(0.55))
                key(L("Blocked"), AppPalette.blocked)
                Spacer(minLength: 0)
                Text(L("Midnight to midnight"))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Lookups by hour"))
        .accessibilityValue(busiest)
    }

    private static let tall: CGFloat = 64
    private func height(_ count: Int, _ most: Int) -> CGFloat {
        count == 0 ? 0 : max(1, Self.tall * CGFloat(count) / CGFloat(most))
    }

    private func key(_ word: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(word)
        }
    }

    private var busiest: String {
        guard let hour = hours.indices.max(by: { hours[$0].opened + hours[$0].blocked < hours[$1].opened + hours[$1].blocked }),
              let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) else { return "" }
        return L("Busiest at %@", DevicesText.time(date))
    }
}

private struct DevicesMessage: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(text).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 420)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The server didn't answer, or not as it should: since when, what that means
/// at home, and the way to do without it.
private struct DevicesTrouble: View {
    @ObservedObject var home: HomeServerController
    let error: HomeError
    let since: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(HomeCopy.title(error), systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppPalette.hotspot)
            if home.canSetUpAgain { SetUpAgain(setup: home.setup) } else { Text(error == .noAnswer
                 ? L("Since %@. Devices that use it may not open websites.", DevicesText.time(since))
                 : home.isPaired ? HomeCopy.paired(error) : HomeCopy.explanation(error))
                .fixedSize(horizontal: false, vertical: true) }
            if home.isPaired, error == .noAnswer {
                Text(L("If the PC is on, its address may have changed: run the command there again, and type the code it shows."))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if home.showsWayBack {
                Text(verbatim: HomeCopy.wayBack.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                Button(L("Try Again")) { home.tryAgain() }
                if home.isPaired, [.noAnswer, .untrustedCertificate, .wrongPassword, .passwordNotRead].contains(error) {
                    Button(L("Type a New Code…")) { home.pairAgain() }
                }
                if error == .noAnswer {
                    Button(home.showsWayBack ? L("Hide the Steps") : L("Do Without It…")) { home.showsWayBack.toggle() }
                        .help(L("How to set your router back, so websites open again"))
                }
            }
        }
        .font(.system(size: 12))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppPalette.hotspot.opacity(0.12)))
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }
}

/// A paired PC that doesn't answer while the Mac's network isn't the one it was
/// paired on: a café, or home with a new router, which only a person can tell.
private struct PairedAway: View {
    @ObservedObject var home: HomeServerController

    var body: some View {
        HStack(spacing: 12) {
            Text(L("At home with a new router? Run the command on the PC again, and type the code it shows."))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("Type a New Code…")) { home.pairAgain() }.fixedSize()
        }
        .font(.system(size: 12))
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.5)))
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }
}

/// What's typed, before it's connected. Not `@State`; see `SettingsPaneState`.
final class DevicesForm: ObservableObject {
    @Published var address = ""
    @Published var user = ""
    @Published var password = ""
    var isFilled: Bool { ![address, user, password].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
}

/// The three fields, one width, read from the left.
private struct ConnectField: ViewModifier {
    func body(content: Content) -> some View {
        content.multilineTextAlignment(.leading).frame(width: 300)
    }
}

/// The first time: what it's for, and connecting to a server that's running.
struct DevicesConnectPage: View {
    @ObservedObject var home: HomeServerController
    @StateObject private var form = DevicesForm()

    var body: some View {
        let isConnecting = home.state == .connecting
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Connect to AdGuard Home"))
                        .font(.system(size: 20, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(L("The one already running on a computer at home."))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                Form {
                    Section {
                        LabeledContent(L("Address")) {
                            TextField(L("Address"), text: $form.address, prompt: Text(verbatim: "192.168.1.20:3000"))
                                .labelsHidden()
                                .accessibilityLabel(L("Address"))
                                .modifier(ConnectField())
                        }
                        LabeledContent(L("User name")) {
                            TextField(L("User name"), text: $form.user, prompt: Text(verbatim: ""))
                                .labelsHidden()
                                .accessibilityLabel(L("User name"))
                                .modifier(ConnectField())
                        }
                        LabeledContent(L("Password")) {
                            SecureField(L("Password"), text: $form.password, prompt: Text(verbatim: ""))
                                .labelsHidden()
                                .accessibilityLabel(L("Password"))
                                .modifier(ConnectField())
                                .onSubmit(connect)
                        }
                    } footer: {
                        SettingsFootnote(L("The address and sign-in of its own page. The password is kept in this Mac's keychain. Without https, it crosses your home network unencrypted, so it's only ever sent on this network."))
                    }
                    .disabled(isConnecting)
                }
                .settingsForm()
                if let refusal = home.refusal {
                    Label(HomeCopy.refusal(refusal), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(AppPalette.hotspot)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 20)
                }
                HStack(spacing: 10) {
                    Button(L("Back")) { home.first = .choice }.disabled(isConnecting)
                        .accessibilityLabel(L("Back to the choices"))
                    Spacer(minLength: 0)
                    if isConnecting {
                        ProgressView().controlSize(.small).accessibilityLabel(L("Connecting"))
                        Button(L("Cancel")) { home.cancelConnecting() }
                    } else {
                        Button(L("Connect"), action: connect)
                            .buttonStyle(.borderedProminent)
                            .disabled(!form.isFilled)
                    }
                }
                .padding(.horizontal, 20)
            }
            .frame(maxWidth: 560)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity)
        }
    }

    private func connect() {
        guard form.isFilled, home.state != .connecting else { return }
        home.connect(to: form.address, user: form.user, password: form.password)
    }
}

/// What went wrong, in plain words.
enum HomeCopy {
    /// What to change on the router, for this Mac's address.
    static func routerSteps(_ address: String, isPC: Bool = false) -> [String] {
        [L("Open your router's page and sign in."),
         isPC ? L("In its network or DHCP settings, reserve %@ for the PC, so it always has it.", address)
             : L("In its network or DHCP settings, reserve %@ for this Mac, so it always has it.", address),
         L("Find DNS there, and write down what it says now."),
         L("Put only %@. A second address lets devices go around it.", address),
         L("Turn Wi-Fi off and on again on each device.")]
    }

    /// What's different for a PC that was paired with its code.
    static func paired(_ error: HomeError) -> String {
        switch error {
        case .noAnswer:
            return L("The PC didn't answer. Check that it's on, on the same network as this Mac, and that this is the last code it showed. If macOS asks, allow NetworkMonitor on your local network.")
        case .untrustedCertificate, .wrongPassword:
            return L("What answers there isn't the PC that showed this code, so nothing was changed. Run the command on the PC again, and type the code it shows.")
        default: return explanation(error)
        }
    }

    static func setup(_ failure: HomeSetup.Failure) -> String {
        switch failure {
        case .notThisCopy:         return L("Only NetworkMonitor as downloaded, in your Applications folder, can install it.")
        case .helper(let message): return L("NetworkMonitor's helper couldn't be allowed: %@", message)
        case .noDownload:          return L("AdGuard Home couldn't be downloaded. Check your connection, then try again.")
        case .wrongDownload:       return L("What was downloaded isn't what AdGuard Home's makers published, so it wasn't installed. Try again, on another network if you can.")
        case .portTaken:           return L("Something else on this Mac already answers lookups: Internet Sharing, or another blocker. Turn it off, then try again.")
        case .notInstalled:        return L("AdGuard Home couldn't be installed. Try again in a few minutes.")
        case .noAnswer:            return L("AdGuard Home was installed but doesn't answer. Try again.")
        case .keychain:            return L("Its password couldn't be saved in this Mac's keychain. Unlock the keychain, then try again.")
        case .notRemoved:          return L("It couldn't be removed. NetworkMonitor's helper has to be on, in System Settings › General › Login Items & Extensions.")
        }
    }

    /// How to set the router back, for whoever has no other way online.
    static var wayBack: [String] {
        [L("Open your router's page and sign in."),
         L("Find DNS in its network or DHCP settings."),
         L("Take out the home server's address, and put back what was there before, or automatic."),
         L("Turn Wi-Fi off and on again on each device.")]
    }

    static func title(_ error: HomeError) -> String {
        switch error {
        case .noAnswer:             return L("The home server isn't answering")
        case .wrongPassword:        return L("The home server didn't take the password")
        case .tooManyTries:         return L("The home server wants a pause")
        case .notABlocker:          return L("That isn't AdGuard Home")
        case .movedToHTTPS:         return L("The home server now wants https")
        case .untrustedCertificate: return L("The home server's certificate isn't trusted")
        case .unreadable:           return L("The home server's answer can't be read")
        case .passwordNotRead:      return L("The home server's password couldn't be read")
        case .refused:              return L("The home server refused the change")
        case .noEffect:             return L("The change made no difference")
        }
    }

    static func explanation(_ error: HomeError) -> String {
        switch error {
        case .noAnswer:
            return L("Check the address, with its port, and that the computer is on. If macOS asks, allow NetworkMonitor on your local network.")
        case .wrongPassword:
            return L("Check the user name and password. To change them here, disconnect in Devices Settings and connect again.")
        case .tooManyTries:
            return L("There were too many wrong passwords. Wait a few minutes, then try again.")
        case .notABlocker:
            return L("Something else answers at that address. AdGuard Home is often at port 3000 or 80.")
        case .movedToHTTPS:
            return L("Type its address with https:// before it.")
        case .untrustedCertificate:
            return L("macOS doesn't trust the certificate at that address, so nothing was sent.")
        case .unreadable:
            return L("It may be a version NetworkMonitor doesn't know: a newer or a much older one.")
        case .refused:
            return L("Another device may have that name already.")
        case .noEffect:
            return L("Another rule is stronger, or the server's filtering is off for this device. It was put back as it was.")
        case .passwordNotRead:
            return L("It's in this Mac's keychain. Unlock the keychain or allow NetworkMonitor to use it, then try again.")
        }
    }

    /// Why a change didn't happen.
    static func change(_ error: HomeError) -> String {
        switch error {
        case .refused, .noEffect: return "\(title(error)). \(explanation(error))"
        default:                  return L("The change didn't finish. %@", title(error))
        }
    }

    /// Why pairing with a PC came to nothing.
    static func pairing(_ refusal: HomeServerController.Refusal) -> String {
        if case .server(let error) = refusal { return paired(error) }
        return Self.refusal(refusal)
    }

    static func refusal(_ refusal: HomeServerController.Refusal) -> String {
        switch refusal {
        case .code:                      return L("That isn't the code. It's 24 letters and digits, as the PC shows it.")
        case .address(.notAnAddress):    return L("That isn't an address. Try one like 192.168.1.20:3000.")
        case .address(.needsEncryption): return L("That address is outside your home, so it needs https:// before it.")
        case .address(.useNumber):       return L("Type the server's number instead of its name, like 192.168.1.20.")
        case .server(.wrongPassword):    return L("AdGuard Home didn't take that user name and password.")
        case .server(let error):         return "\(title(error))\n\(explanation(error))"
        case .unknownNetwork:            return L("NetworkMonitor can't tell which network this is, so it needs https:// before the address. If you've just joined it, try again in a moment.")
        case .keychain:                  return L("The password couldn't be saved in the keychain. Unlock it and try again.")
        }
    }
}

/// Devices' settings, behind its gear: which server, and forgetting it.
struct DevicesSettingsPane: View {
    @ObservedObject var home: HomeServerController
    let onOpen: () -> Void

    var body: some View {
        Form {
            if home.isOwn || home.isInstalledHere { OwnServerSection(home: home, setup: home.setup, onOpen: onOpen) }
            if home.isPaired { PairedServerSection(home: home, onOpen: onOpen) }
            if !home.isOwn { Section {
                if let address = home.address {
                    if !home.isPaired { LabeledContent(L("Address")) { Text(verbatim: address.shown).textSelection(.enabled) } }
                    if !home.isPaired { LabeledContent(L("User name")) { Text(verbatim: home.user) } }
                    if let status = home.status {
                        LabeledContent(L("Version")) { Text(verbatim: "AdGuard Home \(status.version)") }
                    }
                    LabeledContent(L("Forget this server and its password")) {
                        Button(L("Disconnect")) { home.disconnect() }
                    }
                } else {
                    LabeledContent(L("Not connected")) {
                        Button(L("Set Up…"), action: onOpen)
                    }
                }
            } header: {
                Text(L("Home server"))
            } footer: {
                SettingsFootnote(L("Disconnecting changes nothing on the server: it goes on blocking for your home."))
            } }
        }
        .settingsForm()
    }
}

private extension Array where Element == String {
    func appending(_ element: String) -> [String] { self + [element] }
}
