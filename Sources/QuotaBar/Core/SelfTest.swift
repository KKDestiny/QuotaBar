#if DEBUG
import Foundation

/// 开发自用：`QuotaBar --selftest [--zcode]` 直接请求各家额度接口并打印摘要（绝不打印 Key）。
/// 配合 QUOTABAR_HOME 指向临时目录，避免读写真实配置。
enum SelfTestRunner {
    static func run() {
        let args = CommandLine.arguments
        let useZCode = args.contains("--zcode") || ProcessInfo.processInfo.environment["QUOTABAR_SELFTEST_ZCODE"] == "1"

        let providers: [ProviderConfig]
        if useZCode {
            providers = ClientImporter.providers(for: .zcode)
        } else if args.contains("--all-sources") {
            var seen = Set<String>()
            providers = ClientImporter.availableSources().flatMap { ClientImporter.providers(for: $0) }.filter {
                seen.insert("\($0.adapter.rawValue)|\($0.apiKey)").inserted
            }
        } else {
            providers = ConfigStore().load().providers
        }

        if providers.isEmpty {
            print("no providers to test")
            exit(0)
        }

        Task {
            for provider in providers {
                let result = await QuotaService.fetch(provider: provider)
                print("== \(provider.name) [\(provider.adapter.rawValue)] base=\(provider.resolvedBaseURL)")
                if result.ok {
                    if let plan = result.plan {
                        print("  plan: \(plan.name ?? "-") status=\(plan.status ?? "-") autoRenew=\(plan.autoRenew.map { String($0) } ?? "-") renew=\(plan.renewAt.map { QuotaFormat.day($0) } ?? "-")")
                    }
                    for window in result.windows {
                        let reset = window.resetAt.map { QuotaFormat.dateTime($0) } ?? "-"
                        print("  window: \(window.label) used=\(String(format: "%.1f", window.usedPercent))% reset=\(reset)")
                    }
                    if let balance = result.balance {
                        print("  balance: \(balance.currency) \(QuotaFormat.amount(balance.amount)) granted=\(balance.granted.map { QuotaFormat.amount($0) } ?? "-") toppedUp=\(balance.toppedUp.map { QuotaFormat.amount($0) } ?? "-")")
                    }
                    if let trend = result.trend {
                        let analysis = trend.analysis()
                        let hit = analysis.hitDate.map { QuotaFormat.day($0) } ?? "-"
                        let range = (analysis.hitRangeStart != nil && analysis.hitRangeEnd != nil)
                            ? "\(QuotaFormat.day(analysis.hitRangeStart!))~\(QuotaFormat.day(analysis.hitRangeEnd!))" : "-"
                        print("  trend: days=\(trend.days.count) current=\(String(format: "%.1f", analysis.currentPercent))% projected=\(String(format: "%.1f", analysis.projectedEndPercent))% avg=\(String(format: "%.2f", analysis.avgDailyPercent))%/day yMax=\(Int(analysis.yMax)) hit=\(hit) range=\(range)")
                    }
                    if result.windows.isEmpty && result.balance == nil {
                        print("  (ok, no windows/balance)")
                    }
                } else {
                    print("  ERROR: \(result.error ?? "unknown")")
                }
            }
            exit(0)
        }
        RunLoop.main.run()
    }
}
#endif
