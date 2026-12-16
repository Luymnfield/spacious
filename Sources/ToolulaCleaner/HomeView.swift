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
            VStack(alignment: .leading, spacing: 20) {
                header
                if !store.hasFullDiskAccess { AccessBanner() }
                hero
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
                Text(L("概览")).font(.system(size: 26, weight: .semibold)).tracking(-0.5)
                HStack(spacing: 7) {
                    Group {
                        if store.isScanning { Text(L("正在扫描 %@…", "\(store.scanningTitle ?? "")")) }
                        else if let d = store.lastScan { Text(L("上次扫描 ")) + Text(d, style: .time) }
                        else { Text(L("先扫描给你看，确认了才清理，默认移到废纸篓")) }
                    }
                    .font(.system(size: 12.5)).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 20)
            // 电脑和内存: 点一下看内存
            Button { store.section = .memory } label: {
                HStack(spacing: 9) {
                    Circle().fill(mem.snap.pressure.color).frame(width: 6, height: 6)
                        .background(Circle().fill(mem.snap.pressure.color.opacity(0.18)).frame(width: 12, height: 12))
                    Text(L("内存压力：%@", "\(mem.snap.pressure.title)"))
                        .font(.system(size: 12, weight: .regular)).foregroundStyle(Palette.muted)
                    Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 13).frame(height: 30)
                .background(Capsule().fill(Palette.text.opacity(machineHover ? 0.075 : 0.045)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .onHover { machineHover = $0 }
            .animation(.easeOut(duration: 0.12), value: machineHover)
        }
    }

    /// 主卡片: 一共能腾出多少 + 三档 + 一个主按钮
    var hero: some View {
        let heroTotal = store.safeTotal + store.reviewTotal
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.anyScanned ? L("可以腾出") : L("还没有扫描"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Palette.muted)
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        HeroNumber(text: store.anyScanned ? Scanner.bytes(heroTotal) : "—", size: 66)
                            .animation(.easeOut, value: heroTotal)
                        if store.isScanning { ProgressView().controlSize(.small) }
                        if let g = ScanHistory.shared.weeklyGrowth(), abs(g) >= 500_000_000 {
                            Badge(text: g > 0 ? L("比上周多 %@", Scanner.bytes(g)) : L("比上周少 %@", Scanner.bytes(-g)),
                                  color: g > 0 ? Palette.amber : Palette.muted)
                        }
                    }
                }
                Spacer()
            }
            if store.anyScanned {
                heroProportionBar
            }
            HStack(spacing: 0) {
                TierCard(title: L("放心删"), hint: L("会自己重新生成"), value: store.safeTotal, color: Palette.display,
                         scanned: store.anyScanned, id: "tier-safe") {
                    store.selectSafeOnly()
                    store.show(L("只勾选了会自己重新生成的"))
                }
                Rectangle().fill(Palette.hairline).frame(width: 0.5, height: 52)
                TierCard(title: L("看一眼再删"), hint: L("删前确认一下"), value: store.reviewTotal, color: Palette.gold,
                         scanned: store.anyScanned, id: "tier-review") {
                    store.section = .category(store.biggestReviewKind ?? .systemData)
                }
                Rectangle().fill(Palette.hairline).frame(width: 0.5, height: 52)
                TierCard(title: L("你自己的文件"), hint: L("下载、大文件、废纸篓"), value: store.yourTotal, color: Palette.mist,
                         scanned: store.anyScanned, id: "tier-yours") {
                    store.section = .category(.downloads)
                }
            }
            Hairline(subtle: true)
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
                .font(.system(size: 12.5, weight: .medium)).monospacedDigit().foregroundStyle(Palette.muted)
                Spacer()
                Button { store.scan(CategoryKind.full) } label: {
                    Label(L("全面扫描"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(SecondaryActionButtonStyle())
                .disabled(store.isScanning)
                Menu {
                    ForEach([5, 10, 20, 50, 100], id: \.self) { gb in
                        Button(L("腾出 %@ GB", "\(gb)")) { store.selectToFree(Int64(gb) * 1_000_000_000) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gauge.with.dots.needle.33percent")
                        Text(L("腾出空间…"))
                        Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Palette.muted)
                    }
                }
                .secondaryMenuChrome()
                .fixedSize()
                .disabled(store.isScanning)
                .accessibilityIdentifier("home-free-up")
                Button {
                    store.requestClean(CategoryKind.allCases)
                } label: {
                    Text(store.cleaning ? L("正在清理…")
                         : store.selectedTotal > 0 ? L("清理 %@", Scanner.bytes(store.selectedTotal)) : L("清理所选"))
                        .monospacedDigit()
                        .frame(minWidth: 112)
                }
                .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink))
                .disabled(store.selectedCount == 0 || store.cleaning || store.isScanning)
                .accessibilityIdentifier("home-clean")
            }
        }
        .padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 20)
        .card(radius: 18)
    }

    /// 英雄卡片里的三档比例条
    var heroProportionBar: some View {
        let s = max(0, Double(store.safeTotal))
        let r = max(0, Double(store.reviewTotal))
        let y = max(0, Double(store.yourTotal))
        let total = max(1, s + r + y)
        return GeometryReader { g in
            let parts = [(s, Palette.display), (r, Palette.gold), (y, Palette.mist)].filter { $0.0 > 0 }
            let w = g.size.width - CGFloat(max(0, parts.count - 1)) * 3
            HStack(spacing: 3) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    Capsule().fill(p.1).frame(width: max(6, w * p.0 / total))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 8)
    }

    var grid: some View {
        HStack(alignment: .top, spacing: 16) {
            Panel(title: L("清理")) {
                ForEach(Array(CategoryKind.allCases.enumerated()), id: \.element) { i, k in
                    if i > 0 { InsetDivider(leading: 58, trailing: 16) }
                    CategoryCard(kind: k, state: store.state(k)) { store.section = .category(k) }
                }
            }
            .frame(maxWidth: .infinity)
            Panel(title: L("工具")) {
                HomeCard(icon: "xmark.app", title: L("卸载应用"), desc: L("连同设置、缓存和数据一起删干净，也能清理已删除应用的残留")) {
                    store.section = .uninstall
                } trailing: {
                    if !un.apps.isEmpty { Text(L("%@ 个应用", "\(un.apps.count)")).font(.system(size: 12)).foregroundStyle(Palette.muted).monospacedDigit() }
                }
                InsetDivider(leading: 58, trailing: 16)
                HomeCard(icon: "power", title: L("启动项"), desc: L("登录或开机时自动运行的后台程序，关掉不用的")) {
                    store.section = .startup
                } trailing: {
                    if startup.loaded { Text(L("%@ 个开启", "\(startup.enabledCount)")).font(.system(size: 12)).foregroundStyle(Palette.muted).monospacedDigit() }
                }
                InsetDivider(leading: 58, trailing: 16)
                HomeCard(icon: "doc.on.doc", title: L("重复文件"), desc: L("内容完全一样的文件，每组留一份")) {
                    store.section = .duplicates
                } trailing: {
                    if dup.scanning { ProgressView().controlSize(.small) }
                    else if dup.scanned { Text(dup.wasted > 0 ? Scanner.bytes(dup.wasted) : L("很干净")).font(.system(size: 12)).foregroundStyle(Palette.muted).monospacedDigit() }
                }
                InsetDivider(leading: 58, trailing: 16)
                HomeCard(icon: "square.grid.2x2", title: L("空间地图"), desc: L("看看空间都被谁占了，一层层点进去找")) {
                    store.section = .diskMap
                } trailing: { EmptyView() }
                InsetDivider(leading: 58, trailing: 16)
                HomeCard(icon: "wrench.and.screwdriver", title: L("系统维护"), desc: L("刷新 DNS、缩略图、字体与打开方式等系统缓存")) {
                    store.section = .maintenance
                } trailing: {
                    Text(L("%@ 项", "\(Maintenance.tasks.count)")).font(.system(size: 12)).foregroundStyle(Palette.muted).monospacedDigit()
                }
                InsetDivider(leading: 58, trailing: 16)
                HomeCard(icon: "waveform.path.ecg", title: L("系统监控"), desc: L("实时查看 CPU、内存压力、磁盘读写和网络流量")) {
                    store.section = .memory
                } trailing: {
                    Text(mem.snap.pressure.title).font(.system(size: 12)).foregroundStyle(mem.snap.pressure == .normal ? Palette.muted : mem.snap.pressure.color)
                }
            }
            .frame(width: 330)
        }
    }

    var historyBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("清理记录")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted).tracking(0.3)
                Spacer()
                if store.totalCleaned > 0 {
                    Text(L("累计 %@", "\(Scanner.bytes(store.totalCleaned))")).font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(Palette.muted)
                }
            }
            VStack(spacing: 0) {
                if store.history.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(Palette.mist)
                        Text(L("还没有清理过")).font(.callout).foregroundStyle(Palette.muted)
                        Spacer()
                    }
                    .padding(16)
                } else {
                    let rows = Array(store.history.prefix(4).enumerated())
                    ForEach(rows, id: \.element.id) { idx, r in
                        if idx > 0 { InsetDivider(leading: 40) }
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 14)).foregroundStyle(Palette.ink)
                            Text(r.kinds.joined(separator: L("、"))).font(.system(size: 13)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(Scanner.bytes(r.bytes)).font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit()
                            Text(r.date, style: .date).font(.caption).foregroundStyle(Palette.muted)
                            if r.undone {
                                Badge(text: L("已撤销"), color: Palette.muted)
                            } else if r.canUndo {
                                Button(L("撤销")) { store.undo(r.id) }
                                    .buttonStyle(CompactPillButtonStyle())
                                    .help(L("把这次移到废纸篓的东西放回原处"))
                            }
                        }
                        .padding(.vertical, 10).padding(.horizontal, 14)
                    }
                }
            }
            .card(radius: 14)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    var safetyBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("安全说明")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.muted).tracking(0.3)
            VStack(alignment: .leading, spacing: 10) {
                bullet(L("只清理你用户目录里的缓存和垃圾，不碰系统文件"))
                bullet(L("默认移到废纸篓，后悔了还能拿回来"))
                bullet(L("正在运行的应用和浏览器会自动跳过"))
                bullet(L("下载和大文件是你自己的文件，默认不勾选"))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(radius: 14)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    func bullet(_ s: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: "checkmark.shield").font(.system(size: 12.5)).foregroundStyle(Palette.gold)
            Text(s).font(.system(size: 12.5)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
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
            HStack(alignment: .center, spacing: 12) {
                IconBadge(icon: icon, size: 30)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title).font(.system(size: 13.5, weight: .medium)).tracking(-0.1)
                    Text(desc).font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                trailing()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                    .opacity(hover ? 1 : 0.45)
            }
            .padding(.horizontal, 16).frame(height: 54)
            .background(hover ? Color.primary.opacity(0.03) : .clear)
            .contentShape(Rectangle())
            .help(desc)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// 主页上的一块面板: 小标题 + 一列用细线隔开的行
struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16).frame(height: 40)
            Hairline(subtle: true).padding(.horizontal, 16)
            content()
        }
        .padding(.bottom, 4)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .card(radius: 16)
    }
}

