import Foundation

/// magpie `fxJSON`：美元→人民币汇率（货币选 cny 时用）。
struct FXDTO: Codable, Sendable, Hashable {
    var rate: Double?
    var at: String?
    var stale: Bool?
}

/// 全局计价货币与汇率换算器（对齐官方 `usage.FormatCost`：后端金额统一以 USD 存储，
/// 当 `currency == "cny"` 且存在正有效汇率 `rate > 0` 时按 `amountUSD * rate` 换算为 `¥`，
/// 若汇率缺失或 `<= 0` 则安全回退显示 `$` 与原始美元数值，避免符号与数值失配）。
struct MagpieCurrency: Sendable, Equatable, Hashable {
    let isCNY: Bool
    let rate: Double

    static let usd = MagpieCurrency(isCNY: false, rate: 1.0)

    init(isCNY: Bool, rate: Double) {
        self.isCNY = isCNY
        self.rate = rate
    }

    init(currencyCode: String?, fxRate: Double?) {
        let normalized = (currencyCode ?? "usd")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if normalized == "cny", let fxRate, fxRate > 0, fxRate.isFinite {
            self.isCNY = true
            self.rate = fxRate
        } else {
            self.isCNY = false
            self.rate = 1.0
        }
    }

    var symbol: String { isCNY ? "¥" : "$" }
    var signIcon: String { isCNY ? "yensign" : "dollarsign" }
    var circleIcon: String { isCNY ? "yensign.circle" : "dollarsign.circle" }
    var circleFillIcon: String { isCNY ? "yensign.circle.fill" : "dollarsign.circle.fill" }

    func convert(_ usdAmount: Double) -> Double {
        usdAmount * rate
    }

    /// 汇总/总额/预算金额格式（如 `$14.75` / `¥98.29`；极小非零值自动保留 4 位小数避免显示 `0.00`）。
    func formatSummary(_ usdAmount: Double?) -> String {
        guard let usdAmount else { return "\(symbol)0.00" }
        let value = convert(usdAmount)
        if value > 0 && value < 0.01 {
            return String(format: "%@%.4f", symbol, value)
        }
        return String(format: "%@%.2f", symbol, value)
    }

    /// 可选汇总金额格式（`nil` 时返回 `"—"`）。
    func formatOptionalSummary(_ usdAmount: Double?) -> String {
        guard let usdAmount else { return "—" }
        return formatSummary(usdAmount)
    }

    /// 单条请求 / 分组 / 会话明细金额格式（兼顾毫分级别小额调用与常规金额）。
    func formatDetail(
        _ usdAmount: Double?,
        nilPlaceholder: String = "—",
        zeroDecimals: Int = 2,
        subUnitDecimals: Int = 2
    ) -> String {
        guard let usdAmount else { return nilPlaceholder }
        let value = convert(usdAmount)
        if value == 0 {
            if zeroDecimals <= 0 { return "\(symbol)0" }
            return String(format: "%@%.*f", symbol, zeroDecimals, 0.0)
        }
        let absVal = abs(value)
        if absVal < 0.001 {
            return String(format: "%@%.5f", symbol, value)
        }
        if absVal < 0.01 {
            return String(format: "%@%.4f", symbol, value)
        }
        if absVal < 1.0 && subUnitDecimals > 2 {
            return String(format: "%@%.*f", symbol, subUnitDecimals, value)
        }
        return String(format: "%@%.2f", symbol, value)
    }

    /// 固定 2 位小数的配额/预算双值格式（如 `¥2.00 / ¥10.00`）。
    func formatPair(_ firstUSD: Double, _ secondUSD: Double) -> String {
        String(format: "%@%.2f / %@%.2f", symbol, convert(firstUSD), symbol, convert(secondUSD))
    }
}
