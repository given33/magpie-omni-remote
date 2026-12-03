import Foundation

// MARK: - 环境变量校验与解析工具

enum LibraryEnvValidator {
    static let maxNameLength = 128
    static let maxValueLength = 8192

    /// 对齐 upstream `library/env.go`：`^[A-Za-z_][A-Za-z0-9_]*$`，最长 128 字符。
    static func isValidName(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= maxNameLength else { return false }
        var scalars = trimmed.unicodeScalars.makeIterator()
        guard let first = scalars.next(), isEnvStart(first) else { return false }
        while let next = scalars.next() {
            if !isEnvBody(next) { return false }
        }
        return true
    }

    static func isValidValue(_ raw: String) -> Bool {
        !raw.contains("\0") && raw.utf8.count <= maxValueLength
    }

    /// 解析单行或多行 `.env` 文本（支持 `export KEY=VAL`、引号包裹与转义、引号外行尾 `#` 注释剥离及同名键覆盖去重）。
    static func parseEnvLines(_ text: String) -> [(key: String, value: String)] {
        var results: [(key: String, value: String)] = []
        var indexByKey: [String: Int] = [:]
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        for line in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if trimmed.hasPrefix("export"),
               let afterExport = trimmed.dropFirst("export".count).first,
               afterExport.isWhitespace {
                trimmed = String(trimmed.dropFirst("export".count)).trimmingCharacters(in: .whitespaces)
            }
            guard let eq = trimmed.firstIndex(of: "=") else { continue }
            let key = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
            guard isValidName(key) else { continue }
            guard let val = parseEnvValue(trimmed[trimmed.index(after: eq)...]),
                  isValidValue(val) else { continue }
            if let existingIdx = indexByKey[key] {
                results[existingIdx] = (key: key, value: val)
            } else {
                indexByKey[key] = results.count
                results.append((key: key, value: val))
            }
        }
        return results
    }

    /// 引号感知的值解析：
    /// - 双引号：扫描未转义闭合 `"`，支持 `\"`、`\\`、`\n`、`\r`、`\t`，闭合引号后仅允许空白与 `#...` 注释；
    /// - 单引号：原样保留引号内所有字符（含 `#` 与反斜杠），闭合引号后仅允许空白与 `#...` 注释；
    /// - 无引号：若以 `#` 开头视为空值注释，否则在空白后遇到 `#` 剥离行尾注释并去除首尾空白。
    private static func parseEnvValue(_ rawValue: Substring) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") {
            return ""
        }

        if trimmed.hasPrefix("\"") {
            var output = ""
            var escaped = false
            var idx = trimmed.index(after: trimmed.startIndex)
            while idx < trimmed.endIndex {
                let ch = trimmed[idx]
                if escaped {
                    switch ch {
                    case "\"": output.append("\"")
                    case "\\": output.append("\\")
                    case "n": output.append("\n")
                    case "r": output.append("\r")
                    case "t": output.append("\t")
                    default:
                        output.append("\\")
                        output.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    let trailing = trimmed[trimmed.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                    guard trailing.isEmpty || trailing.hasPrefix("#") else { return nil }
                    return output
                } else {
                    output.append(ch)
                }
                idx = trimmed.index(after: idx)
            }
            return nil
        }

        if trimmed.hasPrefix("'") {
            let contentStart = trimmed.index(after: trimmed.startIndex)
            guard let closeIdx = trimmed[contentStart...].firstIndex(of: "'") else {
                return nil
            }
            let trailing = trimmed[trimmed.index(after: closeIdx)...].trimmingCharacters(in: .whitespaces)
            guard trailing.isEmpty || trailing.hasPrefix("#") else { return nil }
            return String(trimmed[contentStart..<closeIdx])
        }

        var prevWhitespace = false
        for idx in trimmed.indices {
            let ch = trimmed[idx]
            if ch == "#" && prevWhitespace {
                return String(trimmed[..<idx]).trimmingCharacters(in: .whitespaces)
            }
            prevWhitespace = ch.isWhitespace
        }
        return trimmed
    }

    private static func isEnvStart(_ s: UnicodeScalar) -> Bool {
        (s.value >= 65 && s.value <= 90) || (s.value >= 97 && s.value <= 122) || s.value == 95
    }

    private static func isEnvBody(_ s: UnicodeScalar) -> Bool {
        isEnvStart(s) || (s.value >= 48 && s.value <= 57)
    }
}

