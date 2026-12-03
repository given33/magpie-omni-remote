import Foundation

enum LoopAPIError: Error, LocalizedError, Equatable {
    case invalidURL, unauthorized, cursorAhead, invalidState, storage, disconnected, http(Int)
    var errorDescription: String? {
        switch self {
        case .invalidURL: "请输入 HTTPS 节点地址，或使用本机回环 HTTP 地址。"
        case .unauthorized: "鉴权失败，请检查此节点的 Bearer Token。"
        case .cursorAhead: "事件游标超前，正在重新获取快照。"
        case .invalidState: "节点数据不符合 Loop v2 契约。"
        case .storage: "无法保存节点或读取设备凭据。"
        case .disconnected: "事件流已断开。"
        case .http(let code): "状态服务返回 HTTP \(code)。"
        }
    }
}

protocol LoopAPI: Sendable {
    func submitWorkflow(endpoint: LoopEndpointConfig, token: String, title: String, goal: String, kind: LoopWorkflowKind) async throws -> LoopWorkflow
    func fetchSnapshot(endpoint: LoopEndpointConfig, token: String) async throws -> LoopSnapshotDTO
    func streamEvents(endpoint: LoopEndpointConfig, token: String, lastEventID: Int) async throws -> AsyncThrowingStream<LoopSSEEvent, Error>
}

private final class LoopRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct LoopAPIClient: LoopAPI {
    static func validate(_ text: String) throws -> URL {
        guard !text.contains("\\"), let parts = URLComponents(string: text),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.scheme?.lowercased() == "https" || (parts.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1"].contains(host.lowercased())),
              let url = parts.url else { throw LoopAPIError.invalidURL }
        return url
    }

    static func request(endpoint: LoopEndpointConfig, token: String, lastEventID: Int? = nil) throws -> URLRequest {
        let base = try validate(endpoint.url.absoluteString)
        guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw LoopAPIError.unauthorized }
        let url = base.appendingPathComponent(lastEventID == nil ? "api/v1/loop/snapshot" : "api/v1/loop/events")
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(lastEventID == nil ? "application/json" : "text/event-stream", forHTTPHeaderField: "Accept")
        if let lastEventID { request.setValue(String(lastEventID), forHTTPHeaderField: "Last-Event-ID") }
        return request
    }

    private let pool = NodeSessionPool<URLSession>()
    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config, delegate: LoopRedirectGuard(), delegateQueue: nil)
    }

    static func check(_ response: URLResponse, streaming: Bool) throws {
        guard let response = response as? HTTPURLResponse else { throw LoopAPIError.invalidState }
        switch response.statusCode {
        case 200:
            if streaming && response.mimeType != "text/event-stream" { throw LoopAPIError.invalidState }
        case 401: throw LoopAPIError.unauthorized
        case 400 where streaming: throw LoopAPIError.cursorAhead
        default: throw LoopAPIError.http(response.statusCode)
        }
    }

    func submitWorkflow(endpoint: LoopEndpointConfig, token: String, title: String, goal: String, kind: LoopWorkflowKind) async throws -> LoopWorkflow {
        var request = try Self.request(endpoint: endpoint, token: token)
        request.url = endpoint.url.appendingPathComponent("api/v1/loop/workflows")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["title": title, "goal": goal, "kind": kind.rawValue])
        let lease = pool.acquire([endpoint.id.uuidString, endpoint.url.absoluteString], create: makeSession, close: { $0.finishTasksAndInvalidate() })
        let session = lease.value
        defer { withExtendedLifetime(lease) {} }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LoopAPIError.invalidState }
        guard http.statusCode == 201 else { throw LoopAPIError.http(http.statusCode) }
        return try JSONDecoder().decode(LoopWorkflow.self, from: data)
    }

    func fetchSnapshot(endpoint: LoopEndpointConfig, token: String) async throws -> LoopSnapshotDTO {
        let request = try Self.request(endpoint: endpoint, token: token)
        let lease = pool.acquire([endpoint.id.uuidString, endpoint.url.absoluteString], create: makeSession, close: { $0.finishTasksAndInvalidate() })
        let session = lease.value
        defer { withExtendedLifetime(lease) {} }
        let (data, response) = try await session.data(for: request)
        try Self.check(response, streaming: false)
        return try LoopSnapshotDTO.decode(data)
    }

    func streamEvents(endpoint: LoopEndpointConfig, token: String, lastEventID: Int) async throws -> AsyncThrowingStream<LoopSSEEvent, Error> {
        let request = try Self.request(endpoint: endpoint, token: token, lastEventID: lastEventID)
        let lease = pool.acquire([endpoint.id.uuidString, endpoint.url.absoluteString], create: makeSession, close: { $0.finishTasksAndInvalidate() })
        let session = lease.value
        defer { withExtendedLifetime(lease) {} }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            do { try Self.check(response, streaming: true); try Task.checkCancellation() } catch { bytes.task.cancel(); throw error }
            return AsyncThrowingStream(bufferingPolicy: .bufferingOldest(128)) { continuation in
                let reader = Task {
                    defer { bytes.task.cancel(); withExtendedLifetime(lease) {} }
                    do {
                        var parser = LoopSSEParser()
                        for try await byte in bytes {
                            guard let frame = try parser.consume(byte) else { continue }
                            switch continuation.yield(frame) {
                            case .enqueued: continue
                            case .terminated: return
                            default: throw LoopAPIError.disconnected // Resume at the last consumed ID.
                            }
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { @Sendable _ in reader.cancel(); bytes.task.cancel() }
            }
        }
    }
}
