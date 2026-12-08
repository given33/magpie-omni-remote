import SwiftUI

/// 渲染 magpie 官方 180+ 品牌与 Agent 图标的自适应视图。
/// 支持自动识别官方矢量 Asset、名称别名、纯色与彩色变体，并提供高质感兜底。
struct MagpieIconView: View {
    let icon: String?
    let name: String
    var size: CGFloat = 28
    var cornerRadius: CGFloat = 7

    private static let darkPlateAssets: Set<String> = ["rtk"]

    /// 纯 `currentColor` 单色矢量图标（在暗色模式下自动反色为白色，对齐 Magpie 桌面端）。
    private static let monochromeAssets: Set<String> = [
        "ai21", "aiand", "aionui", "anthropic", "aws", "baseten", "bub", "cc-haha",
        "cerebras", "chutes", "cline", "commandcode", "coze", "cursor", "devin",
        "factory", "feynman", "friendli", "fx", "giteeai", "github", "githubcopilot",
        "glama", "gmicloud", "goose", "grok", "groq", "hermes", "inference", "jina",
        "kigi", "kilo", "kilocode", "kimi", "lambda", "liquid", "llamacpp", "llmapi",
        "lmstudio", "longcat", "mimocode", "moonshot", "mu", "nebius", "nousresearch",
        "obsidian", "oi", "ollama", "omlx", "omo", "omp", "openai", "opencode",
        "openrouter", "openwebui", "paimon", "parasail", "pi", "poe", "prime-agent",
        "qoder", "raycast", "reka", "replicate", "roocode", "stepfun", "synthetic",
        "tinycast", "trae", "vercel", "vscode", "windsurf", "xai", "xiaomimimo",
        "yi", "zai", "zed", "zenmux", "zeroone"
    ]

    static func hasAsset(for icon: String?, name: String) -> Bool {
        resolveAssetName(for: icon, name: name) != nil
    }

