import AppKit
import SwiftUI

/// 菜单栏图标和点开的卡片. 不用 SwiftUI 的 MenuBarExtra: 它的窗口会在四个角外面再垫一层系统的半透明底,
/// 去不掉. 这里用自己的无边框透明面板, 外形 (圆角、细边、阴影) 完全由 MenuBarChrome 画.
/// 卡片每次点开时新建、关上时拆掉, 不常驻内存.
@MainActor
enum MenuBarPanel {
    private static var item: NSStatusItem?
    private static var panel: Panel?
    private static var monitors: [Any] = []
    private static var observers: [NSObjectProtocol] = []
    /// 设置里调透明度时卡片一直开着, 点别处也不收起
    private static var pinned = false

    final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { MenuBarPanel.close() }
    }

    /// 启动时调用: 按「在菜单栏显示 Spacious」显示或去掉图标
    static func install() {
        update()
        // 截图 / 测试: 演示模式下 SPACIOUS_OPEN_MENUBAR=秒数, 启动后自动点开卡片
        if Demo.on, let t = ProcessInfo.processInfo.environment["SPACIOUS_OPEN_MENUBAR"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { MainActor.assumeIsolated { open() } }
        }
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { update() }
        })
    }

    static func update() {
        if Background.menuBarShown {
            guard item == nil else { return }
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            if let b = it.button {
                b.image = MenuBarLogo.templateImage
                b.setAccessibilityLabel("Spacious")
                b.target = Target.shared
                b.action = #selector(Target.toggle(_:))
                b.sendAction(on: [.leftMouseDown, .rightMouseDown])
            }
            item = it
        } else if let it = item {
            close()
            NSStatusBar.system.removeStatusItem(it)
            item = nil
        }
    }

    final class Target: NSObject {
        static let shared = Target()
        @objc func toggle(_ sender: Any?) { MainActor.assumeIsolated { MenuBarPanel.toggle() } }
    }

    static var isOpen: Bool { panel?.isVisible == true }

    static func toggle() { isOpen ? close() : open() }

    static func open(pinned pin: Bool = false) {
        if isOpen { pinned = pin; return }
        pinned = pin
        guard let button = item?.button, let bw = button.window else { return }
        let p = panel ?? makePanel()
        panel = p
        let host = NSHostingController(rootView: MenuBarRoot())
        host.sizingOptions = .preferredContentSize
        p.contentViewController = host
        position(p, under: bw.convertToScreen(button.convert(button.bounds, to: nil)))
        if pin { p.orderFront(nil) } else { p.makeKeyAndOrderFront(nil) }
        button.highlight(true)

        // 点卡片外面 (别的 App、桌面) 或按 Esc 就关上
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { close() }
        } as Any)
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: p, queue: .main) { _ in
            MainActor.assumeIsolated {
                if let b = item?.button, let w = b.window { position(p, under: w.convertToScreen(b.convert(b.bounds, to: nil))) }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { _ in
            // 打开了主窗口等: 卡片收起来
            MainActor.assumeIsolated { if NSApp.keyWindow != nil && NSApp.keyWindow !== p { close() } }
        })
    }

    static func close(force: Bool = false) {
        if pinned && !force { return }
        pinned = false
        guard let p = panel, p.isVisible else { return }
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        // 只留 install 时加的那个监听
        if observers.count > 1 { observers[1...].forEach(NotificationCenter.default.removeObserver); observers = Array(observers.prefix(1)) }
        p.orderOut(nil)
        p.contentViewController = nil   // 拆掉界面: onDisappear 停掉刷新, 内存还给系统
        item?.button?.highlight(false)
    }

    private static func makePanel() -> Panel {
        let p = Panel(contentRect: NSRect(x: 0, y: 0, width: 348, height: 400),
                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.animationBehavior = .utilityWindow
        return p
    }

    /// 卡片顶边贴着菜单栏下方, 左边和图标对齐 (超出屏幕时往里挪)
    private static func position(_ p: NSPanel, under r: NSRect) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: r.midX, y: r.midY)) } ?? NSScreen.main
        let size = p.frame.size
        var x = r.minX
        if let vf = screen?.visibleFrame { x = min(max(vf.minX + 6, x), vf.maxX - size.width - 6) }
        let top = r.minY - 5
        p.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)
    }
}

/// 卡片的根视图: 语言改了整个重画
struct MenuBarRoot: View {
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system
    var body: some View {
        MenuBarContent()
            .background(MainWindow.Registrar())
            .id(language)
            .environment(\.locale, Locale(identifier: AppLanguage.resolved))
            .environmentObject(CleanerStore.shared)
    }
}
