import Foundation

struct OpenCodeTrendDay: Codable, Equatable {
    /// UTC 日期，YYYY-MM-DD
    var day: String
    /// 当日用量（OpenCode 导出中的 cost_usd，按当月总额校准）
    var costUSD: Double
    var requests: Int
}

struct OpenCodeTrendData: Codable, Equatable {
    var cycleStart: Date
    var cycleEnd: Date
    var limitUSD: Double
    var usedUSD: Double
    var days: [OpenCodeTrendDay]
    /// /zen/go/v1/usage 返回的整数月度百分比，用于标题展示与窗口百分比保持一致
    var reportedMonthPercent: Double? = nil
}

struct OpenCodeTrendPoint: Equatable {
    /// 图表上的时间坐标（通常为当日结束时刻）
    let date: Date
    let percent: Double
    /// 该日请求数（仅实际数据点有值；用于悬停提示）
    var requests: Int? = nil
    /// 对应的 UTC 自然日（用于悬停提示展示日期，避免与坐标日期错一天）
    var dayDate: Date? = nil

    init(date: Date, percent: Double, requests: Int? = nil, dayDate: Date? = nil) {
        self.date = date
        self.percent = percent
        self.requests = requests
        self.dayDate = dayDate
    }
}

struct OpenCodeTrendAnalysis: Equatable {
    let actual: [OpenCodeTrendPoint]
    let forecastAvg: [OpenCodeTrendPoint]
    let forecastLow: [OpenCodeTrendPoint]
    let forecastHigh: [OpenCodeTrendPoint]
    let currentPercent: Double
    let projectedEndPercent: Double
    let avgDailyPercent: Double
    let sampleDays: Int
    let hitDate: Date?
    let hitRangeStart: Date?
    let hitRangeEnd: Date?
    let yMax: Double
    let baseDate: Date
}

