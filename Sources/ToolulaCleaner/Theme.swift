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
    /// 卡片内行的极细分隔线
    static let hairlineSubtle = adaptive(0xECE7DE, 0x2F333B)
    /// 凹槽 / 搜索框 / 图表底色
    static let well = adaptive(0xEFEAE1, 0x191C21)
    /// 选中的淡底色
    static let tint = adaptive(0xE1E2E8, 0x343C4D)
    /// 选中行 / 徽章的描边
    static let tintBorder = adaptive(0xC7CCD9, 0x4A556B)
    /// 主按钮上的文字（白底黑蓝 / 夜间石板蓝上的米白文字）
    static let buttonPrimaryText = adaptive(0xFAF8F4, 0xF7F8FA)
    /// 琥珀: 「看一眼再删」
    static let amber = adaptive(0x9C6A2E, 0xC9A26F)
    /// 赭红: 空间紧张、要小心
    static let rust = adaptive(0xA4503A, 0xCF8C77)
    /// 正文: 夜间用暖一点的米白, 不用刺眼的纯白
    static let text = adaptive(0x1F2229, 0xE3DFD7)
    /// 中间栏 (类别列表、应用列表): 比内容区稍暗一点, 比侧栏亮
    static let column = adaptive(0xF2EEE7, 0x202328)
    /// 次要文字
    static let muted = adaptive(0x7C7568, 0xA29E96)
}

extension Color {
    /// 品牌色 (墨蓝)
    static let toolula = Palette.ink
}

/// 统一的卡片外观: 白底 + 细线描边 + 顶部微弱高光 + 大圆角
struct CardStyle: ViewModifier {
    var hover = false
    var radius: CGFloat = 14
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(hover ? Palette.cardHover : Palette.card))
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            scheme == .dark ? Color.white.opacity(hover ? 0.11 : 0.075) : Color.white.opacity(0.9),
                            Palette.hairline,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            )
            .shadow(color: .black.opacity(scheme == .dark ? (hover ? 0.28 : 0.16) : (hover ? 0.065 : 0.03)),
                    radius: hover ? 9 : 3.5, y: hover ? 3.5 : 1.5)
    }
}

/// 凹槽容器（搜索框、图表背景等）: 沉下去的质感，不加阴影
struct WellStyle: ViewModifier {
    var radius: CGFloat = 10
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(Palette.well))
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 0.75))
    }
}

extension View {
    func card(hover: Bool = false, radius: CGFloat = 14) -> some View { modifier(CardStyle(hover: hover, radius: radius)) }
    func well(radius: CGFloat = 10) -> some View { modifier(WellStyle(radius: radius)) }
}


/// 和配色一致的分隔线 (横竖都行)
struct Hairline: View {
    var subtle = false
    var body: some View { Divider().overlay(subtle ? Palette.hairlineSubtle : Palette.hairline) }
}

/// 卡片内列表行之间的缩进细线
struct InsetDivider: View {
    var leading: CGFloat = 14
    var trailing: CGFloat = 14
    var body: some View {
        Rectangle()
            .fill(Palette.hairlineSubtle)
            .frame(height: 0.75)
            .padding(.leading, leading)
            .padding(.trailing, trailing)
    }
}

/// 页面标题旁的图标: 圆角方块淡底 + 细框 + 层次感图标
struct IconBadge: View {
    let icon: String
    var size: CGFloat = 46
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Image(systemName: icon)
            .font(.system(size: size * 0.42, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(Palette.ink)
            .frame(width: size, height: size)
            .background(
                shape.fill(
                    LinearGradient(
                        colors: [Palette.tint, Palette.tint.opacity(0.68)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            )
            .overlay(shape.strokeBorder(Palette.tintBorder.opacity(0.45), lineWidth: 0.75))
    }
}

/// 页面底部的操作栏: 半透明 + 一根细线, 内容在下面滚动时能隐约看到
struct ActionBarStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Palette.canvas.opacity(0.86))
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) { Hairline() }
    }
}

