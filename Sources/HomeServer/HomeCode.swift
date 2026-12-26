import CryptoKit
import Foundation
import Security

/// The code a Linux PC shows once AdGuard Home is on it (#1065), as
/// `Linux/home-server.sh` makes it: the PC's address, a secret, and a byte that
/// tells a mistyped one.
///
/// The secret does two things. The password comes from it, so nobody types
/// one. And it proves the certificate: its name is a hash of its public key
/// with the secret, so the Mac knows the PC that showed the code from anything
/// else that answers there, without asking a company to vouch for it.
public struct HomeCode: Equatable {
    public static let user = "networkmonitor"
    static let port = 47053

    public let address: HomeAddress
    /// The PC's number, for the home's devices and the router.
    public let host: String
    /// As it's shown and kept: groups of four.
    public let text: String
    private let secret: String

    /// Nil when it isn't one, or a letter is wrong.
    public init?(_ typed: String) {
        // Neither 0 nor 1 is ever in one.
        let letters = typed.uppercased().map { $0 == "0" ? "O" : $0 == "1" ? "I" : $0 }
            .filter { !$0.isWhitespace && !"-–—".contains($0) }
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        guard letters.count == 24 else { return nil }
        var bytes: [UInt8] = [], held = 0, bits = 0
        for letter in letters {
            guard let value = alphabet.firstIndex(of: letter) else { return nil }
            held = held << 5 | value
            bits += 5
            if bits >= 8 {
                bits -= 8
                bytes.append(UInt8(held >> bits & 0xFF))
                held &= 1 << bits - 1
            }
        }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        guard Self.hash("check:" + hex.prefix(28)).prefix(2) == hex.suffix(2) else { return nil }
        host = bytes.prefix(4).map(String.init).joined(separator: ".")
        secret = String(hex.dropFirst(8).prefix(20))
        guard case .success(let address) = HomeAddress.read("https://\(host):\(Self.port)"),
              // Only ever a number at home.
              case .success = HomeAddress.read(host) else { return nil }
        self.address = address
        text = stride(from: 0, to: 24, by: 4).map { String(letters[$0..<$0 + 4]) }.joined(separator: "-")
    }

    public var password: String { String(Self.hash("password:" + secret).prefix(32)) }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data("networkmonitor-1:\(text)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Whether this certificate was made on the PC that showed the code.
    public func made(_ certificate: SecCertificate) -> Bool {
        var name: CFString?
        guard SecCertificateCopyCommonName(certificate, &name) == errSecSuccess, let name = name as String?,
              let key = SecCertificateCopyKey(certificate),
              let point = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return false }
        return name == Self.hash("certificate:\(secret):" + point.map { String(format: "%02x", $0) }.joined())
    }
}
