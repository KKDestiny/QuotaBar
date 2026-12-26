import Foundation

enum ImportSourceKind: String, CaseIterable {
    case zcode
    case workbuddy
    case claudeCode
    case minimaxAgent
}

struct ImportSource: Identifiable, Equatable {
    let kind: ImportSourceKind

    var id: String { kind.rawValue }

    var name: String {
        switch kind {
        case .zcode: return "ZCode"
        case .workbuddy: return "WorkBuddy"
        case .claudeCode: return "Claude Code"
        case .minimaxAgent: return "MiniMax Agent"
        }
    }
}

struct ImportOutcome {
    let added: Int
    let candidates: Int
}

/// 从本机其它 AI 客户端的配置里导入供应商（只读源文件，不修改源文件）。
/// 只列出真正能读出「受支持供应商 + API Key」的来源；读不到 Key 的客户端（如 TRAE 的服务端加密 Key）不会出现。
enum ClientImporter {
    private struct Draft {
        let name: String
        let adapter: AdapterKind
        let apiKey: String
        let baseURL: String
    }

    private struct MiniMaxAgentProvider {
        var name = ""
        var enabled = true
        var apiKey = ""
        var baseURL = ""
    }

    private static let sourceOrder: [ImportSourceKind] = [.zcode, .workbuddy, .claudeCode, .minimaxAgent]
    /// 第三方配置文件大小上限，避免异常超大文件拖垮导入
    private static let maxConfigBytes = 4 * 1024 * 1024

    static func availableSources() -> [ImportSource] {
        sourceOrder.compactMap { kind in
            let source = ImportSource(kind: kind)
            return providers(for: source).isEmpty ? nil : source
        }
    }

    static func providers(for kind: ImportSourceKind) -> [ProviderConfig] {
        providers(for: ImportSource(kind: kind))
    }

    static func providers(for source: ImportSource) -> [ProviderConfig] {
        switch source.kind {
        case .zcode:
            return makeConfigs(parseZCode())
        case .workbuddy:
            return makeConfigs(parseWorkBuddy())
        case .claudeCode:
            return makeConfigs(parseClaudeCode())
        case .minimaxAgent:
            return makeConfigs(parseMiniMaxAgent())
        }
    }

    // MARK: - 解析各客户端

    /// ZCode：`provider_config.json` 的 providerRules + `config.json` 的 provider 表（含内置 Coding Plan）
    private static func parseZCode() -> [Draft] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var drafts: [Draft] = []

        let providerConfigURL = home.appendingPathComponent(".zcode/v2/provider_config.json")
        let providerConfigRoot = readJSONObject(providerConfigURL) as? [String: Any]
        let providerConfigRules: [[String: Any]] = {
            guard let config = providerConfigRoot?["config"] as? [String: Any],
                  let wrap = config["providerConfigRules"] as? [String: Any],
                  let rules = wrap["providerRules"] as? [[String: Any]] else { return [] }
            return rules
        }()
        // provider_config.json 里明确停用的供应商，在 config.json 里也不再导入
        let disabledIDs = Set(providerConfigRules.compactMap { rule -> String? in
            guard let enabled = rule["enabled"] as? Bool, enabled == false else { return nil }
            return rule["providerId"] as? String
        })

