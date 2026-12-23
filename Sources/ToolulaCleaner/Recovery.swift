import Foundation

/// 找回中心: 误删的文件通常还在这几个地方, 一个个查给用户看.
/// 只读、只搬回来, 从不删除任何东西; 不读整块硬盘 (Apple 芯片的硬盘每个文件单独加密, 删掉后读到的也只是乱码).
enum Recovery {
    /// 找到的一项
    struct Found: Identifiable, Hashable, Sendable {
        enum Source: Hashable, Sendable {
            /// Spacious 清理时移到废纸篓的 (知道原来的位置, 能放回原处)
            case spacious(record: UUID)
            /// 废纸篓里的 (卷名; nil = 这台 Mac 的废纸篓)
            case trash(volume: String?)
            /// 防误删保管区里的 (用 Spacious 清空废纸篓时留下的)
            case vault
        }
        var id: String { path }
        /// 现在在哪 (废纸篓里)
        let path: String
        /// 原来在哪 (只有 Spacious 自己清理的才知道)
        let original: String?
        let size: Int64
        /// 什么时候删的
        let date: Date?
        let source: Source

        var name: String { ((original ?? path) as NSString).lastPathComponent }
    }

    /// Spacious 清理时移到废纸篓、现在还在的东西 (没撤销过)
    static func fromHistory(_ history: [CleanRecord]) -> [Found] {
        let fm = FileManager.default
        var out: [Found] = []
        for r in history where !r.undone {
            for m in r.moves where fm.fileExists(atPath: m.to) && !Vault.contains(m.to) {
                out.append(Found(path: m.to, original: m.from, size: 0, date: r.date, source: .spacious(record: r.id)))
            }
        }
        return out
    }