    var body: some View {
        Group {
            if let assetName = Self.resolveAssetName(for: icon, name: name) {
                if Self.darkPlateAssets.contains(assetName) {
                    ZStack {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: "1e293b"), Color(hex: "334155")],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(assetName)
                            .resizable()
                            .renderingMode(.template)
                            .foregroundStyle(.white)
                            .scaledToFit()
                            .padding(size * 0.14)
                    }
                    .frame(width: size, height: size)
                } else if Self.monochromeAssets.contains(assetName) {
                    Image(assetName)
                        .resizable()
                        .renderingMode(.template)
                        .foregroundStyle(MagpieTheme.textPrimary)
                        .scaledToFit()
                        .frame(width: size, height: size)
                } else {
                    Image(assetName)
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                }
            } else {
                fallbackIcon
            }
        }
        .frame(width: size, height: size)
    }

    /// 高质感首字母兜底头像（原版设计风格 + Liquid Glass 微光）。
    private var fallbackIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(fallbackBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(.white.opacity(0.18), lineWidth: 0.6)
                )
            Text(fallbackInitial)
                .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private var fallbackInitial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.first {
            return String(first).uppercased()
        }
        return "M"
    }

    private var fallbackBackground: LinearGradient {
        // FNV-1a keeps the colour stable across launches; Swift's hashValue is seeded per process
        // and `abs(Int.min)` traps, so neither can be used for a persisted-looking identity.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in name.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let colors: [(Color, Color)] = [
            (Color(hex: "4f46e5"), Color(hex: "7c3aed")),
            (Color(hex: "0ea5e9"), Color(hex: "2563eb")),
            (Color(hex: "10b981"), Color(hex: "059669")),
            (Color(hex: "f59e0b"), Color(hex: "d97706")),
            (Color(hex: "ec4899"), Color(hex: "db2777")),
            (Color(hex: "8b5cf6"), Color(hex: "6d28d9")),
            (Color(hex: "06b6d4"), Color(hex: "0284c7"))
        ]
        let pair = colors[Int(hash % UInt64(colors.count))]
        return LinearGradient(colors: [pair.0, pair.1], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// 根据 magpie 服务端返回的 icon 字符串解析已导入的 Asset 资源名称。
    static func resolveAssetName(for icon: String?, name: String) -> String? {
        var candidates: [String] = []

        if let icon, !icon.isEmpty {
            var raw = icon
            // 剥离 file: 前缀及 .svg / .png 扩展名
            if raw.hasPrefix("file:") {
                raw = String(raw.dropFirst(5))
            }
            if raw.hasSuffix(".svg") {
                raw = String(raw.dropLast(4))
            } else if raw.hasSuffix(".png") {
                raw = String(raw.dropLast(4))
            }
            let lowerRaw = raw.lowercased()
            candidates.append(contentsOf: [raw, "\(raw)-color", lowerRaw, "\(lowerRaw)-color"])
            if lowerRaw.hasSuffix("-color") {
                candidates.append(String(lowerRaw.dropLast(6)))
            }
        }

        // 基于 name 与 icon 的常见品牌别名猜测
        let lowerName = "\(icon ?? "") \(name)".lowercased()
        if lowerName.contains("workbuddy") {
            candidates.append("workbuddy-color")
        } else if lowerName.contains("antigravity") {
            candidates.append("antigravity-color")
        } else if lowerName.contains("claude") {
            candidates.append(contentsOf: ["claudecode-color", "claude-color", "anthropic"])
        } else if lowerName.contains("codex") || lowerName.contains("chatgpt") || lowerName.contains("openai") {
            candidates.append(contentsOf: ["codex-color", "openai"])
        } else if lowerName.contains("gemini") {
            candidates.append(contentsOf: ["geminicli-color", "gemini-color", "google-color"])
        } else if lowerName.contains("deepseek") || lowerName.contains("dsh") {
            candidates.append("deepseek-color")
        } else if lowerName.contains("orca") {
            candidates.append("orca")
        } else if lowerName == "pi" || lowerName.hasPrefix("pi ") || lowerName.hasSuffix(" pi") {
            candidates.append("pi")
        } else if lowerName.contains("opencode") {
            candidates.append("opencode")
        } else if lowerName.contains("zed") {
            candidates.append("zed")
        } else if lowerName.contains("raycast") {
            candidates.append("raycast")
        } else if lowerName.contains("windsurf") {
            candidates.append("windsurf")
        } else if lowerName.contains("trae") {
            candidates.append("trae")
        } else if lowerName.contains("cline") {
            candidates.append("cline")
        } else if lowerName.contains("roo") {
            candidates.append("roocode")
        } else if lowerName.contains("goose") {
            candidates.append("goose")
        } else if lowerName.contains("devin") {
            candidates.append("devin")
        } else if lowerName.contains("kimi") || lowerName.contains("moonshot") {
            candidates.append("kimi-color")
        } else if lowerName.contains("minimax") {
            candidates.append("minimax-color")
        } else if lowerName.contains("qwen") || lowerName.contains("tongyi") {
            candidates.append("qwen-color")
        } else if lowerName.contains("grok") || lowerName.contains("xai") {
            candidates.append("xai")
        } else if lowerName.contains("copilot-app") || lowerName.contains("copilot app") || lowerName.contains("copilot desktop") {
            candidates.append(contentsOf: ["copilot-app", "copilot-color", "githubcopilot"])
        } else if lowerName.contains("copilot") {
            candidates.append(contentsOf: ["copilot-color", "githubcopilot", "github-color"])
        } else if lowerName.contains("cursor") {
            candidates.append("cursor")
        } else if lowerName.contains("mistral") {
            candidates.append("mistral-color")
        } else if lowerName.contains("groq") {
            candidates.append("groq-color")
        } else if lowerName.contains("ollama") {
            candidates.append("ollama")
        } else if lowerName.contains("llama.cpp") || lowerName.contains("llama-server") || lowerName.contains("llamacpp") {
            candidates.append("llamacpp")
        } else if lowerName.contains("teleai") || lowerName.contains("星辰") {
            candidates.append("teleai-color")
        } else if lowerName.contains("tinycast") {
            candidates.append("tinycast")
        } else if lowerName.contains("cc-haha") || lowerName.contains("cchaha") {
            candidates.append("cc-haha")
        } else if lowerName.contains("ai&") || lowerName.contains("aiand") {
            candidates.append("aiand")
        } else if lowerName.contains("pi-desktop") || lowerName.contains("pi desktop") {
            candidates.append("pi-desktop")
        } else if lowerName.contains("popagent") {
            candidates.append("popagent")
        } else if lowerName.contains("feynman") {
            candidates.append("feynman")
        } else if lowerName.contains("hindsight") {
            candidates.append("hindsight")
        } else if lowerName.contains("lobehub") {
            candidates.append("lobehub-color")
        } else if lowerName.contains("synthetic") {
            candidates.append("synthetic")
        } else if lowerName.contains("meta") {
            candidates.append("meta-color")
        } else if lowerName.contains("openrouter") {
            candidates.append("openrouter")
        }

        // 验证 Asset Catalog 中是否存在
        for candidate in candidates {
            if UIImage(named: candidate) != nil {
                return candidate
            }
        }
        return nil
    }
}
