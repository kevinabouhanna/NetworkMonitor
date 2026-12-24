import Foundation

/// AdGuard Home (#1062), read through its own interface, as its web page is:
/// `openapi/openapi.yaml` in its repository. It's a program of its own, and
/// nothing of it is in the app.
public final class AdGuardHome: HomeBlocker {
    private let address: HomeAddress
    private let authorization: String
    private let session: URLSession
    /// More than a page of a thousand lookups ever is.
    static let largestAnswer = 32 << 20

    public init(address: HomeAddress, user: String, password: String, timeout: TimeInterval = 8) {
        self.address = address
        authorization = "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
        // Nothing of it is written to disk, and no proxy sees it.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 3
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.connectionProxyDictionary = [:]
        session = URLSession(configuration: configuration, delegate: Redirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// Never followed: the password is for this address only.
    private final class Redirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    // MARK: What it's asked

    public func status() async throws -> HomeStatus {
        struct Answer: Decodable {
            let version: String
            let dns_port: Int
            let protection_enabled: Bool
        }
        let data = try await get("status")
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            // JSON of some other kind, or a web page: not one at all.
            throw HomeError.notABlocker
        }
        return HomeStatus(version: answer.version, isBlocking: answer.protection_enabled)
    }

    public func keepsLog() async throws -> Bool {
        struct Answer: Decodable { let enabled: Bool }
        do {
            return try decode(Answer.self, await get("querylog/config")).enabled
        } catch HomeError.notABlocker {
            // What older versions call it.
            return try decode(Answer.self, await read("querylog_info")).enabled
        }
    }

    public func namedDevices() async throws -> [String: [String]] {
        struct Device: Decodable { let name: String; let ids: [String]? }
        struct Answer: Decodable { let clients: [Device]? }
        let devices = try decode(Answer.self, await read("clients")).clients ?? []
        return Dictionary(devices.map { ($0.name, $0.ids ?? []) }, uniquingKeysWith: +)
    }

    public func log(olderThan: String?, limit: Int) async throws -> HomeLogPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let olderThan { query.append(URLQueryItem(name: "older_than", value: olderThan)) }
        return try Self.page(await read("querylog", query))
    }

    static func page(_ data: Data) throws -> HomeLogPage {
        struct Client: Decodable { let name: String? }
        struct Question: Decodable { let name: String? }
        struct Item: Decodable {
            let time: String
            let client: String?
            let client_info: Client?
            let question: Question?
            let reason: String?
        }
        struct Answer: Decodable { let data: [Item]?; let oldest: String? }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data), let items = answer.data else {
            throw HomeError.unreadable
        }
        let lookups = items.compactMap { item -> HomeLookup? in
            guard let time = LogTime(item.time), let device = item.client, !device.isEmpty,
                  let site = item.question?.name, !site.isEmpty else { return nil }
            return HomeLookup(time: time, device: device, name: item.client_info?.name ?? "",
                              site: site.lowercased(), outcome: isBlocked(item.reason ?? "") ? .blocked : .opened)
        }
        // A page of lines none of which can be read is a version that writes
        // them another way, not a quiet home.
        if !items.isEmpty, !items.contains(where: { LogTime($0.time) != nil && $0.client != nil }) { throw HomeError.unreadable }
        return HomeLogPage(lookups: lookups, older: items.isEmpty ? nil : answer.oldest.flatMap { $0.isEmpty ? nil : $0 })
    }

    /// Every `Filtered…` reason is a site refused, but for safe search,
    /// which opens another address in its place.
    static func isBlocked(_ reason: String) -> Bool {
        reason.hasPrefix("Filtered") && reason != "FilteredSafeSearch"
    }

    // MARK: Asking

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw HomeError.unreadable }
    }

    /// For what's asked once it has said what it is: a page it hasn't got is
    /// a version the app doesn't know, not another program.
    private func read(_ path: String, _ query: [URLQueryItem] = []) async throws -> Data {
        do { return try await get(path, query) } catch HomeError.notABlocker { throw HomeError.unreadable }
    }

    private func get(_ path: String, _ query: [URLQueryItem] = []) async throws -> Data {
        var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: false)!
        parts.path = "/control/" + path
        if !query.isEmpty {
            parts.queryItems = query
            // A time zone's + would be read as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: parts.url!)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot, .secureConnectionFailed:
                throw HomeError.untrustedCertificate
            case .badServerResponse, .cannotParseResponse: throw HomeError.notABlocker
            default: throw HomeError.noAnswer
            }
        }
        guard let answer = response as? HTTPURLResponse, data.count <= Self.largestAnswer else { throw HomeError.unreadable }
        switch answer.statusCode {
        case 200: return data
        case 401, 403: throw HomeError.wrongPassword
        case 429: throw HomeError.tooManyTries
        case 300..<400:
            let to = answer.value(forHTTPHeaderField: "Location") ?? ""
            throw !address.isEncrypted && to.hasPrefix("https://") ? HomeError.movedToHTTPS : HomeError.notABlocker
        case 500...: throw HomeError.noAnswer
        default: throw HomeError.notABlocker
        }
    }
}