/// 用于 MCP Server `env` 与 `headers` 编辑器的可识别键值对草稿。
struct EditableKeyValuePair: Identifiable, Hashable, Sendable {
    var id: UUID = UUID()
    var key: String
    var value: String
    var isRevealed: Bool = false

    static func fromDictionary(_ dict: [String: String]?) -> [EditableKeyValuePair] {
        guard let dict, !dict.isEmpty else { return [] }
        return dict.keys.sorted().map { EditableKeyValuePair(key: $0, value: dict[$0] ?? "") }
    }

    static func toDictionary(_ items: [EditableKeyValuePair]) -> [String: String] {
        var out: [String: String] = [:]
        for item in items {
            let trimmedKey = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty else { continue }
            out[trimmedKey] = item.value
        }
        return out
    }
}

/// MCP stdio 服务器启动参数的无损编码与解析器，保留含空格、引号、换行或空串的参数边界。
enum MCPArgumentSerializer {
    static func format(_ args: [String]) -> String {
        args.map(encodeArgument).joined(separator: " ")
    }

    static func parse(_ text: String) -> [String] {
        enum QuoteMode { case none, single, double }
        var results: [String] = []
        var current = ""
        var inToken = false
        var quote: QuoteMode = .none
        var escaped = false

        for ch in text {
            if escaped {
                inToken = true
                switch quote {
                case .double:
                    switch ch {
                    case "\"": current.append("\"")
                    case "\\": current.append("\\")
                    case "n": current.append("\n")
                    case "r": current.append("\r")
                    case "t": current.append("\t")
                    default:
                        current.append("\\")
                        current.append(ch)
                    }
                case .none:
                    if ch.isWhitespace || ch == "\"" || ch == "'" || ch == "\\" {
                        current.append(ch)
                    } else {
                        current.append("\\")
                        current.append(ch)
                    }
                case .single:
                    current.append("\\")
                    current.append(ch)
                }
                escaped = false
                continue
            }

            switch quote {
            case .none:
                if ch.isWhitespace {
                    if inToken {
                        results.append(current)
                        current = ""
                        inToken = false
                    }
                } else if ch == "\"" {
                    inToken = true
                    quote = .double
                } else if ch == "'" {
                    inToken = true
                    quote = .single
                } else if ch == "\\" {
                    inToken = true
                    escaped = true
                } else {
                    inToken = true
                    current.append(ch)
                }
            case .single:
                if ch == "'" {
                    quote = .none
                } else {
                    current.append(ch)
                }
            case .double:
                if ch == "\"" {
                    quote = .none
                } else if ch == "\\" {
                    escaped = true
                } else {
                    current.append(ch)
                }
            }
        }

        if escaped {
            current.append("\\")
        }
        if inToken {
            results.append(current)
        }
        return results
    }

    private static func encodeArgument(_ arg: String) -> String {
        let needsQuotes = arg.isEmpty || arg.contains { ch in
            ch.isWhitespace || ch == "\"" || ch == "'" || ch == "\\"
        }
        guard needsQuotes else { return arg }
        var escaped = "\""
        for ch in arg {
            switch ch {
            case "\\": escaped.append("\\\\")
            case "\"": escaped.append("\\\"")
            case "\n": escaped.append("\\n")
            case "\r": escaped.append("\\r")
            case "\t": escaped.append("\\t")
            default: escaped.append(ch)
            }
        }
        escaped.append("\"")
        return escaped
    }
}

// MARK: - Library 共享环境变量 (`env` / `envAgents`)

