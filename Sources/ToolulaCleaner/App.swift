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
    @StateObject private var maintenance = MaintenanceStore()
    /// 界面语言 (改了之后整个界面重画, 菜单栏也跟着变)
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system
    /// 在菜单栏显示 Spacious 品牌图标与实时状态卡片（默认开启）
    @AppStorage("menuBarExtra") private var menuBar = true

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
        // 命令行模式: status / history / clean / installer / slim / optimize / --json / --report
        if let cliResult = CLI.run(args: CommandLine.arguments) {
            if !cliResult.stdout.isEmpty {
                FileHandle.standardOutput.write(Data(cliResult.stdout.utf8))
            }
            if !cliResult.stderr.isEmpty {
                FileHandle.standardError.write(Data(cliResult.stderr.utf8))
            }
            exit(cliResult.exitCode)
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
                .environmentObject(maintenance)
                .frame(minWidth: 1040, minHeight: 560)
                .background(WindowAccessor { WindowSetup.apply(to: $0) })
                .background(MainWindow.Registrar())
                .onAppear {
                    // 关掉窗口后再从 Dock 打开, 窗口会重新创建: 下面这些只做一次 (扫描结果都还在)
                    guard !MainWindow.didSetUp else { return }
                    // 轻量进程启动时系统自己开的窗口: 不扫描, 马上关掉 (WindowSetup 已经把它变成透明)
                    if Background.launchedHidden && !Background.revealed { return }
                    let s = store
                    Background.isBusy = { s.isScanning || s.cleaning }
                    MainWindow.didSetUp = true
                    AppAppearance.apply(.current)
                    uninstall.cleaner = store
                    duplicates.cleaner = store
                    startup.cleaner = store
                    diskMap.cleaner = store
                    maintenance.cleaner = store
                    SystemInfo.shared.start()
                    MemoryMonitor.shared.start()
                    AgentUsageMonitor.shared.start()
                    store.scan(CategoryKind.quick)
                    Weekly.start(store)
                    // 调试: --section largeFiles 直接打开某一页
                    if let i = CommandLine.arguments.firstIndex(of: "--section"), i + 1 < CommandLine.arguments.count,
                       let arg = Optional(CommandLine.arguments[i + 1]) {
                        if arg == "uninstall" { store.section = .uninstall }
                        else if arg == "appCopies" { store.section = .uninstall; uninstall.tab = .copies }
                        else if arg == "appSlim" { store.section = .uninstall; uninstall.tab = .slim }
                        else if arg == "leftovers" { store.section = .uninstall; uninstall.tab = .orphans }
                        else if arg == "maintenance" { store.section = .maintenance }
                        else if arg == "memory" { store.section = .memory }
                        else if arg == "utilities" { store.section = .utilities }
                        else if arg == "recovery" { store.section = .recovery }
                        else if arg == "startup" { store.section = .startup }
                        else if arg == "duplicates" { store.section = .duplicates }
                        else if arg == "diskMap" { store.section = .diskMap }
                        else if let k = CategoryKind(rawValue: arg) { store.section = .category(k) }
                    }
                    // 产品截图: --demo --menubar-preview 把菜单栏弹窗的内容放进一个普通窗口里 (只在演示模式下)
                    if Demo.on && CommandLine.arguments.contains("--menubar-preview") {
                        MenuBarPreview.show(store: store)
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
        .hiddenOnBackgroundLaunch()
        .defaultSize(width: WindowSetup.size.width, height: WindowSetup.size.height)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                if Updates.available { Button(L("检查更新…")) { Updates.shared.check() } }
            }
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
                Button(L("维护")) { store.section = .maintenance }.keyboardShortcut("7")
                Button(L("监控")) { store.section = .memory }.keyboardShortcut("8")
                Button(L("工具")) { store.section = .utilities }.keyboardShortcut("9")
                Button(L("找回")) { store.section = .recovery }.keyboardShortcut("0")
                Divider()
            }
        }

        MenuBarExtra(isInserted: $menuBar) {
            MenuBarContent()
                .background(MainWindow.Registrar())
                .id(language)
                .environment(\.locale, Locale(identifier: AppLanguage.resolved))
                .environmentObject(store)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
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
    func applicationWillFinishLaunching(_ notification: Notification) {
        // 轻量进程: 一开始就不显示 Dock 图标
        if Background.launchedHidden { NSApp.setActivationPolicy(.accessory) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppAppearance.apply(.current)
        Background.install()
        // 自动更新: 轻量进程打开窗口时才启动 (见 Background.leave)
        if !Background.launchedHidden { Updates.shared.start() }
        // 轻量进程没有窗口, 拿不到 openWindow: 用一个不显示的视图把它取出来
        if Background.launchedHidden {
            let host = NSHostingView(rootView: MainWindow.Grabber())
            host.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
            host.layoutSubtreeIfNeeded()
            MainWindow.grabberHost = host
            // 已经有一个 (同一位置的) Spacious 在运行: 比如刚打开「登录时启动」时系统马上又启动了一个. 让给它
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                let me = Bundle.main.bundleURL.standardizedFileURL
                let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                    .filter { $0.processIdentifier != getpid() && $0.bundleURL?.standardizedFileURL == me }
                if !others.isEmpty && !Background.revealed { MainActor.assumeIsolated { Background.quit() } }
            }
            // 登录时启动了, 但菜单栏图标关着: 不能让应用看不见, 打开窗口
            if !Background.menuBarShown { DispatchQueue.main.async { MainActor.assumeIsolated { _ = MainWindow.show() } } }
        }
        // 关机 / 重启时先把模拟器关掉: 开着的 iOS 模拟器会让 macOS 多等半分钟
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: nil) { _ in
            guard SimulatorShutdown.enabled, Commands.hasSimulators else { return }
            _ = Commands.run(["/usr/bin/xcrun", "simctl", "shutdown", "all"], timeout: 15)
        }
    }

    /// ⌘Q / Dock「退出」: 开着「关闭后在菜单栏继续运行」时只关窗口
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Background.shouldTerminate() ? .terminateNow : .terminateCancel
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
    @MainActor @discardableResult
    static func show() -> Bool {
        if Background.launchedHidden { Background.revealed = true }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        NSApp.unhide(nil)
        if let w = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) && $0.contentView != nil && $0.identifier?.rawValue.hasPrefix(id) == true }) {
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

    /// 是不是主窗口 (不算菜单栏卡片和其他小窗口)
    static func isMain(_ w: NSWindow) -> Bool {
        !(w is NSPanel) && w.identifier?.rawValue.hasPrefix(id) == true
    }

    static var grabberHost: NSView?

    /// 不放进窗口也能取出 openWindow (body 一算就交出去)
    struct Grabber: View {
        @Environment(\.openWindow) private var openWindow
        var body: some View {
            let w = openWindow
            MainWindow.open = MainWindow.open ?? { w(id: MainWindow.id) }
            return Color.clear.frame(width: 1, height: 1)
        }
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
    /// 产品截图: --demo 时可以用环境变量 SPACIOUS_APPEARANCE=light|dark 指定外观, 不改真实设置
    static var demoOverride: AppAppearance? {
        Demo.on ? ProcessInfo.processInfo.environment["SPACIOUS_APPEARANCE"].flatMap(AppAppearance.init(rawValue:)) : nil
    }
    static var current: AppAppearance {
        demoOverride ?? AppAppearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system
    }
    static func apply(_ a: AppAppearance) {
        if demoOverride == nil { UserDefaults.standard.set(a.rawValue, forKey: "appearance") }
        switch a {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

/// 截图用: 菜单栏弹窗内容的独立窗口 (只在 --demo 时可用)
@MainActor
enum MenuBarPreview {
    static var window: NSWindow?
    static func show(store: CleanerStore) {
        let host = NSHostingView(rootView: MenuBarContent().environmentObject(store))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.titled, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Spacious Menu Bar Preview"
        w.contentView = host
        w.setContentSize(host.fittingSize)
        w.center()
        w.orderFrontRegardless()
        window = w
        // 内容量好高度后再贴合一次
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { w.setContentSize(host.fittingSize) }
    }
}

extension Scene {
    /// 轻量进程 (--background) 启动时不开主窗口
    func hiddenOnBackgroundLaunch() -> some Scene {
        if #available(macOS 15.0, *) {
            return defaultLaunchBehavior(Background.launchedHidden ? .suppressed : .automatic)
        } else {
            return self
        }
    }
}
