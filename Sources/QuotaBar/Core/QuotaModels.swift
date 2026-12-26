import Foundation

/// 支持的额度查询类型（与个人网站后台「AI 用量查询」的四个适配器保持一致）
enum AdapterKind: String, Codable, CaseIterable, Identifiable {
    case deepseek
    case minimax
    case zhipu
    case opencode

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .minimax: return "MiniMax"
        case .zhipu: return "智谱 GLM"
        case .opencode: return "OpenCode Go"
        }
    }

    var defaultName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .minimax: return "MiniMax"
        case .zhipu: return "智谱"
        case .opencode: return "OpenCode"
        }
    }

    /// 默认 API 地址：用于识别区域，也用于信息框底部「复制 URL」
    var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com"
        case .minimax: return "https://api.minimaxi.com"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .opencode: return "https://opencode.ai/zen/go/v1"
        }
    }

    /// 厂商用量后台（信息框里的「打开后台」外链）
    var consoleURL: String {
        switch self {
        case .deepseek: return "https://platform.deepseek.com/usage"
        case .minimax: return "https://platform.minimax.cn/console/usage"
        case .zhipu: return "https://www.bigmodel.cn/coding-plan/personal/usage"
        case .opencode: return "https://dev.opencode.ai/auth"
        }
    }

    /// 按量计费（只有余额，没有窗口额度）——菜单栏直接显示余额，不受已用/剩余设置影响
    var isPayAsYouGo: Bool { self == .deepseek }

    var keyHint: String {
        switch self {
        case .deepseek: return "按量计费，查询账户余额。使用 DeepSeek 开放平台的 API Key。"
        case .minimax: return "查询套餐额度需订阅 Key（通常以 sk-cp 开头）。"
        case .zhipu: return "使用智谱开放平台的 API Key。"
        case .opencode: return "使用 opencode.ai/auth 的 OpenCode Go 订阅 Key。"
        }
    }

    var baseURLHint: String {
        switch self {
        case .deepseek: return "默认 https://api.deepseek.com；按域名识别接口，也用于「复制 URL」。"
        case .minimax: return "国内 https://api.minimaxi.com，国际 https://api.minimax.io；用于识别区域，也用于「复制 URL」。"
        case .zhipu: return "国内 https://open.bigmodel.cn，国际 https://api.z.ai；用于识别区域，也用于「复制 URL」。"
        case .opencode: return "默认 https://opencode.ai/zen/go/v1；查询地址为它拼接 /usage，也用于「复制 URL」。"
        }
    }

    var endpointHint: String {
        switch self {
        case .deepseek: return "查询接口：GET /user/balance · 按量计费显示余额"
        case .minimax: return "查询接口：GET /v1/token_plan/remains · 5 小时 / 本周"
        case .zhipu: return "查询接口：GET /api/monitor/usage/quota/limit · 5 小时 / 本周"
        case .opencode: return "查询接口：GET /zen/go/v1/usage · 5 小时 / 本周 / 本月"
        }
    }
}

enum DisplayMode: String, Codable, CaseIterable, Identifiable {
    case used
    case remaining

    var id: String { rawValue }

    var title: String {
        switch self {
        case .used: return "已用百分比"
        case .remaining: return "剩余额度"
        }
    }
}

struct ProviderConfig: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var adapter: AdapterKind
    var apiKey: String
    var baseURL: String
    var showInBar: Bool

    init(id: UUID = UUID(), name: String, adapter: AdapterKind, apiKey: String, baseURL: String, showInBar: Bool = true) {
        self.id = id
        self.name = name
        self.adapter = adapter
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.showInBar = showInBar
    }

    enum CodingKeys: String, CodingKey {
        case id, name, adapter, apiKey, baseURL, showInBar
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        adapter = try c.decodeIfPresent(AdapterKind.self, forKey: .adapter) ?? .deepseek
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        showInBar = try c.decodeIfPresent(Bool.self, forKey: .showInBar) ?? true
        if name.isEmpty { name = adapter.defaultName }
    }

    var resolvedBaseURL: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? adapter.defaultBaseURL : trimmed
    }

    var hasKey: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var maskedKey: String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return "" }
        if key.count <= 8 { return String(repeating: "•", count: min(8, key.count)) }
        return "\(key.prefix(4))••••\(key.suffix(4))"
    }
}

struct AppConfig: Codable {
    var providers: [ProviderConfig] = []
    var displayMode: DisplayMode = .used
    var refreshMinutes: Int = 5

    static let refreshOptions = [1, 5, 10, 30, 60]

    init(providers: [ProviderConfig] = [], displayMode: DisplayMode = .used, refreshMinutes: Int = 5) {
        self.providers = providers
        self.displayMode = displayMode
        self.refreshMinutes = refreshMinutes
    }