extension View {
    func actionBar() -> some View { modifier(ActionBarStyle()) }
}

/// 列表行的选中 / 悬停底色
struct RowBackground: View {
    var selected = false
    var hover = false
    var radius: CGFloat = 9
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(selected ? Palette.tint : (hover ? Color.primary.opacity(0.042) : .clear))
            .overlay {
                if selected {
                    shape.strokeBorder(Palette.tintBorder.opacity(0.55), lineWidth: 0.75)
                }
            }
    }
}

/// 主操作按钮: 无论窗口是否聚焦、白天或夜间模式，都保持高对比度墨蓝/警示色实心填充
struct PrimaryActionButtonStyle: ButtonStyle {
    var tint: Color = Palette.ink
    var compact: Bool = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 9, style: .continuous)
        configuration.label
            .font(.system(size: compact ? 12.5 : 13, weight: .semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(Palette.buttonPrimaryText.opacity(isEnabled ? 1 : 0.55))
            .padding(.horizontal, compact ? 12 : 16)
            .frame(height: compact ? 28 : 34)
            .background(
                shape.fill(
                    isEnabled
                        ? tint.opacity(configuration.isPressed ? 0.82 : (hover ? 0.92 : 1.0))
                        : Palette.mist.opacity(0.35)
                )
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(isEnabled ? 0.22 : 0.05), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            )
            .shadow(color: isEnabled ? .black.opacity(hover ? 0.14 : 0.08) : .clear, radius: hover ? 5 : 2, y: 1.5)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: hover)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { hover = $0 }
    }
}

/// 次要操作按钮: 卡片白底/深墨底 + 细线描边 + 悬停微亮
struct SecondaryActionButtonStyle: ButtonStyle {
    var compact: Bool = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 9, style: .continuous)
        configuration.label
            .font(.system(size: compact ? 12.5 : 13, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(Palette.text.opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.42))
            .padding(.horizontal, compact ? 11 : 14)
            .frame(height: compact ? 28 : 34)
            .background(shape.fill(hover && isEnabled ? Palette.cardHover : Palette.card))
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 0.75))
            .shadow(color: isEnabled ? .black.opacity(hover ? 0.06 : 0.025) : .clear, radius: hover ? 4 : 1.5, y: 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: hover)
            .onHover { hover = $0 }
    }
}

/// 表格内行的紧凑胶囊按钮（退出应用、撤销记录等）
struct CompactPillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Palette.text.opacity(isEnabled ? 0.9 : 0.4))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(shape.fill(hover && isEnabled ? Palette.tint : Palette.well))
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 0.75))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.1), value: hover)
            .onHover { hover = $0 }
    }
}

/// 给 macOS SwiftUI Menu 套上与 SecondaryActionButtonStyle 一致的外框（外层修饰，不被 borderlessButton 抹掉）
struct SecondaryMenuChrome: ViewModifier {
    var compact = false
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled
    @State private var hover = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 8 : 9, style: .continuous)
        content
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .font(.system(size: compact ? 12.5 : 13, weight: .medium))
            .foregroundStyle(Palette.text.opacity(isEnabled ? 1 : 0.42))
            .padding(.horizontal, compact ? 11 : 13)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: compact ? 28 : 34)
            .background(shape.fill(hover && isEnabled ? Palette.cardHover : Palette.card))
            .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 0.75))
            .shadow(color: isEnabled ? .black.opacity(hover ? 0.06 : 0.025) : .clear, radius: hover ? 4 : 1.5, y: 1)
            .animation(.easeOut(duration: 0.12), value: hover)
            .onHover { hover = $0 }
    }
}

extension View {
    func secondaryMenuChrome(compact: Bool = false, fullWidth: Bool = false) -> some View {
        modifier(SecondaryMenuChrome(compact: compact, fullWidth: fullWidth))
    }
}
