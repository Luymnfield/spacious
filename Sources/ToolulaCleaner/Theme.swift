import AppKit
import SwiftUI

/// 森林 Sage 配色: 低饱和的深松绿做主色, 暖白 / 雾绿做底, 黄铜色表示「看一眼再删」.
/// 每个颜色都有白天和夜间两个值, 跟着外观自动切换.
enum Palette {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let hex = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }

    /// 主色: 深松绿 (夜间换成亮一些的鼠尾草绿, 保证看得清)
    static let forest = adaptive(0x1F5444, 0x4FA886)
    /// 点缀: 薄荷绿 (圆点、进度)
    static let mint = adaptive(0x4DB38B, 0x6CCBA5)
    /// 柔和的鼠尾草绿: 次要图形
    static let sage = adaptive(0x9DBBAA, 0x4E6A5C)
    /// 窗口内容的底色: 暖白 / 深炭绿
    static let canvas = adaptive(0xF7F7F3, 0x161917)
    /// 侧栏: 雾绿
    static let sidebar = adaptive(0xEDF1EC, 0x1C211E)
    /// 卡片
    static let card = adaptive(0xFFFFFF, 0x212724)
    /// 卡片悬停
    static let cardHover = adaptive(0xFBFCFA, 0x262D29)
    /// 细线
    static let hairline = adaptive(0xE2E7E1, 0x2E3631)
    /// 选中的淡底色
    static let tint = adaptive(0xE3EEE7, 0x243B31)
    /// 黄铜: 「看一眼再删」
    static let brass = adaptive(0xA8782C, 0xD6A75E)
    /// 陶土红: 空间紧张、要小心
    static let clay = adaptive(0xB5573C, 0xE08467)
    /// 次要文字
    static let muted = adaptive(0x6C7A72, 0x93A199)
}

extension Color {
    /// Toolula 的品牌色 (森林 Sage)
    static let toolula = Palette.forest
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

