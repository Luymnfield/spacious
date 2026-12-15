import AppKit
import SwiftUI

/// 卸载应用: 左边应用列表, 右边应用详情 (应用本身 + 找到的残留文件)
struct UninstallView: View {
    @EnvironmentObject var un: UninstallStore

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 328)
            Hairline()
            Group {
                switch un.tab {
                case .apps:
                    if let app = un.selected { AppDetail(app: app).id(app.id) } else { placeholder }
                case .copies: CopiesPane()
                case .orphans: OrphanPane()
                case .slim: SlimPane()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { un.loadIfNeeded() }
        .confirmationDialog(un.pendingUninstall.map { L("卸载「%@」？", "\($0.name)") } ?? "",
                            isPresented: Binding(get: { un.pendingUninstall != nil }, set: { if !$0 { un.pendingUninstall = nil } }),
                            presenting: un.pendingUninstall) { app in
            Button(L("卸载"), role: .destructive) { un.uninstall(app) }
            Button(L("取消"), role: .cancel) {}
        } message: { app in
            let n = un.leftovers.filter(\.selected).count
            Text(L("应用和 %@ 个相关文件（共 %@）会移到废纸篓，需要时可以从废纸篓放回去。", "\(n)", "\(Scanner.bytes((app.size ?? 0) + un.leftoverSelectedSize))"))
        }
    }

    var sidebar: some View {
        VStack(spacing: 0) {
            TabStrip(selection: $un.tab, tabs: [
                (UninstallStore.Tab.apps, un.apps.isEmpty ? L("已安装") : L("已安装 %@", "\(un.apps.count)"), L("已安装的应用")),
                (UninstallStore.Tab.copies, L("重复"), L("同一个应用装了好几份")),
                (UninstallStore.Tab.orphans, L("残留"), L("已删除应用的残留")),
                (UninstallStore.Tab.slim, L("瘦身"), L("去掉用不到的架构，只留当前芯片版本")),
            ])
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)

            if un.tab == .apps {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12.5)).foregroundStyle(Palette.muted)
                        TextField(L("搜索应用"), text: $un.search).textFieldStyle(.plain).font(.system(size: 13))
                        if !un.search.isEmpty {
                            Button { un.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6.5)
                    .well(radius: 9)
                    Menu {
                        Picker(L("排序"), selection: $un.sort) {
                            ForEach(UninstallStore.SortKey.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.inline)
                        Divider()
                        Button(L("刷新列表")) { un.load() }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.muted)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 30, height: 30)
                    .well(radius: 9)
                    .help(L("排序"))
                }
                .padding(.horizontal, 14).padding(.bottom, 10)

                if un.loading {
                    Spacer(); ProgressView(); Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(un.visibleApps.enumerated()), id: \.element.id) { idx, app in
                                if idx > 0 { InsetDivider(leading: 52, trailing: 10) }
                                Button { un.select(app) } label: {
                                    AppRow(app: app, selected: app.id == un.selectedID, running: un.running.contains(app.bundleID))
                                        .equatable()
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                                .accessibilityLabel(app.name)
                                .accessibilityIdentifier("app-" + app.bundleID)
                            }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 8)
                        .overlayScrollers()
                    }
                }
                HStack {
                    Text(L("%@ 个应用 · %@", "\(un.apps.count)", "\(un.sizing ? L("正在计算大小…") : Scanner.bytes(un.appsTotal))"))
                        .monospacedDigit()
                    Spacer()
                }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Palette.muted)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .overlay(alignment: .top) { Hairline() }
            } else if un.tab == .copies {
                VStack(alignment: .leading, spacing: 12) {
                    infoBullet(L("同一个应用放在了好几个地方，例如桌面或「下载」里还有一份、开发项目编译出来的、旧版本没删。"), icon: "info.circle")
                    infoBullet(L("每个应用默认留下一份：正在运行的、「应用程序」里的、版本最新的优先。"), icon: "checkmark.shield")
                    infoBullet(L("多余的移到废纸篓，启动台里也不再显示。应用的设置和数据不受影响。"), icon: "square.grid.3x3")
                }
                .padding(14)
                .card(radius: 12)
                .padding(14)
                Spacer()
            } else if un.tab == .orphans {
                VStack(alignment: .leading, spacing: 12) {
                    infoBullet(L("应用拖进废纸篓删掉后，它的设置、缓存和数据还会留在资源库里。"), icon: "info.circle")
                    infoBullet(L("这里列出的文件，名字是某个应用的 ID，但电脑上已经找不到这个应用了。"), icon: "magnifyingglass")
                    infoBullet(L("苹果自带的和你还装着的同一厂商的应用都已经排除。默认都不勾选，请看清再选。"), icon: "checkmark.shield")
                }
                .padding(14)
                .card(radius: 12)
                .padding(14)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    infoBullet(L("通用应用同时包含 Apple 芯片和 Intel 两个版本。去掉当前电脑用不到的那一份，功能通常不受影响。"), icon: "scissors")
                    infoBullet(L("瘦身会更改应用签名，Spacious 会自动改为本地临时签名；少数带严格校验的应用可能需要重新安装。"), icon: "exclamationmark.shield")
                    infoBullet(L("系统自带应用、App Store 应用和正在运行的应用都已排除，默认都不勾选。"), icon: "checkmark.shield")
                }
                .padding(14)
                .card(radius: 12)
                .padding(14)
                Spacer()
            }
        }
        .background(Palette.column)
    }

    func infoBullet(_ text: String, icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: icon).font(.system(size: 12.5)).foregroundStyle(Palette.ink)
            Text(text).font(.system(size: 12.5)).foregroundStyle(Palette.muted).lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var placeholder: some View {
        CenterNote(icon: "xmark.app",
                   title: L("选择左边的应用"),
                   text: L("会找出它在资源库里留下的设置、缓存和数据，一起移到废纸篓"),
                   color: Palette.ink)
            .padding(.horizontal, 32)
    }
}

