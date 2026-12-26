import AppKit

@main
struct QuotaBarApp {
    @MainActor
    static func main() {
        let arguments = CommandLine.arguments

        #if DEBUG
        if let index = arguments.firstIndex(of: "--preview"), index + 1 < arguments.count {
            PreviewRunner.run(to: arguments[index + 1])
            return
        }
        if arguments.contains("--selftest") {
            SelfTestRunner.run()
            return
        }
        if arguments.contains("--import-sources") {
            for source in ClientImporter.availableSources() {
                let providers = ClientImporter.providers(for: source)
                print("== \(source.name) (\(providers.count))")
                for p in providers {
                    print("  - \(p.name) [\(p.adapter.rawValue)] base=\(p.baseURL)")
                }
            }
            return
        }
        if arguments.contains("--init-from-zcode") {
            let providers = ClientImporter.providers(for: .zcode)
            ConfigStore().save(AppConfig(providers: providers))
            print("saved \(providers.count) providers to \(AppPaths.configURL.path)")
            return
        }
        #endif

        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}
