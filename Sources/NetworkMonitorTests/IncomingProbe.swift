import Foundation
import NetworkMonitorCore

/// Prints, once the time is up, what the app's own stream counted over
/// connections others opened and over all of them, a line each, for
/// Scripts/incoming-vm.sh to hold against what it really sent (#955).
func runIncomingProbe(seconds: Double) {
    let stream = NettopStream()
    let lock = NSLock()
    var incoming: [String: ByteCounts] = [:], servers: [String: ByteCounts] = [:], samples = 0
    stream.onSample = { rows in
        lock.lock()
        defer { lock.unlock() }
        samples += 1
        if samples == 1 { print("ready") }
        for row in rows {
            for (peer, bytes) in row.incoming {
                incoming["\(row.processName) \(peer.address) \(peer.port) \(peer.isLocal ? "own" : "internet")",
                         default: ByteCounts(bytesIn: 0, bytesOut: 0)] += bytes
            }
            for (address, bytes) in row.servers {
                servers["\(row.processName) \(address)", default: ByteCounts(bytesIn: 0, bytesOut: 0)] += bytes
            }
        }
    }
    stream.start()
    RunLoop.main.run(until: Date() + seconds)
    stream.stop()
    lock.lock()
    for (key, bytes) in incoming { print("incoming \(key) \(bytes.bytesIn) \(bytes.bytesOut)") }
    for (key, bytes) in servers { print("server \(key) \(bytes.bytesIn) \(bytes.bytesOut)") }
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    print("samples \(samples) cpu \(Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1e6)")
}
