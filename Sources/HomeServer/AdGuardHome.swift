import Foundation

/// AdGuard Home (#1062), read through its own interface, as its web page is:
/// `openapi/openapi.yaml` in its repository. It's a program of its own, and
/// nothing of it is in the app.
public final class AdGuardHome: HomeControl {
    private let address: HomeAddress
    private let authorization: String
    private let session: URLSession
    private let certificates: Guard
    /// More than a page of a thousand lookups ever is.
    static let largestAnswer = 32 << 20

    /// One set up with a code, known by its certificate.
    public convenience init(code: HomeCode, timeout: TimeInterval = 8) {
        self.init(address: code.address, user: HomeCode.user, password: code.password, code: code, timeout: timeout)
    }

    public convenience init(address: HomeAddress, user: String, password: String, timeout: TimeInterval = 8) {
        self.init(address: address, user: user, password: password, code: nil, timeout: timeout)
    }

    private init(address: HomeAddress, user: String, password: String, code: HomeCode?, timeout: TimeInterval) {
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
        certificates = Guard(code: code)
        session = URLSession(configuration: configuration, delegate: certificates, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    /// The password is for one server only.
    private final class Guard: NSObject, URLSessionTaskDelegate {
        private let code: HomeCode?
        private let lock = NSLock()
        private var refused = false
        init(code: HomeCode?) { self.code = code }

        /// Whether a failed connection says something about the certificate. A PC
        /// that's shutting down hangs up halfway, and macOS calls that the same.
        var isAboutCertificate: Bool {
            lock.lock()
            defer { lock.unlock() }
            return code == nil || refused
        }

        private func note(_ refused: Bool) {
            lock.lock()
            defer { lock.unlock() }
            self.refused = refused
        }

        /// With a code, the certificate has to be that PC's own, whatever macOS
        /// thinks of it. Without one, macOS decides.
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard let code, challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
                return completionHandler(.performDefaultHandling, nil)
            }
            guard let trust = challenge.protectionSpace.serverTrust,
                  let own = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first, code.made(own) else {
                note(true)
                return completionHandler(.rejectProtectionSpace, nil)
            }
            note(false)
            completionHandler(.useCredential, URLCredential(trust: trust))
        }

        /// Never followed.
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
            let protection_disabled_duration: Double?
        }
        let data = try await get("status")
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else {
            // JSON of some other kind, or a web page: not one at all.
            throw HomeError.notABlocker
        }
        return HomeStatus(version: answer.version, isBlocking: answer.protection_enabled,
                          // To the second, or it'd be another time at each reading.
                          pausedUntil: answer.protection_enabled ? nil : answer.protection_disabled_duration.flatMap {
                              $0 > 0 ? Date(timeIntervalSince1970: (Date().timeIntervalSince1970 + $0 / 1000).rounded()) : nil
                          })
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

    // MARK: What it's told (#1063)

    public func rules() async throws -> [String] {
        let answer = try object(await read("filtering/status"))
        // No such list isn't an empty one: writing over it would lose it.
        guard let rules = answer["user_rules"] else { throw HomeError.unreadable }
        if rules is NSNull { return [] }
        guard let rules = rules as? [String] else { throw HomeError.unreadable }
        return rules
    }

    public func setRules(_ rules: [String]) async throws { try await send("filtering/set_rules", ["rules": rules]) }

    public func isFiltering(_ device: String) async throws -> Bool {
        if let client = try await clients().first(where: { $0["name"] as? String == device }),
           client["use_global_settings"] as? Bool == false {
            return client["filtering_enabled"] as? Bool ?? true
        }
        return try object(await read("filtering/status"))["enabled"] as? Bool ?? true
    }

    public func isBlocked(_ site: String, for address: String) async throws -> Bool {
        struct Answer: Decodable { let reason: String }
        let query = [URLQueryItem(name: "name", value: site), URLQueryItem(name: "client", value: address)]
        return Self.isBlocked(try decode(Answer.self, await read("filtering/check_host", query)).reason)
    }

    public func pause(for seconds: TimeInterval) async throws {
        try await send("protection", ["enabled": false, "duration": Int(seconds * 1000)])
    }

    public func resume() async throws { try await send("protection", ["enabled": true]) }