struct LibraryEnvVarDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var value: String
    var agents: [String]
    var problems: [String: String]?

    var id: String { name }

    init(name: String, value: String, agents: [String] = [], problems: [String: String]? = nil) {
        self.name = name
        self.value = value
        self.agents = agents
        self.problems = problems
    }

    enum CodingKeys: String, CodingKey {
        case name, value, agents, problems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.value = (try? c.decode(String.self, forKey: .value)) ?? ""
        self.agents = (try? c.decode([String].self, forKey: .agents)) ?? []
        self.problems = try? c.decodeIfPresent([String: String].self, forKey: .problems)
    }
}

struct LibraryEnvAgentDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var file: String?
    var no: String?
    var wsl: Bool?

    var isSupported: Bool { (no ?? "").isEmpty }
}

// MARK: - Library 共享规则 (`rules` / `ruleAgents`)

struct LibraryRuleDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var paths: [String]?
    var body: String
    var agents: [String]
    var files: [String: String]?
    var problems: [String: String]?

    var id: String { name }

    init(
        name: String,
        paths: [String]? = nil,
        body: String,
        agents: [String] = [],
        files: [String: String]? = nil,
        problems: [String: String]? = nil
    ) {
        self.name = name
        self.paths = paths
        self.body = body
        self.agents = agents
        self.files = files
        self.problems = problems
    }

    enum CodingKeys: String, CodingKey {
        case name, paths, body, agents, files, problems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.paths = try? c.decodeIfPresent([String].self, forKey: .paths)
        self.body = (try? c.decode(String.self, forKey: .body)) ?? ""
        self.agents = (try? c.decode([String].self, forKey: .agents)) ?? []
        self.files = try? c.decodeIfPresent([String: String].self, forKey: .files)
        self.problems = try? c.decodeIfPresent([String: String].self, forKey: .problems)
    }
}

struct LibraryRuleAgentDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var dir: String?
    var no: String?
    var wsl: Bool?
    var paths: Bool?

    var isSupported: Bool { (no ?? "").isEmpty }
}

// MARK: - Library 共享斜杠命令 (`commands` / `commandAgents` / `commands/probe`)

struct LibraryCommandDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var description: String
    var prompt: String
    var agents: [String]
    var files: [String: String]?
    var problems: [String: String]?

    var id: String { name }
    var slashName: String { name.hasPrefix("/") ? name : "/\(name)" }

    init(
        name: String,
        description: String,
        prompt: String,
        agents: [String] = [],
        files: [String: String]? = nil,
        problems: [String: String]? = nil
    ) {
        self.name = name
        self.description = description
        self.prompt = prompt
        self.agents = agents
        self.files = files
        self.problems = problems
    }

    enum CodingKeys: String, CodingKey {
        case name, description, prompt, agents, files, problems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.description = (try? c.decode(String.self, forKey: .description)) ?? ""
        self.prompt = (try? c.decode(String.self, forKey: .prompt)) ?? ""
        self.agents = (try? c.decode([String].self, forKey: .agents)) ?? []
        self.files = try? c.decodeIfPresent([String: String].self, forKey: .files)
        self.problems = try? c.decodeIfPresent([String: String].self, forKey: .problems)
    }
}

struct LibraryCommandAgentDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var dir: String?
    var no: String?
    var wsl: Bool?
    var args: Bool?

    var isSupported: Bool { (no ?? "").isEmpty }
}

struct LibraryCommandProbeDTO: Codable, Sendable {
    var candidates: [LibraryCommandCandidateDTO]

    enum CodingKeys: String, CodingKey { case candidates }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.candidates = (try? c.decode([LibraryCommandCandidateDTO].self, forKey: .candidates)) ?? []
    }
}

struct LibraryCommandCandidateDTO: Codable, Sendable, Identifiable, Hashable {
    var path: String
    var name: String
    var description: String?
    var prompt: String?
    var agents: [String]?
    var state: String?
    var clash: Bool?

    var id: String { path }
    var isPickable: Bool { state != "taken" }
}

// MARK: - Library 自定义子代理 (`subagents` / `subagentAgents` / `subagentModels`)

struct LibrarySubagentFrontDTO: Codable, Sendable, Identifiable, Hashable {
    var key: String
    var yaml: String

    var id: String { key }
}

