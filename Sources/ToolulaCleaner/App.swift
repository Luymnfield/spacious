import AppKit
import SwiftUI

@main
struct ToolulaCleanerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = CleanerStore()
    @StateObject private var uninstall = UninstallStore()
    @StateObject private var duplicates = DuplicateStore()
    @StateObject private var startup = StartupStore()
    @StateObject private var diskMap = DiskMapStore()
    /// 界面语言 (改了之后整个界面重画, 菜单栏也跟着变)
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system
    /// 在菜单栏显示 (剩余空间 + 快捷操作)
    @AppStorage("menuBarExtra") private var menuBar = false

    init() {
        // 端到端测试: --fake-home <临时文件夹>  把这个文件夹当成个人文件夹 (scripts/e2e.swift 用).
        // 只接受系统临时目录里的文件夹, 不可能被指到别的地方; 清理记录也存到单独的设置文件里
        if let i = CommandLine.arguments.firstIndex(of: "--fake-home"), i + 1 < CommandLine.arguments.count,
           let real = realpath(CommandLine.arguments[i + 1], nil) {
            let path = String(cString: real)
            free(real)
            let tmp = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) } ?? "/nonexistent"
            guard path.hasPrefix(tmp + "/") else {
                FileHandle.standardError.write(Data("--fake-home 只能用系统临时目录里的文件夹\n".utf8))
                exit(2)
            }
            Scanner.home = URL(fileURLWithPath: path, isDirectory: true)
            CleanerStore.defaults = UserDefaults(suiteName: "com.toolula.cleaner.e2e") ?? .standard
            // 启动项: 只看假个人文件夹里的, 开关也只记在内存里, 不改真实的系统设置
            Startup.systemDirs = []
            Startup.launchctl = FakeLaunchctl.run
        }
        // 给脚本用: ToolulaCleaner --json  扫描所有类别, 用 JSON 打印结果, 不删除任何东西
        if CommandLine.arguments.contains("--json") {
            let ctx = ScanContext(running: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)),
                                  largeThreshold: 500_000_000, downloadsDays: 90)
            var cats: [[String: Any]] = []
            for k in CategoryKind.allCases where k != .largeFiles {
                let r = Scanner.scan(k, ctx)
                cats.append(["category": k.rawValue, "title": k.longTitle, "total": r.items.reduce(0) { $0 + $1.size },
                             "error": r.error as Any,
                             "items": r.items.map { i -> [String: Any] in
                                 var d: [String: Any] = ["name": i.name, "size": i.size, "safe": i.safe, "detail": i.detail]
                                 if let c = i.command { d["command"] = c.args; d["admin"] = c.admin } else { d["path"] = i.url.path }
                                 if let n = i.note { d["note"] = n }
                                 if let days = i.idleDays { d["idleDays"] = days }
                                 return d
                             }])
            }
            let disk = (try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]))
            let out: [String: Any] = ["app": "Toolula Trim", "date": ISO8601DateFormatter().string(from: Date()),
                                      "disk": ["total": disk?.volumeTotalCapacity ?? 0, "free": disk?.volumeAvailableCapacityForImportantUsage ?? 0],
                                      "categories": cats]
            if let d = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                FileHandle.standardOutput.write(d)
                print()
            }
            exit(0)
        }
        // 命令行自测: ToolulaCleaner --report  只扫描并打印结果, 不删除任何东西
        if CommandLine.arguments.contains("--report") {
            let ctx = ScanContext(running: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)),
                                  largeThreshold: 500_000_000, downloadsDays: 90)
            for k in CategoryKind.allCases {
                let start = Date()
                let r = Scanner.scan(k, ctx)
                let total = r.items.reduce(0) { $0 + $1.size }
                print("\(k.longTitle): \(r.items.count) 项, \(Scanner.bytes(total)), \(String(format: "%.1f", Date().timeIntervalSince(start)))s \(r.error ?? "")")
                for i in r.items.prefix(4) {
                    print("    \(i.selected ? "☑" : "☐") \(i.name)  \(Scanner.bytes(i.size))  \(i.note ?? "")  safe=\(Safety.allowed(i.url, kind: k))")
                }
            }
            // 卸载: 列应用 / 算大小 / 找残留
            var t = Date()
            let apps = Uninstaller.listApps()
            print(String(format: "应用列表: %d 个, %.2fs", apps.count, Date().timeIntervalSince(t)))
            t = Date()
            let sizes = FastWalker.sizes(apps.map(\.url.path))
            print(String(format: "应用大小: %@, %.2fs", Scanner.bytes(sizes.reduce(0, +)), Date().timeIntervalSince(t)))
            for name in ["Google Chrome", "Claude", "Lightroom Classic"] {
                guard let a = apps.first(where: { $0.name.contains(name) }) else { continue }
                t = Date()
                let l = Uninstaller.leftovers(for: a, others: apps.map(\.bundleID))
                print(String(format: "  %@ (%@): %d 个残留, %@, %.2fs", a.name, a.bundleID, l.count,
                             Scanner.bytes(l.reduce(0) { $0 + $1.size }), Date().timeIntervalSince(t)))
                for i in l.prefix(6) { print("      \(i.detail) / \(i.name)  \(Scanner.bytes(i.size))  safe=\(Uninstaller.allowed(i.url, isApp: false))") }
            }
            t = Date()
            let o = Uninstaller.orphans(installed: apps)
            print(String(format: "已删除应用残留: %d 项, %@, %.2fs", o.count, Scanner.bytes(o.reduce(0) { $0 + $1.size }), Date().timeIntervalSince(t)))
            for i in o.prefix(12) { print("      \(i.name)  \(i.detail)  \(Scanner.bytes(i.size))") }
            t = Date()
            let cp = AppCopies.find()
            print(String(format: "重复的应用: %d 组, %.2fs", cp.count, Date().timeIntervalSince(t)))
            for g in cp { print("      \(g.name): " + g.copies.map { "\($0.selected ? "☑" : "☐") \(Scanner.short($0.url))\($0.inBuildFolder ? " [编译]" : "")\($0.running ? " [运行中]" : "")" }.joined(separator: " | ")) }
            t = Date()
            let d = Duplicates.find(minSize: 1_000_000)
            print(String(format: "重复文件: %d 组, 可腾出 %@, %.2fs", d.count, Scanner.bytes(d.reduce(0) { $0 + $1.wasted }), Date().timeIntervalSince(t)))
            for g in d.prefix(5) { print("      \(g.files.count) × \(Scanner.bytes(g.size))  \(g.files.map { Scanner.short($0.url) }.joined(separator: " | "))") }
            t = Date()
            let s = Startup.list()
            print(String(format: "启动项: %d 个, %.2fs", s.count, Date().timeIntervalSince(t)))
            for i in s { print("      [\(i.scope)] \(i.disabled ? "关" : "开") \(i.running ? "运行中" : "") \(i.name) (\(i.label)) \(i.programMissing ? "程序不存在" : "")") }
            t = Date()
            let m = DiskMap.children(of: Scanner.home)
            print(String(format: "空间地图 (个人文件夹): %@, %.2fs", Scanner.bytes(m.reduce(0) { $0 + $1.size }), Date().timeIntervalSince(t)))
            for n in m.prefix(6) { print("      \(n.name)  \(Scanner.bytes(n.size))") }
            exit(0)
        }
    }

    var body: some Scene {
        WindowGroup(id: MainWindow.id) {
            RootView()
                .id(language)
                .environment(\.locale, Locale(identifier: AppLanguage.resolved))
                .environmentObject(store)
                .environmentObject(uninstall)
                .environmentObject(duplicates)
                .environmentObject(startup)
                .environmentObject(diskMap)
                .frame(minWidth: 1040, minHeight: 560)
                .background(WindowAccessor { WindowSetup.apply(to: $0) })
                .background(MainWindow.Registrar())
                .onAppear {
                    // 关掉窗口后再从 Dock 打开, 窗口会重新创建: 下面这些只做一次 (扫描结果都还在)
                    guard !MainWindow.didSetUp else { return }
                    MainWindow.didSetUp = true
                    AppAppearance.apply(.current)
                    uninstall.cleaner = store
                    duplicates.cleaner = store
                    startup.cleaner = store
                    diskMap.cleaner = store
                    SystemInfo.shared.start()
                    MemoryMonitor.shared.start()
                    store.scan(CategoryKind.quick)
                    Weekly.start(store)
                    // 调试: --section largeFiles 直接打开某一页
                    if let i = CommandLine.arguments.firstIndex(of: "--section"), i + 1 < CommandLine.arguments.count,
                       let arg = Optional(CommandLine.arguments[i + 1]) {
                        if arg == "uninstall" { store.section = .uninstall }
                        else if arg == "appCopies" { store.section = .uninstall; uninstall.tab = .copies }
                        else if arg == "memory" { store.section = .memory }
                        else if arg == "startup" { store.section = .startup }
                        else if arg == "duplicates" { store.section = .duplicates }
                        else if arg == "diskMap" { store.section = .diskMap }
                        else if let k = CategoryKind(rawValue: arg) { store.section = .category(k) }
                    }
                    // 产品截图: 所有类别都扫描一遍, 重复文件也先找好
                    if Demo.on {
                        store.scan(CategoryKind.allCases)
                        if store.section == .duplicates { duplicates.scan() }
                    }
                }
        }
        .onChange(of: language) {
            // 已经扫描出来的结果和电脑信息里也有文字 (例如「正在运行」「14 核 CPU」), 用新语言重新整理一遍
            store.relocalize()
            uninstall.relocalize()
            SystemInfo.shared.loadHardware()
        }
        .defaultSize(width: WindowSetup.size.width, height: WindowSetup.size.height)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .help) {
                Button(L("Toolula 官网")) { NSWorkspace.shared.open(Toolula.website) }
            }
            CommandMenu(L("清理")) {
                Button(L("全面扫描")) { store.scan(CategoryKind.full) }.keyboardShortcut("r")
                Button(L("清理所选")) { store.requestClean(CategoryKind.allCases) }.keyboardShortcut(.delete, modifiers: .command)
                Button(L("只勾选放心删的")) { store.selectSafeOnly() }.keyboardShortcut("e")
            }
            CommandGroup(after: .sidebar) {
                Button(L("概览")) { store.section = .home }.keyboardShortcut("1")
                Button(L("清理")) { store.section = .category(store.lastCategory) }.keyboardShortcut("2")
                Button(L("卸载")) { store.section = .uninstall }.keyboardShortcut("3")
                Button(L("启动项")) { store.section = .startup }.keyboardShortcut("4")
                Button(L("重复项")) { store.section = .duplicates }.keyboardShortcut("5")
                Button(L("空间")) { store.section = .diskMap }.keyboardShortcut("6")
                Button(L("内存")) { store.section = .memory }.keyboardShortcut("7")
                Divider()
            }
        }
    }
}

