import AppKit
import SwiftUI

/// 菜单栏卡片的外观: 透明度可以在设置里调; 圆角、细边框和阴影跟系统的菜单一样
enum MenuBarStyle {
    static let opacityKey = "menuBarOpacity"
    /// 设置里可选的不透明度 (1 = 不透明)
    static let levels: [Double] = [1, 0.95, 0.9, 0.85, 0.8, 0.7, 0.6]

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
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// 把卡片所在的窗口变透明, 去掉系统自带的底和边: 外形完全由 MenuBarChrome 画, 阴影跟着圆角走
private struct MenuBarWindowStyler: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let w = window else { return }
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = true
            // 窗口自带的毛玻璃 (在我们的内容后面) 藏起来, 不然圆角外会露出一圈
            if let frame = w.contentView?.superview {
                for v in frame.subviews where v is NSVisualEffectView { v.isHidden = true }
            }
            DispatchQueue.main.async { w.invalidateShadow() }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ v: Probe, context: Context) { v.window?.invalidateShadow() }
}
