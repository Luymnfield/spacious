import AppKit
import Foundation
import IOKit.pwr_mgt
import SwiftUI

// 效率与屏幕小工具: 防休眠、擦屏锁、演示模式 (隐藏桌面图标)、一键息屏.
// 只会运行下面 UtilityCommand 里写死的几条命令; 单元测试里换成假的执行器, 永远不会真的息屏或重启访达.

/// 允许运行的固定命令
enum UtilityCommand: CaseIterable {
    case hideDesktopIcons, showDesktopIcons, relaunchFinder, displaySleep

    var command: Command {
        switch self {
        case .hideDesktopIcons: return Command(args: ["/usr/bin/defaults", "write", "com.apple.finder", "CreateDesktop", "-bool", "false"])
        case .showDesktopIcons: return Command(args: ["/usr/bin/defaults", "write", "com.apple.finder", "CreateDesktop", "-bool", "true"])
        case .relaunchFinder: return Command(args: ["/usr/bin/killall", "Finder"])
        case .displaySleep: return Command(args: ["/usr/bin/pmset", "displaysleepnow"])
        }
    }
}

/// 运行固定命令的执行器 (测试时换成只记录、不运行的假执行器)
protocol UtilityCommandRunner {
    func run(_ command: UtilityCommand) throws
}

/// 真实执行器: 再查一遍白名单, 并且在单元测试 / 假个人文件夹 / --demo 下拒绝运行
struct SystemUtilityRunner: UtilityCommandRunner {
    func run(_ command: UtilityCommand) throws {
        guard UtilitiesManager.mayTouchSystem else {
            throw NSError(domain: "ToolulaCleaner", code: 20, userInfo: [NSLocalizedDescriptionKey: L("测试或演示模式下不会运行系统命令")])
        }
        try Commands.execute(command.command)
    }
}

/// 防休眠用的电源断言 (测试时换成假的)
protocol PowerAssertionProvider {
    /// 成功时返回断言 ID
    func create(reason: String) -> UInt32?
    func release(_ id: UInt32)
}

/// IOKit 电源断言: 阻止显示器 (和系统) 因为闲置而睡眠
struct IOKitPowerAssertions: PowerAssertionProvider {
    func create(reason: String) -> UInt32? {
        guard UtilitiesManager.mayTouchSystem else { return nil }
        var id: IOPMAssertionID = 0
        let r = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                                            IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &id)
        return r == kIOReturnSuccess ? id : nil
    }

    func release(_ id: UInt32) {
        IOPMAssertionRelease(id)
    }
}

/// 擦屏锁的解锁状态机: 按住 ESC 或解锁按钮满 1.5 秒才退出; 中途松开就重来.
/// 另外有一个最长时间, 到时间自动退出, 永远不会被锁住
struct CleanScreenUnlock: Equatable {
    static let holdDuration: TimeInterval = 1.5
    static let maxDuration: TimeInterval = 180

    let startedAt: Date
    private(set) var holdStartedAt: Date?
    private(set) var unlocked = false

    init(startedAt: Date) { self.startedAt = startedAt }

    var isHolding: Bool { holdStartedAt != nil }

    /// 开始按住 (重复的按键事件不会重新计时)
    mutating func press(at now: Date) {
        guard !unlocked, holdStartedAt == nil else { return }
        holdStartedAt = now
    }

    /// 松开: 没按满就清零
    mutating func release(at now: Date) {
        guard !unlocked else { return }
        if progress(at: now) >= 1 { unlocked = true }
        holdStartedAt = nil
    }

    /// 0...1 按住的进度
    func progress(at now: Date) -> Double {
        if unlocked { return 1 }
        guard let h = holdStartedAt else { return 0 }
        return min(1, max(0, now.timeIntervalSince(h) / Self.holdDuration))
    }

    /// 定时调用: 按满了或超过最长时间就解锁. 返回是否已经解锁
    @discardableResult
    mutating func tick(at now: Date) -> Bool {
        if !unlocked && (progress(at: now) >= 1 || now.timeIntervalSince(startedAt) >= Self.maxDuration) {
            unlocked = true
            holdStartedAt = nil
        }
        return unlocked
    }

