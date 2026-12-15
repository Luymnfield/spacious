import SwiftUI

/// 工具页面顶部: 图标 + 标题 + 说明, 右边一个大数字
struct PageHeader<Trailing: View, Bar: View>: View {
    let icon: String
    let title: String
    let desc: String
    @ViewBuilder let trailing: () -> Trailing
    /// 下面一行: 提示 + 选项 + 按钮
    @ViewBuilder let bar: () -> Bar

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .center, spacing: 16) {
                IconBadge(icon: icon)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 25, weight: .semibold)).tracking(-0.35)
                    Text(desc).font(.system(size: 13)).foregroundStyle(Palette.muted)
                        .lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                trailing()
            }
            HStack(spacing: 10) { bar() }
        }
        .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 16)
    }
}

/// 右上角的大数字 + 下面一行小字
struct BigNumber: View {
    let value: String
    let sub: String
    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(value).font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
                .tracking(-0.5)
                .foregroundStyle(Palette.display)
                .contentTransition(.numericText())
            Text(sub).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Palette.muted)
        }
    }
}

/// 页面中间的大提示 (很干净 / 还没开始)
struct CenterNote: View {
    let icon: String
    let title: String
    let text: String
    var color: Color = .toolula
    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.10))
                    .frame(width: 72, height: 72)
                Circle()
                    .strokeBorder(color.opacity(0.20), lineWidth: 0.75)
                    .frame(width: 72, height: 72)
                Image(systemName: icon)
                    .font(.system(size: 32, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(color)
            }
            VStack(spacing: 6) {
                Text(title).font(.system(size: 19, weight: .semibold)).tracking(-0.2)
                Text(text).font(.system(size: 13)).foregroundStyle(Palette.muted)
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 小标签 (运行中 / 保留 / 程序已不存在)
struct Badge: View {
    let text: String
    var color: Color = .orange
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.12)))
            .overlay(Capsule().strokeBorder(color.opacity(0.24), lineWidth: 0.5))
            .lineLimit(1).fixedSize()
    }
}
