import Foundation

/// Unknown provider-specific payload fields are preserved when a projection changes shape.
public enum T3Value: Codable, Sendable, Equatable {
    case object([String: Self]), array([Self]), string(String), integer(Int64), number(Double), bool(Bool), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int64.self) { self = .integer(i) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([Self].self) { self = .array(a) }
        else { self = .object(try c.decode([String: Self].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .integer(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    public subscript(_ key: String) -> Self { if case .object(let v) = self { return v[key] ?? .null }; return .null }
    public var text: String? { if case .string(let s) = self { return s }; return nil }
    public var list: [Self] { if case .array(let a) = self { return a }; return [] }
    public func decode<T: Decodable>(_ type: T.Type) throws -> T { try JSONDecoder().decode(type, from: JSONEncoder().encode(self)) }
}
extension T3Value: ExpressibleByStringLiteral, ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(dictionaryLiteral elements: (String, Self)...) { self = .object(Dictionary(elements, uniquingKeysWith: { _, latest in latest })) }
    public init(arrayLiteral elements: Self...) { self = .array(elements) }
}

/// The Effect RPC transport uses decimal request IDs encoded as strings and permits frame batches.
public struct T3RPCFrame: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case Request, Ping, Pong, Ack, Interrupt, Eof, Chunk, Exit, Defect, ClientProtocolError }
    public struct Result: Codable, Sendable, Equatable { public let _tag: String, value: T3Value?, cause: T3Value? }
    public let _tag: Kind, id: String?, requestId: String?, tag: String?, payload: T3Value?, headers: [[String]]?, values: [T3Value]?, exit: Result?
    public init(_ kind: Kind, id: String? = nil, requestId: String? = nil, method: T3Method? = nil, payload: T3Value? = nil) {
        _tag = kind; self.id = id; self.requestId = requestId; tag = method?.rawValue; self.payload = payload
        headers = kind == .Request ? [] : nil; values = nil; exit = nil
    }
    private enum CodingKeys: String, CodingKey { case _tag, id, requestId, tag, payload, headers, values, exit }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func identifier(_ key: CodingKeys) throws -> String? {
            guard c.contains(key) else { return nil }
            if let s = try? c.decode(String.self, forKey: key) { return s }
            return String(try c.decode(UInt64.self, forKey: key))
        }
        _tag = try c.decode(Kind.self, forKey: ._tag)
        id = try identifier(.id); requestId = try identifier(.requestId)
        tag = try c.decodeIfPresent(String.self, forKey: .tag)
        payload = try c.decodeIfPresent(T3Value.self, forKey: .payload)
        headers = try c.decodeIfPresent([[String]].self, forKey: .headers)
        values = try c.decodeIfPresent([T3Value].self, forKey: .values)
        exit = try c.decodeIfPresent(Result.self, forKey: .exit)
    }
    public static func frames(_ bytes: Data) throws -> [Self] {
        let decoder = JSONDecoder()
        if let batch = try? decoder.decode([Self].self, from: bytes) { return batch }
        return [try decoder.decode(Self.self, from: bytes)]
    }
}