    enum CodingKeys: String, CodingKey {
        case providers, displayMode, refreshMinutes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providers = try c.decodeIfPresent([ProviderConfig].self, forKey: .providers) ?? []
        displayMode = try c.decodeIfPresent(DisplayMode.self, forKey: .displayMode) ?? .used
        let minutes = try c.decodeIfPresent(Int.self, forKey: .refreshMinutes) ?? 5
        refreshMinutes = AppConfig.refreshOptions.contains(minutes) ? minutes : 5
    }
}

// MARK: - 额度快照

struct QuotaWindow: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var label: String
    /// 已用值；quota 通常为 100（百分比窗口）
    var used: Double
    var quota: Double
    var unit: String?
    var resetAt: Date?
    var dynamic: Bool = false

    var usedPercent: Double {
        guard quota > 0 else { return 0 }
        return max(0, min(100, used / quota * 100))
    }

    var remainingPercent: Double {
        max(0, 100 - usedPercent)
    }
}

struct BalanceInfo: Codable, Equatable {
    var amount: Double
    var currency: String
    var granted: Double?
    var toppedUp: Double?
}

struct CostInfo: Codable, Equatable {
    var amount: Double
    var currency: String
    var label: String?
}

struct UsageInfo: Codable, Equatable {
    var days: Int
    var total: Double
    var unit: String?
}

struct PlanInfo: Codable, Equatable {
    var name: String?
    var status: String?
    var autoRenew: Bool?
    var renewAt: Date?
    var priceLabel: String?
}

struct QuotaSnapshot: Codable, Equatable {
    var providerId: UUID
    var ok: Bool
    var plan: PlanInfo?
    var windows: [QuotaWindow]
    var balance: BalanceInfo?
    var cost: CostInfo?
    var usage: UsageInfo?
    var fetchedAt: Date
    var stale: Bool
    var error: String?

    init(providerId: UUID, ok: Bool, plan: PlanInfo? = nil, windows: [QuotaWindow] = [],
         balance: BalanceInfo? = nil, cost: CostInfo? = nil, usage: UsageInfo? = nil,
         fetchedAt: Date = Date(), stale: Bool = false, error: String? = nil) {
        self.providerId = providerId
        self.ok = ok
        self.plan = plan
        self.windows = windows
        self.balance = balance
        self.cost = cost
        self.usage = usage
        self.fetchedAt = fetchedAt
        self.stale = stale
        self.error = error
    }

    /// 窗口里已用比例最高的那个（菜单栏显示的百分比、颜色都以它为准）
    var worstWindow: QuotaWindow? {
        windows.max { $0.usedPercent < $1.usedPercent }
    }

    var hasAnyData: Bool {
        !windows.isEmpty || balance != nil || cost != nil || usage != nil || plan != nil
    }
}

// MARK: - 格式化

enum QuotaFormat {
    static func currencySymbol(_ currency: String) -> String {
        switch currency.uppercased() {
        case "CNY": return "¥"
        case "USD": return "$"
        default: return ""
        }
    }

    static func amount(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    static func money(_ value: Double, currency: String) -> String {
        let symbol = currencySymbol(currency)
        let sign = value < 0 ? "-" : ""
        let text = amount(abs(value))
        if symbol.isEmpty { return "\(sign)\(currency) \(text)".trimmingCharacters(in: .whitespaces) }
        return "\(sign)\(symbol)\(text)"
    }

    static func balanceText(_ balance: BalanceInfo) -> String {
        money(balance.amount, currency: balance.currency)
    }

    static func number(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if abs(value) < Double(Int.max), value.rounded() == value { return String(Int(value)) }
        return String(format: "%.2f", value)
    }

    /// 毫秒/秒/ISO 三种输入都认
    static func duration(_ interval: TimeInterval) -> String? {
        guard interval.isFinite, interval > 0, interval < 10 * 365 * 86400 else { return nil }
        let min = Int((interval / 60).rounded())
        if min < 60 { return "\(min) 分钟" }
        let h = min / 60
        if h < 24 {
            return min % 60 > 0 ? "\(h) 小时 \(min % 60) 分" : "\(h) 小时"
        }
        let d = h / 24
        let rh = h % 24
        return rh > 0 ? "\(d) 天 \(rh) 小时" : "\(d) 天"
    }

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, Int((now.timeIntervalSince(date)).rounded()))
        if s < 60 { return "\(s) 秒前" }
        let min = Int((Double(s) / 60).rounded())
        if min < 60 { return "\(min) 分钟前" }
        return "\(Int((Double(min) / 60).rounded())) 小时前"
    }

    static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    static func dateTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}
