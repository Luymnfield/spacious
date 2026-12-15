import AppKit
import SwiftUI

/// 小工具的种类 (主窗口卡片和菜单栏快捷开关共用)
enum UtilityKind: String, CaseIterable, Identifiable {
    case keepAwake, cleanScreen, presentation, displaySleep
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .keepAwake: return "cup.and.saucer"
        case .cleanScreen: return "sparkles.rectangle.stack"
        case .presentation: return "rectangle.on.rectangle.slash"
        case .displaySleep: return "moon.zzz"
        }
    }

    var title: String {
        switch self {
        case .keepAwake: return L("防休眠")
        case .cleanScreen: return L("擦屏锁")
        case .presentation: return L("演示模式")
        case .displaySleep: return L("一键息屏")
        }
    }

    var detail: String {
        switch self {
        case .keepAwake: return L("让屏幕和电脑一直亮着，适合下载、演示或长时间编译。关掉开关或退出 Spacious 后立即恢复。")
        case .cleanScreen: return L("全屏黑色遮罩挡住所有点击和按键，方便擦屏幕和键盘。按住 ESC 1.5 秒或按住解锁按钮退出，3 分钟后也会自动退出。")
        case .presentation: return L("隐藏桌面上的所有图标，投屏和录屏时更干净。文件不会移动，再点一次就恢复。")
        case .displaySleep: return L("立即关闭显示器（电脑继续运行），动一下鼠标或按任意键就会亮起来。")
        }
    }

    /// 会运行的固定命令 (展示给用户看)
    var commands: [Command] {
        switch self {
        case .keepAwake, .cleanScreen: return []
        case .presentation: return [UtilityCommand.hideDesktopIcons.command, UtilityCommand.relaunchFinder.command]
        case .displaySleep: return [UtilityCommand.displaySleep.command]
        }
    }

    /// 开关型 (有开 / 关状态) 还是一次性动作
    var isToggle: Bool { self == .keepAwake || self == .presentation }

    @MainActor
    func isOn(_ m: UtilitiesManager) -> Bool {
        switch self {
        case .keepAwake: return m.keepAwake
        case .presentation: return m.desktopIconsHidden
        case .cleanScreen: return m.cleanScreenActive
        case .displaySleep: return false
        }
    }

    @MainActor
    func perform(_ m: UtilitiesManager) {
        switch self {
        case .keepAwake: m.toggleKeepAwake()
        case .presentation: m.togglePresentationMode()
        case .cleanScreen: m.startCleanScreen()
        case .displaySleep: m.sleepDisplay()
        }
    }
}

/// 效率与屏幕小工具页面
struct UtilitiesView: View {
    @ObservedObject var utilities = UtilitiesManager.shared

    var body: some View {
        let onCount = UtilityKind.allCases.filter { $0.isToggle && $0.isOn(utilities) }.count
        VStack(spacing: 0) {
            PageHeader(icon: "wand.and.stars",
                       title: L("效率工具"),
                       desc: L("防休眠、擦屏、演示和息屏，一键完成；全部可以随时恢复。")) {
                BigNumber(value: "\(onCount)", sub: L("项已开启"))
            } bar: {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "lock.shield").font(.system(size: 12.5)).foregroundStyle(Palette.ink)
                    Text(L("只使用系统自带的功能和固定命令，不安装驱动、不改风扇或电源设置。"))
                        .font(.system(size: 12.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                        ForEach(UtilityKind.allCases) { kind in
                            UtilityCard(kind: kind)
                        }
                    }
                    if let err = utilities.lastError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.rust)
                            Text(err).font(.system(size: 12.5)).foregroundStyle(Palette.rust)
                            Spacer()
                            Button(L("知道了")) { utilities.lastError = nil }
                                .buttonStyle(CompactPillButtonStyle())
                        }
                        .padding(12)
                        .card(radius: 12)
                    }
                }
                .padding(.horizontal, 30).padding(.vertical, 20)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
                .overlayScrollers()
            }
        }
    }
}

struct UtilityCard: View {
    let kind: UtilityKind
    @ObservedObject var utilities = UtilitiesManager.shared
    @State private var hover = false

    var body: some View {
        let on = kind.isOn(utilities)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconBadge(icon: kind.icon, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.system(size: 14, weight: .semibold))
                    if kind.isToggle {
                        HStack(spacing: 5) {
                            Circle().fill(on ? Palette.gold : Palette.mist).frame(width: 6, height: 6)
                            Text(on ? L("已开启") : L("已关闭"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(on ? Palette.text : Palette.muted)
                        }
                    }
                }
                Spacer(minLength: 8)
                if kind.isToggle {
                    Toggle("", isOn: Binding(get: { kind.isOn(utilities) }, set: { _ in kind.perform(utilities) }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                        .accessibilityLabel(kind.title)
                        .accessibilityIdentifier("utility-" + kind.rawValue)
                } else {
                    Button(kind == .cleanScreen ? L("开始擦屏") : L("立即息屏")) { kind.perform(utilities) }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        .fixedSize()
                        .accessibilityIdentifier("utility-" + kind.rawValue)
                }
            }
            Text(kind.detail)
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
                .lineSpacing(1.4)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !kind.commands.isEmpty {
                Text(kind.commands.map(\.text).joined(separator: " && "))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Palette.text.opacity(0.75))
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .well(radius: 7)
            } else {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.shield").font(.system(size: 10.5))
                    Text(kind == .keepAwake ? L("使用系统电源断言，不运行命令") : L("只在 Spacious 内部运行，不运行命令"))
                        .font(.system(size: 11))
                }
                .foregroundStyle(Palette.muted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 168, alignment: .topLeading)
        .card(hover: hover, radius: 14)
        .onHover { hover = $0 }
    }
}
