import AppKit
import SwiftUI

/// 一个类别的详情页: 列出每一项, 勾选后清理
struct CategoryView: View {
    let kind: CategoryKind
    @EnvironmentObject var store: CleanerStore
    var st: CategoryState { store.state(kind) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !st.items.isEmpty { footer }
        }
        .onAppear {
            if !st.scanned && !st.scanning { store.scan([kind]) }
        }
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .center, spacing: 16) {
                IconBadge(icon: kind.icon, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.longTitle).font(.system(size: 23, weight: .semibold)).tracking(-0.45)
                    Text(kind.desc).font(.system(size: 13)).foregroundStyle(Palette.muted)
                        .lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                VStack(alignment: .trailing, spacing: 2) {
                    HeroNumber(text: st.scanned ? Scanner.bytes(st.total) : "—", size: 34)
                    Text(st.scanned ? L("共 %@ 项", "\(st.items.count)") : " ")
                        .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(Palette.muted)
                    if st.scanned, let g = ScanHistory.shared.categoryGrowth(kind), abs(g) >= 100_000_000 {
                        Text(g > 0 ? L("比上周多 %@", Scanner.bytes(g)) : L("比上周少 %@", Scanner.bytes(-g)))
                            .font(.caption.weight(.medium)).foregroundStyle(g > 0 ? Palette.amber : Palette.muted)
                    }
                }
            }
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: kind == .trash || kind.isUserData ? "exclamationmark.triangle" : "info.circle")
                        .font(.system(size: 12.5))
                    Text(kind.notice)
                        .font(.system(size: 12.5))
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(kind == .trash || kind.isUserData ? Palette.amber : Palette.muted)
                Spacer(minLength: 12)
                options
                Button { store.scan([kind]) } label: { Label(L("重新扫描"), systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(st.scanning)
            }
        }
        .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 16)
    }

    @ViewBuilder var options: some View {
        if kind == .largeFiles {
            Picker(L("大于"), selection: $store.largeThresholdMB) {
                Text("100 MB").tag(100); Text("500 MB").tag(500); Text("1 GB").tag(1000); Text("5 GB").tag(5000)
            }
            .fixedSize()
        } else if kind == .downloads {
            Picker(L("超过"), selection: $store.downloadsDays) {
                Text(L("30 天")).tag(30); Text(L("90 天")).tag(90); Text(L("半年")).tag(180); Text(L("1 年")).tag(365)
            }
            .fixedSize()
        } else if kind == .projects || kind == .systemData || kind == .installers {
            Menu {
                ForEach([30, 60, 90, 180, 365], id: \.self) { d in
                    Button(L("超过 %@ 天没动过的", "\(d)")) { store.selectIdle(kind, days: d) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(L("选中很久没动的"))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.muted)
                }
            }
            .secondaryMenuChrome(compact: true)
            .fixedSize()
            .accessibilityIdentifier("select-idle")
        }
    }

    @ViewBuilder var content: some View {
        if st.scanning && st.items.isEmpty {
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(kind == .largeFiles ? L("正在查找大文件，文件多时需要一两分钟…") : L("正在扫描…")).foregroundStyle(Palette.muted)
            }
        } else if let err = st.error {
            VStack(spacing: 14) {
                Image(systemName: "lock.shield").font(.system(size: 40, weight: .light)).foregroundStyle(Palette.amber)
                Text(err).multilineTextAlignment(.center).foregroundStyle(Palette.muted).frame(maxWidth: 420)
                HStack(spacing: 10) {
                    Button(L("去开启")) { store.openFullDiskAccessSettings() }
                        .buttonStyle(PrimaryActionButtonStyle(tint: Palette.amber, compact: true))
                    Button(L("重新检查")) { store.scan([kind]) }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                }
            }
        } else if st.scanned && st.items.isEmpty {
            CenterNote(icon: "checkmark.seal", title: L("很干净"), text: L("这里没有需要清理的东西"), color: Palette.gold)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(st.items.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { InsetDivider(leading: 98, trailing: 16) }
                        ItemRow(item: item, toggle: { store.toggle(kind, item.id) },
                                hide: kind == .trash ? nil : { store.hide(kind, item.id) },
                                shrink: Shrink.eligible(item, kind: kind) ? { store.shrink(kind, item) } : nil).equatable()
                    }
                }
                .padding(6)
                .card(radius: 16)
                .padding(.horizontal, 24).padding(.vertical, 16)
                .overlayScrollers()
            }
            .opacity(st.scanning ? 0.5 : 1)
        }
    }

    var footer: some View {
        let allOn = st.selectedCount == st.items.count
        return HStack(spacing: 12) {
            Button(allOn ? L("全不选") : L("全选")) { store.selectAll(kind, !allOn) }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
            Text(L("已选 %@ 项 · %@", "\(st.selectedCount)", "\(Scanner.bytes(st.selectedSize))"))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted).monospacedDigit()
            if let n = store.hiddenCounts[kind], n > 0 {
                Button(L("显示隐藏的 %@ 项", "\(n)")) { store.unhideAll(kind) }
                    .buttonStyle(.link).font(.callout)
            }
            Spacer()
            if !store.permanent(kind) {
                Text(L("移到废纸篓")).font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.8))
            }
            Button {
                store.requestClean([kind])
            } label: {
                Label(store.cleaning ? L("正在清理…") : (kind == .trash ? L("清空所选") : L("清理所选")),
                      systemImage: kind == .trash ? "trash" : "wand.and.stars")
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 112)
            }
            .buttonStyle(PrimaryActionButtonStyle(tint: kind == .trash ? Palette.rust : Palette.ink))
            .disabled(st.selectedCount == 0 || store.cleaning || st.scanning)
            .accessibilityIdentifier("category-clean")
        }
        .padding(.horizontal, 30).padding(.vertical, 12)
        .actionBar()
    }
}