struct AppRow: View, Equatable {
    let app: AppEntry
    let selected: Bool
    let running: Bool
    @State private var hover = false

    static func == (a: AppRow, b: AppRow) -> Bool { a.app == b.app && a.selected == b.selected && a.running == b.running }

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: IconCache.icon(app.url.path)).resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.system(size: 13.5, weight: selected ? .semibold : .medium)).lineLimit(1)
                Text(usedText).font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if running {
                Circle().fill(Color.green.opacity(0.9)).frame(width: 6.5, height: 6.5)
                    .help(L("正在运行"))
            }
            Text(app.size.map(Scanner.bytes) ?? "…").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(selected ? Palette.text : Palette.muted)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RowBackground(selected: selected, hover: hover))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }

    var usedText: String {
        guard let place = app.place else { return lastUsedText }
        return place + " · " + lastUsedText
    }

    var lastUsedText: String {
        guard let d = app.lastUsed else { return L("没有使用记录") }
        let days = Int(Date().timeIntervalSince(d) / 86400)
        switch days {
        case ..<1: return L("今天用过")
        case ..<30: return L("%@ 天前用过", "\(days)")
        case ..<365: return L("%@ 个月前用过", "\(days / 30)")
        default: return L("%@ 年多没用过", "\(days / 365)")
        }
    }
}

struct AppDetail: View {
    let app: AppEntry
    @EnvironmentObject var un: UninstallStore
    var running: Bool { un.running.contains(app.bundleID) }