struct LibrarySubagentDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var bundle: String?
    var description: String
    var prompt: String
    var model: String?
    var effort: String?
    var skills: [String]?
    var mcp: [String]?
    var agents: [String]
    var front: [LibrarySubagentFrontDTO]?
    var shape: String?
    var frontLeft: [String]?
    var file: String?
    var path: String?
    var fileError: String?
    var files: [String: String]?
    var problems: [String: String]?

    var id: String { name }

    var frontText: String {
        (front ?? []).map(\.yaml).joined(separator: "\n")
    }

    init(
        name: String,
        description: String,
        prompt: String,
        model: String? = nil,
        effort: String? = nil,
        skills: [String]? = nil,
        mcp: [String]? = nil,
        agents: [String] = [],
        front: [LibrarySubagentFrontDTO]? = nil,
        shape: String? = nil
    ) {
        self.name = name
        self.description = description
        self.prompt = prompt
        self.model = model
        self.effort = effort
        self.skills = skills
        self.mcp = mcp
        self.agents = agents
        self.front = front
        self.shape = shape
    }

    enum CodingKeys: String, CodingKey {
        case name, bundle, description, prompt, model, effort, skills, mcp, agents
        case front, shape, frontLeft, file, path, fileError, files, problems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.bundle = try? c.decodeIfPresent(String.self, forKey: .bundle)
        self.description = (try? c.decode(String.self, forKey: .description)) ?? ""
        self.prompt = (try? c.decode(String.self, forKey: .prompt)) ?? ""
        self.model = try? c.decodeIfPresent(String.self, forKey: .model)
        self.effort = try? c.decodeIfPresent(String.self, forKey: .effort)
        self.skills = try? c.decodeIfPresent([String].self, forKey: .skills)
        self.mcp = try? c.decodeIfPresent([String].self, forKey: .mcp)
        self.agents = (try? c.decode([String].self, forKey: .agents)) ?? []
        self.front = try? c.decodeIfPresent([LibrarySubagentFrontDTO].self, forKey: .front)
        self.shape = try? c.decodeIfPresent(String.self, forKey: .shape)
        self.frontLeft = try? c.decodeIfPresent([String].self, forKey: .frontLeft)
        self.file = try? c.decodeIfPresent(String.self, forKey: .file)
        self.path = try? c.decodeIfPresent(String.self, forKey: .path)
        self.fileError = try? c.decodeIfPresent(String.self, forKey: .fileError)
        self.files = try? c.decodeIfPresent([String: String].self, forKey: .files)
        self.problems = try? c.decodeIfPresent([String: String].self, forKey: .problems)
    }
}

struct LibrarySubagentAgentDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var dir: String?
    var no: String?
    var wsl: Bool?
    var asleep: String?
    var skills: Bool?
    var mcp: Bool?
    var model: Bool?
    var effort: Bool?
    var efforts: [String]?

    var isSupported: Bool { (no ?? "").isEmpty }

    enum CodingKeys: String, CodingKey {
        case id, dir, no, wsl, asleep, skills, mcp, model, models, effort, efforts
    }

    init(id: String, dir: String? = nil, no: String? = nil) {
        self.id = id
        self.dir = dir
        self.no = no
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.dir = try? c.decodeIfPresent(String.self, forKey: .dir)
        self.no = try? c.decodeIfPresent(String.self, forKey: .no)
        self.wsl = try? c.decodeIfPresent(Bool.self, forKey: .wsl)
        self.asleep = try? c.decodeIfPresent(String.self, forKey: .asleep)
        self.skills = try? c.decodeIfPresent(Bool.self, forKey: .skills)
        self.mcp = try? c.decodeIfPresent(Bool.self, forKey: .mcp)
        self.model = (try? c.decodeIfPresent(Bool.self, forKey: .model))
            ?? (try? c.decodeIfPresent(Bool.self, forKey: .models))
        if let list = try? c.decodeIfPresent([String].self, forKey: .efforts) {
            self.efforts = list
            self.effort = !list.isEmpty
        } else {
            self.effort = try? c.decodeIfPresent(Bool.self, forKey: .effort)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(dir, forKey: .dir)
        try c.encodeIfPresent(no, forKey: .no)
        try c.encodeIfPresent(wsl, forKey: .wsl)
        try c.encodeIfPresent(asleep, forKey: .asleep)
        try c.encodeIfPresent(skills, forKey: .skills)
        try c.encodeIfPresent(mcp, forKey: .mcp)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(effort, forKey: .effort)
        try c.encodeIfPresent(efforts, forKey: .efforts)
    }
}

