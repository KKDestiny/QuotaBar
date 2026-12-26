import Foundation

enum AppPaths {
    /// 测试 / 预览时可用 QUOTABAR_HOME 指向临时目录；该覆盖只在 DEBUG 构建生效。
    static var supportDir: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["QUOTABAR_HOME"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("QuotaBar", isDirectory: true)
    }

    static var configURL: URL { supportDir.appendingPathComponent("config.json") }
    static var cacheURL: URL { supportDir.appendingPathComponent("cache.json") }

    static func ensureDirectory() {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: supportDir.path, isDirectory: &isDir) {
            try? fm.createDirectory(at: supportDir, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDir.path)
        } else if isDir.boolValue {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDir.path)
        }
    }

    /// 配置含 API Key，只给当前用户读写（0600）。
    /// 先在同一目录以 0600 创建临时文件，再原子 rename 覆盖，避免写盘过程中出现宽权限文件。
    static func writePrivate(_ data: Data, to url: URL) throws {
        ensureDirectory()
        let tmp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let attrs: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        guard FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: attrs) else {
            throw NSError(domain: "QuotaBar.Storage", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "无法写入 \(tmp.lastPathComponent)"])
        }
        do {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
            if rename(tmp.path, url.path) != 0 {
                let code = POSIXErrorCode(rawValue: errno) ?? .EIO
                throw POSIXError(code)
            }
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}

final class ConfigStore {
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    func load() -> AppConfig {
        guard let data = try? Data(contentsOf: AppPaths.configURL) else { return AppConfig() }
        if let cfg = try? decoder.decode(AppConfig.self, from: data) { return cfg }
        NSLog("[QuotaBar] 配置文件解析失败，已使用默认配置")
        return AppConfig()
    }

    func save(_ config: AppConfig) {
        do {
            let data = try encoder.encode(config)
            try AppPaths.writePrivate(data, to: AppPaths.configURL)
        } catch {
            NSLog("[QuotaBar] 保存配置失败: %@", error.localizedDescription)
        }
    }
}

/// 用量快照缓存（不含任何密钥）；写盘放到串行队列，避免阻塞界面
final class CacheStore {
    private let queue = DispatchQueue(label: "com.linxiaozhou.QuotaBar.cache")
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    func load() -> [UUID: QuotaSnapshot] {
        guard let data = try? Data(contentsOf: AppPaths.cacheURL),
              let list = try? decoder.decode([QuotaSnapshot].self, from: data) else { return [:] }
        var out: [UUID: QuotaSnapshot] = [:]
        for snap in list { out[snap.providerId] = snap }
        return out
    }

    func save(_ snapshots: [UUID: QuotaSnapshot]) {
        let list = Array(snapshots.values)
        queue.async { [encoder] in
            guard let data = try? encoder.encode(list) else { return }
            try? AppPaths.writePrivate(data, to: AppPaths.cacheURL)
        }
    }
}
