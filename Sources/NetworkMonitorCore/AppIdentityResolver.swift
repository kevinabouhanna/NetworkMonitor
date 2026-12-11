import AppKit
import FirewallPolicy
import Foundation
import UniformTypeIdentifiers

/// The app a process was launched by, when the process itself is not bundled.
///
/// Carries enough to draw the parent's row even when the parent moved no bytes
/// of its own — a terminal whose only network activity is the dev server it
/// started has no row otherwise.
public struct ParentApp: Hashable, Codable {
    /// Matches the `AppIdentity.key` the parent would resolve to on its own, so
    /// a child groups under the parent's existing row rather than beside it.
    public let key: String
    public let displayName: String
    public let bundlePath: String

    public init(key: String, displayName: String, bundlePath: String) {
        self.key = key
        self.displayName = displayName
        self.bundlePath = bundlePath
    }
}

/// A network-using app, after helper processes have been folded into their parent.
public struct AppIdentity: Hashable {
    /// Stable key for accumulation and persistence: the bundle path for real
    /// apps, the executable path for daemons.
    public let key: String
    public let displayName: String
    public let bundlePath: String?
    /// True when no `.app` bundle owns the process **and** none launched it — an
    /// OS daemon. These are grouped under a single collapsed "System" row.
    public let isSystem: Bool
    /// Set when an un-bundled process was adopted by an ancestor app. The row is
    /// nested under that app instead of being filed as a system daemon.
    public let parent: ParentApp?

    public init(key: String, displayName: String, bundlePath: String?, isSystem: Bool,
                parent: ParentApp? = nil) {
        self.key = key
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.isSystem = isSystem
        self.parent = parent
    }
}

/// Maps a pid to the app a user would recognise.
///
/// `nettop` truncates process names to the kernel's 15-character `p_comm` limit
/// ("Google Chrome H"), and a single app spans many processes — Chrome alone
/// runs a dozen helpers with the same truncated name and different pids. So the
/// pid is resolved through `proc_pidpath` to a real executable path and then up
/// to the outermost enclosing `.app`.
///
/// `proc_pidpath` was verified to work on root-owned processes from an
/// unprivileged process (`apsd`, `mDNSResponder`, `launchd` all resolved), so no
/// elevated privileges are required.
///
/// A process with no `.app` anywhere in its own path is not necessarily a daemon.
/// The VS Code Claude extension runs as a bare executable under
/// `~/.vscode/extensions/anthropic.claude-code-…/resources/native-binary/claude`,
/// which by path alone is indistinguishable from `mDNSResponder` — so it used to
/// be buried in the collapsed System group. Its parent chain says otherwise:
///
///     3969  …/anthropic.claude-code-…/native-binary/claude
///     1811  /Applications/Visual Studio Code.app/…/Code Helper (Plugin)
///     1418  /Applications/Visual Studio Code.app/Contents/MacOS/Code
///
/// so when the path yields no bundle, the ppid chain is walked for one. See
/// `adoptiveParent(ancestorPaths:)` for why the process's own path is always
/// consulted first.
public final class AppIdentityResolver {

    private var pathByPID: [Int32: String] = [:]
    /// Per-pid results. Required, not just an optimisation: an adopted identity
    /// depends on the parent, and the same `node` binary can be launched by two
    /// different apps, so path alone is not a sufficient cache key for it.
    private var identityByPID: [Int32: AppIdentity] = [:]
    /// Parent-independent results only — bundled apps and true daemons. Shared
    /// across pids, and survives pid eviction.
    private var identityByPath: [String: AppIdentity] = [:]
    private var iconByKey: [String: NSImage] = [:]

    /// How far up the process tree to look for an owning app.
    ///
    /// Deep enough for the observed shapes (a VS Code extension host sits two
    /// levels below the app; a shell inside a terminal tab, three or four), and
    /// bounded so a pathological chain cannot stall a sample.
    static let maxAncestorDepth = 8

    private let webKitOwner: (Int32, String) -> String?

    /// - Parameter webKitOwner: the program behind a WebKit networking process, by its pid and path.
    public init(webKitOwner: @escaping (Int32, String) -> String? = { WebKitOwner.of(pid: $0, path: $1)?.path }) {
        self.webKitOwner = webKitOwner
    }

