import AppKit
import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: CleanerStore
    @EnvironmentObject var un: UninstallStore
    @EnvironmentObject var dup: DuplicateStore
    @EnvironmentObject var startup: StartupStore
    @ObservedObject var mem = MemoryMonitor.shared
    @State private var machineHover = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if !store.hasFullDiskAccess { AccessBanner() }
                hero
                Text(L("工具")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
                    .padding(.top, 4).padding(.bottom, -10)
                grid
                HStack(alignment: .top, spacing: 16) {
                    historyBox
                    safetyBox
                }
            }
            .padding(.horizontal, 36).padding(.vertical, 30)
            .frame(maxWidth: 1040)
            .frame(maxWidth: .infinity)
            .overlayScrollers()
        }
    }

    var header: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("概览")).font(.system(size: 28, weight: .semibold))
                HStack(spacing: 6) {
                    Circle().fill(store.isScanning ? Palette.brass : Palette.mint).frame(width: 7, height: 7)
                    Group {
                        if store.isScanning { Text(L("正在扫描 %@…", "\(store.scanningTitle ?? "")")) }
                        else if let d = store.lastScan { Text(L("上次扫描 ")) + Text(d, style: .time) }
                        else { Text(L("先扫描给你看，确认了才清理，默认移到废纸篓")) }
                    }
                    .font(.callout).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 20)
            // 电脑和内存: 点一下看内存
            Button { store.section = .memory } label: {
                HStack(spacing: 10) {
                    Circle().fill(mem.snap.pressure.color).frame(width: 7, height: 7)
                    Text(L("内存压力：%@", "\(mem.snap.pressure.title)")).font(.callout)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .card(hover: machineHover, radius: 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .onHover { machineHover = $0 }
        }
    }

    /// 主卡片: 一共能腾出多少 + 三档 + 一个主按钮
    var hero: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.anyScanned ? L("可以腾出") : L("还没有扫描")).font(.callout).foregroundStyle(Palette.muted)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(store.anyScanned ? Scanner.bytes(store.safeTotal + store.reviewTotal) : "—")
                            .font(.system(size: 46, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Palette.forest)
                            .contentTransition(.numericText())
                            .animation(.easeOut, value: store.safeTotal + store.reviewTotal)
                        if store.isScanning { ProgressView().controlSize(.small) }
                        if let g = ScanHistory.shared.weeklyGrowth(), abs(g) >= 500_000_000 {
                            Text(g > 0 ? L("比上周多 %@", Scanner.bytes(g)) : L("比上周少 %@", Scanner.bytes(-g)))
                                .font(.callout).foregroundStyle(g > 0 ? Palette.brass : Palette.muted)
                        }
                    }
                }
                Spacer()
            }
            HStack(spacing: 12) {
                TierCard(title: L("放心删"), hint: L("会自己重新生成"), value: store.safeTotal, color: Palette.forest,
                         scanned: store.anyScanned, id: "tier-safe") {
                    store.selectSafeOnly()
                    store.show(L("只勾选了会自己重新生成的"))
                }
                TierCard(title: L("看一眼再删"), hint: L("删前确认一下"), value: store.reviewTotal, color: Palette.brass,
                         scanned: store.anyScanned, id: "tier-review") {
                    store.section = .category(store.biggestReviewKind ?? .systemData)
                }
                TierCard(title: L("你自己的文件"), hint: L("下载、大文件、废纸篓"), value: store.yourTotal, color: Palette.muted,
                         scanned: store.anyScanned, id: "tier-yours") {
                    store.section = .category(.downloads)
                }
            }
            HStack(spacing: 10) {
                Group {
                    if store.selectedCount > 0 {
                        Text(L("已勾选 %@ 项，共 %@", "\(store.selectedCount)", "\(Scanner.bytes(store.selectedTotal))"))
                    } else if store.anyScanned && !store.isScanning {
                        Text(L("没有勾选要清理的项目"))
                    } else {
                        Text(" ")
                    }
                }
                .font(.callout).foregroundStyle(Palette.muted)
                Spacer()
                Button { store.scan(CategoryKind.full) } label: {
                    Label(L("全面扫描"), systemImage: "arrow.clockwise")
                }
                .controlSize(.large)
                .disabled(store.isScanning)
                Menu {
                    ForEach([5, 10, 20, 50, 100], id: \.self) { gb in
                        Button(L("腾出 %@ GB", "\(gb)")) { store.selectToFree(Int64(gb) * 1_000_000_000) }
                    }
                } label: {
                    Label(L("腾出空间…"), systemImage: "gauge.with.dots.needle.33percent")
                }
                .frame(width: 130)
                .controlSize(.large)
                .disabled(store.isScanning)
                .accessibilityIdentifier("home-free-up")
                Button {
                    store.requestClean(CategoryKind.allCases)
                } label: {
                    Text(store.cleaning ? L("正在清理…")
                         : store.selectedTotal > 0 ? L("清理 %@", Scanner.bytes(store.selectedTotal)) : L("清理所选"))
                        .frame(minWidth: 120)
                }
                .buttonStyle(.borderedProminent).tint(Palette.forest).controlSize(.large)
                .disabled(store.selectedCount == 0 || store.cleaning || store.isScanning)
                .accessibilityIdentifier("home-clean")
            }
        }
        .padding(24)
        .card(radius: 18)
    }

    var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
            ForEach(CategoryKind.allCases) { k in
                CategoryCard(kind: k, state: store.state(k)) { store.section = .category(k) }
            }
            HomeCard(icon: "xmark.app", title: L("卸载应用"), desc: L("连同设置、缓存和数据一起删干净，也能清理已删除应用的残留")) {
                store.section = .uninstall
            } trailing: {
                if un.apps.isEmpty { Text(L("打开查看")).font(.callout).foregroundStyle(.tertiary) }
                else { Text(L("%@ 个应用", "\(un.apps.count)")).font(.headline).monospacedDigit() }
            }
            HomeCard(icon: "power", title: L("启动项"), desc: L("登录或开机时自动运行的后台程序，关掉不用的")) {
                store.section = .startup
            } trailing: {
                if startup.loaded { Text(L("%@ 个开启", "\(startup.enabledCount)")).font(.headline).monospacedDigit() }
                else { Text(L("打开查看")).font(.callout).foregroundStyle(.tertiary) }
            }
            HomeCard(icon: "doc.on.doc", title: L("重复文件"), desc: L("内容完全一样的文件，每组留一份")) {
                store.section = .duplicates
            } trailing: {
                if dup.scanning { ProgressView().controlSize(.small) }
                else if dup.scanned { Text(dup.wasted > 0 ? Scanner.bytes(dup.wasted) : L("很干净")).font(.headline).monospacedDigit() }
                else { Text(L("未扫描")).font(.callout).foregroundStyle(.tertiary) }
            }
            HomeCard(icon: "square.grid.2x2", title: L("空间地图"), desc: L("看看空间都被谁占了，一层层点进去找")) {
                store.section = .diskMap
            } trailing: {
                Text(L("打开查看")).font(.callout).foregroundStyle(.tertiary)
            }
        }
    }

    var historyBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("清理记录")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
                Spacer()
                if store.totalCleaned > 0 {
                    Text(L("累计 %@", "\(Scanner.bytes(store.totalCleaned))")).font(.caption).foregroundStyle(.secondary)
                }
            }
            if store.history.isEmpty {
                Text(L("还没有清理过")).foregroundStyle(.secondary)
            }
            ForEach(store.history.prefix(4)) { r in
                HStack {
                    Image(systemName: "checkmark.circle").foregroundStyle(Color.toolula)
                    Text(r.kinds.joined(separator: L("、"))).lineLimit(1)
                    Spacer()
                    Text(Scanner.bytes(r.bytes)).monospacedDigit()
                    Text(r.date, style: .date).font(.caption).foregroundStyle(.tertiary)
                    if r.undone {
                        Text(L("已撤销")).font(.caption).foregroundStyle(.secondary)
                    } else if r.canUndo {
                        Button(L("撤销")) { store.undo(r.id) }.controlSize(.small)
                            .help(L("把这次移到废纸篓的东西放回原处"))
                    }
                }
                .padding(.vertical, 8).padding(.horizontal, 12)
                .card(radius: 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    var safetyBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("安全说明")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 8) {
                bullet(L("只清理你用户目录里的缓存和垃圾，不碰系统文件"))
                bullet(L("默认移到废纸篓，后悔了还能拿回来"))
                bullet(L("正在运行的应用和浏览器会自动跳过"))
                bullet(L("下载和大文件是你自己的文件，默认不勾选"))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 12)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    func bullet(_ s: String) -> some View {
        Label { Text(s).font(.callout).foregroundStyle(.secondary) } icon: {
            Image(systemName: "checkmark.shield").foregroundStyle(Palette.sage)
        }
    }
}

