import CryptoKit
import SwiftUI

/// A closed disk schema. Remote text (including titles, paths and opaque IDs) can contain
/// credentials under *any* key. Only a short digest, a closed category and a Boolean persist.
struct OmniPreviewRow: Codable, Identifiable, Sendable, Equatable {
    enum Kind: Int, Codable, Sendable, CaseIterable {
        case session, project, thread, workflow, pullRequest
        var label: String {
            switch self { case .session: "会话"; case .project: "项目"; case .thread: "线程"; case .workflow: "编排任务"; case .pullRequest: "PR" }
        }
    }
    let kind: Kind
    let fingerprint: UInt64
    let active: Bool
    var id: String { "\(kind.rawValue)-\(fingerprint)" }
    init(_ kind: Kind, id source: String, active: Bool = false) {
        self.kind = kind; self.active = active
        fingerprint = SHA256.hash(data: Data(source.utf8)).prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
    var label: String { kind.label }
}

/// FIFO admission is synchronous, including purge. All filesystem work (also decode, trim
/// and unlink) runs on the serial utility queue. No older save can overtake a revocation.
final class OmniSnapshotCache: Sendable {
    static let shared = OmniSnapshotCache()
    static let rowLimit = 128
    static let writeOptions: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    static let directoryProtection: FileProtectionType = .completeUntilFirstUserAuthentication
    private let queue = DispatchQueue(label: "omni.snapshot.disk", qos: .utility)
    private let directory: URL?
    private let maxFiles: Int
    private let maxBytes = 32 * 1024
    private let writer: @Sendable (Data, URL, Data.WritingOptions) throws -> Void

    init(directory: URL? = nil, maxFiles: Int = 32,
         writer: @escaping @Sendable (Data, URL, Data.WritingOptions) throws -> Void = { try $0.write(to: $1, options: $2) }) {
        self.directory = directory
        self.maxFiles = max(1, maxFiles)
        self.writer = writer
    }
    private var root: URL { directory ?? URL.cachesDirectory.appending(path: "OmniPreview-v1", directoryHint: .isDirectory) }
    private func file(_ node: String) -> URL {
        root.appending(path: SHA256.hash(data: Data(node.utf8)).map { String(format: "%02x", $0) }.joined())
    }
    func load(_ node: String) async -> [OmniPreviewRow]? {
        await withCheckedContinuation { continuation in queue.async { [self] in
            let url = file(node)
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes,
                  let data = try? Data(contentsOf: url), data.count <= maxBytes,
                  let rows = try? JSONDecoder().decode([OmniPreviewRow].self, from: data), rows.count <= Self.rowLimit else {
                continuation.resume(returning: nil); return
            }
            continuation.resume(returning: rows)
        } }
    }
    func save(_ node: String, rows: [OmniPreviewRow]) {
        queue.async { [self] in
            let fm = FileManager.default
            do {
                let data = try JSONEncoder().encode(Array(rows.prefix(Self.rowLimit)))
                guard data.count <= maxBytes else { return }
                try fm.createDirectory(at: root, withIntermediateDirectories: true,
                    attributes: [.protectionKey: Self.directoryProtection])
                let url = file(node)
                let others = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])
                    .filter { $0.lastPathComponent != url.lastPathComponent }.sorted {
                        ((try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) >
                        ((try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
                    }
                for old in others.dropFirst(maxFiles - 1) { try fm.removeItem(at: old) }
                try writer(data, url, Self.writeOptions)
            } catch { /* Cache availability never gates an authenticated connection. */ }
        }
    }
    func purge(_ node: String) { queue.async { [self] in try? FileManager.default.removeItem(at: file(node)) } }
}

@Observable @MainActor final class OmniSnapshotPreview {
    private(set) var rows: [OmniPreviewRow]?
    private var node: String?
    private var revision = UUID()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    func bind(_ key: String?) {
        saveTask?.cancel(); saveTask = nil; rows = nil; node = key; revision = UUID()
        guard let key else { return }; let ticket = revision
        Task {
            let cached = await OmniSnapshotCache.shared.load(key)
            if revision == ticket { rows = cached }
        }
    }
    func update(_ build: @escaping @MainActor () -> [OmniPreviewRow]) {
        guard let node, saveTask == nil else { return }
        revision = UUID()
        saveTask = Task {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            let next = build(); saveTask = nil
            if rows != next { rows = next; OmniSnapshotCache.shared.save(node, rows: next) }
        }
    }
    func purge(_ key: String) {
        if key == node { bind(nil) }
        OmniSnapshotCache.shared.purge(key)
    }
}

/// Offline read-only preview. The closed disk schema keeps only a category, a digest and an
/// activity flag, so the surface summarises counts and status pills instead of printing an
/// opaque digest as if it were a title. The `rows:` initialiser is unchanged so every existing
/// DSH / T3 / Loop call site keeps compiling.
struct OmniPreviewRows: View {
    private struct Bucket: Identifiable { let label: String; let count: Int; var id: String { label } }

    let rows: [OmniPreviewRow]
    var reconnect: (() -> Void)? = nil

    private var activeCount: Int { rows.filter(\.active).count }
    private var buckets: [Bucket] {
        OmniPreviewRow.Kind.allCases.compactMap { kind in
            let count = rows.filter { $0.kind == kind }.count
            return count == 0 ? nil : Bucket(label: kind.label, count: count)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash")
                    .foregroundStyle(MagpieTheme.amber)
                    .accessibilityHidden(true)
                Text(String(localized: "离线 · 上次同步 \(rows.count) 条记录"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(MagpieTheme.textPrimary)
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                MagpieChip(text: String(localized: "进行中 \(activeCount) 条"), icon: "clock", color: MagpieTheme.cyan, selected: activeCount > 0)
                ForEach(buckets) { bucket in
                    MagpieChip(text: "\(bucket.label) \(bucket.count)", color: MagpieTheme.accent)
                }
            }
            if let reconnect {
                Button(String(localized: "重新连接"), action: reconnect)
                    .buttonStyle(MagpiePrimaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .magpieLiquidCard()
        .accessibilityElement(children: .combine)
    }
}

/// 语义别名：横幅内容是「汇总」而非逐行列表。
typealias OmniPreviewSummary = OmniPreviewRows