    var body: some View {
        VStack(spacing: 0) {
            header
            if running { runningBanner.padding(.horizontal, 30).padding(.bottom, 12) }
            Hairline()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if un.apps.contains(where: { $0.bundleID == app.bundleID && $0.id != app.id }) {
                        Label(L("这台电脑上还有另一份同样的应用，它们共用下面这些文件，所以默认不勾选。"), systemImage: "square.on.square")
                            .font(.callout).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 6)
                    }
                    if un.leftovers.contains(where: { $0.detail.hasPrefix(L("应用数据")) || $0.detail.hasPrefix(L("沙盒数据")) }) {
                        Label(L("「应用数据」「沙盒数据」里可能有你的文档、书签或登录信息。以后还想用这些数据，就取消勾选。"),
                              systemImage: "info.circle")
                            .font(.callout).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 6)
                    }
                    appBundleRow
                    if un.leftoversLoading {
                        InsetDivider(leading: 56, trailing: 14)
                        HStack { ProgressView().controlSize(.small); Text(L("正在查找相关文件…")).foregroundStyle(Palette.muted) }
                            .padding(16)
                    } else if un.leftovers.isEmpty {
                        InsetDivider(leading: 56, trailing: 14)
                        Text(L("没有找到它在资源库里留下的文件")).foregroundStyle(Palette.muted).padding(16)
                    }
                    ForEach(un.leftovers) { item in
                        InsetDivider(leading: 56, trailing: 14)
                        ItemRow(item: item, toggle: { un.toggleLeftover(item.id) }).equatable()
                    }
                }
                .padding(6)
                .card(radius: 14)
                .padding(.horizontal, 24).padding(.vertical, 16)
                .overlayScrollers()
            }
            footer
        }
    }

    var header: some View {
        HStack(spacing: 16) {
            Image(nsImage: IconCache.icon(app.url.path)).resizable().frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(app.name).font(.system(size: 25, weight: .semibold)).tracking(-0.35).lineLimit(1)
                    if app.isAppStore {
                        Badge(text: "App Store", color: .blue)
                    }
                }
                Text([app.version.isEmpty ? nil : L("版本 %@", "\(app.version)"), app.bundleID].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Palette.muted).textSelection(.enabled)
            }
            Spacer()
            BigNumber(value: Scanner.bytes((app.size ?? 0) + un.leftoverSelectedSize), sub: L("卸载后可腾出"))
        }
        .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 16)
    }

    var runningBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.amber)
            Text(L("「%@」正在运行，卸载前需要先退出。", "\(app.name)"))
                .font(.system(size: 13))
            Spacer()
            Button(L("退出应用")) { un.quit(app) }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.amber.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.amber.opacity(0.24), lineWidth: 0.75))
    }

    var appBundleRow: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: .constant(true)).toggleStyle(.checkbox).labelsHidden().disabled(true)
            Image(nsImage: IconCache.icon(app.url.path)).resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2.5) {
                Text("\(app.name).app").font(.system(size: 13.5, weight: .medium))
                Text(L("应用本身 · %@", "\(Scanner.short(app.url.deletingLastPathComponent()))"))
                    .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Button { NSWorkspace.shared.activateFileViewerSelecting([app.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help(L("在访达中显示"))
            Text(app.size.map(Scanner.bytes) ?? "…")
                .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                .frame(minWidth: 82, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 9.5)
    }

    var footer: some View {
        HStack(spacing: 12) {
            Text(L("应用 + %@ 个相关文件", "\(un.leftovers.filter(\.selected).count)"))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted).monospacedDigit()
            Spacer()
            Text(L("移到废纸篓")).font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.8))
            Button {
                un.pendingUninstall = app
            } label: {
                Label(un.busy ? L("正在卸载…") : L("卸载"), systemImage: "trash")
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 96)
            }
            .buttonStyle(PrimaryActionButtonStyle(tint: Palette.rust))
            .disabled(running || un.busy || un.leftoversLoading)
            .accessibilityIdentifier("uninstall-button")
        }
        .padding(.horizontal, 30).padding(.vertical, 12)
        .actionBar()
    }
}