    public func services() async throws -> HomeServices {
        struct Service: Decodable { let id: String; let name: String }
        struct Answer: Decodable { let blocked_services: [Service] }
        let all = try decode(Answer.self, await read("blocked_services/all")).blocked_services
        var own: [String: Set<String>] = [:]
        for client in try await clients() where client["use_global_blocked_services"] as? Bool == false {
            if let name = client["name"] as? String { own[name] = Set(client["blocked_services"] as? [String] ?? []) }
        }
        let home = try object(await read("blocked_services/get"))
        return HomeServices(all: all.map { HomeService(id: $0.id, name: $0.name) }
                                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
                            everywhere: Set(home["ids"] as? [String] ?? []), own: own)
    }

    /// Its own setting rather than rules: one service can be 443 of them, and
    /// the server keeps them current.
    public func setService(_ id: String, blocked: Bool, for who: HomeWho) async throws {
        var home = try object(await read("blocked_services/get"))
        let everywhere = home["ids"] as? [String] ?? []
        func changed(_ ids: [String]) -> [String] { ids.filter { $0 != id } + (blocked ? [id] : []) }
        switch who {
        case .everyDevice:
            // The home's list doesn't reach a device with one of its own.
            let own = try await clients().filter { $0["use_global_blocked_services"] as? Bool == false }
            let before = home
            home["ids"] = changed(everywhere)
            var done: [[String: Any]] = []
            do {
                try await send("blocked_services/update", home, method: "PUT")
                for var client in own {
                    done.append(client)
                    client["blocked_services"] = changed(client["blocked_services"] as? [String] ?? [])
                    try await update(client, named: client["name"] as? String ?? "")
                }
            } catch {
                // All of the home or none of it.
                let undo = done
                await Task.detached {
                    try? await self.send("blocked_services/update", before, method: "PUT")
                    for client in undo { try? await self.update(client, named: client["name"] as? String ?? "") }
                }.value
                throw error
            }
        case .device(let name):
            guard var client = try await clients().first(where: { $0["name"] as? String == name }) else { throw HomeError.refused }
            if client["use_global_blocked_services"] as? Bool != false {
                client["blocked_services"] = everywhere
                client["blocked_services_schedule"] = home["schedule"]
            }
            let ids = changed(client["blocked_services"] as? [String] ?? [])
            client["blocked_services"] = ids
            // The same as the home's again: it follows the home's again.
            client["use_global_blocked_services"] = Set(ids) == Set(everywhere)
                && (client["blocked_services_schedule"] as? NSDictionary) == (home["schedule"] as? NSDictionary)
            try await update(client, named: name)
        }
    }

    public func setName(_ name: String, of device: String, at address: String) async throws {
        if var client = try await clients().first(where: { $0["name"] as? String == device }) {
            client["name"] = name
            try await update(client, named: device)
        } else {
            try await send("clients/add", ["name": name, "ids": [address], "use_global_settings": true, "use_global_blocked_services": true])
        }
    }

    /// Whole, as the server gave them: what the app doesn't know goes back
    /// with what it changes.
    private func clients() async throws -> [[String: Any]] {
        try object(await read("clients"))["clients"] as? [[String: Any]] ?? []
    }

    private func update(_ client: [String: Any], named name: String) async throws {
        try await send("clients/update", ["name": name, "data": client])
    }

    private func object(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw HomeError.unreadable }
        return object
    }

    private func send(_ path: String, _ body: [String: Any], method: String = "POST") async throws {
        let data = try JSONSerialization.data(withJSONObject: body)
        do { _ = try await get(path, body: data, method: method) } catch HomeError.notABlocker { throw HomeError.unreadable }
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

    private func get(_ path: String, _ query: [URLQueryItem] = [], body: Data? = nil, method: String = "GET") async throws -> Data {
        var parts = URLComponents(url: address.url, resolvingAgainstBaseURL: false)!
        parts.path = "/control/" + path
        if !query.isEmpty {
            parts.queryItems = query
            // A time zone's + would be read as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: parts.url!)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = method
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
                 .serverCertificateHasUnknownRoot, .secureConnectionFailed:
                throw certificates.isAboutCertificate ? HomeError.untrustedCertificate : HomeError.noAnswer
            case .badServerResponse, .cannotParseResponse: throw HomeError.notABlocker
            default: throw HomeError.noAnswer
            }
        }
        guard let answer = response as? HTTPURLResponse, data.count <= Self.largestAnswer else { throw HomeError.unreadable }
        switch answer.statusCode {
        case 200: return data
        case 400 where body != nil, 422 where body != nil: throw HomeError.refused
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
