import AppKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject var store: CleanerStore
    @EnvironmentObject var un: UninstallStore
    @EnvironmentObject var dup: DuplicateStore
    @EnvironmentObject var startup: StartupStore
    @EnvironmentObject var map: DiskMapStore
    @ObservedObject var mem = MemoryMonitor.shared

    var body: some View {
        HStack(spacing: 0) {
            rail
            Rectangle().fill(Palette.hairline).frame(width: 1)
            Group {
                switch store.section {
                case .home: HomeView()
                case .category(let k): CleanView(kind: k)
                case .uninstall: UninstallView()
                case .startup: StartupView()
                case .duplicates: DuplicatesView()
                case .diskMap: DiskMapView()
                case .memory: MemoryView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas)
        }
        .foregroundStyle(Palette.text)
        .tint(Palette.ink)
        .overlay(alignment: .bottom) {
            if let t = store.toast {
                HStack(spacing: 12) {
                    Label(t.text, systemImage: t.hasFailures ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    if t.hasFailures {
                        Button(L("查看详情")) { store.showFailures = true }.controlSize(.small)
                            .accessibilityIdentifier("toast-details")
                    }
                    if let id = t.undoID {
                        Button(L("撤销")) { store.undo(id) }.controlSize(.small).keyboardShortcut("z", modifiers: .command)
                            .accessibilityIdentifier("toast-undo")
                    }
                }
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    .padding(.bottom, 80)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { store.toast = nil }
            }
        }
        .sheet(isPresented: $store.showFailures) { FailureSheet() }
        .toolbar {
        }
        .navigationTitle("Spacious")
        .navigationSubtitle(subtitle)
        .confirmationDialog(L("确认清理？"), isPresented: Binding(get: { store.pendingClean != nil },
                                                          set: { if !$0 { store.pendingClean = nil } }),
                            presenting: store.pendingClean) { kinds in
            Button(kinds.contains { store.permanent($0) } ? L("清理（含永久删除）") : L("清理"), role: .destructive) { store.clean(kinds) }
            Button(L("取消"), role: .cancel) {}
        } message: { kinds in
            Text(store.confirmText(kinds))
        }
    }

    var isCleaning: Bool { if case .category = store.section { return true }; return false }

    var subtitle: String {
        if store.cleaning { return L("正在清理…") }
        if store.isScanning { return L("正在扫描…") }
        if store.anyScanned { return L("可清理 %@", "\(Scanner.bytes(store.junkTotal))") }
        return L("安全清理你的 Mac")
    }

    /// 左侧栏 (森林 Sage): 顶部 logo, 硬盘卡片, 文字导航, 底部设置.
    /// 窗口矮时先收掉硬盘卡片里的电脑信息, 再收掉整张卡片
    var rail: some View {
        ViewThatFits(in: .vertical) {
            railBody(disk: .full)
            railBody(disk: .small)
            railBody(disk: .none)
        }
        .frame(width: 212)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.sidebar.ignoresSafeArea())
    }

    enum RailDisk { case full, small, none }

    func railBody(disk: RailDisk) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { store.section = .home } label: {
                HStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: "Spacious").font(.system(size: 14, weight: .semibold))
                        Text(verbatim: "by Toolula").font(.system(size: 10.5)).foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .accessibilityIdentifier("rail-logo")
            .padding(.horizontal, 6).padding(.top, 12).padding(.bottom, 12)

            if disk != .none {
                SidebarDisk(showMachine: disk == .full) { store.section = .diskMap }
                    .padding(.bottom, 14)
            }

            RailButton(icon: "house", title: L("概览"), selected: store.section == .home, sub: nil, id: "rail-home", shortcut: "1") {
                store.section = .home
            }
            RailButton(icon: "sparkles", title: L("清理"), selected: isCleaning,
                       sub: store.isScanning ? L("扫描中") : !store.anyScanned ? nil
                            : store.junkTotal > 0 ? Scanner.bytes(store.junkTotal) : L("很干净"), shortcut: "2") {
                if !isCleaning { store.section = .category(store.lastCategory) }
            }
            RailButton(icon: "xmark.app", title: L("卸载"), selected: store.section == .uninstall,
                       sub: un.apps.isEmpty ? nil : "\(un.apps.count)", shortcut: "3") {
                store.section = .uninstall
            }
            RailButton(icon: "power", title: L("启动项"), selected: store.section == .startup,
                       sub: startup.loaded ? "\(startup.enabledCount)" : nil, shortcut: "4") { store.section = .startup }
            RailButton(icon: "doc.on.doc", title: L("重复项"), selected: store.section == .duplicates,
                       sub: dup.scanning ? L("扫描中") : !dup.scanned ? nil : dup.wasted > 0 ? Scanner.bytes(dup.wasted) : L("很干净"), shortcut: "5") {
                store.section = .duplicates
            }
            RailButton(icon: "square.grid.2x2", title: L("空间"), selected: store.section == .diskMap, sub: nil, shortcut: "6") {
                store.section = .diskMap
            }
            RailButton(icon: "memorychip", title: L("内存"), selected: store.section == .memory,
                       sub: mem.snap.pressure == .normal ? nil : mem.snap.pressure.title,
                       subColor: mem.snap.pressure == .normal ? nil : mem.snap.pressure.color, shortcut: "7") { store.section = .memory }
            Spacer(minLength: 10)
            HStack(spacing: 0) {
                SettingsMenu()
                Spacer()
                Link(destination: Toolula.website) {
                    Image(systemName: "safari").font(.system(size: 14)).foregroundStyle(Palette.muted)
                        .frame(width: 30, height: 28)
                }
                .help(L("Toolula 官网"))
            }
            .padding(.bottom, 10)
        }
        .padding(.horizontal, 12)
    }
}

