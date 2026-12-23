import AppKit
import SwiftUI

/// 找回中心: 误删的文件通常还在废纸篓、Spacious 的清理记录或 Time Machine 里, 在这里一起找
struct RecoveryView: View {
    @EnvironmentObject var store: CleanerStore
    @State private var items: [Recovery.Found] = []
    @State private var needsAccess = false
    @State private var loading = true
    @State private var query = ""
    @State private var backups = Recovery.Backups()
    @State private var places: [Recovery.Place] = []
    @State private var vaultSize: Int64 = 0
    @State private var confirmEmpty = false

    var body: some View {
        let shown = Recovery.filter(items, query)
        VStack(spacing: 0) {
            PageHeader(icon: "arrow.uturn.backward.circle",
                       title: L("找回"),
                       desc: L("误删的文件通常还在这几个地方：废纸篓、Spacious 的清理记录、Time Machine 备份。在这里一起找，找到后放回去。")) {
                BigNumber(value: loading ? "–" : "\(items.count)", sub: L("项可以找回"))
            } bar: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Palette.muted)
                    TextField(L("按文件名搜索"), text: $query).textFieldStyle(.plain).font(.system(size: 13))
                }
                .padding(.horizontal, 10).frame(height: 30).frame(maxWidth: 320)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.well))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.5))
                Spacer(minLength: 12)
                Button { load() } label: { Label(L("重新查找"), systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(loading)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    found(shown)
                    vaultPanel
                    HStack(alignment: .top, spacing: 20) {
                        backupPanel.frame(maxWidth: .infinity)
                        placesPanel.frame(maxWidth: .infinity)
                    }
                    Label(L("Spacious 只在这些地方找，不会读取整块硬盘。Apple 芯片 Mac 的硬盘给每个文件单独加密，清空废纸篓后，任何软件都无法再找回。"),
                          systemImage: "lock.shield")
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 30).padding(.vertical, 20)
                .frame(maxWidth: 1100).frame(maxWidth: .infinity)
            }
            .overlayScrollers()
        }
        .onAppear { load() }
        .onReceive(NotificationCenter.default.publisher(for: .toolulaUndoFinished)) { _ in load() }
    }

    // MARK: 找到的文件

    @ViewBuilder func found(_ shown: [Recovery.Found]) -> some View {
        Panel(title: L("最近删除的文件")) {
            if loading {
                HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }.frame(height: 90)
            } else if shown.isEmpty {
                VStack(spacing: 6) {
                    Text(query.isEmpty ? L("废纸篓是空的") : L("没有找到「%@」", query))
                        .font(.system(size: 13.5, weight: .medium))
                    Text(query.isEmpty ? L("如果文件是很早以前删的，可以在下面的 Time Machine 备份里找。")
                                       : L("换个关键词，或者在下面的 Time Machine 备份里找。"))
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity).frame(height: 96)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(shown.prefix(300).enumerated()), id: \.element.id) { i, item in
                        if i > 0 { InsetDivider(leading: 58) }
                        FoundRow(item: item) { restore(item) } reveal: {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                        }
                    }
                }
            }
            if needsAccess {
                InsetDivider(leading: 16)
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Palette.amber)
                    Text(L("需要「完全磁盘访问权限」才能查看废纸篓。"))
                        .font(.system(size: 12.5)).foregroundStyle(Palette.amber)
                    Spacer()
                    Button(L("去授权")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
    }

    // MARK: 保管区

    var vaultPanel: some View {
        HStack(spacing: 14) {
            IconBadge(icon: "archivebox", size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("防误删保管区")).font(.system(size: 13.5, weight: .semibold))
                Text(store.keepEmptiedTrash
                     ? L("用 Spacious 清空废纸篓时，东西先在这里留 %@ 天，之后才真正删除。现在占用 %@。", "\(Vault.keepDays)", Scanner.bytes(vaultSize))
                     : L("已关闭：用 Spacious 清空废纸篓会直接永久删除。"))
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: $store.keepEmptiedTrash).toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.gold)
            if vaultSize > 0 {
                Button(L("立即清空")) { confirmEmpty = true }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .card(radius: 16)
        .confirmationDialog(L("永久删除保管区里的 %@？", Scanner.bytes(vaultSize)), isPresented: $confirmEmpty) {
            Button(L("永久删除"), role: .destructive) {
                Task.detached {
                    let freed = Vault.emptyNow()
                    await MainActor.run { store.report(L("已清空保管区，腾出 %@", Scanner.bytes(freed))); load() }
                }
            }
        } message: {
            Text(L("删除后无法再找回。"))
        }
    }

    // MARK: Time Machine

    var backupPanel: some View {
        Panel(title: L("Time Machine 备份")) {
            VStack(alignment: .leading, spacing: 10) {
                if backups.configured || !backups.snapshots.isEmpty {
                    if let d = backups.latest {
                        info(L("最近一次备份"), d.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        info(L("最近一次备份"), L("备份盘没有连接"))
                    }
                    info(L("本机快照"), backups.snapshots.isEmpty ? L("没有") : L("%@ 个，最早 %@", "\(backups.snapshots.count)",
                        backups.snapshots[0].formatted(date: .abbreviated, time: .shortened)))
                    Text(L("文件被删掉或改坏了：先在访达里打开它原来所在的文件夹，再进入时间机器，往回翻到还在的那一刻，点「恢复」。"))
                        .font(.system(size: 12)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { browseBackups() } label: { Label(L("选择文件夹并进入时间机器"), systemImage: "clock.arrow.circlepath") }
                            .buttonStyle(PrimaryActionButtonStyle(compact: true))
                    }
                } else {
                    Text(L("还没有设置 Time Machine。设置之后，删掉或改坏的文件可以按时间点找回。"))
                        .font(.system(size: 12.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")!) } label: {
                        Label(L("设置 Time Machine"), systemImage: "gearshape")
                    }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                }
            }
            .padding(16)
        }
    }

    func info(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 12.5)).foregroundStyle(Palette.muted)
            Spacer()
            Text(v).font(.system(size: 12.5, weight: .medium)).monospacedDigit()
        }
    }

    // MARK: 其他地方

    var placesPanel: some View {
        Panel(title: L("其他「最近删除」")) {
            VStack(spacing: 0) {
                ForEach(Array(places.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { InsetDivider(leading: 58) }
                    Button { NSWorkspace.shared.open(p.open) } label: {
                        HStack(spacing: 12) {
                            IconBadge(icon: p.icon, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.title).font(.system(size: 13, weight: .medium))
                                Text(p.hint).font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.muted)
                        }
                        .padding(.horizontal, 16).frame(height: 50).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 动作

    func load() {
        loading = true
        let history = store.history
        Task.detached(priority: .userInitiated) {
            let r = Recovery.scan(history: history)
            let vs = FastWalker.size(Vault.root.path)
            let b = Recovery.backups()
            let p = Recovery.places()
            await MainActor.run {
                items = r.items; needsAccess = r.needsAccess; backups = b; places = p; vaultSize = vs; loading = false
            }
        }
    }

    func restore(_ item: Recovery.Found) {
        if let original = item.original {
            // Spacious 清理掉的: 知道原来在哪, 直接放回原处
            let r = CleanerStore.restore([Move(from: original, to: item.path)])
            store.report(r.restored > 0 ? L("已放回原处：%@", item.name) : L("没能放回"), failures: r.failures)
            load()
            return
        }
        // 废纸篓里的: 不知道原来在哪, 让用户选位置 (默认桌面), 重名时自动加编号
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("放到这里")
        panel.message = L("把「%@」放到哪个文件夹？", item.name)
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do {
            let dest = try Recovery.move(item, into: folder)
            store.report(L("已放回：%@", dest.lastPathComponent))
            NSWorkspace.shared.activateFileViewerSelecting([dest])
        } catch {
            store.report(L("没能放回"), failures: [Failure(path: item.path, error: error)])
        }
        load()
    }

    /// 先在访达里打开选中的文件夹, 再进入时间机器 (时间机器显示最前面的访达窗口)
    func browseBackups() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = L("进入时间机器")
        panel.message = L("选择文件原来所在的文件夹")
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        NSWorkspace.shared.open(folder)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            for p in ["/System/Applications/Time Machine.app", "/Applications/Time Machine.app"]
            where FileManager.default.fileExists(atPath: p) {
                NSWorkspace.shared.open(URL(fileURLWithPath: p)); break
            }
        }
    }
}

/// 一项找到的文件
struct FoundRow: View {
    let item: Recovery.Found
    let restore: () -> Void
    let reveal: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                .resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(where_).font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            Text(Scanner.bytes(item.size)).font(.system(size: 13, weight: .medium)).monospacedDigit()
                .foregroundStyle(Palette.muted)
            Button(L("在访达中显示"), action: reveal).buttonStyle(CompactPillButtonStyle())
                .opacity(hover ? 1 : 0)
            Button(item.original == nil ? L("放回…") : L("放回原处"), action: restore)
                .buttonStyle(CompactPillButtonStyle())
        }
        .padding(.horizontal, 16).frame(minHeight: 54)
        .background(hover ? Color.primary.opacity(0.03) : .clear)
        .onHover { hover = $0 }
        .help(item.original ?? item.path)
    }

    var where_: String {
        let when = item.date.map { $0.formatted(.relative(presentation: .named)) } ?? ""
        let from: String
        switch item.source {
        case .spacious: from = L("Spacious 清理") + " · " + (((item.original ?? "") as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath
        case .trash(let v): from = v.map { L("「%@」的废纸篓", $0) } ?? L("废纸篓")
        case .vault:
            let left = max(1, Int(ceil(Vault.expiry(item.date ?? Date()).timeIntervalSinceNow / 86_400)))
            from = L("保管区 · %@ 天后删除", "\(left)")
        }
        return when.isEmpty ? from : when + " · " + from
    }
}
