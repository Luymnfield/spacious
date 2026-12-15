import AppKit
import SwiftUI

/// 墨蓝香槟配色: 深墨蓝做主色, 香槟金点缀, 象牙白 / 暖灰做底; 琥珀色表示「看一眼再删」.
/// 每个颜色都有白天和夜间两个值, 跟着外观自动切换.
/// 夜间模式: 底色不用纯黑, 文字不用纯白, 对比度够读但不刺眼; 强调色降低饱和度.
enum Palette {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let hex = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    /// 主色: 深墨蓝 (夜间换成柔和的石板蓝, 按钮上的白字也看得清)
    static let ink = adaptive(0x1C2436, 0x7487AE)
    /// 点缀: 香槟金 (圆点、强调)
    static let gold = adaptive(0xB48C59, 0xC8B08A)
    /// 大数字: 白天墨蓝, 夜间香槟金
    static let display = adaptive(0x1C2436, 0xCDB794)
    /// 柔和的暖灰: 次要图形
    static let mist = adaptive(0xC9C1B3, 0x41464F)
    /// 窗口内容的底色: 象牙白 / 深墨
    static let canvas = adaptive(0xF7F4EE, 0x1E2126)
    /// 侧栏: 暖灰
    static let sidebar = adaptive(0xEEE9E0, 0x23262C)
    /// 卡片
    static let card = adaptive(0xFFFFFF, 0x272B32)
    /// 卡片悬停
    static let cardHover = adaptive(0xFDFBF7, 0x2C3038)
    /// 细线
    static let hairline = adaptive(0xE5DFD4, 0x32363E)
    /// 选中的淡底色
    static let tint = adaptive(0xE1E2E8, 0x343C4D)
    /// 琥珀: 「看一眼再删」
    static let amber = adaptive(0x9C6A2E, 0xC9A26F)
    /// 赭红: 空间紧张、要小心
    static let rust = adaptive(0xA4503A, 0xCF8C77)
    /// 正文: 夜间用暖一点的米白, 不用刺眼的纯白
    static let text = adaptive(0x1F2229, 0xE3DFD7)
    /// 次要文字
    static let muted = adaptive(0x7C7568, 0xA29E96)
}

extension Color {
    /// 品牌色 (墨蓝)
    static let toolula = Palette.ink
}

/// 统一的卡片外观: 白底 + 一根细线 + 大圆角
struct CardStyle: ViewModifier {
    var hover = false
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(hover ? Palette.cardHover : Palette.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(hover ? 0.06 : 0.025), radius: hover ? 8 : 3, y: hover ? 3 : 1)
    }
}

extension View {
    func card(hover: Bool = false, radius: CGFloat = 14) -> some View { modifier(CardStyle(hover: hover, radius: radius)) }
}