    /// 还剩几秒自动退出
    func secondsUntilAutoExit(at now: Date) -> Int {
        max(0, Int((Self.maxDuration - now.timeIntervalSince(startedAt)).rounded(.up)))
    }
}

@MainActor
final class UtilitiesManager: ObservableObject {
    static let shared = UtilitiesManager()

    /// 单元测试、假个人文件夹 (e2e)、--demo 截图时都不碰真实系统
    nonisolated static var mayTouchSystem: Bool {
        let env = ProcessInfo.processInfo.environment
        let underTests = env["XCTestConfigurationFilePath"] != nil || env["XCTestBundlePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        return !underTests && !Demo.on && Commands.enabled
    }

    @Published private(set) var keepAwake = false
    @Published private(set) var desktopIconsHidden = false
    @Published private(set) var cleanScreenActive = false
    @Published var lastError: String?

    private let power: PowerAssertionProvider
    private let runner: UtilityCommandRunner
    private var assertionID: UInt32?
    private var terminateObserver: NSObjectProtocol?
    private let readDesktopSetting: () -> Bool?

    init(power: PowerAssertionProvider = IOKitPowerAssertions(),
         runner: UtilityCommandRunner = SystemUtilityRunner(),
         readDesktopSetting: @escaping () -> Bool? = UtilitiesManager.finderCreatesDesktop) {
        self.power = power
        self.runner = runner
        self.readDesktopSetting = readDesktopSetting
        if Demo.on {
            keepAwake = true
        } else {
            desktopIconsHidden = Self.iconsHidden(createDesktop: readDesktopSetting())
        }
        // 退出 App 时一定释放防休眠断言
        terminateObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                   object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseAssertion() }
        }
    }

    deinit {
        if let o = terminateObserver { NotificationCenter.default.removeObserver(o) }
        if let id = assertionID { power.release(id) }
    }

    // MARK: 防休眠

    func setKeepAwake(_ on: Bool) {
        if Demo.on { keepAwake = on; return }
        if on {
            guard assertionID == nil else { keepAwake = true; return }
            if let id = power.create(reason: "Spacious Keep Awake") {
                assertionID = id
                keepAwake = true
            } else {
                keepAwake = false
                lastError = L("没能开启防休眠")
            }
        } else {
            releaseAssertion()
        }
    }

    func toggleKeepAwake() { setKeepAwake(!keepAwake) }

    private func releaseAssertion() {
        if let id = assertionID { power.release(id) }
        assertionID = nil
        keepAwake = false
    }

    // MARK: 演示模式 (隐藏桌面图标)

    /// Finder 的 CreateDesktop 设置: false = 桌面图标隐藏. 没设置过时为 nil (默认显示)
    nonisolated static func finderCreatesDesktop() -> Bool? {
        let v = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString)
        return parseBool(v)
    }

    nonisolated static func parseBool(_ v: Any?) -> Bool? {
        if let n = v as? NSNumber { return n.boolValue }
        if let s = (v as? String)?.lowercased() {
            if ["1", "true", "yes"].contains(s) { return true }
            if ["0", "false", "no"].contains(s) { return false }
        }
        return nil
    }

    nonisolated static func iconsHidden(createDesktop: Bool?) -> Bool { createDesktop == false }

    /// 隐藏 / 显示桌面图标 (写入 Finder 设置, 然后重启访达), 随时可以恢复
    func setPresentationMode(_ hide: Bool) {
        if Demo.on { desktopIconsHidden = hide; return }
        do {
            try runner.run(hide ? .hideDesktopIcons : .showDesktopIcons)
            try runner.run(.relaunchFinder)
            desktopIconsHidden = hide
        } catch {
            lastError = error.localizedDescription
            desktopIconsHidden = Self.iconsHidden(createDesktop: readDesktopSetting())
        }
    }

    func togglePresentationMode() { setPresentationMode(!desktopIconsHidden) }

    // MARK: 一键息屏

    func sleepDisplay() {
        if Demo.on { return }
        do { try runner.run(.displaySleep) } catch { lastError = error.localizedDescription }
    }

    // MARK: 擦屏锁

    func startCleanScreen() {
        guard !cleanScreenActive else { return }
        cleanScreenActive = true
        CleanScreenController.shared.show { [weak self] in self?.cleanScreenActive = false }
    }
}

