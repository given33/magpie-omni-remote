import Foundation

/// 单个 magpie 连接的 API 客户端。
///
/// 鉴权：用 Web Key 在配置的目录请求 `?k=` 换取 Cookie `magpie_web_<port>`；
/// 遇 401 自动重新登录并重试。
final class MagpieAPIClient: Sendable {
    let baseURL: URL
    private let key: String
    private let session: URLSession
    private let decoder: JSONDecoder
    private static let userAgent = "MagpieOmni/1.0"

    /// `tlsMaterial` 非空时，会话用专用 delegate 出示客户端证书并以 CA 校验服务端。
    init(
        baseURL: URL, key: String, tlsMaterial: ClientTLSMaterial? = nil, fingerprint: String? = nil,
        sessionFactory: (URLSessionConfiguration, URLSessionDelegate) -> URLSession = {
            URLSession(configuration: $0, delegate: $1, delegateQueue: nil)
        }
    ) {
        self.baseURL = baseURL
        self.key = key
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 12
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpShouldSetCookies = true
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = false
        let delegate = MagpieTLSSessionDelegate(material: tlsMaterial, fingerprint: fingerprint, origin: baseURL)
        self.session = sessionFactory(config, delegate)
        self.decoder = JSONDecoder()
    }

    // MARK: - 鉴权

    static func configured(id: UUID, url: URL, fingerprint: String?) throws -> MagpieAPIClient {
        guard FleetNode.permits(url), fingerprint == nil || url.scheme == "https" else { throw APIError.invalidURL }
        guard let key = KeychainStore.read(for: id.uuidString), !key.isEmpty else { throw APIError.unauthorized }
        let material = try ClientCertificateStore.load(for: id.uuidString).map {
            try ClientCertificateStore.makeTLSMaterial(from: $0, account: id.uuidString)
        }
        return MagpieAPIClient(baseURL: url, key: key, tlsMaterial: material, fingerprint: fingerprint)
    }

    /// Login and API paths are relative to the configured Magpie mount.
    static func mountPrefix(of url: URL) -> String {
        var path = url.path(percentEncoded: true)
        while path.last == "/" { path.removeLast() }
        return path
    }

