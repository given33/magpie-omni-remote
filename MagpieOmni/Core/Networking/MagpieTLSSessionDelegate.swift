import Foundation
import Security
import CryptoKit

/// 处理 mTLS 连接的两个 TLS 质询：
///  - 服务器要求客户端证书时，出示该连接导入的 identity；
///  - 服务端证书校验时，用 magpie 签发的 CA 作为锚点，并保留主机名校验。
///
/// 所有连接都限制重定向目标。证书指纹与自定义 CA 可选。
final class MagpieTLSSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let material: ClientTLSMaterial?
    private let fingerprint: String?
    private let origin: URL

    init(material: ClientTLSMaterial?, fingerprint: String?, origin: URL) {
        self.material = material
        self.fingerprint = fingerprint
        self.origin = origin
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(allowsRedirect(to:)) == true ? request : nil)
    }

    func allowsRedirect(to target: URL) -> Bool {
        guard target.scheme == origin.scheme, target.host?.lowercased() == origin.host?.lowercased(),
              target.port == origin.port, target.user == nil, target.password == nil else { return false }
        let prefix = MagpieAPIClient.mountPrefix(of: origin.standardized)
        let path = target.standardized.path(percentEncoded: true)
        return prefix.isEmpty || path == prefix || path.hasPrefix(prefix + "/")
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodClientCertificate:
            guard let material else { completionHandler(.performDefaultHandling, nil); return }
            let credential = URLCredential(
                identity: material.identity,
                certificates: [material.clientCertificate],
                persistence: .forSession
            )
            completionHandler(.useCredential, credential)

        case NSURLAuthenticationMethodServerTrust:
            guard let trust = challenge.protectionSpace.serverTrust else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            // 信任锚点加入该连接导入的 CA，同时保留系统根证书：既能直连
            // magpie 自签 CA 的 mTLS，也兼容公共 CA 的反代。质询自带的
            // SSL 策略仍会校验主机名。
            if let material {
                SecTrustSetAnchorCertificates(trust, material.caCertificates as CFArray)
                SecTrustSetAnchorCertificatesOnly(trust, false)
            }
            if let fingerprint {
                guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
                    completionHandler(.cancelAuthenticationChallenge, nil); return
                }
                let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
                guard digest.map({ String(format: "%02x", $0) }).joined() == fingerprint else {
                    completionHandler(.cancelAuthenticationChallenge, nil); return
                }
            }
            var error: CFError?
            if SecTrustEvaluateWithError(trust, &error) {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }

        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