        if let root = readJSONObject(home.appendingPathComponent(".zcode/v2/config.json")) as? [String: Any],
           let providers = root["provider"] as? [String: Any] {
            for key in providers.keys.sorted() {
                if disabledIDs.contains(key) { continue }
                guard let p = providers[key] as? [String: Any] else { continue }
                if let enabled = p["enabled"] as? Bool, enabled == false { continue }
                let opts = p["options"] as? [String: Any] ?? [:]
                let apiKey = (opts["apiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !apiKey.isEmpty else { continue }
                let base = opts["baseURL"] as? String ?? ""
                let name = p["name"] as? String ?? ""
                guard let adapter = inferAdapter(name: name, url: base) else { continue }
                drafts.append(Draft(name: name, adapter: adapter, apiKey: apiKey, baseURL: base))
            }
        }

        if !providerConfigRules.isEmpty {
            for rule in providerConfigRules {
                if let enabled = rule["enabled"] as? Bool, enabled == false { continue }
                guard let cfg = rule["config"] as? [String: Any],
                      let access = cfg["access"] as? [String: Any] else { continue }
                let apiKey = (access["apiKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !apiKey.isEmpty else { continue }
                let api = cfg["api"] as? [String: Any] ?? [:]
                let base = api["baseUrl"] as? String ?? ""
                let name = rule["providerName"] as? String ?? ""
                guard let adapter = inferAdapter(name: name, url: base) else { continue }
                drafts.append(Draft(name: name, adapter: adapter, apiKey: apiKey, baseURL: base))
            }
        }
        return drafts
    }

    /// WorkBuddy：`~/.workbuddy/models.json`（模型数组，含 vendor / url / apiKey）
    private static func parseWorkBuddy() -> [Draft] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let root = readJSONObject(home.appendingPathComponent(".workbuddy/models.json")) else { return [] }
        let list: [[String: Any]]
        if let arr = root as? [[String: Any]] {
            list = arr
        } else if let dict = root as? [String: Any], let arr = dict["models"] as? [[String: Any]] {
            list = arr
        } else {
            return []
        }

        var drafts: [Draft] = []
        for model in list {
            let key = (model["apiKey"] as? String
                ?? model["api_key"] as? String
                ?? model["key"] as? String
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            let url = model["url"] as? String
                ?? model["baseUrl"] as? String
                ?? model["base_url"] as? String
                ?? ""
            let vendor = (model["vendor"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let modelName = (model["name"] as? String ?? model["id"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawName = (vendor.isEmpty || vendor.lowercased() == "custom") ? modelName : vendor
            guard let adapter = inferAdapter(name: rawName.isEmpty ? modelName : rawName, url: url) else { continue }
            drafts.append(Draft(name: rawName, adapter: adapter, apiKey: key, baseURL: url))
        }
        return drafts
    }

    /// Claude Code：`~/.claude/settings.json` / `settings.local.json` 的 env（ANTHROPIC_AUTH_TOKEN / BASE_URL）
    private static func parseClaudeCode() -> [Draft] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var env: [String: String] = [:]
        for name in ["settings.json", "settings.local.json"] {
            guard let root = readJSONObject(home.appendingPathComponent(".claude/\(name)")) as? [String: Any],
                  let dict = root["env"] as? [String: Any] else { continue }
            for (k, v) in dict {
                if let s = v as? String { env[k] = s }
            }
        }
        let token = (env["ANTHROPIC_AUTH_TOKEN"] ?? env["ANTHROPIC_API_KEY"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = (env["ANTHROPIC_BASE_URL"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !base.isEmpty else { return [] }
        let model = env["ANTHROPIC_MODEL"] ?? ""
        guard let adapter = inferAdapter(name: model, url: base) else { return [] }
        return [Draft(name: adapter.defaultName, adapter: adapter, apiKey: token, baseURL: base)]
    }

    /// MiniMax Agent CLI：`~/.minimax/config.yaml` 的 custom_provider 块（YAML 子集解析）
    private static func parseMiniMaxAgent() -> [Draft] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let text = readText(home.appendingPathComponent(".minimax/config.yaml")) else { return [] }
        let lines = text.components(separatedBy: .newlines)

        var inRoot = false
        var current: MiniMaxAgentProvider?
        var inOptions = false
        var drafts: [Draft] = []

        func flush() {
            guard let provider = current else { return }
            current = nil
            guard provider.enabled else { return }
            let key = provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty,
                  let adapter = inferAdapter(name: provider.name, url: provider.baseURL) else { return }
            drafts.append(Draft(name: provider.name, adapter: adapter, apiKey: key, baseURL: provider.baseURL))
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = line.prefix { $0 == " " }.count

            if !inRoot {
                if indent == 0 && trimmed == "custom_provider:" { inRoot = true }
                continue
            }
            if indent == 0 { break }
            if indent == 2 {
                flush()
                inOptions = false
                current = MiniMaxAgentProvider()
                continue
            }
            guard current != nil, let colon = trimmed.firstIndex(of: ":") else { continue }
            let field = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = yamlScalar(String(trimmed[trimmed.index(after: colon)...]))

            if indent == 4 {
                if field == "options" {
                    inOptions = true
                } else {
                    inOptions = false
                    if field == "name" { current?.name = value }
                    else if field == "enabled" { current?.enabled = !(value.lowercased() == "false") }
                }
            } else if indent > 4 && inOptions {
                if field == "apiKey" { current?.apiKey = value }
                else if field == "baseURL" { current?.baseURL = value }
            }
        }
        flush()
        return drafts
    }

    // MARK: - 归一化与安全校验

    private static func makeConfigs(_ drafts: [Draft]) -> [ProviderConfig] {
        var out: [ProviderConfig] = []
        var seen = Set<String>()
        var nameCounts: [String: Int] = [:]

        for draft in drafts {
            let apiKey = draft.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !apiKey.isEmpty else { continue }

            let rawBase = draft.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseURL: String
            if rawBase.isEmpty {
                baseURL = draft.adapter.defaultBaseURL
            } else if let normalized = normalizedBaseURL(rawBase) {
                baseURL = normalized
            } else {
                // 非法或非 HTTPS 的地址不导入，避免把 Key 发往明文 HTTP 或奇怪地址
                continue
            }

            let signature = "\(draft.adapter.rawValue)|\(apiKey)"
            if seen.contains(signature) { continue }
            seen.insert(signature)

            var name = normalizedName(draft.name, adapter: draft.adapter)
            let count = (nameCounts[name] ?? 0) + 1
            nameCounts[name] = count
            if count > 1 { name = "\(name) \(count)" }

            out.append(ProviderConfig(
                name: name,
                adapter: draft.adapter,
                apiKey: apiKey,
                baseURL: baseURL,
                showInBar: true
            ))
        }
        return out
    }

    /// 按 API 域名识别适配器；域名无法识别时只对空 URL 的来源按名称兜底（避免把第三方中转误判为官方）
    private static func inferAdapter(name: String, url: String) -> AdapterKind? {
        let raw = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            guard let host = URLComponents(string: raw)?.host?.lowercased(), !host.isEmpty else { return nil }
            if host == "opencode.ai" || host.hasSuffix(".opencode.ai") { return .opencode }
            if host == "deepseek.com" || host.hasSuffix(".deepseek.com") { return .deepseek }
            if host.hasSuffix("minimaxi.com") || host.hasSuffix("minimax.io") || host.hasSuffix("minimax.chat") { return .minimax }
            if host.hasSuffix("bigmodel.cn") || host == "z.ai" || host.hasSuffix(".z.ai") { return .zhipu }
            return nil
        }
        let hay = name.lowercased()
        if hay.contains("opencode") { return .opencode }
        if hay.contains("deepseek") { return .deepseek }
        if hay.contains("minimax") { return .minimax }
        if hay.contains("智谱") || hay.contains("bigmodel") || hay.contains("zhipu") || hay.contains("glm") { return .zhipu }
        return nil
    }

    private static func normalizedBaseURL(_ raw: String) -> String? {
        guard var comps = URLComponents(string: raw),
              comps.scheme?.lowercased() == "https",
              let host = comps.host, !host.isEmpty else { return nil }
        comps.scheme = "https"
        comps.user = nil
        comps.password = nil
        comps.query = nil
        comps.fragment = nil
        if comps.path.hasSuffix("/chat/completions") {
            comps.path = String(comps.path.dropLast("/chat/completions".count))
        }
        while comps.path.hasSuffix("/") { comps.path.removeLast() }
        return comps.string
    }

    private static func normalizedName(_ raw: String, adapter: AdapterKind) -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return adapter.defaultName }
        let lower = name.lowercased()
        switch adapter {
        case .deepseek:
            return lower.contains("deepseek") ? "DeepSeek" : name
        case .minimax:
            return lower.contains("minimax") ? "MiniMax" : name
        case .zhipu:
            if lower.contains("bigmodel") || lower.contains("zhipu") || lower.contains("glm")
                || lower.contains("z.ai") || name.contains("智谱") {
                return "智谱"
            }
            return name
        case .opencode:
            return lower.contains("opencode") ? name : (name.isEmpty ? "OpenCode" : name)
        }
    }

    private static func yamlScalar(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if !value.hasPrefix("\""), !value.hasPrefix("'"), let range = value.range(of: " #") {
            value = String(value[..<range.lowerBound])
        }
        if value.count >= 2,
           (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            value = String(value.dropFirst().dropLast())
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - 安全读取

    private static func readData(_ url: URL) -> Data? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.intValue,
              size > 0, size <= maxConfigBytes,
              let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        return data
    }

    private static func readJSONObject(_ url: URL) -> Any? {
        guard let data = readData(url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [])
    }

    private static func readText(_ url: URL) -> String? {
        guard let data = readData(url) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
