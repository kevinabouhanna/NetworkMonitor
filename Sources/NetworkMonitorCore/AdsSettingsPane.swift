import AppKit
import FirewallPolicy
import SwiftUI

/// Ads and Trackers' settings: the switch, the weekly update and the lists
/// (#436). Today's number and a way to the Ads and Trackers window head it.
/// Your rules are listed in the window, beside Overview and the Log, as
/// Connections lists its own (#592); here they're brought over and saved.
struct AdsSettingsPane: View {
    @ObservedObject var ads: AdsViewModel
    @ObservedObject var connections: ConnectionsViewModel
    @ObservedObject var filter: FilterController
    @ObservedObject var firewall: FirewallRules
    /// Enhanced ad blocking (#685).
    @ObservedObject var enhanced: EnhancedBlockingController
    @ObservedObject var blocklists: BlocklistUpdater
    @ObservedObject var listBlocks: ListBlockCount
    /// The browser extension (#298).
    @ObservedObject var browserExtension: BrowserExtensionBridge
    let onOpenAds: () -> Void
    /// Ads and Trackers, on Rules (#592).
    var onShowRules: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            Form {
                // Off, the notice above says so, once (#1057).
                if !isOff {
                    Section {
                        SettingsStatusLine(title: status, detail: statusDetail,
                                           action: L("Open Ads and Trackers…"), help: L("Also ⌘B"), onAction: onOpenAds)
                    }
                }
                // Switched on, the filter not running (#868).
                if !firewall.lists.isEmpty, PermissionNotice.filter(filter, for: .adBlocking) != nil {
                    Section {
                        FilterNotice(filter: filter, feature: .adBlocking)
                    }
                }
                // A build without the filter still shows and keeps every setting,
                // for the signed app to apply, and says so.
                if filter.state == .unavailable {
                    Section {
                        Text(L("This build has no content filter: the lists and rules here are kept, and apply when the signed app runs."))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                    Section {
                        ExplainedRow(L("Block ads and trackers"), Self.listsExplanation, docs: .adsAndTrackers) {
                            Toggle(L("Block ads and trackers"), isOn: Binding(
                                get: { !firewall.lists.isEmpty && !isOff },
                                set: { connections.setBlocksAds($0) }))
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                        ExplainedRow(L("Update the lists weekly"), Self.updatesExplanation, docs: .adsAndTrackers) {
                            Toggle(L("Update the lists weekly"), isOn: $blocklists.isEnabled)
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    } footer: {
                        SettingsFootnote(listsFootnote)
                    }
                    // Inside pages too, by opening them (#685, #256).
                    // Not while Ads and Trackers is off (#1045): its proxy, which
                    // makes the certificate macOS asks about, isn't running.
                    EnhancedBlockingSection(enhanced: enhanced, firewall: firewall)
                        .disabled(isOff)
                    // Inside pages in Chrome, with the app's rules (#298).
                    BrowserExtensionSection(bridge: browserExtension)
                    // Bringing rules over from uBlock Origin or AdGuard, and
                    // saving yours (#253).
                    Section {
                        LabeledContent {
                            HStack(spacing: 8) {
                                Button(L("Show Rules…"), action: onShowRules)
                                    .help(L("Your rules, in Ads and Trackers, with what each did"))
                                Button(L("Import…")) { ads.beginImport() }
                                    .help(L("Bring rules over from uBlock Origin, AdGuard, or a list of rules"))
                                Button(L("Export…"), action: exportRules)
                                    .disabled(ads.adRules.isEmpty && firewall.hideRules.isEmpty)
                                    .help(L("Save your rules in the format uBlock Origin and AdGuard read"))
                            }
                        } label: {
                            Text(L("Your rules"))
                            Text(rulesSummary)
                        }
                    }
            }
            .settingsForm()

            do {
                // Which lists block: they scroll inside a fixed height, so
                // the pane is the same size every time.
                Text(L("Lists"))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 30)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
                AdsListsView(model: ads)
                .frame(height: SettingsMetrics.adsSetupHeight)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor).opacity(0.5)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .sheet(isPresented: $ads.isImporting) { AdsImportSheet(model: ads) }
    }

    private func exportRules() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = L("NetworkMonitor ad rules.txt")
        panel.allowedContentTypes = [.plainText]
        let text = ads.exportText()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Data(text.utf8).write(to: url, options: .atomic)
    }

    /// "12 rules, 3 made with Block Ad Manually".
    private var rulesSummary: String {
        let count = ads.ruleCount == 1 ? L("1 rule") : L("%@ rules", String(ads.ruleCount))
        let hidden = firewall.hideRules.count
        guard hidden > 0 else { return count }
        return L("%@, %@ made with Block Ad Manually", count, String(hidden))
    }

    /// Switched off whole (#1045), nothing is blocked, whatever is chosen here.
    private var isOff: Bool { filter.featuresOff.contains(.ads) }

    private var status: String {
        guard !firewall.lists.isEmpty else { return L("Ad blocking is off") }
        return L("%@ blocked today", listBlocks.today.formatted())
    }

    private var statusDetail: String {
        guard !firewall.lists.isEmpty else { return L("Switch it on below to stop ads, trackers and malware sites in every app.") }
        // Every connection refused, the filter still runs (#1106).
        if let notice = PermissionNotice.filter(filter, for: .adBlocking), notice != .refusedConnections { return L("Not blocking now: the content filter isn't running.") }
        return L("Ads, trackers and malware sites stopped in every app")
    }

    private var listsFootnote: String {
        guard let date = BlocklistUpdater.displayDate(blocklists.lists?.version) else {
            return L("Lists: StevenBlack's hosts (MIT) and URLhaus by malware-filter (CC0).")
        }
        return L("Lists from %@: StevenBlack's hosts (MIT) and URLhaus by malware-filter (CC0).", date)
    }

    static var listsExplanation: String { L("Connections to sites on these lists are blocked in every app, after your own rules: Always Allow on a site in Connections lets it through. Allowing an app or a company lets it connect, and its ads are still blocked. Ads served from a site's own servers, like YouTube's, can't be told apart from the site, so they aren't blocked.") }
    static var updatesExplanation: String { L("Once a week, NetworkMonitor downloads the lists from GitHub, the same signed file for everyone, never on a hotspot.") }
}

/// The line that heads a section's settings (#436): the number that
/// matters today, a sentence, and the way to the feature's window. Settings
/// itself holds only setup; the numbers live in the popover and the windows.
struct SettingsStatusLine: View {
    let title: String
    let detail: String
    let action: String
    let help: String
    let onAction: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            Button(action, action: onAction).help(help)
        }
    }
}