    private func requestURL(path: String, query: [URLQueryItem] = []) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false), path.hasPrefix("/") else {
            throw APIError.invalidURL
        }
        // Encode the endpoint once without decoding percent escapes in the mount.
        components.path = path
        components.percentEncodedPath = Self.mountPrefix(of: baseURL) + components.percentEncodedPath
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw APIError.invalidURL }
        return url
    }

    func signInRequest(timeout: TimeInterval = 30) throws -> URLRequest {
        let url = try requestURL(path: "/", query: [URLQueryItem(name: "k", value: key)])
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.httpMethod = "GET"
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")

        return request
    }

    func signIn(timeout: TimeInterval = 30) async throws {
        let (_, response) = try await perform(signInRequest(timeout: timeout))
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidURL }

        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            throw APIError.http(status: http.statusCode, message: "")
        }
    }

    /// 当前是否已持有登录 Cookie。
    var hasCookie: Bool {
        hasCookie(in: session.configuration.httpCookieStorage)
    }

    func hasCookie(in storage: HTTPCookieStorage?) -> Bool {
        guard let directory = try? requestURL(path: "/") else { return false }
        let cookies = storage?.cookies(for: directory) ?? []
        return cookies.contains { $0.name.hasPrefix("magpie_web_") }
    }

    // MARK: - 请求

    /// 发送请求并解码为 `T`；遇 401 自动重登一次。
    func send<T: Decodable>(_ endpoint: Endpoint, as type: T.Type = T.self) async throws -> T {
        let data = try await sendData(endpoint)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.from(decodingError: error)
        }
    }

    /// 长耗时请求的解码版本。
    func send<T: Decodable>(_ endpoint: Endpoint, as type: T.Type = T.self, timeout: TimeInterval) async throws -> T {
        let data = try await sendData(endpoint, timeout: timeout)
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError.from(decodingError: error)
        }
    }

    /// 发送请求并返回原始数据；遇 401 自动重登一次。
    func sendData(_ endpoint: Endpoint) async throws -> Data {
        do {
            return try await performAuthorized(endpoint, timeout: nil)
        } catch let error as APIError where error == .unauthorized {
            try await signIn()
            return try await performAuthorized(endpoint, timeout: nil)
        }
    }

    /// 长耗时请求（安装/更新插件、首次下载 Bun 等）。
    /// 单独指定请求超时，避免默认 30 秒提前放弃，而服务器仍在继续执行。
    func sendData(_ endpoint: Endpoint, timeout: TimeInterval) async throws -> Data {
        do {
            return try await performAuthorized(endpoint, timeout: timeout)
        } catch let error as APIError where error == .unauthorized {
            try await signIn()
            return try await performAuthorized(endpoint, timeout: timeout)
        }
    }

    private func performAuthorized(_ endpoint: Endpoint, timeout: TimeInterval?) async throws -> Data {
        let request = try makeRequest(endpoint, timeout: timeout)
        let (data, response) = try await perform(request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidURL }

        switch http.statusCode {
        case 200...299:
            return data
        case 401:
            throw APIError.unauthorized
        case 403:
            throw APIError.forbidden
        default:
            throw APIError.http(status: http.statusCode, message: Self.errorMessage(from: data))
        }
    }

    func makeRequest(_ endpoint: Endpoint, timeout: TimeInterval? = nil) throws -> URLRequest {
        let url = try requestURL(path: endpoint.path, query: endpoint.query)
        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.httpBody = endpoint.body
        if let timeout {
            request.timeoutInterval = timeout
        }
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if endpoint.body != nil {
            request.setValue(endpoint.contentType, forHTTPHeaderField: "Content-Type")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(error.code) {
            throw APIError.offline
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    deinit { session.invalidateAndCancel() }

    private static func errorMessage(from data: Data) -> String {
        struct ErrorEnvelope: Decodable {
            let error: String?
            let detail: String?
        }
        if let obj = try? JSONDecoder().decode(ErrorEnvelope.self, from: data),
           let message = obj.error, !message.isEmpty {
            return message
        }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: - Settings 安全合并写入

    /// 将单个设置项合并到服务端最新的 `/api/settings` 完整 JSON 对象中。
    ///
    /// upstream `POST /api/settings` 通过 `settingsapi.Apply` 解析整份 `settings.Settings`，
    /// 省略的 `settingsapi.Keys` 字段会被重置为零值；因此修改单个字段前必须基于完整配置合并，
    /// 并移除 `settingsJSON` 中仅用于展示且覆盖原字段类型的只读 `proxies` 字段。
    static func mergedSettingsBody<V: Encodable>(baseJSON: Data, key: String, value: V) throws -> Data {
        guard var dict = try JSONSerialization.jsonObject(with: baseJSON) as? [String: Any] else {
            throw APIError.decoding(String(localized: "无法解析当前服务端设置对象"))
        }
        dict.removeValue(forKey: "proxies")
        dict.removeValue(forKey: "gpu")
        let encodedValue = try JSONEncoder().encode(value)
        let jsonValue = try JSONSerialization.jsonObject(with: encodedValue, options: .fragmentsAllowed)
        dict[key] = jsonValue
        return try JSONSerialization.data(withJSONObject: dict)
    }

    /// 基于当前服务端完整设置安全更新单个字段，并返回最新的 `SettingsDTO` 与原始 JSON。
    func patchSettings<V: Encodable & Sendable>(
        key: String,
        value: V,
        baseJSON: Data? = nil
    ) async throws -> (settings: SettingsDTO, rawJSON: Data) {
        let base: Data
        if let baseJSON {
            base = baseJSON
        } else {
            base = try await sendData(.get("/api/settings"))
        }
        let body = try Self.mergedSettingsBody(baseJSON: base, key: key, value: value)
        let responseData = try await sendData(Endpoint(path: "/api/settings", method: .post, body: body))
        do {
            let decoded = try decoder.decode(SettingsDTO.self, from: responseData)
            return (decoded, responseData)
        } catch {
            throw APIError.from(decodingError: error)
        }
    }
}
