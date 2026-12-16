import Foundation

/// 防误删保管区: 用 Spacious 清空废纸篓时, 东西先搬到这里留 7 天, 之后才真正删掉.
/// 搬动在同一块硬盘上只是改名, 很快; 代价是这 7 天里空间还没腾出来.
enum Vault {
    static let keepDays = 7
    static let settingKey = "keepEmptiedTrash"

    /// 默认开启
    static var enabled: Bool {
        get { CleanerStore.defaults.object(forKey: settingKey) as? Bool ?? true }
        set { CleanerStore.defaults.set(newValue, forKey: settingKey) }
    }

    static var root: URL { Scanner.u("Library/Application Support/Spacious/Vault") }

    static func contains(_ path: String) -> Bool { path.hasPrefix(root.path + "/") }

    /// 搬进保管区. 每次清空一个批次文件夹, 文件夹名就是时间, 到期按它整批删掉
    static func keep(_ url: URL, batch: String) throws -> URL {
        let fm = FileManager.default
        let dir = root.appendingPathComponent(batch, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var dest = dir.appendingPathComponent(url.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = dir.appendingPathComponent("\(n) " + url.lastPathComponent); n += 1
        }
        try fm.moveItem(at: url, to: dest)
        return dest
    }

    static func newBatch(_ now: Date = Date()) -> String {
        batchFormatter.string(from: now) + "-" + UUID().uuidString.prefix(6)
    }

    static let batchFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f
    }()

    static func batchDate(_ name: String) -> Date? { batchFormatter.date(from: String(name.prefix(17))) }

    /// 保管区里的东西 (date = 放进来的时间)
    static func items() -> [Recovery.Found] {
        let fm = FileManager.default
        var out: [Recovery.Found] = []
        for b in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            guard let d = batchDate(b) else { continue }
            let dir = root.appendingPathComponent(b)
            for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where f != ".DS_Store" {
                out.append(Recovery.Found(path: dir.appendingPathComponent(f).path, original: nil, size: 0, date: d, source: .vault))
            }
        }
        return out
    }

    /// 什么时候真正删掉
    static func expiry(_ d: Date) -> Date { d.addingTimeInterval(TimeInterval(keepDays) * 86_400) }

    /// 删掉到期的批次 (启动时和打开找回页时调用). 返回删掉的批次数
    @discardableResult
    static func purgeExpired(now: Date = Date()) -> Int {
        let fm = FileManager.default
        var n = 0
        for b in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            guard let d = batchDate(b), expiry(d) <= now else { continue }
            if (try? fm.removeItem(at: root.appendingPathComponent(b))) != nil { n += 1 }
        }
        return n
    }

    /// 马上清空保管区, 返回腾出的空间
    @discardableResult
    static func emptyNow() -> Int64 {
        let size = FastWalker.size(root.path)
        try? FileManager.default.removeItem(at: root)
        return size
    }
}