extension OpenCodeTrendData {
    static func utcCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    static func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    func analysis(now: Date = Date()) -> OpenCodeTrendAnalysis {
        let limit = max(limitUSD, 0.000001)
        let current = max(0, usedUSD / limit * 100)

        // 导出接口返回的是列表价；按 go/status 的当月已用金额等比校准每日消费
        let totalRaw = days.reduce(0) { $0 + max(0, $1.costUSD) }
        let scale = totalRaw > 0 ? max(0, usedUSD) / totalRaw : 0
        let dayPercents = days.map { max(0, $0.costUSD) * scale / limit * 100 }

        let formatter = Self.dayFormatter()
        var actual: [OpenCodeTrendPoint] = [OpenCodeTrendPoint(date: cycleStart, percent: 0, requests: 0)]
        var cumulative = 0.0
        for (index, day) in days.enumerated() {
            cumulative += dayPercents[index]
            guard let dayStart = formatter.date(from: day.day) else { continue }
            let dayEnd = min(dayStart.addingTimeInterval(86400), now, cycleEnd)
            let pointDate = max(dayEnd, cycleStart)
            if let last = actual.last, pointDate <= last.date {
                actual[actual.count - 1] = OpenCodeTrendPoint(
                    date: last.date,
                    percent: cumulative,
                    requests: (last.requests ?? 0) + day.requests,
                    dayDate: dayStart
                )
            } else {
                actual.append(OpenCodeTrendPoint(
                    date: pointDate,
                    percent: cumulative,
                    requests: day.requests,
                    dayDate: dayStart
                ))
            }
        }
        if actual.count < 2 {
            actual.append(OpenCodeTrendPoint(date: max(min(now, cycleEnd), cycleStart), percent: cumulative))
        }

        // 近 3 个完整日（不含今天）的加权日均：越近权重越大
        let todayKey = formatter.string(from: now)
        let completed: [Double]
        if let todayIndex = days.firstIndex(where: { $0.day == todayKey }), todayIndex > 0 {
            completed = Array(dayPercents[..<todayIndex])
        } else if days.contains(where: { $0.day == todayKey }) {
            completed = []
        } else {
            completed = dayPercents
        }
        let recent = Array(completed.suffix(3))
        let avgRate: Double
        if recent.isEmpty {
            avgRate = dayPercents.last ?? 0
        } else {
            let weights = (1...recent.count).map(Double.init)
            let denominator = weights.reduce(0, +)
            avgRate = zip(recent, weights).reduce(0) { $0 + $1.0 * $1.1 } / denominator
        }

        let highRate: Double
        let lowRate: Double
        if recent.count >= 2 {
            let mean = recent.reduce(0, +) / Double(recent.count)
            let variance = recent.reduce(0) { $0 + pow($1 - mean, 2) } / Double(recent.count)
            let spread = max(sqrt(variance), avgRate * 0.08)
            lowRate = max(0, avgRate - spread)
            highRate = avgRate + spread
        } else {
            lowRate = avgRate * 0.8
            highRate = avgRate * 1.2
        }

        let lastActualDate = actual.last?.date ?? cycleStart
        let baseDate = min(max(lastActualDate, cycleStart), cycleEnd)
        let remainingDays = max(0, cycleEnd.timeIntervalSince(baseDate)) / 86400
        let projectedEnd = current + avgRate * remainingDays
        let highEnd = current + highRate * remainingDays
        let lowEnd = current + lowRate * remainingDays

        let forecastAvg = [
            OpenCodeTrendPoint(date: baseDate, percent: current),
            OpenCodeTrendPoint(date: cycleEnd, percent: projectedEnd)
        ]
        let forecastHigh = [
            OpenCodeTrendPoint(date: baseDate, percent: current),
            OpenCodeTrendPoint(date: cycleEnd, percent: highEnd)
        ]
        let forecastLow = [
            OpenCodeTrendPoint(date: baseDate, percent: current),
            OpenCodeTrendPoint(date: cycleEnd, percent: max(0, lowEnd))
        ]

        var hitDate: Date?
        var hitRangeStart: Date?
        var hitRangeEnd: Date?
        if current >= 100 {
            hitDate = baseDate
        } else if avgRate > 0 {
            let hit = baseDate.addingTimeInterval((100 - current) / avgRate * 86400)
            if hit <= cycleEnd { hitDate = hit }
            if highRate > 0, lowRate > 0 {
                let fast = baseDate.addingTimeInterval((100 - current) / highRate * 86400)
                let slow = baseDate.addingTimeInterval((100 - current) / lowRate * 86400)
                if fast <= cycleEnd {
                    hitRangeStart = fast
                    hitRangeEnd = min(slow, cycleEnd)
                }
            }
        }

        let actualMax = actual.map(\.percent).max() ?? 0
        let maxValue = max(100, current, actualMax, projectedEnd, highEnd)
        // 留一点浮点容差，避免刚好 100% 时因 100.00000000000001 被抬到 150%
        let steps = max(2, Int(ceil(maxValue / 50 - 0.000001)))
        let yMax = Double(steps) * 50

        return OpenCodeTrendAnalysis(
            actual: actual,
            forecastAvg: forecastAvg,
            forecastLow: forecastLow,
            forecastHigh: forecastHigh,
            currentPercent: current,
            projectedEndPercent: projectedEnd,
            avgDailyPercent: avgRate,
            sampleDays: max(1, days.count - 1),
            hitDate: hitDate,
            hitRangeStart: hitRangeStart,
            hitRangeEnd: hitRangeEnd,
            yMax: yMax,
            baseDate: baseDate
        )
    }
}