/// 侧栏里的硬盘卡片: 圆环 + 还剩多少, 点一下打开空间地图
struct SidebarDisk: View {
    @ObservedObject var info = SystemInfo.shared
    var showMachine = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        if let d = info.systemDisk {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().stroke(Palette.mist.opacity(0.35), lineWidth: 6)
                            Circle().trim(from: 0, to: d.usedFraction)
                                .stroke(UsageBar(fraction: d.usedFraction).color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(Int((d.usedFraction * 100).rounded()))%")
                                .font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(Palette.muted)
                        }
                        .frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(SystemInfo.size(d.free)).font(.system(size: 17, weight: .semibold, design: .rounded)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(L("可用 · 共 %@", SystemInfo.size(d.total))).font(.system(size: 10.5)).foregroundStyle(Palette.muted)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        Spacer(minLength: 0)
                    }
                    if showMachine, !info.chip.isEmpty {
                        Divider().overlay(Palette.hairline)
                        HStack(spacing: 6) {
                            Image(systemName: info.machine.contains("Book") ? "laptopcomputer" : "desktopcomputer")
                            Text(info.chip.replacingOccurrences(of: "Apple ", with: "") + " · " + info.memory)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .font(.system(size: 10.5)).foregroundStyle(Palette.muted)
                    }
                }
                .padding(12)
                .card(hover: hover, radius: 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .onHover { hover = $0 }
            .help(L("硬盘（%@）可用 %@ / 共 %@", "\(d.name)", "\(SystemInfo.size(d.free))", "\(SystemInfo.size(d.total))"))
            .accessibilityIdentifier("rail-disk")
        }
    }
}

