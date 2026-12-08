import Foundation

/// magpie `agentJSON`：一个编码 Agent（Claude Code / Codex / Gemini CLI …）。
/// 仅建模核心字段，其余 `omitempty` 字段按需补充；Codable 自动忽略未知键。
struct AgentDTO: Codable, Sendable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String
    var path: String?
    var fields: [FieldDTO]
    /// 用户自己的设置（如 Claude Code 的权限模式），单独折叠在「高级」里。
    var own: [FieldDTO]?
    /// magpie 已写入其配置。
    var wired: Bool?
    /// 配置被别的工具改写，需要重新应用。
    var drift: DriftDTO?
    /// 未接入时当前运行的来源。
    var source: String?
    /// 仍以旧模型列表运行的副本数。
    var stale: Int?
    /// 其菜单由这里挑选的模型组成（无单一启动模型）。
    var menu: Bool?
    var cliMissing: Bool?
    var command: String?
    var launch: String?
    var typed: String?
    var terminal: Bool?
    var openApp: Bool?
    /// 未接入但为账号故障转移仍走 magpie。
    var failover: Bool?
    /// 自带模型也接入（例如登录了 ChatGPT 的 Codex）。
    var joined: Bool?
    /// Codex 的 ChatGPT 额度用尽、暂时以 magpie 为提供方。
    var appOut: JSONValue?
    /// 接入模式描述（如 `"failover"` 等）。
    var through: String?
    /// Agent 原生遥测配置状态（如写入配置文件的 `DISABLE_TELEMETRY` 等键值）。
    var telemetry: TelemetryDTO?
    /// Claude Desktop 独立应用隔离状态（`Claude Magpie`）。
    var isolated: IsolatedDTO?
    /// 仍在以旧配置运行的进程副本明细。
    var staleCopies: [StaleCopyDTO]?
    /// 当前列出/展示的模型数量统计及菜单上限。
    var models: AgentModelCountDTO?
    /// 不显示自定义别名（直接以模型 ID 展示）。
    var noNames: Bool?
    /// 桌面端应用是否需要重启（如 Codex / Claude Desktop）。
    var appRestart: JSONValue?
    /// 双胞胎/共生 Agent 标记（例如共享配置文件的桌面与 CLI 变体）。
    var twinCode: Bool?
    var appBack: Bool?
    var appSnag: Bool?
    /// 与此 Agent 同步联动的其他 Agent 名称。
    var along: [String]?
    /// Paseo 等代理将模型菜单放在另一 Agent 中（如 `"claude"`）以及该 Agent 是否关闭。
    var menuIn: String?
    var menuOff: Bool?

    struct DriftDTO: Codable, Sendable, Hashable {
        var field: String?
        var want: String?
        var got: String?
    }

    struct TelemetryDTO: Codable, Sendable, Hashable {
        var off: Bool?
        var keys: [String]?
        var file: String?
    }

    struct IsolatedDTO: Codable, Sendable, Hashable {
        var on: Bool?
        var claude: Bool?
        var claudeDir: String?
    }

    struct StaleCopyDTO: Codable, Sendable, Hashable {
        var kind: String?
        var since: String?
    }
}

/// Agent 列表行上的模型计数摘要（`modelCountJSON`）。
struct AgentModelCountDTO: Codable, Sendable, Hashable {
    var shown: Int?
    var listed: Int?
    var by: [AgentModelGroupCountDTO]?
    var names: [String]?
    /// Agent 应用模型菜单可容纳的最大条目数（如 Codex 100 / Antigravity 32，0 表示不限）。
    var menu: Int?
}

struct AgentModelGroupCountDTO: Codable, Sendable, Hashable, Identifiable {
    var name: String
    var icon: String?
    var icons: [String]?
    var n: Int

    var id: String { name }
}