/// 主页上的卡片 (图标 + 标题 + 说明 + 右侧信息)
struct HomeCard<Trailing: View>: View {
    let icon: String
    let title: String
    let desc: String
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Palette.forest)
                    .frame(width: 40, height: 40)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.tint))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14.5, weight: .semibold))
                    Text(desc).font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)   // 其他语言的说明更长
                }
                Spacer(minLength: 8)
                trailing()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
            .card(hover: hover)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// 主页上的类别卡片
struct CategoryCard: View {
    let kind: CategoryKind
    let state: CategoryState
    let action: () -> Void

    var body: some View {
        HomeCard(icon: kind.icon, title: kind.longTitle, desc: kind.desc, action: action) { trailing }
    }

    @ViewBuilder var trailing: some View {
        if state.scanning {
            ProgressView().controlSize(.small)
        } else if state.error != nil {
            Image(systemName: "lock").foregroundStyle(.orange)
        } else if state.scanned {
            VStack(alignment: .trailing, spacing: 2) {
                Text(state.total > 0 ? Scanner.bytes(state.total) : L("很干净"))
                    .font(.headline).monospacedDigit()
                    .foregroundStyle(state.total > 0 ? Color.primary : Color.toolula)
                if state.total > 0, state.selectedSize != state.total {
                    Text(state.selectedSize == 0 ? L("未勾选") : L("已选 %@", "\(Scanner.bytes(state.selectedSize))")).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
        } else {
            Text(L("未扫描")).font(.callout).foregroundStyle(.tertiary)
        }
    }
}

/// 主页的一档: 名字 + 说明 + 大小, 顶部一条细色带
struct TierCard: View {
    let title: String
    let hint: String
    let value: Int64
    let color: Color
    let scanned: Bool
    let id: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary).opacity(hover ? 1 : 0)
                }
                Text(scanned ? Scanner.bytes(value) : "—")
                    .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(color)
                    .contentTransition(.numericText())
                Text(hint).font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(hover ? 0.09 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .accessibilityIdentifier(id)
    }
}
