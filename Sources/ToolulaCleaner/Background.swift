import AppKit

/// 关掉主窗口后留在菜单栏: 不显示 Dock 图标, 所有定时刷新都停掉, 只有点开菜单栏卡片时才刷新.
/// 关掉这个选项: 关掉主窗口就退出应用.
@MainActor
enum Background {
    static let key = "keepRunningInMenuBar"

    /// 默认开启
    static var enabled: Bool {
        get { CleanerStore.defaults.object(forKey: key) as? Bool ?? true }
        set { CleanerStore.defaults.set(newValue, forKey: key) }
    }

    static var menuBarShown: Bool { UserDefaults.standard.object(forKey: "menuBarExtra") as? Bool ?? true }

    /// 轻量重启后的进程: 不开窗口、不扫描, 只留菜单栏 (ToolulaCleaner --background)
    static let launchedHidden = CommandLine.arguments.contains("--background")
    /// 关掉窗口多久后轻量重启 (把界面用过的内存全部还给系统)
    static var relaunchAfter: TimeInterval {
        // 测试: --demo 时 SPACIOUS_RELAUNCH_TEST=秒数
        if Demo.on, let t = ProcessInfo.processInfo.environment["SPACIOUS_RELAUNCH_TEST"].flatMap(Double.init) { return t }
        return 10 * 60
    }
    /// 现在忙不忙 (扫描、清理中不重启), 由主窗口交过来
    static var isBusy: () -> Bool = { false }

    /// 现在是不是在后台 (没有主窗口)
    private(set) static var active = launchedHidden
    private static var relaunchTimer: Timer?
    /// 菜单栏卡片开着
    static var popoverOpen = false

    private static var observers: [NSObjectProtocol] = []

    static func install() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { n in
            guard let w = n.object as? NSWindow, MainWindow.isMain(w) else { return }
            // 等窗口真正关掉再看还有没有别的主窗口
            DispatchQueue.main.async { MainActor.assumeIsolated { mainWindowClosed() } }
        })
        observers.append(nc.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { n in
            guard let w = n.object as? NSWindow, MainWindow.isMain(w) else { return }
            MainActor.assumeIsolated { leave() }
        })
        // 在后台时把菜单栏图标也关了: 不能让应用变得找不到, 把窗口拿回来
        observers.append(nc.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if active && !menuBarShown { MainWindow.show() }
            }
        })
    }

    static func mainWindowClosed() {
        guard !NSApp.windows.contains(where: { MainWindow.isMain($0) && $0.isVisible }) else { return }
        guard enabled else { NSApp.terminate(nil); return }
        guard menuBarShown else {
            // 菜单栏图标关着: 留在 Dock 里, 也停掉刷新
            pauseMonitors()
            active = true
            return
        }
        active = true
        NSApp.setActivationPolicy(.accessory)
        if !popoverOpen { pauseMonitors() }
        trimMemory()
        scheduleRelaunch()
    }

    /// 窗口关掉一段时间后, 换成一个只有菜单栏的新进程: 用过的界面内存 (几十 MB) 全部释放
    static func scheduleRelaunch() {
        relaunchTimer?.invalidate()
        guard !launchedHidden || revealed else { return }   // 本来就是轻量进程且没开过窗口
        relaunchTimer = Timer.scheduledTimer(withTimeInterval: relaunchAfter, repeats: false) { _ in
            MainActor.assumeIsolated { relaunchLight() }
        }
        relaunchTimer?.tolerance = 60
    }

    static func relaunchLight() {
        guard active, menuBarShown, !Demo.on || ProcessInfo.processInfo.environment["SPACIOUS_RELAUNCH_TEST"] != nil else { return }
        let u = UtilitiesManager.shared
        // 正在忙, 或者工具开着 (防休眠、隐藏桌面图标、清洁屏幕都绑在这个进程上): 过会儿再试
        let toolsOn = !Demo.on && (u.keepAwake || u.desktopIconsHidden || u.cleanScreenActive)   // 演示模式里的是假的
        if popoverOpen || isBusy() || toolsOn {
            scheduleRelaunch(); return
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        cfg.activates = false
        cfg.addsToRecentItems = false
        cfg.arguments = ["--background"] + (Demo.on ? ["--demo"] : [])
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { app, error in
            guard app != nil, error == nil else { return }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    /// 轻量进程里打开过主窗口
    static var revealed = false

    /// 窗口关掉后, 把已经释放的内存还给系统 (等界面拆完再做)
    static func trimMemory() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard active else { return }
            URLCache.shared.removeAllCachedResponses()
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    static func leave() {
        relaunchTimer?.invalidate(); relaunchTimer = nil
        if launchedHidden { revealed = true }
        guard active else { return }
        active = false
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        resumeMonitors()
    }

    /// 菜单栏卡片打开 / 关上
    static func popover(open: Bool) {
        popoverOpen = open
        if open { resumeMonitors() } else if active { pauseMonitors() }
    }

    static func pauseMonitors() {
        SystemInfo.shared.stop()
        MemoryMonitor.shared.stop()
        AgentUsageMonitor.shared.stop()
    }

    static func resumeMonitors() {
        SystemInfo.shared.start()
        MemoryMonitor.shared.start()
        AgentUsageMonitor.shared.start()
    }
}
