import AppKit
import SwiftUI

// 重复的应用: 同一个应用 (应用 ID 相同) 在电脑上有好几份, 启动台里就会出现好几个同样的图标.
// 常见原因: 桌面 / 下载里还有一份、开发项目编译出来的应用、旧版本没删.
// 默认每组留一份 (正在运行的 > 「应用程序」里的 > 版本最新的 > 最近用过的), 其余移到废纸篓, 可以撤销.

struct AppCopy: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let version: String
    var size: Int64
    let lastUsed: Date?
    let running: Bool
    /// 在开发项目的编译文件夹里 (build、target、DerivedData…)
    let inBuildFolder: Bool
    var selected: Bool
}

struct AppCopyGroup: Identifiable, Hashable, Sendable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    var copies: [AppCopy]
    var selectedSize: Int64 { copies.filter(\.selected).reduce(0) { $0 + $1.size } }
    var keepsOne: Bool { copies.contains { !$0.selected } }
}

enum AppCopies {
    static let buildFolders: Set<String> = ["build", "target", "DerivedData", ".build", "dist", "out", "release", "debug", "Products"]

    /// 找出所有有好几份的应用
    static func find() -> [AppCopyGroup] {
        var paths = Set<String>()
        // 启动台用的就是 Spotlight 的索引, 所以先问 Spotlight
        for p in spotlightApps() { paths.insert(p) }
        // Spotlight 没索引到的: 用卸载页同样的方式再找一遍
        for a in Uninstaller.listApps() { paths.insert(a.url.path) }

        let me = norm(Bundle.main.bundleURL)
        let runningURLs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL.map(norm) })
        var byID: [String: [(URL, NSDictionary)]] = [:]
        for p in paths {
            let u = URL(fileURLWithPath: Safety.normalized(p))
            guard candidate(u), let info = NSDictionary(contentsOf: u.appendingPathComponent("Contents/Info.plist")),
                  let bid = info["CFBundleIdentifier"] as? String, !bid.hasPrefix("com.apple.") else { continue }
            byID[bid, default: []].append((u, info))
        }
        let groups = byID.filter { $0.value.count >= 2 }
        let all = groups.values.flatMap { $0.map(\.0.path) }
        let sizes = Dictionary(uniqueKeysWithValues: zip(all, FastWalker.sizes(all)))

        var out: [AppCopyGroup] = []
        for (bid, list) in groups {
            var copies = list.map { u, info in
                AppCopy(url: u, version: info["CFBundleShortVersionString"] as? String ?? "",
                        size: sizes[u.path] ?? 0, lastUsed: Uninstaller.lastUsed(u),
                        running: runningURLs.contains(u.path) || u.path == me,
                        inBuildFolder: inBuildFolder(u), selected: false)
            }
            copies.sort(by: keepFirst)
            for i in copies.indices { copies[i].selected = i != 0 && !copies[i].running }
            var name = FileManager.default.displayName(atPath: copies[0].url.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            out.append(AppCopyGroup(bundleID: bid, name: name, copies: copies))
        }
        return out.sorted { $0.copies.count != $1.copies.count ? $0.copies.count > $1.copies.count
                                                                : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 排在最前面的那份默认留下
    static func keepFirst(_ a: AppCopy, _ b: AppCopy) -> Bool {
        if a.running != b.running { return a.running }
        let aa = inApplications(a.url), ba = inApplications(b.url)
        if aa != ba { return aa }
        if a.inBuildFolder != b.inBuildFolder { return !a.inBuildFolder }
        let v = a.version.compare(b.version, options: .numeric)
        if v != .orderedSame { return v == .orderedDescending }
        return (a.lastUsed ?? .distantPast) > (b.lastUsed ?? .distantPast)
    }

    static func inApplications(_ u: URL) -> Bool {
        Uninstaller.appDirs.contains { norm(u).hasPrefix(norm($0) + "/") }
    }

    /// 路径统一写法 (去掉 . 和 ..、结尾的 /). 不用 standardizedFileURL: 它会把 /private/var 改成 /var
    static func norm(_ u: URL) -> String { Safety.normalized(u.path) }

    static func inBuildFolder(_ u: URL) -> Bool {
        u.deletingLastPathComponent().pathComponents.contains { buildFolders.contains($0) }
    }

    /// 只看「应用程序」和个人文件夹里的 (不看资源库、废纸篓、别的应用里面带的小应用)
    static func candidate(_ u: URL) -> Bool {
        let p = norm(u)
        let home = norm(Scanner.home)
        guard u.pathExtension == "app",
              p.hasPrefix("/Applications/") || (p.hasPrefix(home + "/") && !p.hasPrefix(home + "/Library/")),
              !p.contains("/.Trash/"),
              !u.deletingLastPathComponent().pathComponents.contains(where: { $0.hasSuffix(".app") }),
              !Uninstaller.isSystemProtected(u) else { return false }
        return true
    }

    /// 删除前的保险: 只能是上面那种位置的 .app, 不能是正在运行的, 也不能是 Spacious 自己
    static func allowed(_ u: URL) -> Bool {
        let p = norm(u)
        guard candidate(u), p != norm(Bundle.main.bundleURL) else { return false }
        return !NSWorkspace.shared.runningApplications.contains { $0.bundleURL.map(norm) == p }
    }

    static func spotlightApps() -> [String] {
        // 测试时 (假个人文件夹) 不问 Spotlight, 免得看到真实电脑上的应用
        guard norm(Scanner.home) == norm(FileManager.default.homeDirectoryForCurrentUser) else { return [] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["kMDItemContentType == 'com.apple.application-bundle'"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// 移到废纸篓, 并让启动台忘掉这一份
    static func trash(_ u: URL) throws -> URL? {
        guard allowed(u) else {
            throw NSError(domain: "ToolulaCleaner", code: 1, userInfo: [NSLocalizedDescriptionKey: L("不在允许删除的位置：%@", "\(u.path)")])
        }
        let to = try Uninstaller.moveToTrash(u, finderFallback: true)
        if let to { unregister(to) }
        return to
    }

    static func unregister(_ u: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
        p.arguments = ["-u", u.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
    }
}

// MARK: - 状态

extension UninstallStore {
    var copiesSelected: [AppCopy] { copies.flatMap { $0.copies.filter(\.selected) } }
    var copiesSelectedSize: Int64 { copies.reduce(0) { $0 + $1.selectedSize } }
    var copiesExtraCount: Int { copies.reduce(0) { $0 + $1.copies.count - 1 } }

    func scanCopies() {
        guard !copiesScanning else { return }
        copiesScanning = true
        Task.detached(priority: .userInitiated) {
            let g = AppCopies.find()
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.25)) { self.copies = g }
                self.copiesScanning = false
                self.copiesScanned = true
            }
        }
    }

    /// 勾选 / 取消一份. 每组至少留一份, 正在运行的不能选
    func toggleCopy(_ groupID: String, _ copyID: String) {
        guard let g = copies.firstIndex(where: { $0.id == groupID }),
              let c = copies[g].copies.firstIndex(where: { $0.id == copyID }) else { return }
        if copies[g].copies[c].running {
            cleaner?.show(L("这一份正在运行，先退出它"))
            return
        }
        if !copies[g].copies[c].selected && copies[g].copies.filter({ !$0.selected }).count <= 1 {
            cleaner?.show(L("每个应用至少要留下一份"))
            return
        }
        copies[g].copies[c].selected.toggle()
    }

    func cleanCopies() {
        let list = copies.filter(\.keepsOne).flatMap { $0.copies.filter { $0.selected && !$0.running } }
        guard !list.isEmpty, !busy else { return }
        busy = true
        Task.detached(priority: .userInitiated) {
            var freed: Int64 = 0
            var moves: [Move] = []
            var failures: [Failure] = []
            var done = Set<String>()
            for c in list {
                do {
                    if let to = try AppCopies.trash(c.url) { moves.append(Move(from: c.url.path, to: to.path)) }
                    freed += c.size
                    done.insert(c.id)
                } catch {
                    failures.append(Failure(path: c.url.path, error: error))
                }
            }
            let result = (freed, moves, failures, done)
            await MainActor.run {
                self.busy = false
                withAnimation {
                    self.copies = self.copies.compactMap { g in
                        var g = g
                        g.copies.removeAll { result.3.contains($0.id) }
                        return g.copies.count > 1 ? g : nil
                    }
                }
                var id: UUID?
                if !result.3.isEmpty {
                    id = self.cleaner?.record(bytes: result.0, count: result.3.count, kinds: [L("重复的应用")], moves: result.1)
                }
                var msg = L("已把 %@ 份重复的应用移到废纸篓，%@", "\(result.3.count)", "\(Scanner.bytes(result.0))")
                if !result.2.isEmpty { msg += L("；%@ 项没能处理", "\(result.2.count)") }
                self.cleaner?.report(msg, undoID: result.1.isEmpty ? nil : id, failures: result.2)
                self.cleaner?.scan([.trash])
                if !self.apps.isEmpty { self.load() }
            }
        }
    }
}

// MARK: - 界面

struct CopiesPane: View {
    @EnvironmentObject var un: UninstallStore

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                IconBadge(icon: "square.on.square")
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("重复的应用")).font(.system(size: 25, weight: .semibold)).tracking(-0.35)
                    Text(L("同一个应用有好几份，启动台里就会出现好几个一样的图标")).font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                Spacer()
                BigNumber(value: un.copiesScanned ? "\(un.copiesExtraCount)" : "—", sub: un.copiesScanned ? L("份多余的") : " ")
                Button { un.scanCopies() } label: { Label(L("重新扫描"), systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(un.copiesScanning)
            }
            .padding(.horizontal, 30).padding(.top, 24).padding(.bottom, 16)
            Hairline()
            Group {
                if un.copiesScanning && un.copies.isEmpty {
                    VStack(spacing: 12) { ProgressView().controlSize(.large); Text(L("正在查找…")).foregroundStyle(Palette.muted) }
                } else if un.copiesScanned && un.copies.isEmpty {
                    CenterNote(icon: "checkmark.seal", title: L("没有重复的应用"), text: "", color: Palette.gold)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(un.copies) { g in CopyGroupView(group: g) }
                        }
                        .padding(.horizontal, 24).padding(.vertical, 16)
                        .overlayScrollers()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !un.copies.isEmpty {
                HStack(spacing: 12) {
                    Text(L("已选 %@ 份 · %@", "\(un.copiesSelected.count)", "\(Scanner.bytes(un.copiesSelectedSize))"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted).monospacedDigit()
                    Spacer()
                    Text(L("移到废纸篓")).font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.8))
                    Button { un.pendingCopyClean = true } label: {
                        Label(un.busy ? L("正在清理…") : L("删掉多余的"), systemImage: "wand.and.stars")
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 112)
                    }
                    .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink))
                    .disabled(un.copiesSelected.isEmpty || un.busy)
                    .accessibilityIdentifier("copies-clean")
                }
                .padding(.horizontal, 30).padding(.vertical, 12)
                .actionBar()
            }
        }
        .onAppear { if !un.copiesScanned { un.scanCopies() } }
        .confirmationDialog(L("把 %@ 份多余的应用移到废纸篓？", "\(un.copiesSelected.count)"),
                            isPresented: $un.pendingCopyClean) {
            Button(L("移到废纸篓"), role: .destructive) { un.cleanCopies() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("每个应用都会留下一份，应用的设置和数据不受影响。需要时可以撤销。"))
        }
    }
}