/// 已删除应用的残留
struct OrphanPane: View {
    @EnvironmentObject var un: UninstallStore
    var st: CategoryState { un.orphans }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                IconBadge(icon: "puzzlepiece.extension")
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("已删除应用的残留")).font(.system(size: 25, weight: .semibold)).tracking(-0.35)
                    Text(L("应用删掉了，它的设置和数据还留在资源库里")).font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                Spacer()
                BigNumber(value: st.scanned ? Scanner.bytes(st.total) : "—", sub: st.scanned ? L("共 %@ 项", "\(st.items.count)") : " ")
                Button { un.scanOrphans() } label: { Label(L("重新扫描"), systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(st.scanning)
            }
            .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 16)
            Hairline()
            Group {
                if st.scanning && st.items.isEmpty {
                    VStack(spacing: 12) { ProgressView().controlSize(.large); Text(L("正在查找…")).foregroundStyle(Palette.muted) }
                } else if st.scanned && st.items.isEmpty {
                    CenterNote(icon: "checkmark.seal", title: L("没有找到残留"), text: "", color: Palette.gold)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(st.items.enumerated()), id: \.element.id) { idx, item in
                                if idx > 0 { InsetDivider(leading: 56, trailing: 14) }
                                ItemRow(item: item, toggle: { un.toggleOrphan(item.id) }).equatable()
                            }
                        }
                        .padding(6)
                        .card(radius: 14)
                        .padding(.horizontal, 24).padding(.vertical, 16)
                        .overlayScrollers()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !st.items.isEmpty {
                HStack(spacing: 12) {
                    let allOn = st.selectedCount == st.items.count
                    Button(allOn ? L("全不选") : L("全选")) { un.selectAllOrphans(!allOn) }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    Text(L("已选 %@ 项 · %@", "\(st.selectedCount)", "\(Scanner.bytes(st.selectedSize))"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted).monospacedDigit()
                    Spacer()
                    Text(L("移到废纸篓")).font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.8))
                    Button { un.pendingOrphanClean = true } label: {
                        Label(un.busy ? L("正在清理…") : L("清理所选"), systemImage: "wand.and.stars")
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 112)
                    }
                    .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink))
                    .disabled(st.selectedCount == 0 || un.busy)
                }
                .padding(.horizontal, 30).padding(.vertical, 12)
                .actionBar()
            }
        }
        .onAppear { if !st.scanned { un.scanOrphans() } }
        .confirmationDialog(L("清理残留文件？"), isPresented: $un.pendingOrphanClean) {
            Button(L("清理"), role: .destructive) { un.cleanOrphans() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("%@ 个文件（%@）会移到废纸篓。", "\(st.selectedCount)", "\(Scanner.bytes(st.selectedSize))"))
        }
    }
}