/// 列表里的一行
struct ItemRow: View, Equatable {
    let item: CleanItem
    let toggle: () -> Void
    /// 「以后不再显示」(没有就不提供)
    var hide: (() -> Void)? = nil
    /// 「压缩而不删除」(只有能压缩的项才有)
    var shrink: (() -> Void)? = nil
    @State private var hover = false
    @State private var showInside = false

    /// 只有这一行的数据变了才重绘 (勾选一项时其他几百行不动)
    static func == (a: ItemRow, b: ItemRow) -> Bool { a.item == b.item }

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { item.selected }, set: { _ in toggle() }))
                .toggleStyle(.checkbox).labelsHidden()
            // 应用用它自己的图标; 文件夹和文件用统一的单色图标方块, 不再是一排彩色文件夹
            if item.iconPath != nil || item.url.pathExtension == "app" {
                Image(nsImage: IconCache.icon(item.iconPath ?? item.url.path))
                    .resizable().frame(width: 30, height: 30)
            } else {
                IconBadge(icon: item.command != nil ? "terminal" : (item.url.hasDirectoryPath || Uninstaller.isDir(item.url) ? "folder" : "doc"), size: 30)
            }
            VStack(alignment: .leading, spacing: 2.5) {
                Text(item.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Text(item.detail).font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 12)
            if item.cameBack {
                tag(L("清理后又长回来了"), Palette.ink)
            } else if let g = item.growth, g >= 100_000_000 {
                tag(L("本周 +%@", Scanner.bytes(g)), Palette.rust)
            } else if item.isNew {
                tag(L("新出现"), Palette.gold)
            }
            if let note = item.note {
                Text(note).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: 220, alignment: .trailing)
                    .help(note)
            }
            if let shrink {
                Button { shrink() } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }
                    .buttonStyle(.borderless)
                    .help(L("压缩而不删除：文件一个不少，只是占的空间变小"))
                    .opacity(hover ? 1 : 0)
            }
            if item.command == nil && Uninstaller.isDir(item.url) {
                Button { showInside = true } label: { Image(systemName: "list.bullet.indent") }
                    .buttonStyle(.borderless)
                    .help(L("看看里面最大的几样"))
                    .opacity(hover || showInside ? 1 : 0)
                    .popover(isPresented: $showInside, arrowEdge: .bottom) { InsideView(url: item.url) }
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help(L("在访达中显示"))
            .opacity(hover && item.command == nil ? 1 : 0)
            .disabled(item.command != nil)
            Text(item.command != nil && item.size == 0 ? "—" : Scanner.bytes(item.size))
                .font(.system(size: 13.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(item.selected ? Palette.text : Palette.muted)
                .frame(minWidth: 76, alignment: .trailing)
        }
        .padding(.horizontal, 12).frame(minHeight: 54)
        .background(RowBackground(hover: hover, radius: 10))
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
        .onHover { hover = $0 }
        .contextMenu {
            if item.command == nil {
                Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                if Uninstaller.isDir(item.url) { Button(L("看看里面最大的几样")) { showInside = true } }
                if let shrink { Button(L("压缩而不删除")) { shrink() } }
            } else if let c = item.command {
                Button(L("拷贝命令")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(c.args.map(Commands.shellQuote).joined(separator: " "), forType: .string)
                }
            }
            if let hide {
                Divider()
                Button(L("以后不再显示这一项")) { hide() }
            }
        }
    }
}

extension ItemRow {
    func tag(_ s: String, _ c: Color) -> some View {
        Badge(text: s, color: c)
    }
}

/// 一项里面最大的 5 样东西 (删之前看一眼)
struct InsideView: View {
    let url: URL
    @State private var rows: [(String, Int64)]? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("里面最大的几样")).font(.headline)
            if let rows {
                if rows.isEmpty { Text(L("是空的")).foregroundStyle(.secondary) }
                ForEach(rows, id: \.0) { name, size in
                    HStack {
                        Text(name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 16)
                        Text(Scanner.bytes(size)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text(L("正在计算…")).foregroundStyle(.secondary) }
            }
        }
        .padding(14)
        .frame(width: 360)
        .task {
            let u = url
            let r = await Task.detached(priority: .userInitiated) { InsideView.largest(u) }.value
            rows = r
        }
    }

    nonisolated static func largest(_ url: URL, count: Int = 5) -> [(String, Int64)] {
        let kids = Scanner.children(url)
        let sizes = FastWalker.sizes(kids.map(\.path))
        return zip(kids.map(\.lastPathComponent), sizes).filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(count).map { ($0.0, $0.1) }
    }
}

/// 文件图标缓存 (NSWorkspace 取图标比较慢, 滚动列表时不重复取)
enum IconCache {
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 1000; return c }()
    static func icon(_ path: String) -> NSImage {
        if let i = cache.object(forKey: path as NSString) { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        i.size = NSSize(width: 32, height: 32)
        cache.setObject(i, forKey: path as NSString)
        return i
    }
}
