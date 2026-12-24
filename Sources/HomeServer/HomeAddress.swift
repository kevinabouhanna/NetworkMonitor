import Foundation

/// Where the home's blocker answers (#1062), as someone types it:
/// `192.168.1.20`, `192.168.1.20:3000`, or a whole address with http or https.
///
/// The password goes with every question, so a plain http address is taken only
/// when it can be nowhere but at home: a private number, or a name only the
/// home's network knows. Anywhere else needs https.
public struct HomeAddress: Equatable {
    public enum Problem: Error, Equatable {
        case notAnAddress
        /// Outside the home, or it could be: only over https.
        case needsEncryption
        /// A name such as `server.lan`, which macOS allows only over https.
        case useNumber
    }

    /// The scheme, host and port, with nothing after them.
    public let url: URL

    public var isEncrypted: Bool { url.scheme == "https" }
    public var host: String { url.host ?? "" }
    /// On this Mac itself: what's sent there crosses no network.
    public var isThisMac: Bool { ["localhost", "::1", "[::1]"].contains(host) || host.hasPrefix("127.") }
    /// As shown back: without http://, which nobody types.
    public var shown: String {
        let whole = url.absoluteString
        return isEncrypted ? whole : String(whole.dropFirst("http://".count))
    }

    public static func read(_ typed: String) -> Result<HomeAddress, Problem> {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return .failure(.notAnAddress) }
        if !text.contains("://") { text = "http://" + text }
        guard let parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = parts.host?.lowercased(), !host.isEmpty,
              parts.port.map({ (1...65535).contains($0) }) ?? true else { return .failure(.notAnAddress) }
        let place = Place(host)
        if place == .invalid { return .failure(.notAnAddress) }
        if scheme == "http" {
            if place == .homeName { return .failure(.useNumber) }
            guard place == .home else { return .failure(.needsEncryption) }
        }
        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = host
        clean.port = parts.port
        guard let url = clean.url else { return .failure(.notAnAddress) }
        return .success(HomeAddress(url: url))
    }

    private enum Place {
        case home, homeName, elsewhere, invalid

        init(_ host: String) {
            let bare = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            var four = in_addr(), six = in6_addr()
            if inet_pton(AF_INET, bare, &four) == 1 {
                let bytes = withUnsafeBytes(of: &four) { Array($0) }
                switch (bytes[0], bytes[1]) {
                case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31): self = .home
                default: self = .elsewhere
                }
            } else if inet_pton(AF_INET6, bare, &six) == 1 {
                let bytes = withUnsafeBytes(of: &six) { Array($0) }
                let isLoopback = bytes.dropLast().allSatisfy { $0 == 0 } && bytes[15] == 1
                self = isLoopback || bytes[0] & 0xFE == 0xFC || (bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80)
                    ? .home : .elsewhere
            } else if !bare.contains(".") {
                // Other ways to write a number (3232235796, 0xC0A80114) would
                // hide where they lead.
                self = bare.contains(":") || bare.allSatisfy(\.isNumber) || bare.hasPrefix("0x") ? .invalid : .home
            } else if bare.hasSuffix(".local") {
                self = .home
            } else if [".lan", ".home", ".home.arpa", ".internal"].contains(where: bare.hasSuffix) {
                self = .homeName
            } else {
                // "10.1" and "0xA.0.0.1" are numbers too, to some resolvers.
                let last = bare.split(separator: ".").last ?? ""
                self = last.first?.isLetter == true ? .elsewhere : .invalid
            }
        }
    }
}