struct LibrarySubagentModelDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var note: String?
    var group: Bool?
    var provider: String?
    var providerName: String?
    var icon: String?
    var icons: [String]?
    var context: Int?
    var efforts: [String]?

    var displayName: String { name.isEmpty ? id : name }

    enum CodingKeys: String, CodingKey {
        case id, name, label, note, group, provider, providerName, icon, icons, context, efforts
    }

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(String.self, forKey: .id)) ?? ""
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name))
            ?? (try? c.decodeIfPresent(String.self, forKey: .label))
            ?? ""
        self.note = try? c.decodeIfPresent(String.self, forKey: .note)
        self.group = try? c.decodeIfPresent(Bool.self, forKey: .group)
        self.provider = try? c.decodeIfPresent(String.self, forKey: .provider)
        self.providerName = try? c.decodeIfPresent(String.self, forKey: .providerName)
        self.icon = try? c.decodeIfPresent(String.self, forKey: .icon)
        self.icons = try? c.decodeIfPresent([String].self, forKey: .icons)
        self.context = try? c.decodeIfPresent(Int.self, forKey: .context)
        self.efforts = try? c.decodeIfPresent([String].self, forKey: .efforts)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(group, forKey: .group)
        try c.encodeIfPresent(provider, forKey: .provider)
        try c.encodeIfPresent(providerName, forKey: .providerName)
        try c.encodeIfPresent(icon, forKey: .icon)
        try c.encodeIfPresent(icons, forKey: .icons)
        try c.encodeIfPresent(context, forKey: .context)
        try c.encodeIfPresent(efforts, forKey: .efforts)
    }
}

struct LibrarySubagentProbeDTO: Codable, Sendable {
    var source: String?
    var kind: String?
    var candidates: [LibrarySubagentCandidateDTO]

    enum CodingKeys: String, CodingKey { case source, kind, candidates }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.source = try? c.decodeIfPresent(String.self, forKey: .source)
        self.kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        self.candidates = (try? c.decode([LibrarySubagentCandidateDTO].self, forKey: .candidates)) ?? []
    }
}

struct LibrarySubagentCandidateDTO: Codable, Sendable, Identifiable, Hashable {
    var path: String
    var name: String
    var description: String?
    var state: String?
    var asName: String?

    var id: String { path }
    var isPickable: Bool { state != "have" && state != "edited" }

    enum CodingKeys: String, CodingKey {
        case path, name, description, state
        case asName = "as"
    }
}

// MARK: - Library Hooks (`hooks` / `hookAgents` / `foundHooks`)

struct LibraryHookDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var bundle: String?
    var description: String?
    var event: String
    var matcher: String?
    var command: String
    var timeout: Int?
    var agents: [String]
    var native: [String: String]?
    var problems: [String: String]?

    var id: String { name }

    static let portableEvents: [(id: String, title: String)] = [
        ("turn-end", String(localized: "回合结束 (turn-end)")),
        ("after-tool", String(localized: "工具执行后 (after-tool)")),
        ("before-tool", String(localized: "工具执行前 (before-tool)")),
        ("prompt", String(localized: "提交提问时 (prompt)")),
        ("session-start", String(localized: "会话启动时 (session-start)"))
    ]

    init(
        name: String,
        description: String? = nil,
        event: String,
        matcher: String? = nil,
        command: String,
        timeout: Int? = nil,
        agents: [String] = []
    ) {
        self.name = name
        self.description = description
        self.event = event
        self.matcher = matcher
        self.command = command
        self.timeout = timeout
        self.agents = agents
    }

    enum CodingKeys: String, CodingKey {
        case name, bundle, description, event, matcher, command, timeout, agents, native, problems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.bundle = try? c.decodeIfPresent(String.self, forKey: .bundle)
        self.description = try? c.decodeIfPresent(String.self, forKey: .description)
        self.event = (try? c.decode(String.self, forKey: .event)) ?? "turn-end"
        self.matcher = try? c.decodeIfPresent(String.self, forKey: .matcher)
        self.command = (try? c.decode(String.self, forKey: .command)) ?? ""
        self.timeout = try? c.decodeIfPresent(Int.self, forKey: .timeout)
        self.agents = (try? c.decode([String].self, forKey: .agents)) ?? []
        self.native = try? c.decodeIfPresent([String: String].self, forKey: .native)
        self.problems = try? c.decodeIfPresent([String: String].self, forKey: .problems)
    }
}

