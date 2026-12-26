import AppKit
import BrowserBridge
import SwiftUI

/// The browser extension's place in Settings › Ads and Trackers (#298, as designed on #257):
/// each browser built on Chrome that's on this Mac, whether the extension is in it, and the
/// way to add it.
struct BrowserExtensionSection: View {
    @ObservedObject var bridge: BrowserExtensionBridge

    var body: some View {
        Section {
            ExplainedRow(L("Browser extension"), Self.explanation, docs: .browserExtension) {
                Text(summary).foregroundStyle(.secondary)
            }
            ForEach(browsers) { browser in
                LabeledContent {
                    if bridge.hasExtension(browser.id) {
                        Label(L("Added"), systemImage: "checkmark.circle.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(.secondary)
                    } else {
                        Button(L("Add to %@…", browser.name)) { Self.openStorePage(in: browser) }
                            .help(L("Open the extension's page in the Chrome Web Store, in %@", browser.name))
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: Self.icon(of: browser))
                            .resizable()
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)
                        Text(browser.name)
                    }
                }
            }
        } footer: {
            SettingsFootnote(L("It blocks inside pages in these browsers, with the same rules and the same pause as the app, and Enhanced ad blocking leaves them alone. What it blocks shows in the Log."))
        }
    }

    /// "In 1 of 2 browsers".
    private var summary: String {
        let added = browsers.filter { bridge.hasExtension($0.id) }.count
        if added == 0 { return L("Not added yet") }
        return browsers.count == 1 ? L("Added") : L("In %@ of %@ browsers", String(added), String(browsers.count))
    }

    /// The browsers on this Mac, and any the extension has said hello from.
    private var browsers: [ChromiumBrowser] {
        ChromiumBrowser.all.filter {
            bridge.hasExtension($0.id) || NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil
        }
    }

    /// The store's page, in the browser it's to be added to: the default one may be another (#299).
    static func openStorePage(in browser: ChromiumBrowser) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.id) else {
            NSWorkspace.shared.open(BrowserBridge.storePage)
            return
        }
        NSWorkspace.shared.open([BrowserBridge.storePage], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    static func icon(of browser: ChromiumBrowser) -> NSImage {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.id)
            .map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
    }

    static var explanation: String { L("NetworkMonitor's extension for Chrome and browsers built on it. It removes ads inside pages, as Enhanced ad blocking does, without opening secure connections: the browser does it itself, with EasyList and EasyPrivacy, your rules, and what you hide with Block Ad Manually. Your rules are the app's: a change in either is in both. Technically: a Manifest V3 extension with declarativeNetRequest, talking to the app through native messaging.") }
}