enum SimulatorShutdown {
    static let key = "shutdownSimulators"
    static var enabled: Bool {
        get { CleanerStore.defaults.object(forKey: key) as? Bool ?? true }
        set { CleanerStore.defaults.set(newValue, forKey: key) }
    }
}

// MARK: - 关掉窗口后点 Dock 图标重新打开

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // 关机 / 重启时先把模拟器关掉: 开着的 iOS 模拟器会让 macOS 多等半分钟
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: nil) { _ in
            guard SimulatorShutdown.enabled, Commands.hasSimulators else { return }
            _ = Commands.run(["/usr/bin/xcrun", "simctl", "shutdown", "all"], timeout: 15)
        }
    }

    /// 点 Dock 图标 (或在访达里再打开一次) 时, 没有可见窗口就把主窗口找回来
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if flag { return true }
        return !MainWindow.show()
    }
}

enum MainWindow {
    static let id = "main"
    static var didSetUp = false
    /// SwiftUI 打开新窗口的方法, 由窗口里的视图交过来
    static var open: (() -> Void)?

    /// 已经有主窗口 (最小化 / 隐藏) 就把它拿到前面; 窗口被关掉了就新开一个
    @discardableResult
    static func show() -> Bool {
        NSApp.unhide(nil)
        if let w = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) && ($0.isMiniaturized || !$0.isVisible) && $0.contentView != nil && $0.identifier?.rawValue.hasPrefix(id) == true }) {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return true
        }
        guard let open else { return false }
        open()
        NSApp.activate()
        return true
    }

    /// 放在窗口里, 把 openWindow 交给 MainWindow
    struct Registrar: View {
        @Environment(\.openWindow) private var openWindow
        var body: some View {
            Color.clear.frame(width: 0, height: 0)
                .onAppear { MainWindow.open = { openWindow(id: MainWindow.id) } }
        }
    }
}

enum Toolula {
    /// 官网
    static let website = URL(string: "https://toolula.com/")!
}


// MARK: - 白天 / 夜间模式

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return L("跟随系统")
        case .light: return L("白天模式")
        case .dark: return L("夜间模式")
        }
    }
    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }
    static var current: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system
    }
    static func apply(_ a: AppAppearance) {
        UserDefaults.standard.set(a.rawValue, forKey: "appearance")
        switch a {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