struct LibraryHookAgentDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var file: String?
    var no: String?
    var wsl: Bool?
    var off: Bool?
    var events: [String]?
    var starts: [String]?
    var startSources: [String]?

    var isSupported: Bool { (no ?? "").isEmpty }
}

struct LibraryFoundHookDTO: Codable, Sendable, Identifiable, Hashable {
    var key: String
    var agent: String
    var event: String
    var matcher: String?
    var commands: [String]
    var timeout: Int?
    var file: String
    var hook: LibraryHookDTO?
    var why: String?
    var joins: String?
    var own: String?

    var id: String { key }
    var canImport: Bool { hook != nil }
    var isOwnedByTool: Bool { !(own ?? "").isEmpty }

    enum CodingKeys: String, CodingKey {
        case key, agent, event, matcher, commands, timeout, file, hook, why, joins, own
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.key = (try? c.decode(String.self, forKey: .key)) ?? ""
        self.agent = (try? c.decode(String.self, forKey: .agent)) ?? ""
        self.event = (try? c.decode(String.self, forKey: .event)) ?? ""
        self.matcher = try? c.decodeIfPresent(String.self, forKey: .matcher)
        self.commands = (try? c.decode([String].self, forKey: .commands)) ?? []
        self.timeout = try? c.decodeIfPresent(Int.self, forKey: .timeout)
        self.file = (try? c.decode(String.self, forKey: .file)) ?? ""
        self.hook = try? c.decodeIfPresent(LibraryHookDTO.self, forKey: .hook)
        self.why = try? c.decodeIfPresent(String.self, forKey: .why)
        self.joins = try? c.decodeIfPresent(String.self, forKey: .joins)
        self.own = try? c.decodeIfPresent(String.self, forKey: .own)
    }
}

// MARK: - 外部发现的技能与 MCP 服务 (`foundSkills` / `foundServers` / `mcp/check`)

struct LibraryFoundSkillDTO: Codable, Sendable, Identifiable, Hashable {
    var name: String
    var description: String?
    var agents: [String]
    var copies: [String]?
    var others: [String]?
    var shared: String?
    var library: String?

    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name, description, agents, copies, others, shared, library
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.description = try? c.decodeIfPresent(String.self, forKey: .description)
        self.agents = (try? c.decode([String].self, forKey: .agents)) ?? []
        self.copies = try? c.decodeIfPresent([String].self, forKey: .copies)
        self.others = try? c.decodeIfPresent([String].self, forKey: .others)
        self.shared = try? c.decodeIfPresent(String.self, forKey: .shared)
        self.library = try? c.decodeIfPresent(String.self, forKey: .library)
    }
}

struct LibraryFoundServerDTO: Codable, Sendable, Identifiable, Hashable {
    var server: LibraryServerDTO
    var others: [String]?
    var icon: String?
    var own: Bool?

    var id: String { server.name }
}

struct LibraryMCPCheckEnvelopeDTO: Codable, Sendable {
    var servers: [String: LibraryMCPServerStatusDTO]?
}

struct LibraryMCPServerStatusDTO: Codable, Sendable, Hashable {
    var ok: Bool?
    var tools: [String]?
    var error: String?
    var signIn: Bool?
}