    /// 废纸篓的内容. 这台 Mac 的废纸篓要「完全磁盘访问权限」, 读不了时 needsAccess = true
    static func trash(skipping known: Set<String>) -> (items: [Found], needsAccess: Bool) {
        let fm = FileManager.default
        var out: [Found] = []
        var needsAccess = false
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey]
        func list(_ dir: URL, volume: String?) -> Bool {
            guard let kids = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: []) else { return false }
            for k in kids where k.lastPathComponent != ".DS_Store" && !known.contains(k.path) {
                let v = try? k.resourceValues(forKeys: Set(keys))
                out.append(Found(path: k.path, original: nil, size: 0, date: v?.addedToDirectoryDate ?? v?.contentModificationDate,
                                 source: .trash(volume: volume)))
            }
            return true
        }
        if !list(Scanner.u(".Trash"), volume: nil) { needsAccess = true }
        // 外接硬盘自己的废纸篓: /Volumes/<名字>/.Trashes/<用户编号>
        if !Demo.on, Scanner.home.path == NSHomeDirectory() {
            let uid = getuid()
            for v in (try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? [] {
                let dir = URL(fileURLWithPath: "/Volumes").appendingPathComponent(v).appendingPathComponent(".Trashes/\(uid)")
                var isLink: ObjCBool = false
                // /Volumes 里系统盘是指向 / 的链接, 跳过
                if (try? fm.destinationOfSymbolicLink(atPath: "/Volumes/" + v)) != nil { continue }
                if fm.fileExists(atPath: dir.path, isDirectory: &isLink) { _ = list(dir, volume: v) }
            }
        }
        return (out, needsAccess)
    }

    /// 算大小 (在后台调用)
    static func sized(_ items: [Found]) -> [Found] {
        let sizes = FastWalker.sizes(items.map(\.path))
        return zip(items, sizes).map { Found(path: $0.path, original: $0.original, size: $1, date: $0.date, source: $0.source) }
    }

    /// 全部找一遍, 最近删的在前
    static func scan(history: [CleanRecord]) -> (items: [Found], needsAccess: Bool) {
        Vault.purgeExpired()
        let mine = fromHistory(history)
        let t = trash(skipping: Set(mine.map(\.path)))
        let all = sized(mine + t.items + Vault.items()).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return (all, t.needsAccess)
    }

    /// 只按名字找 (不分大小写)
    static func filter(_ items: [Found], _ query: String) -> [Found] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(q) || ($0.original ?? "").localizedCaseInsensitiveContains(q) }
    }

    /// 把一项搬到指定的文件夹 (废纸篓里不知道原位置的东西用). 重名时自动加编号, 从不覆盖
    static func move(_ item: Found, into folder: URL) throws -> URL {
        let fm = FileManager.default
        let src = URL(fileURLWithPath: item.path)
        let base = src.deletingPathExtension().lastPathComponent
        let ext = src.pathExtension
        var dest = folder.appendingPathComponent(src.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        try fm.moveItem(at: src, to: dest)
        return dest
    }

    // MARK: 备份

    struct Backups: Sendable, Equatable {
        /// 设置了 Time Machine
        var configured = false
        /// 最近一次备份的时间 (备份盘没接上或没有权限时不知道)
        var latest: Date?
        /// 本地快照 (备份盘不在时 macOS 留在本机的) 的时间
        var snapshots: [Date] = []
    }

    /// 读 Time Machine 的状态 (只读, 不需要管理员)
    static func backups() -> Backups {
        var b = Backups()
        guard !Demo.on else { return Demo.backups }
        if let r = Commands.run(["/usr/bin/tmutil", "destinationinfo"], timeout: 8), r.status == 0 {
            b.configured = r.out.contains("Name") || r.out.contains("ID")
        }
        if b.configured, let r = Commands.run(["/usr/bin/tmutil", "latestbackup"], timeout: 8), r.status == 0 {
            b.latest = snapshotDate(r.out.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let r = Commands.run(["/usr/bin/tmutil", "listlocalsnapshots", "/"], timeout: 8), r.status == 0 {
            b.snapshots = r.out.split(separator: "\n").compactMap { snapshotDate(String($0)) }.sorted()
        }
        return b
    }

    /// 从 「com.apple.TimeMachine.2026-12-16-081500.local」 或备份路径里取出时间
    static func snapshotDate(_ s: String) -> Date? {
        guard let r = s.range(of: #"[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}"#, options: .regularExpression) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.date(from: String(s[r]))
    }

    // MARK: 其他「最近删除」

    /// 别的应用和云盘自己的回收站: 我们读不了, 只告诉用户去哪里找
    struct Place: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let hint: String
        let icon: String
        /// 打开的应用或网页
        let open: URL
    }

    static func places() -> [Place] {
        let fm = FileManager.default
        var out: [Place] = []
        func app(_ path: String) -> URL? { fm.fileExists(atPath: path) ? URL(fileURLWithPath: path) : nil }
        if let u = app("/System/Applications/Photos.app") {
            out.append(Place(id: "photos", title: L("照片"), hint: L("相簿里的「最近删除」，保留 30 天"), icon: "photo.on.rectangle", open: u))
        }
        if let u = app("/System/Applications/Notes.app") {
            out.append(Place(id: "notes", title: L("备忘录"), hint: L("「最近删除」文件夹，保留 30 天"), icon: "note.text", open: u))
        }
        if let u = app("/System/Applications/Mail.app") {
            out.append(Place(id: "mail", title: L("邮件"), hint: L("每个账户的「废纸篓」邮箱"), icon: "envelope", open: u))
        }
        let cloud = Scanner.u("Library/CloudStorage")
        let clouds = (try? fm.contentsOfDirectory(atPath: cloud.path)) ?? []
        if fm.fileExists(atPath: Scanner.u("Library/Mobile Documents").path) {
            out.append(Place(id: "icloud", title: L("iCloud 云盘"), hint: L("网页版 iCloud 云盘里的「最近删除」，保留 30 天"),
                             icon: "icloud", open: URL(string: "https://www.icloud.com/iclouddrive/")!))
        }
        if clouds.contains(where: { $0.hasPrefix("OneDrive") }) {
            out.append(Place(id: "onedrive", title: "OneDrive", hint: L("网页版 OneDrive 里的「回收站」"),
                             icon: "cloud", open: URL(string: "https://onedrive.live.com/")!))
        }
        if clouds.contains(where: { $0.hasPrefix("Dropbox") }) || fm.fileExists(atPath: Scanner.u("Dropbox").path) {
            out.append(Place(id: "dropbox", title: "Dropbox", hint: L("网页版 Dropbox 里的「已删除的文件」"),
                             icon: "cloud", open: URL(string: "https://www.dropbox.com/deleted_files")!))
        }
        if clouds.contains(where: { $0.hasPrefix("GoogleDrive") }) {
            out.append(Place(id: "gdrive", title: "Google Drive", hint: L("网页版 Google Drive 里的「回收站」"),
                             icon: "cloud", open: URL(string: "https://drive.google.com/drive/trash")!))
        }
        return out
    }
}

extension Demo {
    /// 截图用的备份状态
    static var backups: Recovery.Backups {
        let now = Date()
        return Recovery.Backups(configured: true, latest: now.addingTimeInterval(-3 * 3600),
                                snapshots: [now.addingTimeInterval(-26 * 3600), now.addingTimeInterval(-3 * 3600)])
    }
}
