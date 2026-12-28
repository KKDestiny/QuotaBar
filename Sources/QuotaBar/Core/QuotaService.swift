import Foundation

struct AdapterResult {
    var ok: Bool
    var plan: PlanInfo?
    var windows: [QuotaWindow]
    var balance: BalanceInfo?
    var cost: CostInfo?
    var usage: UsageInfo?
    var trend: OpenCodeTrendData?
    var error: String?

    init(ok: Bool, plan: PlanInfo? = nil, windows: [QuotaWindow] = [], balance: BalanceInfo? = nil,
         cost: CostInfo? = nil, usage: UsageInfo? = nil, trend: OpenCodeTrendData? = nil,
         error: String? = nil) {
        self.ok = ok
        self.plan = plan
        self.windows = windows
        self.balance = balance
        self.cost = cost
        self.usage = usage
        self.trend = trend
        self.error = error
    }

    static func fail(_ message: String) -> AdapterResult {
        AdapterResult(ok: false, error: message)
    }
}

/// 四个厂商官方额度接口的适配器
enum QuotaService {
    static func fetch(provider: ProviderConfig) async -> AdapterResult {
        let key = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .fail("未配置 API Key") }
        switch provider.adapter {
        case .deepseek:
            return await fetchDeepSeek(provider: provider, key: key)
        case .minimax:
            return await fetchMiniMax(provider: provider, key: key)
        case .zhipu:
            return await fetchZhipu(provider: provider, key: key)
        case .opencode:
            return await fetchOpenCode(provider: provider, key: key)
        }
    }

    // MARK: - DeepSeek（按量计费，只有余额）

    private static func fetchDeepSeek(provider: ProviderConfig, key: String) async -> AdapterResult {
        // 查询地址固定使用官方域名，API URL 仅用于复制/展示，避免配置被改动后把 Key 发往其它主机
        guard let url = URL(string: "https://api.deepseek.com/user/balance") else { return .fail("查询地址无效") }
        let r = await HTTPClient.request(url: url, headers: ["Authorization": "Bearer \(key)"])
        if r.status == 401 { return .fail("API Key 无效") }
        if !r.ok { return .fail(r.failureMessage) }
        guard let json = Parse.dict(r.json),
              let infos = json["balance_infos"] as? [Any],
              let first = infos.compactMap({ $0 as? [String: Any] }).first else {
            return .fail("响应缺少 balance_infos")
        }
        let balance = BalanceInfo(
            amount: Parse.num(first["total_balance"]) ?? 0,
            currency: Parse.str(first["currency"]) ?? "CNY",
            granted: Parse.num(first["granted_balance"]),
            toppedUp: Parse.num(first["topped_up_balance"])
        )
        return AdapterResult(ok: true, balance: balance)
    }

    // MARK: - MiniMax Token Plan（5 小时 / 本周）

    private static func fetchMiniMax(provider: ProviderConfig, key: String) async -> AdapterResult {
        let host = (URL(string: provider.resolvedBaseURL)?.host ?? "").lowercased()
        let base = host.contains("minimax.io") ? "https://api.minimax.io" : "https://api.minimaxi.com"
        guard let url = URL(string: base + "/v1/token_plan/remains") else { return .fail("API URL 无效") }
        let r = await HTTPClient.request(url: url, headers: ["Authorization": "Bearer \(key)"])
        if !r.ok {
            if r.status == 401 { return .fail("API Key 无效，或 API URL 区域与账号不一致") }
            if r.status == 403 { return .fail("无权限查询套餐额度：可能需要订阅 Key（sk-cp 开头）") }
            return .fail(r.failureMessage)
        }
        let root = Parse.dict(r.json) ?? [:]
        // 鉴权失败时 MiniMax 可能回 HTTP 200 + base_resp.status_code=1004
        if let baseResp = Parse.dict(root["base_resp"]) {
            let code = Parse.num(baseResp["status_code"]) ?? Parse.num(baseResp["status"])
            if let code, code != 0 {
                if Int(code) == 1004 { return .fail("API Key 无效，或 API URL 区域与账号不一致") }
                return .fail(Parse.str(baseResp["status_msg"]) ?? "base_resp.status_code=\(Int(code))")
            }
        }

        let body = Parse.dict(root["data"]) ?? root
        var windows: [QuotaWindow] = []
        let models = Parse.dictArray(body["model_remains"])
        if !models.isEmpty {
            let general = models.filter { Parse.str($0["model_name"]) == "general" }
            let onlyGeneral = !general.isEmpty
            let list = onlyGeneral ? general : models
            for m in list {
                let prefix = onlyGeneral ? "" : "\(Parse.str(m["model_name"]) ?? "模型") · "

                let iTotal = Parse.num(m["current_interval_total_count"]) ?? 0
                let iUsed = Parse.num(m["current_interval_usage_count"]) ?? 0
                let iRemain = Parse.num(m["current_interval_remaining_percent"])
                let iPct: Double
                if iTotal > 0 {
                    iPct = iUsed / iTotal * 100
                } else if let iRemain {
                    iPct = 100 - iRemain
                } else {
                    iPct = 0
                }
                windows.append(QuotaWindow(
                    label: prefix + "5 小时",
                    used: min(100, max(0, iPct)),
                    quota: 100,
                    unit: "%",
                    resetAt: Parse.date(m["end_time"]),
                    dynamic: true
                ))

                let wTotal = Parse.num(m["current_weekly_total_count"]) ?? 0
                let wUsed = Parse.num(m["current_weekly_usage_count"]) ?? 0
                let wRemain = Parse.num(m["current_weekly_remaining_percent"])
                let wPct: Double
                if wTotal > 0 {
                    wPct = wUsed / wTotal * 100
                } else if let wRemain {
                    wPct = 100 - wRemain
                } else {
                    wPct = 0
                }
                windows.append(QuotaWindow(
                    label: prefix + "本周",
                    used: min(100, max(0, wPct)),
                    quota: 100,
                    unit: "%",
                    resetAt: Parse.date(m["weekly_end_time"]),
                    dynamic: false
                ))
            }
        }

        let planName = Parse.firstNonEmpty(
            Parse.str(body["plan_name"]),
            Parse.str(body["plan"]),
            Parse.str(body["plan_type"])
        )
        let plan = planName.map { PlanInfo(name: $0, renewAt: Parse.date(body["expire_time"])) }

        var balance: BalanceInfo?
        if let raw = body["balance"], let amount = Parse.num(raw) {
            balance = BalanceInfo(amount: amount, currency: Parse.str(body["currency"]) ?? "CNY")
        }

        return AdapterResult(ok: true, plan: plan, windows: windows, balance: balance)
    }

    // MARK: - 智谱 GLM Coding Plan（5 小时 / 周）

    private static func fetchZhipu(provider: ProviderConfig, key: String) async -> AdapterResult {
        let host = (URL(string: provider.resolvedBaseURL)?.host ?? "").lowercased()
        let base = host.contains("z.ai") ? "https://api.z.ai" : "https://open.bigmodel.cn"
        guard let url = URL(string: base + "/api/monitor/usage/quota/limit") else { return .fail("API URL 无效") }
        let r = await HTTPClient.request(url: url, headers: ["Authorization": "Bearer \(key)"])
        if r.status == 401 { return .fail("API Key 无效") }
        if !r.ok { return .fail(r.failureMessage) }

        guard let root = Parse.dict(r.json) else { return .fail("响应不是有效 JSON") }
        let success = (root["success"] as? Bool) ?? false
        let code = Parse.num(root["code"]) ?? 0
        guard success, Int(code) == 200, let data = Parse.dict(root["data"]) else {
            return .fail(Parse.str(root["msg"]) ?? "业务失败 code=\(Int(code))")
        }

        var windows: [QuotaWindow] = []
        for limit in Parse.dictArray(data["limits"]) {
            guard let pct = Parse.num(limit["percentage"]) else { continue }
            let number = Parse.num(limit["number"]) ?? 0
            let unit = Int(Parse.num(limit["unit"]) ?? 0)
            let label: String
            if unit == 3 {
                label = "\(Int(number)) 小时"
            } else if unit == 6 {
                label = number <= 1 ? "本周" : "\(Int(number)) 周"
            } else {
                let type = Parse.str(limit["type"]) ?? "额度"
                label = number > 0 ? "\(Int(number)) \(type)" : type
            }
            windows.append(QuotaWindow(
                label: label,
                used: min(100, max(0, pct)),
                quota: 100,
                unit: "%",
                resetAt: Parse.date(limit["nextResetTime"]),
                dynamic: unit == 3
            ))
        }

        let level = Parse.str(data["level"]) ?? ""
        let plan = level.isEmpty ? nil : PlanInfo(name: "GLM Coding Plan · \(level.prefix(1).uppercased() + level.dropFirst())")
        return AdapterResult(ok: true, plan: plan, windows: windows)
    }

    // MARK: - OpenCode Go（5 小时 / 本周 / 本月）

    private static func fetchOpenCode(provider: ProviderConfig, key: String) async -> AdapterResult {
        // 固定官方地址：API URL 仅用于复制/展示，避免把 Key 发往任意主机
        guard let usageURL = URL(string: "https://opencode.ai/zen/go/v1/usage"),
              let billingURL = URL(string: "https://opencode.ai/console/api/billing/status"),
              let goStatusURL = URL(string: "https://opencode.ai/console/api/go/status"),
              let exportURL = URL(string: "https://opencode.ai/console/api/v2/usage/export?range=90d") else {
            return .fail("查询地址无效")
        }
        let headers = ["Authorization": "Bearer \(key)"]
        // 并行拉取：订阅窗口百分比 / 账户余额 / 当前账期（趋势校准）/ 90 天每日用量导出
        async let usageRequest = HTTPClient.request(url: usageURL, headers: headers)
        async let billingRequest = HTTPClient.request(url: billingURL, headers: headers)
        async let goStatusRequest = HTTPClient.request(url: goStatusURL, headers: headers)
        async let exportRequest = HTTPClient.request(url: exportURL, headers: headers)
        let (r, billing, goStatus, export) = await (usageRequest, billingRequest, goStatusRequest, exportRequest)

        // 余额（可选）：个人 Key 的 prepaid / pay-as-you-go 工作区返回 balanceMicroCents（1 USD = 100,000,000）
        var balance: BalanceInfo?
        if billing.ok,
           let root = Parse.dict(billing.json),
           Parse.str(root["billingMode"]) == "prepaid",
           Parse.str(root["mode"]) == "pay-as-you-go",
           let microCents = Parse.num(root["balanceMicroCents"]) {
            balance = BalanceInfo(amount: microCents / 100_000_000, currency: "USD")
        }

        if !r.ok {
            if r.status == 401 { return .fail("API Key 无效（请用 opencode.ai/auth 的 Go 订阅 key）") }
            // 没有 Go 订阅但可读取余额的按量计费账号：直接展示余额
            if let balance { return AdapterResult(ok: true, balance: balance) }
            if r.status == 403 { return .fail("需要 OpenCode Go 订阅") }
            return .fail(r.failureMessage)
        }
        guard let root = Parse.dict(r.json), let usage = Parse.dict(root["usage"]) else {
            if let balance { return AdapterResult(ok: true, balance: balance) }
            return .fail("响应缺少 usage 字段")
        }

        // go/status：只用于当前账期与月度趋势内部校准；界面仅展示百分比
        let goRoot = goStatus.ok ? Parse.dict(goStatus.json) : nil

        let labels = ["rolling": "5 小时", "weekly": "本周", "monthly": "本月"]
        let known = ["rolling", "weekly", "monthly"]
        let order = known + Array(usage.keys).filter { !known.contains($0) }.sorted()
        var windows: [QuotaWindow] = []
        for level in order {
            guard let v = Parse.dict(usage[level]),
                  let pct = Parse.num(v["percent"]),
                  let resetAt = Parse.date(v["resetsAt"]) else { continue }
            windows.append(QuotaWindow(
                label: labels[level] ?? level,
                used: min(100, max(0, pct)),
                quota: 100,
                unit: "%",
                resetAt: resetAt,
                dynamic: level == "rolling"
            ))
        }

        // 月度趋势：当前账期每日用量（由 usage export CSV 聚合，go/status 提供账期与当月总额）
        var trend: OpenCodeTrendData?
        if let goRoot, export.ok, !export.text.isEmpty,
           var parsed = OpenCodeTrendParser.parse(goStatus: goRoot, exportCSV: export.text) {
            parsed.reportedMonthPercent = Parse.num(Parse.dict(usage["monthly"])?["percent"])
            trend = parsed
        }

        return AdapterResult(ok: true, windows: windows, balance: balance, trend: trend)
    }
}