/// 侧栏的一行: 图标 + 名字 + 右边的小字 (大小 / 数量)
struct RailButton: View {
    let icon: String
    let title: String
    let selected: Bool
    let sub: String?
    /// 小字用特别的颜色 (例如内存压力偏高时的橙色)
    var subColor: Color? = nil
    var id: String? = nil
    /// 快捷键提示 (⌘1…⌘7)
    var shortcut: String? = nil
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .frame(width: 20)
                    .foregroundStyle(selected ? Palette.ink : Palette.muted)
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(selected ? Palette.ink : Color.primary.opacity(0.85))
                Spacer(minLength: 4)
                if let sub {
                    Text(sub).font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(subColor ?? (selected ? Palette.ink : Palette.muted))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Palette.tint : (hover ? Color.primary.opacity(0.045) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityLabel(title)
        .accessibilityIdentifier(id ?? "rail-" + icon)
        .help(shortcut.map { title + "  ⌘" + $0 } ?? title)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

/// 右上角的设置菜单
struct SettingsMenu: View {
    @EnvironmentObject var store: CleanerStore
    @EnvironmentObject var un: UninstallStore
    @AppStorage("appearance") private var appearance = AppAppearance.system.rawValue
    @AppStorage(AppLanguage.storageKey) private var language = AppLanguage.system
    @State private var lowSpace = LowSpace.enabled
    @State private var remember = ScanHistory.shared.enabled
    @State private var summary = Weekly.summary
    @State private var autoClean = Weekly.autoClean
    @State private var simShutdown = SimulatorShutdown.enabled
    @State private var external = CleanerStore.defaults.bool(forKey: ProjectJunk.externalKey)
    @AppStorage("menuBarExtra") private var menuBar = false

    /// 「语言」后面总带上英文 Language, 看不懂当前语言的人也能找到
    var languageTitle: String {
        AppLanguage.resolved == "en" ? "Language" : L("语言") + " · Language"
    }

    var body: some View {
        Menu {
            Toggle(L("清理时直接删除（不经过废纸篓）"), isOn: $store.deleteDirectly)
            Toggle(L("硬盘空间不足时提醒"), isOn: Binding(get: { lowSpace }, set: { lowSpace = $0; LowSpace.enabled = $0 }))
            Toggle(L("记住变化（只存在这台电脑上）"), isOn: Binding(get: { remember }, set: { remember = $0; ScanHistory.shared.enabled = $0 }))
            Toggle(L("每周总结（多占了 2 GB 以上时通知）"), isOn: Binding(get: { summary }, set: { summary = $0; Weekly.summary = $0 }))
            Toggle(L("每周自动清理会重新生成的缓存"), isOn: Binding(get: { autoClean }, set: { autoClean = $0; Weekly.autoClean = $0 }))
            Divider()
            Toggle(L("在菜单栏显示剩余空间"), isOn: $menuBar)
            Toggle(L("关机时先关掉模拟器（关机更快）"), isOn: Binding(get: { simShutdown }, set: { simShutdown = $0; SimulatorShutdown.enabled = $0 }))
            Toggle(L("也在外接硬盘上找开发项目"), isOn: Binding(get: { external }, set: {
                external = $0
                CleanerStore.defaults.set($0, forKey: ProjectJunk.externalKey)
                if store.state(.projects).scanned { store.scan([.projects]) }
            }))
            Text(L("下载和大文件永远只移到废纸篓"))
            Divider()
            Picker(L("外观"), selection: Binding(get: { appearance }, set: {
                appearance = $0
                AppAppearance.apply(AppAppearance(rawValue: $0) ?? .system)
            })) {
                ForEach(AppAppearance.allCases) { a in Label(a.title, systemImage: a.icon).tag(a.rawValue) }
            }
            Picker(selection: Binding(get: { language }, set: { code in
                AppLanguage.set(code)
                language = code
            })) {
                Text(L("跟随系统")).tag(AppLanguage.system)
                Divider()
                ForEach(AppLanguage.supported, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
            } label: {
                Label(languageTitle, systemImage: "globe")
            }
            Divider()
            // 常用的 macOS 系统设置: 不用自己在系统设置里找
            Menu {
                Button(L("完全磁盘访问权限…")) { store.openFullDiskAccessSettings() }
                Button(L("登录项…")) { openSystem("x-apple.systempreferences:com.apple.LoginItems-Settings.extension") }
                Button(L("储存空间…")) { openSystem("x-apple.systempreferences:com.apple.settings.Storage") }
                Divider()
                Button(L("活动监视器")) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                }
            } label: {
                Label(L("系统设置"), systemImage: "switch.2")
            }
            Divider()
            Button { NSWorkspace.shared.open(Toolula.website) } label: {
                Label(L("Toolula 官网"), systemImage: "safari")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "gearshape").font(.system(size: 14))
                Text(L("设置")).font(.system(size: 12.5))
            }
                .foregroundStyle(Palette.muted)
                .frame(height: 28)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .focusEffectDisabled()   // 启动时不要显示蓝色的焦点框
        .help(L("设置"))
        .accessibilityLabel(L("设置"))
        .accessibilityIdentifier("rail-settings")
    }

    func openSystem(_ url: String) {
        if let u = URL(string: url) { NSWorkspace.shared.open(u) }
    }
}

/// 没有完全磁盘访问权限时的提示条
struct AccessBanner: View {
    @EnvironmentObject var store: CleanerStore
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.shield").font(.title2).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("开启「完全磁盘访问权限」")).font(.headline)
                Text(L("开启后才能查看和清空废纸篓，并清理部分受保护的缓存。")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("重新检查")) { store.scan([.trash]) }
            Button(L("去开启")) { store.openFullDiskAccessSettings() }.buttonStyle(.borderedProminent).tint(.orange)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.orange.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange.opacity(0.25)))
    }
}
