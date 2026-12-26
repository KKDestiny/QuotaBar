import Foundation

struct HTTPResponse {
    let status: Int
    let json: Any?
    let text: String
    let error: String?

    var ok: Bool { error == nil && (200..<300).contains(status) }
    var failureMessage: String { error ?? "HTTP \(status)" }
}

/// 禁止跟随重定向：避免 Authorization 头（API Key）被重定向到其它主机
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum HTTPClient {
    /// 单次额度响应只有几 KB；超过上限直接拒绝，避免恶意/异常服务端用超大响应耗尽内存
    static let maxBodyBytes = 1_000_000

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        cfg.waitsForConnectivity = false
        cfg.httpAdditionalHeaders = ["User-Agent": "QuotaBar/1.0 (macOS)"]
        return URLSession(configuration: cfg, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }()

    /// 单次重试（仅 5xx / 网络错误）；4xx 是凭证或权限问题，重试没有意义
    static func request(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        retries: Int = 1
    ) async -> HTTPResponse {
        // 只允许 HTTPS，防止 API Key 经明文 HTTP 传输
        guard url.scheme?.lowercased() == "https" else {
            return HTTPResponse(status: 0, json: nil, text: "", error: "API URL 必须使用 HTTPS")
        }

        var lastError = "请求失败"
        for attempt in 0...retries {
            if attempt > 0 {
                try? await Task.sleep(nanoseconds: UInt64(500 * attempt) * 1_000_000)
            }
            var req = URLRequest(url: url)
            req.httpMethod = method
            req.httpBody = body
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            do {
                let (bytes, response) = try await session.bytes(for: req)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if response.expectedContentLength > Int64(maxBodyBytes) {
                    return HTTPResponse(status: status, json: nil, text: "", error: "响应过大")
                }
                var data = Data()
                data.reserveCapacity(4096)
                var tooLarge = false
                for try await byte in bytes {
                    data.append(byte)
                    if data.count > maxBodyBytes {
                        tooLarge = true
                        break
                    }
                }
                if tooLarge {
                    return HTTPResponse(status: status, json: nil, text: "", error: "响应过大")
                }
                let text = String(data: data, encoding: .utf8) ?? ""
                let json: Any?
                if data.isEmpty {
                    json = nil
                } else {
                    json = try? JSONSerialization.jsonObject(with: data, options: [])
                }
                if status >= 500, attempt < retries {
                    lastError = "HTTP \(status)"
                    continue
                }
                return HTTPResponse(
                    status: status,
                    json: json,
                    text: text,
                    error: (200..<300).contains(status) ? nil : "HTTP \(status)"
                )
            } catch {
                lastError = error.localizedDescription
                if attempt >= retries { break }
            }
        }
        return HTTPResponse(status: 0, json: nil, text: "", error: lastError)
    }
}

enum Parse {
    static func num(_ value: Any?) -> Double? {
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return nil }
            guard let d = Double(t), d.isFinite else { return nil }
            return d
        }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        num(value).map { Int($0) }
    }

    static func str(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func firstNonEmpty(_ values: String?...) -> String? {
        for v in values {
            if let v, !v.isEmpty { return v }
        }
        return nil
    }

    static func dict(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    static func dictArray(_ value: Any?) -> [[String: Any]] {
        (value as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    /// 秒/毫秒/ISO 字符串都认
    static func date(_ value: Any?) -> Date? {
        if let n = num(value) {
            guard n.isFinite, n > 0 else { return nil }
            let seconds = n < 1_000_000_000_000 ? n : n / 1000
            return validDate(seconds)
        }
        guard let s = str(value) else { return nil }
        if let n = Double(s) { return date(n) }

        // 2000-01-01 ... 2100-01-01 之外的异常时间直接丢弃，避免错误/恶意的重置时间撑坏界面
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: s) { return validDate(d.timeIntervalSince1970) }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return validDate(d.timeIntervalSince1970) }

        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        if let d = f.date(from: s) { return validDate(d.timeIntervalSince1970) }
        f.dateFormat = "yyyy-MM-dd"
        if let d = f.date(from: s) { return validDate(d.timeIntervalSince1970) }
        return nil
    }

    private static func validDate(_ seconds: Double) -> Date? {
        guard seconds.isFinite, seconds > 946_684_800, seconds < 4_102_444_800 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
}
