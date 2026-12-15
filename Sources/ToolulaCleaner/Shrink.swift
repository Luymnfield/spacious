import Foundation

/// 压缩而不删除: 把一个只会被读取的文件夹 (旧项目的依赖、旧版本的开发工具、Xcode 归档…)
/// 用 macOS 自己的透明压缩重新存一遍. 文件一个不少, 打开方式不变, 只是占的空间变小.
/// 做法: 先压缩复制到旁边, 检查没问题再换过去. 有硬链接、空间不够、中途有改动时不做.
enum Shrink {
    struct Outcome: Sendable { let before: Int64; let after: Int64 }

    enum Problem: LocalizedError {
        case hardLinks, noRoom, changed, notSmaller, failed(String)
        var errorDescription: String? {
            switch self {
            case .hardLinks: return L("里面有和别处共用的文件（硬链接），压缩会让它们分开，反而更占地方，所以没有压缩")
            case .noRoom: return L("剩余空间不够先放一份压缩后的副本")
            case .changed: return L("压缩时文件夹有改动，为了安全已经放弃")
            case .notSmaller: return L("已经压缩过了，或者里面的文件压缩不了")
            case .failed(let s): return L("压缩没成功：%@", s)
            }
        }
    }

    /// 能压缩的: 项目里的依赖和编译产物 (7 天以上没动)、旧版本的开发工具、Xcode 归档和设备调试文件
    static func eligible(_ item: CleanItem, kind: CategoryKind) -> Bool {
        guard item.command == nil, item.size >= 50_000_000, Uninstaller.isDir(item.url) else { return false }
        switch kind {
        case .projects: return (item.idleDays ?? 0) >= 7
        case .systemData:
            let p = item.url.path
            return [".nvm/versions", ".rustup/toolchains", ".pyenv/versions", ".rbenv/versions", ".sdkman/candidates", "Android/sdk"]
                .contains { p.contains("/" + $0 + "/") }
        case .developer:
            return item.url.path.contains("/Xcode/Archives") || item.url.path.contains("DeviceSupport/")
        default: return false
        }
    }

    /// 有没有硬链接 (pnpm 之类会这样共用文件)
    static func hasHardLinks(_ url: URL) -> Bool {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.linkCountKey, .isRegularFileKey]) else { return false }
        for case let f as URL in e {
            let v = try? f.resourceValues(forKeys: [.linkCountKey, .isRegularFileKey])
            if v?.isRegularFile == true, (v?.linkCount ?? 1) > 1 { return true }
        }
        return false
    }

    /// 文件夹里最新的改动时间 (压缩前后比一下, 有人在用就放弃)
    static func latestChange(_ url: URL) -> Date {
        var latest = Date.distantPast
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey]) else { return latest }
        for case let f as URL in e {
            if let d = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, d > latest { latest = d }
        }
        return latest
    }

    static func freeSpace(_ url: URL) -> Int64 {
        let v = try? url.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Int64(v?.volumeAvailableCapacity ?? 0)
    }

    static func run(_ url: URL, kind: CategoryKind) throws -> Outcome {
        guard Safety.allowed(url, kind: kind) else {
            throw Problem.failed(L("不在允许清理的位置：%@", url.path))
        }
        let fm = FileManager.default
        let before = FastWalker.size(url.path)
        guard !hasHardLinks(url) else { throw Problem.hardLinks }
        guard freeSpace(url) > before + 1_000_000_000 else { throw Problem.noRoom }
        let stamp = latestChange(url)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".trim-shrink-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        guard let r = Commands.run(["/usr/bin/ditto", "--noclone", "--hfsCompression", url.path, tmp.path], timeout: 3600) else {
            throw Problem.failed("ditto")
        }
        guard r.status == 0 else { throw Problem.failed(String(r.err.prefix(200))) }
        let after = FastWalker.size(tmp.path)
        guard after > 0, after < before * 95 / 100 else { throw Problem.notSmaller }
        guard latestChange(url) == stamp else { throw Problem.changed }
        // 换过去: 原来的先改名, 新的放到原位, 成功后再删掉原来的; 中途失败就放回
        let old = url.deletingLastPathComponent().appendingPathComponent(".trim-old-\(UUID().uuidString)")
        try fm.moveItem(at: url, to: old)
        do {
            try fm.moveItem(at: tmp, to: url)
        } catch {
            try? fm.moveItem(at: old, to: url)
            throw Problem.failed(error.localizedDescription)
        }
        try? fm.removeItem(at: old)
        return Outcome(before: before, after: after)
    }
}

extension CleanerStore {
    func shrink(_ k: CategoryKind, _ item: CleanItem) {
        guard !cleaning else { return }
        cleaning = true
        show(L("正在压缩「%@」…", item.name))
        Task.detached(priority: .userInitiated) {
            let result: Result<Shrink.Outcome, Error> = Result { try Shrink.run(item.url, kind: k) }
            await MainActor.run {
                self.cleaning = false
                switch result {
                case .success(let o):
                    self.show(L("「%@」从 %@ 压缩到 %@，文件一个没少", item.name, Scanner.bytes(o.before), Scanner.bytes(o.after)))
                    self.scan([k])
                case .failure(let e):
                    self.report(L("没有压缩「%@」", item.name), failures: [Failure(path: item.url.path, error: e)])
                }
            }
        }
    }
}