// MARK: - 擦屏锁窗口

/// 无边框的窗口默认不能成为 key window, 这里允许它接收键盘事件 (把按键都吃掉)
final class CleanScreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class CleanScreenModel: ObservableObject {
    @Published var state = CleanScreenUnlock(startedAt: Date())
    @Published var now = Date()
    @Published var buttonHeld = false
    @Published var escHeld = false

    func press() { state.press(at: Date()) }
    func release() {
        guard !buttonHeld && !escHeld else { return }
        state.release(at: Date())
    }
}

@MainActor
final class CleanScreenController {
    static let shared = CleanScreenController()

    private var windows: [NSWindow] = []
    private var monitor: Any?
    private var timer: Timer?
    private var model: CleanScreenModel?
    private var onExit: (() -> Void)?
    private var savedOptions: NSApplication.PresentationOptions = []

    func show(onExit: @escaping () -> Void) {
        guard windows.isEmpty else { return }
        self.onExit = onExit
        let model = CleanScreenModel()
        self.model = model

        for screen in NSScreen.screens {
            let w = CleanScreenWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.isOpaque = true
            w.backgroundColor = .black
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: CleanScreenOverlay(model: model, showControls: screen == NSScreen.main))
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
        windows.first(where: { $0.screen == NSScreen.main })?.makeKey()
        NSApp.activate(ignoringOtherApps: true)

        // 菜单栏和程序坞藏起来, ⌘Tab 不切走; 「强制退出」(⌘⌥Esc) 保留, 万一出问题也能退出
        savedOptions = NSApp.presentationOptions
        NSApp.presentationOptions = [.hideDock, .hideMenuBar, .disableProcessSwitching, .disableHideApplication]

        // 吃掉所有按键; 只看 ESC (keyCode 53) 有没有一直按着
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged, .scrollWheel]) { [weak self] e in
            guard let self, let model = self.model else { return nil }
            if e.keyCode == 53 {
                if e.type == .keyDown && !model.escHeld { model.escHeld = true; model.press() }
                if e.type == .keyUp { model.escHeld = false; model.release() }
            }
            return nil
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
            MainActor.assumeIsolated {
                let c = CleanScreenController.shared
                guard let m = c.model else { return }
                m.now = Date()
                if m.state.tick(at: m.now) { c.close() }
            }
        }
    }

    func close() {
        timer?.invalidate(); timer = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NSApp.presentationOptions = savedOptions
        windows.forEach { $0.orderOut(nil); $0.close() }
        windows.removeAll()
        model = nil
        let done = onExit
        onExit = nil
        done?()
    }
}

/// 擦屏时满屏的黑色遮罩: 中间一句说明 + 按住解锁的按钮与进度圈
struct CleanScreenOverlay: View {
    @ObservedObject var model: CleanScreenModel
    let showControls: Bool

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if showControls {
                VStack(spacing: 22) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(.white.opacity(0.55))
                    Text(L("擦屏模式已开启"))
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                    Text(L("屏幕和键盘已锁定，可以放心擦拭。"))
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.55))
                    unlockButton
                    Text(L("按住 ESC（1.5 秒）或按住解锁按钮退出"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                    Text(L("%@ 秒后自动退出", "\(model.state.secondsUntilAutoExit(at: model.now))"))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var unlockButton: some View {
        let p = model.state.progress(at: model.now)
        return ZStack {
            Circle().stroke(.white.opacity(0.15), lineWidth: 5)
            Circle().trim(from: 0, to: p)
                .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 4) {
                Image(systemName: p > 0 ? "lock.open" : "lock")
                    .font(.system(size: 22, weight: .medium))
                Text(L("按住解锁"))
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.85))
        }
        .frame(width: 96, height: 96)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !model.buttonHeld { model.buttonHeld = true; model.press() }
                }
                .onEnded { _ in
                    model.buttonHeld = false
                    model.release()
                }
        )
        .accessibilityLabel(L("按住解锁"))
    }
}