enum OpenCodeTrendParser {
    /// 解析 go/status 与 90 天 usage export CSV，生成当前账期（月度）的每日用量趋势
    static func parse(goStatus: [String: Any], exportCSV: String, now: Date = Date()) -> OpenCodeTrendData? {
        guard let access = Parse.dict(goStatus["access"]),
              let meters = Parse.dict(access["meters"]),
              let month = Parse.dict(meters["month"]),
              let limitMicro = Parse.num(month["limitMicroCents"]), limitMicro > 0,
              let usedMicro = Parse.num(month["usedMicroCents"]), usedMicro >= 0,
              let cycleEnd = Parse.date(access["endsAt"]) ?? Parse.date(month["resetsAt"]) else {
            return nil
        }
        let calendar = OpenCodeTrendData.utcCalendar()
        let cycleStart = Parse.date(access["startsAt"])
            ?? calendar.date(byAdding: .month, value: -1, to: cycleEnd)
            ?? cycleEnd.addingTimeInterval(-30 * 86400)

        let daily = aggregateDailyCosts(csv: exportCSV)
        // 当月已有用量但导出无法解析出每日消费（接口异常 / 格式变化）时不展示会误导的平线
        if usedMicro > 0, daily.values.reduce(0, { $0 + $1.cost }) <= 0 {
            return nil
        }
        let formatter = OpenCodeTrendData.dayFormatter()
        let startDay = calendar.startOfDay(for: cycleStart)
        let lastMoment = min(now, cycleEnd)
        let endDay = calendar.startOfDay(for: lastMoment)

        var days: [OpenCodeTrendDay] = []
        var cursor = startDay
        while cursor <= endDay {
            let key = formatter.string(from: cursor)
            let entry = daily[key] ?? (cost: 0, requests: 0)
            days.append(OpenCodeTrendDay(day: key, costUSD: entry.cost, requests: entry.requests))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }

        return OpenCodeTrendData(
            cycleStart: cycleStart,
            cycleEnd: cycleEnd,
            limitUSD: limitMicro / 100_000_000,
            usedUSD: usedMicro / 100_000_000,
            days: days
        )
    }

    private static func aggregateDailyCosts(csv: String) -> [String: (cost: Double, requests: Int)] {
        let rows = parseCSV(csv)
        guard let header = rows.first else { return [:] }
        var columns: [String: Int] = [:]
        let headerTrim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))
        for (index, name) in header.enumerated() {
            let key = name.trimmingCharacters(in: headerTrim).lowercased()
            if !key.isEmpty, columns[key] == nil { columns[key] = index }
        }
        guard let dayColumn = columns["day"] else { return [:] }
        let providerColumn = columns["provider"]
        let requestsColumn = columns["requests"]
        let costUSDColumn = columns["cost_usd"]
        let costMicroColumn = columns["cost_micro_cents"]

        var parsed: [(day: String, provider: String, cost: Double, requests: Int)] = []
        for row in rows.dropFirst() {
            guard row.count > dayColumn else { continue }
            let day = row[dayColumn].trimmingCharacters(in: .whitespaces)
            guard !day.isEmpty else { continue }
            let provider = providerColumn.flatMap { $0 < row.count ? row[$0] : nil } ?? ""
            let requests = requestsColumn.flatMap { $0 < row.count ? Int(row[$0]) : nil } ?? 0
            let cost: Double
            if let costUSDColumn, costUSDColumn < row.count, let value = Parse.num(row[costUSDColumn]) {
                cost = value
            } else if let costMicroColumn, costMicroColumn < row.count, let micro = Parse.num(row[costMicroColumn]) {
                cost = micro / 100_000_000
            } else {
                continue
            }
            parsed.append((day, provider, cost, requests))
        }
        // 只统计 Go 用量；导出中可能同时有 Console 按量计费行
        let hasGoProvider = parsed.contains { $0.provider.lowercased().contains("opencode-go") }
        var out: [String: (cost: Double, requests: Int)] = [:]
        for row in parsed {
            if hasGoProvider, !row.provider.lowercased().contains("opencode-go") { continue }
            var entry = out[row.day] ?? (0, 0)
            entry.cost += row.cost
            entry.requests += row.requests
            out[row.day] = entry
        }
        return out
    }

    /// 支持引号与逗号的轻量 CSV 解析
    private static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if inQuotes {
                if character == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        index = next
                    } else {
                        inQuotes = false
                    }
                } else if character.isNewline {
                    field.append("\n")
                } else {
                    field.append(character)
                }
            } else if character == "\"" {
                inQuotes = true
            } else if character == "," {
                row.append(field)
                field = ""
            } else if character.isNewline {
                // Swift Character 会把 CRLF 视为单个换行字符，必须用 isNewline 判断
                row.append(field)
                field = ""
                if !row.isEmpty {
                    rows.append(row)
                    row = []
                }
            } else {
                field.append(character)
            }
            index = text.index(after: index)
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }
}
