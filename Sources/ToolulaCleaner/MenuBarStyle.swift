import AppKit
import SwiftUI

/// 菜单栏卡片的外观: 透明度可以在设置里调; 圆角、细边框和阴影跟系统的菜单一样
enum MenuBarStyle {
    static let opacityKey = "menuBarOpacity"
    /// 透明度最多 90% (不透明度最低 0.1)
    static let maxTransparency = 0.9

    /// 截图用: 演示模式下 SPACIOUS_MENUBAR_OPACITY=0.8 (不改真实设置)
    static let demoOpacity: Double? = Demo.on ? ProcessInfo.processInfo.environment["SPACIOUS_MENUBAR_OPACITY"].flatMap(Double.init) : nil

    /// 系统菜单的圆角: macOS 26 起更圆
    static var radius: CGFloat {
        if #available(macOS 26, *) { return 16 }
        return 12
    }

    /// 设置里显示的文字: 透明度 0% / 5% / …
    static func label(_ opacity: Double) -> String {
        opacity >= 1 ? L("不透明") : "\(Int(((1 - opacity) * 100).rounded()))%"
    }

    /// 卡片比底色稍微实一点, 字才看得清
    static func cardOpacity(_ opacity: Double) -> Double { opacity >= 1 ? 1 : min(1, opacity + 0.06) }
}

/// 卡片底色的不透明度 (菜单栏卡片里跟着设置变)
private struct CardOpacityKey: EnvironmentKey { static let defaultValue: Double = 1 }
extension EnvironmentValues {
    var cardOpacity: Double {
        get { self[CardOpacityKey.self] }
        set { self[CardOpacityKey.self] = newValue }
    }
}

/// 菜单栏卡片的底: 系统的毛玻璃 + 半透明底色, 圆角 + 内侧一圈很细的亮边 (和系统菜单一样)
struct MenuBarChrome: ViewModifier {
    var opacity: Double
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: MenuBarStyle.radius, style: .continuous)
        let dark = scheme == .dark
        content
            .environment(\.cardOpacity, MenuBarStyle.cardOpacity(opacity))
            .background {
                ZStack {
                    if opacity < 1 { MenuBarMaterial() }
                    Palette.canvas.opacity(opacity)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(dark ? Color.white.opacity(0.16) : Color.white.opacity(0.7), lineWidth: 0.5).padding(0.5))
            .overlay(shape.strokeBorder(Color.black.opacity(dark ? 0.55 : 0.14), lineWidth: 0.5))
            .background(MenuBarWindowStyler())
    }
}

/// 窗口后面的毛玻璃
private struct MenuBarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.identifier = MenuBarWindowStyler.materialID
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// 把卡片所在的窗口变透明, 去掉系统自带的底和圆角: 外形完全由 MenuBarChrome 画, 阴影跟着圆角走.
/// 系统每次弹出卡片时可能把自己的底重新放回来, 所以每次窗口显示都再处理一遍
private struct MenuBarWindowStyler: NSViewRepresentable {
    static let materialID = NSUserInterfaceItemIdentifier("spacious-menubar-material")

    final class Probe: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let w = window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification, NSWindow.didResizeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.apply() }
                })
            }
            apply()
        }

        func apply() {
            guard let w = window, let top = w.contentView?.superview ?? w.contentView else { return }
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = true
            clear(top)
            if let cv = w.contentView {
                // 兜底: 整个窗口内容按卡片的圆角裁掉
                cv.wantsLayer = true
                cv.layer?.cornerRadius = MenuBarStyle.radius
                cv.layer?.cornerCurve = .continuous
                cv.layer?.masksToBounds = true
            }
            Self.debugDump(w)
            DispatchQueue.main.async { w.invalidateShadow() }
        }

        /// 系统的毛玻璃藏起来, 各层的底色、圆角遮罩、边框都去掉 (我们自己的毛玻璃除外)
        private func clear(_ v: NSView) {
            if let e = v as? NSVisualEffectView {
                if e.identifier == MenuBarWindowStyler.materialID { return }
                e.isHidden = true
                return
            }
            if let l = v.layer {
                l.backgroundColor = NSColor.clear.cgColor
                l.borderWidth = 0
                l.cornerRadius = 0
                l.mask = nil
            }
            // 卡片内容 (SwiftUI 画的圆角卡片等) 不能动: 只处理内容视图本身那一层
            if v === window?.contentView { return }
            for s in v.subviews { clear(s) }
        }

        /// 排查用: SPACIOUS_DEBUG_MENUBAR=文件路径, 把卡片窗口的结构写进去
        private static func debugDump(_ w: NSWindow) {
            guard let path = ProcessInfo.processInfo.environment["SPACIOUS_DEBUG_MENUBAR"] else { return }
            var out = "window \(type(of: w)) \(w.frame) opaque=\(w.isOpaque) style=\(w.styleMask.rawValue)\n"
            func walk(_ v: NSView, _ d: Int) {
                guard d < 6 else { return }
                var extra = ""
                if let e = v as? NSVisualEffectView { extra = " material=\(e.material.rawValue) mask=\(e.maskImage != nil)" }
                extra += " hidden=\(v.isHidden)"
                if let l = v.layer { extra += " radius=\(l.cornerRadius) mask=\(l.mask != nil) bg=\(l.backgroundColor != nil)" }
                out += String(repeating: "  ", count: d) + "\(String(describing: type(of: v)).prefix(60)) \(v.frame)\(extra)\n"
                for s in v.subviews { walk(s, d + 1) }
            }
            if let top = w.contentView?.superview { walk(top, 0) }
            try? out.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) { v.apply() }
}

/// 设置里调透明度: 滑动条 (0–90%), 同时把菜单栏卡片打开, 拖动时直接看到效果
struct MenuBarOpacitySheet: View {
    @AppStorage(MenuBarStyle.opacityKey) private var opacity = 1.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("菜单栏卡片透明度")).font(.headline)
            HStack(spacing: 12) {
                Image(systemName: "square.fill").foregroundStyle(Palette.muted)
                Slider(value: Binding(get: { 1 - opacity }, set: { opacity = 1 - (($0 * 20).rounded() / 20) }),
                       in: 0...MenuBarStyle.maxTransparency)
                    .tint(Palette.gold)
                Image(systemName: "square.dashed").foregroundStyle(Palette.muted)
                Text(verbatim: MenuBarStyle.label(opacity))
                    .monospacedDigit()
                    .frame(width: 64, alignment: .trailing)
            }
            Text(L("菜单栏卡片已经打开，拖动时可以直接看到效果。"))
                .font(.callout).foregroundStyle(Palette.muted)
            HStack {
                Button(L("恢复不透明")) { opacity = 1 }.disabled(opacity >= 1)
                Spacer()
                Button(L("完成")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { MenuBarPanel.open(pinned: true) }
        .onDisappear { MenuBarPanel.close(force: true) }
    }
}
