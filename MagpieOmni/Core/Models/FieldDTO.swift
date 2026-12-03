import Foundation

/// magpie `unservedJSON`：某 Agent 模型字段当前未提供的路由组及其原因。
struct UnservedGroupDTO: Codable, Sendable, Identifiable, Hashable {
    var value: String
    var label: String
    var icons: [String]?
    var ref: String
    var why: String
    /// 网关本身提供该路由组，仅被该 Agent 的模型列表隐藏；选中时可自动加回并切换。
    var pick: Bool?

    var id: String { ref.isEmpty ? value : ref }
    var isPickable: Bool { pick == true }
}

/// magpie `fieldJSON`：Agent 的一个可配置字段（model / effort / opus / sonnet …）。
struct FieldDTO: Codable, Sendable, Identifiable, Hashable {
    var key: String
    var label: String
    var value: String
    /// 字段自带的选项；为 nil 时用 `list` 指向 `state.optionLists`。
    var options: [ModelOption]?
    /// 1 起索引，指向 `state.optionLists[list-1]`；0 表示用自带 `options`。
    var list: Int?
    /// 用户创建但该字段当前未提供的路由组及原因。
    var unserved: [UnservedGroupDTO]?
    /// Agent 插件声明的字段配置元数据（toggle / choice / text）。
    var setting: FieldSettingDTO?

    var id: String { key }

    var effectiveValue: String {
        if !value.isEmpty { return value }
        return setting?.defaultValue ?? ""
    }

    var boolValue: Bool {
        let v = effectiveValue.lowercased()
        return v == "true" || v == "on" || v == "1"
    }
}

private enum FieldLabelLocalizer {
    static func resolve(
        labels: [String: String]?,
        label: String?,
        preferredLanguage: String? = Locale.preferredLanguages.first
    ) -> String? {
        func nonEmpty(_ value: String?) -> String? {
            guard let value, !value.isEmpty else { return nil }
            return value
        }

        if let labels, !labels.isEmpty {
            let lang = (preferredLanguage ?? "")
                .replacingOccurrences(of: "_", with: "-")
                .lowercased()
            let keys: [String]
            if lang.hasPrefix("zh-hant") || lang.hasPrefix("zh-tw") || lang.hasPrefix("zh-hk") || lang.hasPrefix("zh-mo") {
                keys = ["zh-Hant", "zh-hant", "zh"]
            } else if lang.hasPrefix("zh") {
                keys = ["zh-Hans", "zh-hans", "zh"]
            } else if lang.hasPrefix("ja") {
                keys = ["ja"]
            } else if lang.hasPrefix("en") {
                keys = ["en"]
            } else {
                let primary = String(lang.split(separator: "-").first ?? "")
                keys = primary.isEmpty ? [] : [primary]
            }

            for key in keys {
                if let matched = nonEmpty(labels[key]) {
                    return matched
                }
            }
        }

        if let fallback = nonEmpty(label) {
            return fallback
        }
        if let en = nonEmpty(labels?["en"]) {
            return en
        }
        return nil
    }
}

struct FieldSettingDTO: Codable, Sendable, Hashable {
    var type: String?
    var label: String?
    var labels: [String: String]?
    var defaultValue: String?
    var advanced: Bool?
    var options: [FieldSettingOptionDTO]?

    var isToggle: Bool { type == "toggle" }
    var isChoice: Bool { type == "choice" }

    func localizedLabel(preferredLanguage: String? = Locale.preferredLanguages.first) -> String? {
        FieldLabelLocalizer.resolve(labels: labels, label: label, preferredLanguage: preferredLanguage)
    }

    var displayLabel: String? {
        localizedLabel()
    }

    enum CodingKeys: String, CodingKey {
        case type, label, labels
        case defaultValue = "default"
        case advanced, options
    }
}

struct FieldSettingOptionDTO: Codable, Sendable, Identifiable, Hashable {
    var value: String
    var label: String?
    var labels: [String: String]?

    var id: String { value }

    func localizedLabel(preferredLanguage: String? = Locale.preferredLanguages.first) -> String {
        FieldLabelLocalizer.resolve(labels: labels, label: label, preferredLanguage: preferredLanguage) ?? value
    }

    var displayLabel: String {
        localizedLabel()
    }
}