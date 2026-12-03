import Foundation

/// magpie `agent.Option`：模型/字段的一个可选项。
/// `state.options[]` 去重存放，字段通过 `optionLists` 索引引用。
struct ModelOption: Codable, Sendable, Identifiable, Hashable {
    var value: String
    var label: String?
    var note: String?
    var icon: String?
    var group: String?
    var ref: String?
    var free: Bool?
    var zero: Bool?
    var rate: Double?
    var tag: String?
    var context: Int?
    var takes: String?
    var fastFor: String?
    var fast: Bool?
    var ownFast: Bool?
    var ultraOk: Bool?
    var ultra: Bool?

    var id: String { value }

    /// 展示名：优先 label，否则 value；空 value 表示「默认/未设」。
    var displayName: String {
        if let label, !label.isEmpty { return label }
        return value.isEmpty ? String(localized: "默认") : value
    }
}

/// `GET /api/model-speeds` 响应项：近 7 天平均首字延迟与生成速度。
struct ModelSpeedDTO: Codable, Sendable, Hashable {
    var ttft: Int64?
    var tps: Double?
    var n: Int?

    var compactSummary: String? {
        var parts: [String] = []
        if let tps, tps > 0 {
            parts.append(String(format: "%.0f tok/s", tps))
        }
        if let ttft, ttft > 0 {
            if ttft >= 1000 {
                parts.append(String(format: "%.1fs", Double(ttft) / 1000.0))
            } else {
                parts.append("\(ttft)ms")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// `GET /api/model-loads` 响应解析：单值负载、区间 `[lo, hi]` 以及 `@tags`。
struct ModelLoadsSnapshot: Sendable {
    var loads: [String: (lo: Double, hi: Double)] = [:]
    var tags: [String: String] = [:]

    static func parse(from raw: [String: JSONValue]) -> ModelLoadsSnapshot {
        var snap = ModelLoadsSnapshot()
        for (key, value) in raw {
            if key == "@tags", case .object(let tagMap) = value {
                for (ref, tv) in tagMap {
                    if case .string(let s) = tv, !s.isEmpty {
                        snap.tags[ref.lowercased()] = s
                    }
                }
                continue
            }
            if key.hasPrefix("@") { continue }
            switch value {
            case .number(let n):
                snap.loads[key.lowercased()] = (n, n)
            case .array(let arr) where arr.count >= 2:
                if case .number(let lo) = arr[0], case .number(let hi) = arr[1] {
                    snap.loads[key.lowercased()] = (lo, hi)
                }
            default:
                break
            }
        }
        return snap
    }

    func loadLabel(for ref: String) -> String? {
        guard let span = loads[ref.lowercased()] else { return nil }
        if abs(span.hi - span.lo) < 0.5 {
            return String(format: "%.0f%%", span.lo)
        }
        return String(format: "%.0f–%.0f%%", span.lo, span.hi)
    }

    func tagLabel(for ref: String) -> String? {
        tags[ref.lowercased()]
    }
}