public struct T3Project: Codable, Sendable, Identifiable {
    public var id, title, workspaceRoot: String
    public var defaultModelSelection: T3Value?
}
public struct T3ThreadSummary: Codable, Sendable, Identifiable {
    public let id, projectId, title: String
    public let branch, worktreePath, status, settledAt, archivedAt, activeRunId, activityRunStatus: String?
    public let linkedPullRequest, branchPullRequest, modelSelection: T3Value?
    public let pullRequests: [T3Value]?
    public let pinnedAt, pinOrderKey, createdAt, updatedAt, lastVisitedAt, latestRunId: String?
    public let runtimeMode, interactionMode, providerInstanceId: String?
    public let latestVisibleMessage, pendingRuntimeRequest: T3Value?
    public let pendingBackgroundTasks: [T3Value]?
    public var badge: String { settledAt != nil ? "Settled" : (activityRunStatus ?? status ?? "idle") }
}
public struct T3Message: Codable, Sendable, Identifiable {
    public let id, role, text: String
    public let runId, createdAt, updatedAt: String?
    public let attachments: [T3Value]?
}
public struct T3Activity: Codable, Sendable, Identifiable {
    public let id, kind: String
    public let status, title, runId, parentNodeId, startedAt, completedAt: String?
}
public struct NativeChildWork: Codable, Sendable, Identifiable {
    public let conversationId, role, prompt: String
    public let steps: [T3Value]?, truncated: Bool
    public var id: String { conversationId }
}
public struct T3PendingRequest: Codable, Sendable, Identifiable {
    public let id, kind, status: String
    public let payload, responseCapability: T3Value?
}
public struct T3ThreadProjection: Codable, Sendable {
    public private(set) var messages: [T3Message]
    private var messageIndex: [String: Int]?
    private enum CodingKeys: String, CodingKey {
        case messages, thread, nodes, runtimeRequests, checkpoints, subagents, visibleTurnItems, plans, runs, turnItems
    }
    public mutating func apply(_ updates: [T3Message]) {
        if messageIndex == nil {
            messageIndex = Dictionary(messages.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        }
        for message in updates {
            if let i = messageIndex?[message.id] { messages[i] = message }
            else { messageIndex?[message.id] = messages.count; messages.append(message) }
        }
    }
    public func updating(_ message: T3Message) -> Self {
        var next = self
        next.apply([message])
        return next
    }
    public let thread: T3ThreadSummary, nodes: [T3Activity], runtimeRequests: [T3PendingRequest]
    public let checkpoints, subagents, visibleTurnItems: [T3Value]
    public let plans, runs, turnItems: [T3Value]?
}
public struct T3DiffHunk: Codable, Sendable { public let header: String; public var lines: [String] }
public struct T3DiffFile: Codable, Sendable {
    public var path: String; public var hunks: [T3DiffHunk]
    public var additions: Int { hunks.flatMap(\.lines).filter { $0.hasPrefix("+") && !$0.hasPrefix("+++") }.count }
    public var deletions: Int { hunks.flatMap(\.lines).filter { $0.hasPrefix("-") && !$0.hasPrefix("---") }.count }
    public var changeKind: String {
        let metadata = hunks.flatMap(\.lines)
        if metadata.contains(where: { $0.hasPrefix("new file mode") }) { return "A" }
        if metadata.contains(where: { $0.hasPrefix("deleted file mode") }) { return "D" }
        return "M"
    }
    public static func parse(_ patch: String) -> [Self] {
        var files: [Self] = []
        for line in patch.components(separatedBy: "\n") {
            if line.hasPrefix("diff --git ") || files.isEmpty {
                files.append(Self(path: line.hasPrefix("diff --git ") ? String(line.dropFirst(11)) : "Diff", hunks: []))
            }
            let i = files.count - 1
            if line.hasPrefix("+++ b/") { files[i].path = String(line.dropFirst(6)) }
            else if line.hasPrefix("--- a/"), files[i].path.hasPrefix("a/") { files[i].path = String(line.dropFirst(6)) }
            if line.hasPrefix("@@") || files[i].hunks.isEmpty { files[i].hunks.append(.init(header: line, lines: [])) }
            else { let j = files[i].hunks.count - 1; files[i].hunks[j].lines.append(line) }
        }
        return files
    }
}
public struct T3TerminalSession: Codable, Sendable { public let threadId, terminalId, status, history: String }
public struct T3ServerConfig: Codable, Sendable {
    public let cwd: String, providers: [T3Value], environment: T3Value
    public let shellOlderSettled: Bool?
}
extension T3Value {
    public var prettyText: String {
        if let text { return text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}


extension T3ThreadProjection {
    /// AppThread has no activeRunId; it is derived from runs in a full projection.
    public var activeRunID: String? {
        (runs ?? []).last { ["preparing", "starting", "running", "waiting"].contains($0["status"].text ?? "") }?["id"].text ?? thread.activeRunId
    }
}