/// 主页大数字: 细字重的数字 + 小一号的单位 (61.1 GB)
struct HeroNumber: View {
    let text: String
    var size: CGFloat = 66
    var body: some View {
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        HStack(alignment: .firstTextBaseline, spacing: size * 0.1) {
            Text(parts.first ?? text)
                .font(.system(size: size, weight: .light)).tracking(-size * 0.035)
                .foregroundStyle(Palette.display)
                .contentTransition(.numericText())
            if parts.count > 1 {
                Text(parts[1]).font(.system(size: size * 0.4, weight: .regular)).foregroundStyle(Palette.muted)
            }
        }
        .monospacedDigit()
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
            Image(systemName: "lock").foregroundStyle(Palette.amber)
        } else if state.scanned {
            VStack(alignment: .trailing, spacing: 2) {
                Text(state.total > 0 ? Scanner.bytes(state.total) : L("很干净"))
                    .font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                    .foregroundStyle(state.total > 0 ? Palette.text : Palette.muted)
                if state.total > 0, state.selectedSize != state.total {
                    Text(state.selectedSize == 0 ? L("未勾选") : L("已选 %@", "\(Scanner.bytes(state.selectedSize))"))
                        .font(.system(size: 11)).foregroundStyle(Palette.muted).monospacedDigit()
                }
            }
        } else {
            Text(L("未扫描")).font(.system(size: 12)).foregroundStyle(.tertiary)
        }
    }
}

/// 主页的一档: 名字 + 说明 + 大小, 精致边框 + 悬停微亮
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
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 7, height: 7)
                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary).opacity(hover ? 1 : 0)
                }
                Text(scanned ? Scanner.bytes(value) : "—")
                    .font(.system(size: 19, weight: .medium)).tracking(-0.3).monospacedDigit()
                    .contentTransition(.numericText())
                Text(hint).font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.78)
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hover ? 0.03 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
        .accessibilityIdentifier(id)
    }
}