    public func identity(pid: Int32, fallbackName: String) -> AppIdentity {
        if let cached = identityByPID[pid] { return cached }

        guard let path = Self.executablePath(pid: pid) else {
            // kernel_task (pid 0) and processes that exit between the nettop
            // sample and this lookup land here.
            return AppIdentity(key: "system:\(fallbackName)",
                               displayName: fallbackName,
                               bundlePath: nil,
                               isSystem: true)
        }

        pathByPID[pid] = path
        if let cached = identityByPath[path] {
            identityByPID[pid] = cached
            return cached
        }

        var identity = Self.identity(forExecutablePath: path, fallbackName: fallbackName)
        // Only an un-bundled process can be adopted; a bundled one already knows
        // which app it belongs to.
        if identity.bundlePath == nil,
           let parent = Self.adoptiveParent(ancestorPaths: ancestorPaths(of: pid)) {
            identity = Self.adopted(identity, by: parent)
        }

        identityByPID[pid] = identity
        // Cacheable by path only for a bundled process, whose answer cannot
        // depend on ancestry. Caching an un-bundled one would be wrong even when
        // it found no parent: `/bin/zsh` under launchd is a system row, the same
        // `/bin/zsh` under VS Code is a child of it, and whichever ran first
        // would answer for the other. Their per-pid entries keep the ancestor
        // walk to once per process either way, and for a real daemon that walk
        // is a single syscall — launchd is the immediate parent.
        if identity.bundlePath != nil { identityByPath[path] = identity }
        return identity
    }

    /// `identity(pid:)`, except that what an app loads through WebKit is that
    /// app's (#761). Safari, Mail and any app with a web view each have a
    /// networking process of macOS's own, started by launchd, so neither its
    /// path nor its parents say whose it is; macOS does.
    ///
    /// Days already stored keep their WebKit row: it can hold several apps' bytes.
    public func trafficIdentity(pid: Int32, fallbackName: String) -> AppIdentity {
        let direct = identity(pid: pid, fallbackName: fallbackName)
        guard direct.isSystem, let path = pathByPID[pid],
              let ownerPath = webKitOwner(pid, path) else { return direct }
        if let cached = identityByPath[ownerPath] { return cached }
        let owner = Self.identity(forExecutablePath: ownerPath, fallbackName: fallbackName)
        guard owner.bundlePath != nil else { return direct }
        identityByPath[ownerPath] = owner
        return owner
    }

    /// Drops per-pid entries for processes no longer present.
    ///
    /// Necessary because macOS reuses pids: a stale mapping would silently
    /// attribute a new process's traffic to whatever previously held its pid.
    /// The path→identity and icon caches are keyed by path and stay valid.
    public func retainOnly(pids: Set<Int32>) {
        for pid in pathByPID.keys where !pids.contains(pid) {
            pathByPID.removeValue(forKey: pid)
        }
        for pid in identityByPID.keys where !pids.contains(pid) {
            identityByPID.removeValue(forKey: pid)
        }
    }

    // MARK: - Ancestry

    /// Executable paths of `pid`'s ancestors, nearest first.
    ///
    /// Stops at launchd (pid 1), which owns every daemon and would otherwise be
    /// walked into on each one. Entries that cannot be resolved are skipped
    /// rather than ending the walk: an intermediate process may have exited, and
    /// the app above it is still the right answer.
    private func ancestorPaths(of pid: Int32) -> [String] {
        var paths: [String] = []
        var current = pid
        for _ in 0..<Self.maxAncestorDepth {
            guard let parent = Self.parentPID(of: current), parent > 1, parent != current
            else { break }
            current = parent
            if let path = Self.executablePath(pid: current) { paths.append(path) }
        }
        return paths
    }

    /// The nearest ancestor that lives in an `.app` bundle.
    ///
    /// Pure and takes the chain as input, so the adoption rule is testable
    /// without spawning processes.
    public static func adoptiveParent(ancestorPaths: [String]) -> ParentApp? {
        for path in ancestorPaths {
            let identity = identity(forExecutablePath: path, fallbackName: "")
            guard let bundlePath = identity.bundlePath else { continue }
            return ParentApp(key: identity.key,
                             displayName: identity.displayName,
                             bundlePath: bundlePath)
        }
        return nil
    }

    /// Re-files an un-bundled identity as a child of `parent`.
    ///
    /// The key is qualified by the parent because the executable path is not
    /// unique per row: the same `node` binary run from VS Code and from a
    /// terminal are two different rows under two different apps, and sharing one
    /// key would merge their bytes into whichever parent was recorded last.
    public static func adopted(_ identity: AppIdentity, by parent: ParentApp) -> AppIdentity {
        AppIdentity(key: AppKey.key(adopting: identity.key, by: parent.key),
                    displayName: identity.displayName,
                    bundlePath: nil,
                    isSystem: false,
                    parent: parent)
    }