/// 分页按钮: 平分宽度, 文字太长时自动缩小, 不会撑出栏外 (德文、英文都放得下)
struct TabStrip<T: Hashable>: View {
    @Binding var selection: T
    /// (值, 按钮上的字, 鼠标停留时的完整说明)
    let tabs: [(T, String, String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs.indices, id: \.self) { i in
                let (value, title, help) = tabs[i]
                let on = selection == value
                Button { withAnimation(.easeOut(duration: 0.15)) { selection = value } } label: {
                    Text(title)
                        .font(.system(size: 12.5, weight: on ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? Palette.text : Palette.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.card)
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
                                    .shadow(color: .black.opacity(0.06), radius: 1.5, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(help)
                .accessibilityLabel(help)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .well(radius: 9)
    }
}

/// 应用架构瘦身: 列出通用二进制应用, 剥离非本机架构
struct SlimPane: View {
    @EnvironmentObject var un: UninstallStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                IconBadge(icon: "scissors")
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("应用架构瘦身")).font(.system(size: 25, weight: .semibold)).tracking(-0.35)
                    Text(L("通用应用同时打包了多种芯片的代码。只保留当前芯片（%@）的版本可以省下空间。", AppSlimmer.hostArch))
                        .font(.system(size: 13)).foregroundStyle(Palette.muted)
                        .lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                BigNumber(value: un.slimScanned ? Scanner.bytes(un.slimTotalReclaimable) : "—",
                          sub: un.slimScanned ? L("%@ 个可瘦身", "\(un.slimApps.count)") : " ")
                Button { un.scanSlim() } label: { Label(L("重新扫描"), systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(un.slimScanning)
            }
            .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 16)
            Hairline()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !un.slimApps.isEmpty { footer }
        }
        .onAppear { if !un.slimScanned { un.scanSlim() } }
        .confirmationDialog(L("为 %@ 个应用瘦身？", "\(un.slimSelectedApps.count)"), isPresented: $un.pendingSlim) {
            Button(L("开始瘦身"), role: .destructive) { un.slimSelected() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("将会去掉非本机架构并重新进行本地签名（预计可腾出 %@）。原应用签名会失效，部分有严格完整性校验的应用可能需要重新下载。", "\(Scanner.bytes(un.slimSelectedSize))"))
        }
    }

    @ViewBuilder var content: some View {
        if un.slimScanning && un.slimApps.isEmpty {
            VStack(spacing: 12) { ProgressView().controlSize(.large); Text(L("正在检查应用架构…")).foregroundStyle(Palette.muted) }
        } else if un.slimScanned && un.slimApps.isEmpty {
            CenterNote(icon: "checkmark.seal", title: L("没有可瘦身的应用"), text: L("「应用程序」里的通用应用都很精简，或者都只有当前芯片版本"), color: Palette.gold)
        } else {
            ScrollView {
                VStack(spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13.5)).foregroundStyle(Palette.amber)
                        Text(L("注意：移除其他架构会改动应用包并应用本地临时签名，此操作无法自动还原；如有重要应用建议勾选下方「瘦身前备份到废纸篓」。"))
                            .font(.system(size: 12.5)).foregroundStyle(Palette.text.opacity(0.9)).lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.amber.opacity(0.085)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.amber.opacity(0.24), lineWidth: 0.75))

                    VStack(spacing: 0) {
                        ForEach(Array(un.slimApps.enumerated()), id: \.element.id) { idx, app in
                            if idx > 0 { InsetDivider(leading: 56, trailing: 14) }
                            SlimAppRow(app: app) { un.toggleSlim(app.id) }
                        }
                    }
                    .padding(6)
                    .card(radius: 14)
                }
                .padding(.horizontal, 24).padding(.vertical, 16)
                .overlayScrollers()
            }
            .opacity(un.busy ? 0.5 : 1)
        }
    }

    var footer: some View {
        let eligible = un.slimApps.filter(\.canSlim)
        let allOn = !eligible.isEmpty && un.slimSelectedApps.count == eligible.count
        return HStack(spacing: 12) {
            Button(allOn ? L("全不选") : L("全选")) { un.selectAllSlim(!allOn) }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
                .disabled(eligible.isEmpty)
            Text(L("已选 %@ 项 · %@", "\(un.slimSelectedApps.count)", "\(Scanner.bytes(un.slimSelectedSize))"))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted).monospacedDigit()
            Spacer()
            Toggle(L("瘦身前备份到废纸篓"), isOn: $un.slimBackupToTrash)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
            Button { un.pendingSlim = true } label: {
                Label(un.busy ? L("正在瘦身…") : L("瘦身所选"), systemImage: "scissors")
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 112)
            }
            .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink))
            .disabled(un.slimSelectedApps.isEmpty || un.busy)
            .accessibilityIdentifier("slim-execute")
        }
        .padding(.horizontal, 30).padding(.vertical, 12)
        .actionBar()
    }
}

struct SlimAppRow: View {
    let app: SlimmableApp
    let toggle: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { app.selected }, set: { _ in toggle() }))
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(!app.canSlim)
            Image(nsImage: IconCache.icon(app.url.path)).resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 7) {
                    Text(app.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                    if !app.version.isEmpty {
                        Text(app.version).font(.system(size: 11)).foregroundStyle(Palette.muted)
                    }
                    Badge(text: app.architectures.joined(separator: " + "), color: Palette.ink)
                }
                Text(L("可移除 %@ · %@ 个通用文件 · %@",
                       app.foreignArchs.joined(separator: "、"),
                       "\(app.binaries.count)",
                       Scanner.short(app.url)))
                    .font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 10)
            if app.isRunning {
                Badge(text: L("正在运行，先退出"), color: Palette.amber)
            } else if !app.isWritable {
                Badge(text: L("只读位置"), color: Palette.muted)
            }
            Button { NSWorkspace.shared.activateFileViewerSelecting([app.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help(L("在访达中显示"))
                .opacity(hover ? 1 : 0)
            VStack(alignment: .trailing, spacing: 1) {
                Text("-" + Scanner.bytes(app.reclaimableBytes))
                    .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(app.selected ? Palette.display : Palette.text)
                Text(L("总 %@", Scanner.bytes(app.totalSize)))
                    .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(Palette.muted)
            }
            .frame(minWidth: 84, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 9.5)
        .background(RowBackground(hover: hover))
        .contentShape(Rectangle())
        .onTapGesture { if app.canSlim { toggle() } }
        .onHover { hover = $0 }
    }
}
