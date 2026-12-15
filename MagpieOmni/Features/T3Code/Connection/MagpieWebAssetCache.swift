import Foundation
import CryptoKit

actor MagpieWebAssetCache {
    static let shared = MagpieWebAssetCache()
    static let maximumBytes = 64 * 1024 * 1024
    private struct Entry: Codable {
        let namespace: String
        let path: String
        let headers: [String: String]
        let body: Data
    }
    private let directory: URL
    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("t3-web-assets", isDirectory: true)) {
        self.directory = directory
    }
    static func immutablePath(_ path: String) -> Bool {
        path.range(of: #"^/assets/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_.-]+-[A-Za-z0-9_-]{8,}\.(?:js|css|woff2?|svg|png|webp|jpg|jpeg|avif)$"#, options: .regularExpression) != nil
            && !path.contains("..")
    }
    static func permits(_ response: MagpieProxyHTTPResponse) -> Bool {
        guard response.cacheAllowed, response.status == 200, !response.body.isEmpty, response.body.count <= 8 * 1024 * 1024 else { return false }
        let headers = Dictionary(response.headers.map { ($0.key.lowercased(), $0.value.lowercased()) }, uniquingKeysWith: { _, last in last })
        guard !headers.keys.contains(where: { ["set-cookie", "set-cookie2", "authorization", "proxy-authorization", "www-authenticate", "proxy-authenticate", "authentication-info"].contains($0) }),
              !headers["cache-control", default: ""].contains("no-store"),
              !headers["cache-control", default: ""].contains("private"),
              !headers["vary", default: ""].split(separator: ",").contains(where: { ["*", "cookie", "authorization"].contains($0.trimmingCharacters(in: .whitespaces)) }),
              let type = headers["content-type"],
              ["javascript", "text/css", "font/", "application/font", "image/svg+xml", "image/png", "image/webp", "image/jpeg", "image/avif"].contains(where: { type.contains($0) }) else { return false }
        return !type.contains("html") && !type.contains("json")
    }
    private func file(namespace: String, path: String) -> URL {
        let digest = SHA256.hash(data: Data((namespace + "|" + path).utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest + ".json")
    }
    func read(namespace: String, path: String) -> MagpieProxyHTTPResponse? {
        guard Self.immutablePath(path) else { return nil }
        let target = file(namespace: namespace, path: path)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: target.path),
              let size = attrs[.size] as? NSNumber, size.intValue <= 12 * 1024 * 1024,
              let data = try? Data(contentsOf: target), let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.namespace == namespace, entry.path == path else { return nil }
        let response = MagpieProxyHTTPResponse(status: 200, headers: entry.headers, body: entry.body)
        guard Self.permits(response) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
        return response
    }
    func write(namespace: String, path: String, response: MagpieProxyHTTPResponse) {
        guard Self.immutablePath(path), Self.permits(response) else { return }
        let allowed = Set(["content-type", "content-encoding", "etag", "last-modified"])
        let headers = response.headers.filter { allowed.contains($0.key.lowercased()) }
        let entry = Entry(namespace: namespace, path: path, headers: headers, body: response.body)
        guard let data = try? JSONEncoder().encode(entry), data.count <= Self.maximumBytes else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = file(namespace: namespace, path: path)
            var files: [(url: URL, size: Int, accessed: Date)] = []
            for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) where url != target {
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                files.append((url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast))
            }
            var total = files.reduce(data.count) { $0 + $1.size }
            for oldest in files.sorted(by: { $0.accessed < $1.accessed }) where total > Self.maximumBytes {
                try FileManager.default.removeItem(at: oldest.url); total -= oldest.size
            }
            try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { /* Static assets can always fall back to the pinned upstream. */ }
    }
}
