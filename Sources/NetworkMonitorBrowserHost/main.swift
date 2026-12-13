import BrowserBridge
import Darwin
import Foundation

// NetworkMonitor's native messaging host (#298). A browser starts it when the extension asks
// for it, and it lasts as long as the extension keeps it: it passes the extension's messages to
// the app, over the socket the app listens on, and the app's back. It says which browser it
// runs for (its parent), so the app knows where the extension is. While the app is closed it
// tells the extension so, keeps the extension's changes in a file the app reads when it opens,
// opens the app when asked to, and tries the socket again every two seconds.

signal(SIGPIPE, SIG_IGN)

final class BrowserHost {
    private let folder = BrowserBridge.folder()
    private let queue = DispatchQueue(label: "host")
    private let output = NSLock()
    private var socket: Int32 = -1
    private var hello: BridgeMessage?
    private var retrying = false
    private let browser = BrowserHost.parentBrowser()

    func run() -> Never {
        Thread.detachNewThread { self.readExtension() }
        queue.async { self.connect() }
        dispatchMain()
    }

    // MARK: The extension, through Chrome: stdin and stdout.

    private func readExtension() {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(0, &chunk, chunk.count)
            // The extension let go, or the browser quit.
            guard count > 0 else { exit(0) }
            buffer.append(chunk, count: count)
            for data in ChromeFraming.messages(from: &buffer) {
                guard let message = BridgeMessage.decode(data) else { continue }
                queue.async { self.fromExtension(message) }
            }
        }
    }

    private func toExtension(_ message: BridgeMessage) {
        let framed = ChromeFraming.frame(message.encoded())
        guard framed.count <= ChromeFraming.maxToChrome + 4 else { return }
        output.lock()
        defer { output.unlock() }
        FileHandle.standardOutput.write(framed)
    }

    private func fromExtension(_ message: BridgeMessage) {
        var message = message
        if message.type == "hello" {
            message.browser = browser
            hello = message
        }
        if socket >= 0, send(message) { return }
        // The app isn't open.
        switch message.type {
        case "hello":
            toExtension(BridgeMessage(type: "app", open: false))
            var changes = message.changes ?? []
            if let local = message.local {
                changes = local.allow.map { BridgeChange(op: .add, kind: .allow, site: $0) }
                    + local.block.map { BridgeChange(op: .add, kind: .block, site: $0) }
                    + local.hide.map { BridgeChange(op: .add, kind: .hide, site: $0.site, selector: $0.selector,
                                                    blockHost: $0.blockHost, created: $0.created) }
                    + changes
            }
            keep(changes)
        case "changes":
            keep(message.changes ?? [])
        case "open":
            openApp(ads: message.what == "ads")
        default:
            break // What it blocked meanwhile isn't kept: the log is the app's, while it runs.
        }
    }

    /// For the app to read when it opens.
    private func keep(_ changes: [BridgeChange]) {
        guard !changes.isEmpty else { return }
        let line = LineFraming.frame(BridgeMessage(type: "changes", browser: browser, changes: changes).encoded())
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = BrowserBridge.pending(in: folder).path
        let fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard fd >= 0 else { return }
        line.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }

    private func openApp(ads: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-b", "com.kevinabouhanna.NetworkMonitor"] + (ads ? ["--args", "-open", "ads"] : [])
        try? process.run()
    }

    // MARK: The app: its socket.

    private func connect() {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return retry() }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(BrowserBridge.socket(in: folder).path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { bytes in
            for (index, byte) in path.prefix(bytes.count - 1).enumerated() { bytes[index] = byte }
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            close(fd)
            return retry()
        }
        socket = fd
        retrying = false
        Thread.detachNewThread { self.readApp(fd) }
        // Said again, without what it already handed over: the app answers with your rules.
        if var hello {
            hello.changes = nil
            hello.local = nil
            _ = send(hello)
        }
    }

    private func retry() {
        guard !retrying else { return }
        retrying = true
        queue.asyncAfter(deadline: .now() + 2) {
            self.retrying = false
            if self.socket < 0 { self.connect() }
        }
    }

    private func send(_ message: BridgeMessage) -> Bool {
        let line = LineFraming.frame(message.encoded())
        let sent = line.withUnsafeBytes { bytes -> Bool in
            var offset = 0
            while offset < bytes.count {
                let count = write(socket, bytes.baseAddress! + offset, bytes.count - offset)
                if count <= 0 { return false }
                offset += count
            }
            return true
        }
        if !sent { lost() }
        return sent
    }

    private func readApp(_ fd: Int32) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(fd, &chunk, chunk.count)
            guard count > 0 else { break }
            buffer.append(chunk, count: count)
            for data in LineFraming.messages(from: &buffer) {
                if let message = BridgeMessage.decode(data) { toExtension(message) }
            }
        }
        queue.async { if self.socket == fd { self.lost() } }
    }

    /// The app quit: the extension is told, and the socket tried again.
    private func lost() {
        guard socket >= 0 else { return }
        close(socket)
        socket = -1
        toExtension(BridgeMessage(type: "app", open: false))
        retry()
    }

    // MARK: Which browser.

    /// The browser that started this host: its parent process, by its app's bundle.
    static func parentBrowser() -> BrowserInfo? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(getppid(), &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let path = String(cString: buffer)
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            if url.pathExtension == "app", let id = Bundle(url: url)?.bundleIdentifier {
                return BrowserInfo(id: id, path: path)
            }
            url.deleteLastPathComponent()
        }
        return nil
    }
}

BrowserHost().run()