struct CopyGroupView: View {
    let group: AppCopyGroup
    @EnvironmentObject var un: UninstallStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: IconCache.icon(group.copies[0].url.path)).resizable().frame(width: 28, height: 28)
                Text(group.name).font(.system(size: 14.5, weight: .semibold))
                Text(L("%@ 份", "\(group.copies.count)")).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(Palette.muted)
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Hairline(subtle: true)
            VStack(spacing: 0) {
                ForEach(Array(group.copies.enumerated()), id: \.element.id) { idx, c in
                    if idx > 0 { InsetDivider(leading: 44, trailing: 14) }
                    CopyRowView(copy: c) { un.toggleCopy(group.id, c.id) }
                }
            }
            .padding(4)
        }
        .card(radius: 14)
    }
}

struct CopyRowView: View {
    let copy: AppCopy
    let toggle: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                Image(systemName: copy.selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15)).foregroundStyle(copy.selected ? Color.toolula : Color.secondary)
                    .opacity(copy.running ? 0.35 : 1)
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(Scanner.short(copy.url)).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 6) {
                        if !copy.version.isEmpty { Text(verbatim: "v" + copy.version) }
                        Text(usedText(copy))
                        if copy.inBuildFolder { Badge(text: L("项目编译出来的"), color: Palette.amber) }
                        if copy.running { Badge(text: L("正在运行"), color: .green) }
                        if !copy.selected { Badge(text: L("留下"), color: Palette.ink) }
                    }
                    .font(.caption).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 6)
                Button { NSWorkspace.shared.activateFileViewerSelecting([copy.url]) } label: { Image(systemName: "magnifyingglass") }
                    .buttonStyle(.borderless).help(L("在访达中显示")).opacity(hover ? 1 : 0)
                Text(Scanner.bytes(copy.size)).font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(Palette.muted)
                    .frame(minWidth: 74, alignment: .trailing)
            }
            .padding(.horizontal, 10).padding(.vertical, 7.5)
            .background(RowBackground(hover: hover))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityIdentifier("copy-" + copy.url.path)
    }

    func tag(_ s: String, _ color: Color) -> some View {
        Text(s).font(.caption2.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.13)))
    }

    func usedText(_ c: AppCopy) -> String {
        guard let d = c.lastUsed else { return L("没有使用记录") }
        let days = Int(Date().timeIntervalSince(d) / 86400)
        switch days {
        case ..<1: return L("今天用过")
        case ..<30: return L("%@ 天前用过", "\(days)")
        case ..<365: return L("%@ 个月前用过", "\(days / 30)")
        default: return L("%@ 年多没用过", "\(days / 365)")
        }
    }
}
