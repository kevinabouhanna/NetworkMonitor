import Darwin
import FilterProtocol
import FirewallPolicy
import Foundation
import NetworkExtension

/// Sees every new outbound connection, decides it by the person's rules
/// (#114), and reports it to the app.
///
/// Named `FilterDataProvider` for the Objective-C runtime, which is how the
/// extension's Info.plist (`NEProviderClasses`) names it.
@objc(FilterDataProvider)
final class FilterDataProvider: NEFilterDataProvider {

    /// Which start of the filter this provider is (#1097).
    private var start = 0

    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        let number = FilterRun.shared.started()
        start = number
        // Ask Me resumes held flows through the provider (#129), and a
        // handshake that never completes is let go through it (#196).
        Firewall.shared.provider = self
        HandshakeWatch.shared.provider = self
        // Every outbound flow, so each one passes through `handleNewFlow`.
        let everything = NENetworkRule(remoteNetwork: nil, remotePrefix: 0, localNetwork: nil,
                                       localPrefix: 0, protocol: .any, direction: .outbound)
        let settings = NEFilterSettings(rules: [NEFilterRule(networkRule: everything, action: .filterData)],
                                        defaultAction: .allow)
        apply(settings) { error in
            FilterRun.shared.settled(number, error: error)
            completionHandler(error)
        }
    }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        FlowBytesProbe.reset()
        FilterRun.shared.stopped(start, reason)
        completionHandler()
    }

    /// Blocks only what a rule or the mode says to. Whatever goes wrong in
    /// here, the answer is allow: a filter that fails must never cut the Mac
    /// off.
    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        let verdict = decide(flow)
        // Off unless switched on by hand: the probe's log (#786), or the
        // download trial (#799). Either asks for statistics.
        return FlowBytesProbe.observe(flow, verdict: verdict)
    }

    /// What macOS counted for a flow the probe watches (#786), or one whose
    /// downloads the trial credits (#799).
    override func handle(_ report: NEFilterReport) {
        // macOS reports some closes unasked (a lookup's, whose answer is
        // read): they're logged only while the probe is on, and credited
        // only for flows the trial watches.
        FlowBytesProbe.handle(report)
    }

    private func decide(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        guard let socket = flow as? NEFilterSocketFlow,
              let remote = socket.remoteEndpoint as? NWHostEndpoint else { return .allow() }
        let port = Int(remote.port) ?? 0
        let pid = FlowReport.pid(fromAuditToken: flow.sourceAppAuditToken)
        // Its own encrypted lookups (#291), which nothing may stand in the way of.
        if pid == getpid() { return .allow() }
        // Counted after those: the app is told of every one counted, so it can
        // tell when its reports are what's missing (#1106).
        FilterRun.shared.flow()
        // The system resolver's flows carry the name being looked up, not the
        // server's: 1.1.1.1 read as whatever was last resolved (#196).
        let fromResolver = Self.isResolver(pid)
        let hostname = fromResolver ? nil : socket.remoteHostname
        let report = FlowReport(address: remote.hostname, port: port, hostname: hostname, pid: pid, time: Date())
        // Nameless: read the name from its handshake (#196), decide again with
        // it (#197), and under Ask Me, ask about the site by name (#199). Its
        // report waits for that.
        let transport = fromResolver ? nil : HandshakeWatch.transport(of: socket, address: remote.hostname, port: port)
        let decision = Firewall.shared.decide(socket, address: remote.hostname, port: port, report: report,
                                              deferAsk: transport != nil)
        let paused = !decision.allows && decision.blockedBy == nil && !decision.asks
        if !paused, let transport {
            return HandshakeWatch.shared.watch(socket, transport: transport, report: report, decision: decision)
        }
        AppLink.shared.report(FlowReport(address: report.address, port: port, hostname: report.hostname,
                                         pid: report.pid, time: report.time, blockedBy: decision.blockedBy,
                                         appKey: decision.blockedBy == nil ? nil : decision.appKey))
        // A lookup: read its answer as it comes back, for the aliases in it
        // (#255). Nothing in it is changed or held.
        if decision.allows, Self.isLookup(socket, port: port), Firewall.shared.readsLookups {
            return .filterDataVerdict(withFilterInbound: true, peekInboundBytes: Self.answerPeek,
                                      filterOutbound: false, peekOutboundBytes: 0)
        }
        return decision.verdict
    }

    /// Plain DNS, over UDP or TCP (#321): the kinds whose answers can be read.
    private static func isLookup(_ flow: NEFilterSocketFlow, port: Int) -> Bool {
        port == 53 && (flow.socketType == SOCK_DGRAM || flow.socketType == SOCK_STREAM)
    }

    /// Enough for any answer over UDP.
    private static let answerPeek = 4_096

    /// macOS's DNS resolver, by its process.
    private static func isResolver(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return false }
        return String(cString: buffer) == "/usr/sbin/mDNSResponder"
    }

    // Data is asked for only by `HandshakeWatch`, and only outbound (#196).

    override func handleOutboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int,
                                     readBytes: Data) -> NEFilterDataVerdict {
        let verdict = HandshakeWatch.shared.read(flow, offset: offset, bytes: readBytes)
        // The verdict after a handshake ends the statistics unless it asks
        // again (#754): for a flow the probe watches, whether it's on now or not.
        return FlowBytesProbe.observe(flow, verdict: verdict)
    }

    override func handleOutboundDataComplete(for flow: NEFilterFlow) -> NEFilterDataVerdict {
        HandshakeWatch.shared.finished(flow)
        return FlowBytesProbe.observe(flow, verdict: .allow())
    }

    override func handleInboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int,
                                    readBytes: Data) -> NEFilterDataVerdict {
        // Only lookups ask for inbound data (#255): the first answer, then
        // the rest of the flow goes unread. Over TCP it follows its length,
        // and is read if it came whole (#321).
        guard offset == 0 else { return .allow() }
        if (flow as? NEFilterSocketFlow)?.socketType == SOCK_STREAM {
            var stream = DNSStream()
            stream.append(readBytes).forEach(Firewall.shared.learnLookup)
        } else {
            Firewall.shared.learnLookup(readBytes)
        }
        return .allow()
    }

    override func handleInboundDataComplete(for flow: NEFilterFlow) -> NEFilterDataVerdict {
        HandshakeWatch.shared.finished(flow)
        return .allow()
    }
}
