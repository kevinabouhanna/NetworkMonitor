import Combine
import Darwin
import Foundation
import HomeServer
import os

/// Setting the home server up on this Mac, and taking it away (#1064): the
/// helper allowed, AdGuard Home downloaded and checked, installed by the
/// helper, and connected to.
public final class HomeSetup: ObservableObject {
    public enum State: Equatable {
        case ready
        /// The helper waits to be switched on in System Settings.
        case waitingForHelper
        case downloading
        case installing
        case removing
        case failed(Failure)
    }

    public enum Failure: Equatable {
        /// Only the app as downloaded, in Applications, has the helper.
        case notThisCopy
        case helper(String)
        case noDownload
        case wrongDownload
        case portTaken
        case notInstalled
        case noAnswer
        case keychain
        case notRemoved
    }

    /// What it asks of the Mac, so the steps are tested without one.
    public struct Tools {
        public var helper: () -> HelperService.Status
        public var allowHelper: () -> HelperInstaller.Outcome
        public var download: () async throws -> Data
        public var isPublished: (Data) -> Bool
        public var install: (Data) -> (status: Int32, text: String)?
        public var remove: () -> Bool
        public var isInstalled: () -> Bool
        public var isLaptop: () -> Bool

        public init(helper: @escaping () -> HelperService.Status, allowHelper: @escaping () -> HelperInstaller.Outcome,
                    download: @escaping () async throws -> Data, isPublished: @escaping (Data) -> Bool,
                    install: @escaping (Data) -> (status: Int32, text: String)?, remove: @escaping () -> Bool,
                    isInstalled: @escaping () -> Bool, isLaptop: @escaping () -> Bool) {
            self.helper = helper
            self.allowHelper = allowHelper
            self.download = download
            self.isPublished = isPublished
            self.install = install
            self.remove = remove
            self.isInstalled = isInstalled
            self.isLaptop = isLaptop
        }

        public static let real = Tools(
            helper: { HelperService.status },
            allowHelper: {
                let outcome = HelperService.register()
                if outcome == .waitingForApproval { HelperService.openSystemSettings() }
                return outcome
            },
            download: {
                let session = URLSession(configuration: .ephemeral)
                defer { session.finishTasksAndInvalidate() }
                let (data, response) = try await session.data(from: HomeRelease.url(isAppleSilicon: HomeRelease.isAppleSilicon))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                return data
            },
            isPublished: { HomeRelease.isPublished($0) },
            install: { HelperService.installHome($0) },
            remove: { HelperService.invoke("home-remove", timeout: 30) != nil },
            isInstalled: { HomeProgram.isInstalled },
            isLaptop: { PowerSource.isLaptop })
    }

    @Published public private(set) var state = State.ready
    let tools: Tools
    /// Connects to it once it's there; what went wrong, if anything did.
    var connect: (HomeProgram.Key) async -> Failure? = { _ in nil }
    var forget: () -> Void = {}
    private var work: Task<Void, Never>?
    private let pause: TimeInterval
    static let log = Logger(subsystem: "com.kevinabouhanna.NetworkMonitor", category: "home")

    public init(tools: Tools = .real, pause: TimeInterval = 1) {
        self.tools = tools
        self.pause = pause
    }

    public var isBusy: Bool {
        switch state {
        case .ready, .failed: return false
        default:              return true
        }
    }
    /// Past this, stopping would leave it half there.
    public var canCancel: Bool { state == .waitingForHelper || state == .downloading }
    public var isLaptop: Bool { tools.isLaptop() }

    public func install() {
        guard !isBusy else { return }
        switch tools.helper() {
        case .unavailable: return end(.notThisCopy)
        case .enabled: state = .downloading
        case .notRegistered, .waitingForApproval:
            state = .waitingForHelper
            if case .failed(let message) = tools.allowHelper() { return end(.helper(message)) }
        }
        work = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                while self.tools.helper() != .enabled {
                    try await Task.sleep(nanoseconds: UInt64(self.pause * 1e9))
                }
                // Cancelled just as it was switched on.
                try Task.checkCancellation()
                self.state = .downloading
                let tools = self.tools
                let archive: Data
                do { archive = try await tools.download() } catch {
                    try Task.checkCancellation()
                    return self.end(.noDownload)
                }
                try Task.checkCancellation()
                // The helper checks it again; this says so before asking it.
                guard await Task.detached(operation: { tools.isPublished(archive) }).value else { return self.end(.wrongDownload) }
                try Task.checkCancellation()
                self.state = .installing
                let answer = await Task.detached { tools.install(archive) }.value
                guard let answer, answer.status == 0,
                      let key = try? JSONDecoder().decode(HomeProgram.Key.self, from: Data(answer.text.utf8)) else {
                    return self.end(Self.failure(answer?.status))
                }
                if let failure = await self.connect(key) { return self.end(failure) }
                Self.log.notice("home server: AdGuard Home \(HomeRelease.version, privacy: .public) is on this Mac")
                self.state = .ready
            } catch {}
        }
    }

    private static func failure(_ status: Int32?) -> Failure {
        switch status {
        case HomeProgram.Problem.wrongDownload.status: return .wrongDownload
        case HomeProgram.Problem.portTaken.status:     return .portTaken
        default:                                       return .notInstalled
        }
    }

    public func cancel() {
        guard canCancel else { return }
        work?.cancel()
        work = nil
        state = .ready
    }

    public func remove() {
        guard !isBusy else { return }
        state = .removing
        let tools = self.tools
        work = Task { @MainActor [weak self] in
            let isGone = await Task.detached { tools.remove() }.value
            guard let self else { return }
            guard isGone else { return self.end(.notRemoved) }
            Self.log.notice("home server: removed from this Mac")
            self.state = .ready
            self.forget()
        }
    }

    private func end(_ failure: Failure) {
        Self.log.error("home server: not set up, \(String(describing: failure), privacy: .public)")
        state = .failed(failure)
    }

    /// Back, or somewhere else: what went wrong was read.
    public func dismissFailure() { if case .failed = state { state = .ready } }

    public func showForPictures(_ state: State) {
        work?.cancel()
        self.state = state
    }
}

/// Where the home's devices reach this Mac.
enum HomeLAN {
    /// This Mac's own private IPv4 addresses on Wi-Fi and Ethernet, the one it
    /// uses most first. A VPN's isn't one a device at home can reach.
    static func addresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [String] = []
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap({ $0?.pointee }) {
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  Int32(entry.ifa_flags) & IFF_UP != 0, String(cString: entry.ifa_name).hasPrefix("en") else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let shown = String(cString: text)
            if case .success = HomeAddress.read(shown), !shown.hasPrefix("169.254.") { found.append(shown) }
        }
        let primary = MacAddresses.primaryAddresses()
        return found.filter(primary.contains) + found.filter { !primary.contains($0) }
    }
}
