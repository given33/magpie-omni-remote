import CryptoKit
import Foundation

actor MagpiePersistentMediaCache {
  static let shared = MagpiePersistentMediaCache()
  static let maximumFileBytes = 32 * 1024 * 1024

  struct File: Sendable {
    let url: URL
    let mimeType: String?
    let byteLength: Int
  }

  private struct Metadata: Codable {
    let suffix: String
    let mimeType: String?
    let byteLength: Int
    let etag: String?
    let lastModified: String?
    let webID: String?
    let created: Date
  }

  private struct Entry {
    let file: File
    let metadata: Metadata
    let cost: Int
    var accessed: Date
  }

  private struct Pending {
    let id: UUID
    let task: Task<Void, Never>
    var waiters: [UUID: CheckedContinuation<File, Error>]
  }

  private let directory: URL
  private let maximumBytes: Int
  private let manager = FileManager.default
  private var indexed = false
  private var entries: [String: Entry] = [:]
  private var webIndex: [String: String] = [:]
  private var totalBytes = 0
  private var pending: [String: Pending] = [:]

  init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
       .appendingPathComponent("MagpieMediaCache", isDirectory: true), maximumBytes: Int = 512 * 1024 * 1024) {
    self.directory = directory
    self.maximumBytes = maximumBytes
  }

  static func validKey(_ key: String) -> Bool {
    !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && key.utf8.count <= 4096
      && key.rangeOfCharacter(from: .controlCharacters) == nil && !key.contains("\\")
      && !key.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
      && key.range(of: #"%(?:00|2e|5c)"#, options: [.regularExpression, .caseInsensitive]) == nil
  }

  private static func digest(_ namespace: String, _ key: String, web: Bool = false) -> String {
    let input = namespace + (web ? "\0web\0" : "\0native\0") + key
    return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private static let extensions = ["image/png": "png", "image/jpeg": "jpg", "image/webp": "webp",
    "image/gif": "gif", "image/heic": "heic", "image/heif": "heif", "image/avif": "avif",
    "image/svg+xml": "svg", "image/tiff": "tiff", "image/bmp": "bmp", "audio/mpeg": "mp3",
    "audio/mp4": "m4a", "audio/wav": "wav", "audio/aac": "aac", "audio/ogg": "ogg",
    "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm", "application/pdf": "pdf"]

  static func imageName(_ name: String) -> Bool {
    let suffix = (name as NSString).pathExtension.lowercased()
    return suffix == "jpeg" || extensions.contains { $0.key.hasPrefix("image/") && $0.value == suffix }
  }

  private func indexIfNeeded() throws {
    guard !indexed else { return }
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
    for sidecar in files where sidecar.pathExtension == "json" {
      let id = sidecar.deletingPathExtension().lastPathComponent
      guard id.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
        let info = try? sidecar.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
        info.isRegularFile == true, let size = info.fileSize, size <= 8192,
        let data = try? Data(contentsOf: sidecar), let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
        metadata.byteLength > 0, metadata.byteLength <= Self.maximumFileBytes,
        metadata.suffix.range(of: "^[a-z0-9]{1,10}$", options: .regularExpression) != nil, metadata.suffix != "json"
      else { continue }
      let url = directory.appendingPathComponent(id + "." + metadata.suffix)
      let file = File(url: url, mimeType: metadata.mimeType, byteLength: metadata.byteLength)
      guard intact(file) else { continue }
      insert(id, file: file, metadata: metadata, size: size, accessed: info.contentModificationDate ?? .distantPast)
    }
    for url in files where url.lastPathComponent.range(of: #"^[a-f0-9]{64}\.[a-z0-9]{1,10}$"#, options: .regularExpression) != nil {
      let entry = entries[url.deletingPathExtension().lastPathComponent]
      if entry == nil || (url.pathExtension != "json" && entry?.file.url != url) { try? manager.removeItem(at: url) }
    }
    indexed = true
    evict(toFit: 0)
  }

  private func intact(_ file: File) -> Bool {
    let info = try? file.url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
    return info?.isRegularFile == true && info?.isSymbolicLink == false && info?.fileSize == file.byteLength
  }

  private func insert(_ id: String, file: File, metadata: Metadata, size: Int, accessed: Date) {
    let cost = size + file.byteLength
    entries[id] = Entry(file: file, metadata: metadata, cost: cost, accessed: accessed)
    totalBytes += cost
    if let webID = metadata.webID, (entries[webIndex[webID] ?? ""]?.metadata.created ?? .distantPast) < metadata.created {
      webIndex[webID] = id
    }
  }

  private func remove(_ id: String) {
    guard let entry = entries.removeValue(forKey: id) else { return }
    totalBytes -= entry.cost
    if let webID = entry.metadata.webID, webIndex[webID] == id { webIndex.removeValue(forKey: webID) }
    try? manager.removeItem(at: directory.appendingPathComponent(id + ".json"))
    try? manager.removeItem(at: entry.file.url)
  }

  private func evict(toFit cost: Int) {
    guard totalBytes + cost > maximumBytes else { return }
    for (id, _) in entries.sorted(by: { $0.value.accessed < $1.value.accessed }) {
      remove(id)
      if totalBytes + cost <= maximumBytes { break }
    }
  }

  private func lookup(_ id: String) -> Entry? {
    guard var entry = entries[id] else { return nil }
    guard intact(entry.file) else { remove(id); return nil }
    entry.accessed = Date()
    entries[id] = entry
    try? manager.setAttributes([.modificationDate: entry.accessed], ofItemAtPath: directory.appendingPathComponent(id + ".json").path)
    return entry
  }

  func read(namespace: String, key: String) -> File? {
    guard Self.validKey(key) else { return nil }
    try? indexIfNeeded()
    return lookup(Self.digest(namespace, key))?.file
  }

  private func write(_ data: Data, id: String, mimeType: String?, suffix: String, etag: String?,
                     lastModified: String?, webID: String?) throws -> File {
    guard !data.isEmpty, data.count <= Self.maximumFileBytes else { throw MagpieBridgeError.invalidFile }
    try indexIfNeeded()
    let metadata = Metadata(suffix: suffix, mimeType: mimeType, byteLength: data.count, etag: etag,
      lastModified: lastModified, webID: webID, created: Date())
    let encoded = try JSONEncoder().encode(metadata)
    let cost = data.count + encoded.count
    guard encoded.count <= 8192, cost <= maximumBytes else { throw MagpieBridgeError.invalidFile }
    try manager.createDirectory(at: directory, withIntermediateDirectories: true)
    remove(id)
    evict(toFit: cost)
    let url = directory.appendingPathComponent(id + "." + suffix)
    let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    try data.write(to: url, options: options)
    do { try encoded.write(to: directory.appendingPathComponent(id + ".json"), options: options) }
    catch { try? manager.removeItem(at: url); throw error }
    let file = File(url: url, mimeType: mimeType, byteLength: data.count)
    insert(id, file: file, metadata: metadata, size: encoded.count, accessed: metadata.created)
    return file
  }

  func resolve(namespace: String, key: String, webKey: String? = nil,
               download: @escaping @Sendable () async throws -> (File, HTTPURLResponse)) async throws -> File {
    try Task.checkCancellation()
    guard Self.validKey(key) else { throw MagpieBridgeError.invalidRequest }
    if let file = read(namespace: namespace, key: key) { return file }
    let id = Self.digest(namespace, key)
    if let webKey, let response = readWeb(namespace: namespace, key: webKey),
      let mimeType = response.headers["content-type"], let suffix = Self.extensions[mimeType] {
      let webID = Self.digest(namespace, webKey, web: true)
      if let saved = try? write(response.body, id: id, mimeType: mimeType, suffix: suffix,
        etag: response.headers["etag"], lastModified: response.headers["last-modified"], webID: webID) {
        remove(webID)
        return saved
      }
    }
    let waiter = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        if pending[id] != nil {
          pending[id]?.waiters[waiter] = continuation
          return
        }
        let operation = UUID()
        let task = Task {
          let result: Result<File, Error>
          do {
            let (file, response) = try await download()
            if Task.isCancelled {
              try? manager.removeItem(at: file.url)
              throw CancellationError()
            }
            result = .success(persist(file, response: response, namespace: namespace, id: id, webKey: webKey))
          } catch { result = .failure(error) }
          guard pending[id]?.id == operation, let completed = pending.removeValue(forKey: id) else { return }
          for listener in completed.waiters.values { listener.resume(with: result) }
        }
        pending[id] = Pending(id: operation, task: task, waiters: [waiter: continuation])
      }
    } onCancel: { Task { await self.cancel(id, waiter: waiter) } }
  }

  private func cancel(_ id: String, waiter: UUID) {
    guard let listener = pending[id]?.waiters.removeValue(forKey: waiter) else { return }
    if pending[id]?.waiters.isEmpty == true { pending.removeValue(forKey: id)?.task.cancel() }
    listener.resume(throwing: CancellationError())
  }

  private func persist(_ file: File, response: HTTPURLResponse, namespace: String, id: String, webKey: String?) -> File {
    let type = file.mimeType?.lowercased() ?? ""
    guard response.statusCode == 200, file.byteLength <= Self.maximumFileBytes, !type.contains("html"), !type.contains("json"),
      response.value(forHTTPHeaderField: "Content-Range") == nil,
      response.value(forHTTPHeaderField: "Set-Cookie") == nil,
      let data = try? Data(contentsOf: file.url, options: .mappedIfSafe), data.count == file.byteLength else { return file }
    let headers = response.allHeaderFields.reduce(into: [String: String]()) { result, pair in
      if let key = pair.key as? String, let value = pair.value as? String { result[key.lowercased()] = value }
    }
    let media = MagpieProxyHTTPResponse(status: 200, headers: headers, body: data)
    let webID = webKey.flatMap { Self.permitsImage(media) ? Self.digest(namespace, $0, web: true) : nil }
    let original = file.url.pathExtension.lowercased()
    let suffix = Self.extensions[type] ?? (Self.extensions.values.contains(original) ? original : "bin")
    guard let saved = try? write(data, id: id, mimeType: file.mimeType, suffix: suffix, etag: headers["etag"],
      lastModified: headers["last-modified"], webID: webID) else { return file }
    try? manager.removeItem(at: file.url)
    return saved
  }

  static func webKey(_ target: String) -> String? {
    guard target.utf8.count <= 8192, let parts = URLComponents(string: target), parts.scheme == nil,
      parts.host == nil, parts.fragment == nil, MagpieNativeSessionAdapter.canonicalRequestPath(parts.percentEncodedPath),
      parts.percentEncodedPath.range(of: #"^/(api/assets|(?:api/)?attachments)/[^/]+"#, options: .regularExpression) != nil,
      !parts.path.hasPrefix("/api/attachments/upload/"), !parts.path.hasSuffix("/"),
      !(parts.queryItems ?? []).contains(where: {
        ["token", "access_token", "authorization", "cookie", "dpop", "bearer", "wsticket"].contains($0.name.lowercased())
      }) else { return nil }
    return parts.percentEncodedPath + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
  }

  static func permitsImage(_ response: MagpieProxyHTTPResponse) -> Bool {
    guard response.cacheAllowed, response.status == 200, !response.body.isEmpty,
      response.body.count <= maximumFileBytes else { return false }
    let headers = Dictionary(response.headers.map { ($0.key.lowercased(), $0.value.lowercased()) }, uniquingKeysWith: { _, last in last })
    let type = headers["content-type", default: ""].components(separatedBy: ";")[0].trimmingCharacters(in: .whitespaces)
    let control = headers["cache-control", default: ""]
    return type.hasPrefix("image/") && extensions[type] != nil
      && !headers.keys.contains(where: { ["set-cookie", "set-cookie2", "content-range", "authorization", "www-authenticate", "proxy-authenticate", "authentication-info"].contains($0) })
      && !control.contains("no-store") && !control.contains("no-cache") && !control.contains("max-age=0")
      && !headers["vary", default: ""].split(separator: ",").contains(where: { ["*", "authorization", "cookie"].contains($0.trimmingCharacters(in: .whitespaces)) })
  }

  func storeWeb(namespace: String, key: String, response: MagpieProxyHTTPResponse) {
    guard Self.webKey(key) == key, Self.permitsImage(response) else { return }
    let headers = Dictionary(response.headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { _, last in last })
    let type = headers["content-type", default: ""].lowercased().components(separatedBy: ";")[0].trimmingCharacters(in: .whitespaces)
    let id = Self.digest(namespace, key, web: true)
    _ = try? write(response.body, id: id, mimeType: type, suffix: Self.extensions[type] ?? "bin",
      etag: headers["etag"], lastModified: headers["last-modified"], webID: id)
  }

  func readWeb(namespace: String, key: String) -> MagpieProxyHTTPResponse? {
    guard Self.webKey(key) == key else { return nil }
    try? indexIfNeeded()
    guard let id = webIndex[Self.digest(namespace, key, web: true)], let entry = entries[id],
      (0..<3600).contains(Date().timeIntervalSince(entry.metadata.created)), lookup(id) != nil,
      let data = try? Data(contentsOf: entry.file.url, options: .mappedIfSafe), data.count == entry.file.byteLength else { return nil }
    var headers = ["cache-control": "private, max-age=3600", "x-content-type-options": "nosniff"]
    headers["content-type"] = entry.metadata.mimeType
    headers["etag"] = entry.metadata.etag
    headers["last-modified"] = entry.metadata.lastModified
    let response = MagpieProxyHTTPResponse(status: 200, headers: headers, body: data)
    return Self.permitsImage(response) ? response : nil
  }
}