    /// Where a background download's bytes go once its close is matched to a
    /// label in nsurlsessiond's log (#898): the row of the app or service
    /// `resolve` (`backgroundOwner`) finds for it, otherwise a row of the
    /// label's own (`BackgroundClient`), marked as the log's name for it.
    /// Nil, so the bytes stay under `nsurlsessiond`, for nsurlsessiond's own
    /// label and anything that isn't a label.
    static func backgroundClient(label: String,
                                 resolve: (String) -> AppIdentity? = { backgroundOwner(bundleID: $0) }) -> AppIdentity? {
        guard BackgroundClient.isLabel(label), !BackgroundClient.daemonLabels.contains(label) else { return nil }
        return resolve(label) ?? BackgroundClient.identity(label: label)
    }

    /// A background task's log names its client by bundle ID (#767). An app
    /// resolves to the row its own traffic is in: the installed copy's when
    /// there are several. A service with no app (`softwareupdated`, say)
    /// resolves to its running program's row, found by name and checked by
    /// its code signature. Anything else is nil: no app or service is it
    /// (`backgroundClient` then gives the label a row of its own, #898).
    ///
    /// The log can spell a service of macOS's own by its bare name,
    /// `softwareupdated` (#809). A name alone is never trusted: only the
    /// services in `bareServiceNames` are read that way, each resolving only
    /// to Apple's own program of that name, and never while a program of the
    /// same name that isn't Apple's is running (the download could be either
    /// one's). A bare name is never looked up as an app's bundle ID, which
    /// anyone may choose.
    static func backgroundOwner(bundleID: String) -> AppIdentity? {
        guard bundleID != "com.apple.nsurlsessiond" else { return nil }
        if !bundleID.contains(".") {
            guard bareServiceNames.contains(bundleID), let path = appleService(named: bundleID) else { return nil }
            return identity(forExecutablePath: path, fallbackName: bundleID)
        }
        let matches = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID).compactMap { url -> AppIdentity? in
            guard Bundle(url: url)?.bundleIdentifier == bundleID else { return nil }
            return identity(forExecutablePath: url.path, fallbackName: bundleID)
        }
        let byKey = Dictionary(grouping: matches, by: \.key)
        if byKey.count == 1 { return matches.first }
        if byKey.count > 1 {
            // Copies elsewhere (a mounted disk image, Downloads) have a row of
            // their own; the installed one's is where the app's traffic goes.
            let installed = byKey.keys.filter { AppKey.installedApp(ofCopiesKey: $0) == nil }
            return installed.count == 1 ? byKey[installed[0]]?.first : nil
        }
        guard let path = runningProgram(signedAs: bundleID) else { return nil }
        return identity(forExecutablePath: path, fallbackName: bundleID)
    }

    /// The services of macOS's own nsurlsessiond's log names by their bare
    /// program name, as seen in real logs: `softwareupdated` for macOS's
    /// updates and upgrades (#809). Another goes here once a log shows it is
    /// a program's name; any other bare name, such as `auto-asset-client`,
    /// is a label with a row of its own (#898).
    static let bareServiceNames: Set<String> = ["softwareupdated"]

    /// The program of macOS's own a bare service name stands for: named
    /// exactly that, and signed by Apple as `com.apple.<name>`. A running
    /// one first; otherwise the one macOS's own launchd job for it starts,
    /// since a service can quit before its download's close is read. None
    /// while a program of that name that isn't Apple's is running. Apple's
    /// own others of that name are no doubt (macOS 26 and 27 run a second
    /// `softwareupdated`, signed `com.apple.mobile.softwareupdated`).
    /// `running` is what's running by that name, read now unless a test
    /// gives it.
    static func appleService(named name: String, running: [(pid: Int32, path: String)]? = nil) -> String? {
        guard name.range(of: #"^[A-Za-z0-9-]+$"#, options: .regularExpression) != nil else { return nil }
        let bundleID = "com.apple.\(name)"
        let running = running ?? runningPrograms(named: name)
        guard running.allSatisfy({ isApple(pid: $0.pid) }) else { return nil }
        return running.first { isSigned(pid: $0.pid, as: bundleID) }?.path ?? systemJobProgram(label: bundleID)
    }

    /// The folders of launchd jobs that come with macOS, on its sealed
    /// system volume.
    static let systemJobFolders = ["/System/Library/LaunchDaemons", "/System/Library/LaunchAgents"]

    /// The program a launchd job of macOS's own starts, when it is named as
    /// the label's last part, lives on the system volume and is Apple's,
    /// signed as the label.
    static func systemJobProgram(label: String, folders: [String] = systemJobFolders) -> String? {
        guard let name = label.split(separator: ".").last.map(String.init), !name.isEmpty,
              !label.contains("/") else { return nil }
        for folder in folders {
            guard let job = NSDictionary(contentsOfFile: "\(folder)/\(label).plist"),
                  let program = job["Program"] as? String ?? (job["ProgramArguments"] as? [String])?.first
            else { continue }
            let path = URL(fileURLWithPath: program).standardizedFileURL.path
            guard path == program, (path as NSString).lastPathComponent == name,
                  systemPrefixes.contains(where: path.hasPrefix) else { continue }
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
                  let code, let requirement = appleRequirement(identifier: label),
                  SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { continue }
            return path
        }
        return nil
    }

    /// Where macOS keeps its own programs, all on the read-only system
    /// volume (`/usr/local` and `/System/Volumes` are not).
    private static let systemPrefixes = ["/System/Library/", "/System/Applications/", "/usr/libexec/",
                                         "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/"]

    /// A running program whose name is the bundle ID's last part and whose
    /// code signature says it is that ID: how a system service with no app
    /// is named in its own row. Any program can be signed with any
    /// identifier, so a `com.apple.` one must also be Apple's own (#809).
    static func runningProgram(signedAs bundleID: String) -> String? {
        guard let name = bundleID.split(separator: ".").last.map(String.init), !name.isEmpty else { return nil }
        return runningPrograms(named: name).first { isSigned(pid: $0.pid, as: bundleID) }?.path
    }

    /// Every running program whose file is named exactly `name`.
    static func runningPrograms(named name: String) -> [(pid: Int32, path: String)] {
        var pids = [Int32](repeating: 0, count: 4096)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size)))
        guard count > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        var found: [(pid: Int32, path: String)] = []
        for pid in pids.prefix(min(count, pids.count)) where pid > 0 {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            let path = String(cString: buffer)
            if (path as NSString).lastPathComponent == name { found.append((pid, path)) }
        }
        return found
    }

    /// Whether a running program's signature says it is `bundleID`: for a
    /// `com.apple.` ID, signed by Apple itself.
    static func isSigned(pid: Int32, as bundleID: String) -> Bool {
        guard bundleID.hasPrefix("com.apple.") else { return signingIdentifier(pid: pid) == bundleID }
        return satisfies(pid: pid, appleRequirement(identifier: bundleID))
    }

    /// Whether a running program is signed by Apple itself, whatever its
    /// identifier.
    static func isApple(pid: Int32) -> Bool {
        satisfies(pid: pid, appleRequirement(identifier: nil))
    }

    private static func satisfies(pid: Int32, _ requirement: SecRequirement?) -> Bool {
        var code: SecCode?
        guard let requirement,
              SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code)
                == errSecSuccess, let code
        else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    /// Code signed by Apple itself (not a developer's certificate Apple
    /// issued), with this identifier when one is given.
    private static func appleRequirement(identifier: String?) -> SecRequirement? {
        var text = "anchor apple"
        if let identifier {
            guard identifier.range(of: #"^[A-Za-z0-9.-]+$"#, options: .regularExpression) != nil else { return nil }
            text += " and identifier \"\(identifier)\""
        }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    static func signingIdentifier(pid: Int32) -> String? {
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code)
                == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &info) == errSecSuccess,
              let info = info as? [String: Any] else { return nil }
        return info[kSecCodeInfoIdentifier as String] as? String
    }

    /// The identity a key stands for, rebuilt from the key alone: for a
    /// connection the content filter blocked (#114), whose process may be gone
    /// by the time the app hears of it. A bundle path, an executable's path,
    /// or a parent's key and a child's path.
    public static func identity(forKey key: String) -> AppIdentity {
        guard let index = key.lastIndex(of: keySeparator) else { return identity(forAppKey: key) }
        let child = String(key[key.index(after: index)...])
        let parent = identity(forAppKey: String(key[..<index]))
        guard let bundlePath = parent.bundlePath else {
            return identity(forExecutablePath: child, fallbackName: (child as NSString).lastPathComponent)
        }
        return adopted(identity(forExecutablePath: child, fallbackName: (child as NSString).lastPathComponent),
                       by: ParentApp(key: parent.key, displayName: parent.displayName, bundlePath: bundlePath))
    }

    /// A key with no child half: an app, an installed app's other copies
    /// (#663), or a program.
    static func identity(forAppKey key: String) -> AppIdentity {
        if let installed = AppKey.installedApp(ofCopiesKey: key) {
            let app = identity(forExecutablePath: installed, fallbackName: "")
            return AppIdentity(key: key, displayName: L("%@ (other copies)", app.displayName),
                               bundlePath: installed, isSystem: false)
        }
        return identity(forExecutablePath: key, fallbackName: (key as NSString).lastPathComponent)
    }

    /// The key a row stored by an earlier version is filed under now (#663).
    /// The same as a live copy's, but for a copy that's gone since (a build in
    /// a worktree that was removed), whose bundle id and team can't be read
    /// any more: with the same name as an installed app, it's among that
    /// app's other copies, never the app itself. A key already current stays
    /// as it is. Only history is folded so, never a rule.
    public static func currentKey(forStored key: String, installedFolder: String = "/Applications") -> String {
        if let index = key.lastIndex(of: keySeparator) {
            let parent = currentKey(forStored: String(key[..<index]), installedFolder: installedFolder)
            let child = AppKey.stablePath(String(key[key.index(after: index)...]))
            return AppKey.key(adopting: child, by: parent)
        }
        if AppKey.installedApp(ofCopiesKey: key) != nil || AppKey.isSimulatorKey(key) { return key }
        // An app moved aside is filed by its folder alone, never as a copy.
        if key.contains("/AppTranslocation/") { return AppKey.stablePath(key) }
        guard (key as NSString).lastPathComponent.hasSuffix(".app") else { return AppKey.stablePath(key) }
        if AppKey.isInstalledPlace(key) || FileManager.default.fileExists(atPath: key) {
            return AppKey.key(forBundlePath: key, installedFolder: installedFolder)
        }
        if let simulator = AppKey.simulatorInstallKey(key) { return simulator }
        let stable = AppKey.stablePath(key)
        let installed = (installedFolder as NSString).appendingPathComponent((key as NSString).lastPathComponent)
        guard stable == key, FileManager.default.fileExists(atPath: installed) else { return stable }
        return AppKey.copiesKey(of: installed)
    }

    /// Joins a parent key to a child key. A control character, so it cannot occur
    /// in either half — both are filesystem paths.
    static let keySeparator = AppKey.separator

    /// The key an adopted process would have had before nesting existed.
    ///
    /// A store written by an earlier version holds that key, and its bytes are
    /// real. Without this the same process appears twice — once frozen in the
    /// System group and once accumulating under its parent — which is what the
    /// upgrade looked like in practice.
    public static func keyBeforeAdoption(_ key: String) -> String? {
        guard let index = key.lastIndex(of: keySeparator) else { return nil }
        let tail = String(key[key.index(after: index)...])
        return tail.isEmpty ? nil : tail
    }

    /// Parent pid, or nil when the process is gone.
    ///
    /// `PROC_PIDT_SHORTBSDINFO` was verified to work unprivileged and with no
    /// entitlement, including across user boundaries.
    public static func parentPID(of pid: Int32) -> Int32? {
        guard pid > 0 else { return nil }
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else {
            return nil
        }
        return Int32(bitPattern: info.pbsi_ppid)
    }

    public func icon(for identity: AppIdentity) -> NSImage {
        if let cached = iconByKey[identity.key] { return cached }
        let image: NSImage
        if identity.key == VirtualMachines.key {
            image = VirtualMachines.icon()
        } else if let bundlePath = identity.bundlePath {
            image = NSWorkspace.shared.icon(forFile: bundlePath)
        } else if identity.isSystem {
            image = Self.systemDaemonIcon()
        } else {
            // An adopted child. The gear would read as "OS daemon", which is
            // exactly the classification this row exists to correct.
            image = NSWorkspace.shared.icon(for: .unixExecutable)
        }
        image.size = NSSize(width: 16, height: 16)
        iconByKey[identity.key] = image
        return image
    }

    // MARK: - Path resolution

    public static func executablePath(pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 2)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let path = String(cString: buffer)
        return path.isEmpty ? nil : path
    }

    /// Folds an executable path up to the app a user recognises.
    ///
    /// Uses the **outermost** `.app` in the path, which is what collapses
    /// helpers into their parent:
    ///
    ///   /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome
    ///     Framework.framework/Versions/151/Helpers/Google Chrome Helper.app/
    ///     Contents/MacOS/Google Chrome Helper
    ///
    /// The innermost `.app` is "Google Chrome Helper"; the outermost is
    /// "Google Chrome". Taking the outermost means all dozen helpers accumulate
    /// into one row.
    public static func identity(forExecutablePath path: String, fallbackName: String) -> AppIdentity {
        // The folding is `AppKey`'s, which the content filter shares, so a
        // rule made on a row means that row (#114).
        // Copies of one app in other folders are one row, under one key; the
        // bundle path stays this copy's, for its icon and name (#663).
        if let bundlePath = AppKey.bundlePath(forExecutablePath: path) {
            let key = AppKey.key(forBundlePath: bundlePath)
            var name = displayName(forBundle: bundlePath, (bundlePath as NSString).lastPathComponent)
            if AppKey.isSimulatorApp(bundlePath) {
                name = L("%@ (Simulator)", name)
            } else if AppKey.installedApp(ofCopiesKey: key) != nil {
                name = L("%@ (other copies)", name)
            }
            return AppIdentity(key: key,
                               displayName: name,
                               bundlePath: bundlePath,
                               isSystem: false)
        }

        // No bundle: an OS daemon such as /usr/sbin/mDNSResponder. Keyed by
        // path so each daemon stays distinct inside the System group, without
        // the random part of a folder that changes (#663).
        return AppIdentity(key: AppKey.stablePath(path),
                           displayName: friendlyNames[path] ?? toolName(forExecutablePath: path) ?? fallbackName,
                           bundlePath: nil,
                           isSystem: true)
    }

    /// Tools whose binary name says nothing to someone reading the list. Only
    /// the label changes; the key stays the path, so stored totals still match.
    static let friendlyNames = [
        // What the popover's speed test runs, and what `networkQuality` in
        // Terminal is: either way, the bytes are a speed test's.
        "/usr/bin/networkQuality": "Speed test",
    ]

    /// Tools known by their command, named as their makers name them.
    static let friendlyToolNames = [
        "claude": "Claude Code",
    ]

    /// What to call a program outside any app, from its path (#385): its file
    /// name, unless that's only a version. Claude Code runs as
    /// `~/.local/share/claude/versions/2.1.319`, so it's named after the folder
    /// holding `versions`, and its installer
    /// `claude-2.1.318-darwin-arm64` after what comes before the version.
    public static func toolName(forExecutablePath path: String) -> String? {
        var components = (path as NSString).pathComponents.filter { $0 != "/" }
        guard var name = components.popLast() else { return nil }
        if isVersion(name) {
            // The nearest folder above that names something: past `versions`,
            // `bin` and further versions.
            while let folder = components.popLast() {
                if !isVersion(folder) && !["versions", "version", "bin"].contains(folder.lowercased()) {
                    name = folder
                    break
                }
            }
        } else if let range = name.range(of: #"-v?\d+(\.\d+)+([-_.].*)?$"#, options: .regularExpression),
                  range.lowerBound > name.startIndex {
            name = String(name[..<range.lowerBound])
        }
        return friendlyToolNames[name] ?? name
    }

    /// "2.1.319", "v1.2", "1.2.3-beta.1": a version number and nothing else.
    static func isVersion(_ name: String) -> Bool {
        name.range(of: #"^v?\d+(\.\d+)+([-+][0-9A-Za-z.-]+)?$"#, options: .regularExpression) != nil
    }

    private static func displayName(forBundle bundlePath: String, _ directoryName: String) -> String {
        if let bundle = Bundle(path: bundlePath),
           let name = (bundle.localizedInfoDictionary?["CFBundleDisplayName"]
                       ?? bundle.infoDictionary?["CFBundleDisplayName"]
                       ?? bundle.infoDictionary?["CFBundleName"]) as? String,
           !name.isEmpty {
            return name
        }
        // Strip ".app" — Finder-style naming without a filesystem round-trip.
        return (directoryName as NSString).deletingPathExtension
    }

    private static func systemDaemonIcon() -> NSImage {
        if let image = NSImage(systemSymbolName: "gearshape.fill",
                               accessibilityDescription: L("System process")) {
            return image
        }
        return NSWorkspace.shared.icon(for: .unixExecutable)
    }
}
