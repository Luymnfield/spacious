import Foundation

// 系统数据: 系统设置的「储存空间」里算成「系统数据」、却看不到里面是什么的大东西.
// AI 模型、iOS 设备备份、虚拟机、macOS 安装器、安卓模拟器、旧版本的开发工具、各种下载缓存.
// 只看下面列出的固定位置, 删除也只允许这些位置 (Safety.allowed 用同一张表).

enum SystemData {
    /// 删掉后会自动重新生成 / 重新下载 (默认勾选), 还是删了有代价 (默认不勾选)
    enum Level { case safe, review }

    struct Spot {
        /// 相对个人文件夹的路径, 或以 / 开头的绝对路径
        let path: String
        /// 0 = 这个文件夹本身是一项; 1 = 里面每个东西是一项; 2 = 再往下一层 (例如 发布者/模型)
        let depth: Int
        let group: () -> String
        let level: Level
        let note: () -> String
        /// 只要名字满足条件的 (例如 .pvm)
        var accept: (String) -> Bool = { _ in true }
        /// 显示的名字 (默认用文件夹名)
        var name: ((URL) -> String)? = nil

        var url: URL { path.hasPrefix("/") ? URL(fileURLWithPath: path) : Scanner.u(path) }
    }

    static func ext(_ e: String) -> (String) -> Bool { { $0.lowercased().hasSuffix("." + e) } }
    static func noExt(_ u: URL) -> String { u.deletingPathExtension().lastPathComponent }

    static var spots: [Spot] {
        let ai = { L("AI 模型") }, vm = { L("虚拟机") }, dev = { L("开发工具") }, cache = { L("下载缓存") }
        let redownload = { L("删掉后要用时会重新下载") }
        let reinstall = { L("这个版本的开发工具，删掉后要用时需要重新安装") }
        let auto = { L("会自动重新下载") }
        return [
            // AI 模型
            Spot(path: ".cache/huggingface/hub", depth: 1, group: ai, level: .review, note: redownload,
                 accept: { $0.hasPrefix("models--") || $0.hasPrefix("datasets--") },
                 name: { "Hugging Face · " + $0.lastPathComponent.split(separator: "--").dropFirst().joined(separator: "/") }),
            Spot(path: ".lmstudio/models", depth: 2, group: ai, level: .review, note: redownload,
                 name: { "LM Studio · " + $0.lastPathComponent.replacingOccurrences(of: "models--", with: "").replacingOccurrences(of: "--", with: "/") }),
            Spot(path: ".cache/lm-studio/models", depth: 2, group: ai, level: .review, note: redownload,
                 name: { "LM Studio · " + $0.lastPathComponent }),
            Spot(path: ".ollama/models", depth: 0, group: ai, level: .review, note: { L("全部 Ollama 模型，删掉后要用时需要重新 ollama pull") },
                 name: { _ in L("Ollama 模型（全部）") }),
            Spot(path: ".cache/torch/hub", depth: 0, group: ai, level: .review, note: redownload, name: { _ in L("PyTorch 下载的模型") }),
            Spot(path: "Library/Application Support/Google/Chrome/OptGuideOnDeviceModel", depth: 0, group: ai, level: .review,
                 note: { L("Chrome 内置的 AI 模型，Chrome 需要时会重新下载") }, name: { _ in L("Chrome 内置 AI 模型") }),
            // iOS 设备备份
            Spot(path: "Library/Application Support/MobileSync/Backup", depth: 1, group: { L("iPhone / iPad 备份") }, level: .review,
                 note: { L("这台设备的本地备份，删掉后无法恢复") }, name: backupName),
            // 虚拟机
            Spot(path: "Parallels", depth: 1, group: vm, level: .review, note: { L("整台虚拟机和里面的所有文件") },
                 accept: ext("pvm"), name: { "Parallels · " + noExt($0) }),
            Spot(path: "Virtual Machines.localized", depth: 1, group: vm, level: .review, note: { L("整台虚拟机和里面的所有文件") },
                 accept: ext("vmwarevm"), name: { "VMware · " + noExt($0) }),
            Spot(path: "Library/Containers/com.utmapp.UTM/Data/Documents", depth: 1, group: vm, level: .review,
                 note: { L("整台虚拟机和里面的所有文件") }, accept: ext("utm"), name: { "UTM · " + noExt($0) }),
            Spot(path: "VirtualBox VMs", depth: 1, group: vm, level: .review, note: { L("整台虚拟机和里面的所有文件") },
                 name: { "VirtualBox · " + $0.lastPathComponent }),
            Spot(path: ".tart/vms", depth: 1, group: vm, level: .review, note: { L("整台虚拟机和里面的所有文件") },
                 name: { "Tart · " + $0.lastPathComponent }),
            // macOS 安装器
            Spot(path: "/Applications", depth: 1, group: { L("macOS 安装器") }, level: .review,
                 note: { L("升级用的安装程序，需要时可以在 App Store 重新下载") },
                 accept: { $0.hasPrefix("Install macOS") && $0.hasSuffix(".app") }, name: { noExt($0) }),
            // 安卓
            Spot(path: ".android/avd", depth: 1, group: { "Android" }, level: .review, note: { L("安卓模拟器和里面的数据") },
                 accept: ext("avd"), name: { L("安卓模拟器 · %@", noExt($0)) }),
            Spot(path: "Library/Android/sdk/system-images", depth: 3, group: { "Android" }, level: .review,
                 note: { L("需要时在 Android Studio 里重新下载") },
                 name: { u in L("安卓系统镜像 · %@", u.pathComponents.suffix(3).joined(separator: " / ")) }),
            Spot(path: ".android/cache", depth: 0, group: { "Android" }, level: .safe, note: auto, name: { _ in L("安卓 SDK 缓存") }),
            // 旧版本的开发工具
            Spot(path: ".nvm/versions/node", depth: 1, group: dev, level: .review, note: reinstall, name: { "Node.js " + $0.lastPathComponent }),
            Spot(path: ".rustup/toolchains", depth: 1, group: dev, level: .review, note: reinstall, name: { "Rust " + $0.lastPathComponent }),
            Spot(path: ".pyenv/versions", depth: 1, group: dev, level: .review, note: reinstall, name: { "Python " + $0.lastPathComponent }),
            Spot(path: ".rbenv/versions", depth: 1, group: dev, level: .review, note: reinstall, name: { "Ruby " + $0.lastPathComponent }),
            Spot(path: ".sdkman/candidates", depth: 2, group: dev, level: .review, note: reinstall,
                 accept: { $0 != "current" }, name: { u in u.deletingLastPathComponent().lastPathComponent + " " + u.lastPathComponent }),
            Spot(path: "Library/Developer/Xcode/UserData/Previews", depth: 0, group: dev, level: .safe,
                 note: { L("SwiftUI 预览用的模拟器，下次预览时会重新生成") }, name: { _ in L("Xcode 预览设备") }),
            // 下载缓存 (都能自动重新下载)
            Spot(path: ".bun/install/cache", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("Bun 缓存") }),
            Spot(path: ".cache/uv", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("uv 缓存") }),
            Spot(path: "Library/pnpm/store", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("pnpm 缓存") }),
            Spot(path: ".m2/repository", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("Maven 缓存") }),
            Spot(path: "go/pkg/mod", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("Go 模块缓存") }),
            Spot(path: ".gradle/wrapper/dists", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("Gradle 版本") }),
            Spot(path: ".cache/puppeteer", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("Puppeteer 浏览器") }),
            Spot(path: ".cocoapods/repos", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("CocoaPods 索引") }),
            Spot(path: "miniconda3/pkgs", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("Conda 下载缓存") }),
            Spot(path: "anaconda3/pkgs", depth: 0, group: cache, level: .safe, note: auto, name: { _ in L("Conda 下载缓存") }),
        ]
    }

    /// iPhone 备份: 从 Info.plist 读设备名字
    static func backupName(_ u: URL) -> String {
        let info = NSDictionary(contentsOf: u.appendingPathComponent("Info.plist"))
        let device = info?["Device Name"] as? String ?? info?["Display Name"] as? String
        return L("设备备份 · %@", device ?? u.lastPathComponent)
    }

    /// 某个位置下面的所有项 (按 depth 往下数), 不跟随链接
    static func entries(_ s: Spot) -> [URL] {
        guard !isLink(s.url) else { return [] }
        if s.depth == 0 { return FileManager.default.fileExists(atPath: s.url.path) ? [s.url] : [] }
        var level = [s.url]
        for d in 1...s.depth {
            level = level.flatMap { Scanner.children($0) }
                .filter { !$0.lastPathComponent.hasPrefix(".") && !isLink($0) && (d < s.depth ? Uninstaller.isDir($0) : true) }
        }
        return level.filter { s.accept($0.lastPathComponent) }
    }

    static func isLink(_ u: URL) -> Bool { Uninstaller.isLink(u) }

    static func scan() -> ScanOutput {
        var cands: [Scanner.Candidate] = []
        var seen = Set<String>()
        for s in spots {
            for u in entries(s) where seen.insert(u.path).inserted {
                let idle = idleDays(u)
                var detail = s.group()
                if let idle, idle >= 14 { detail += " · " + L("%@ 天没动过", "\(idle)") }
                detail += " · " + Scanner.short(u.deletingLastPathComponent())
                cands.append(Scanner.Candidate(url: u, name: s.name?(u) ?? u.lastPathComponent, selected: s.level == .safe,
                                               detail: detail, note: s.note(), idleDays: idle))
            }
        }
        var files = Scanner.items(cands).filter { $0.size >= minSize }   // 不到 1 MB 的 (只剩索引之类) 不列出来
        // 要用命令清理的: 快照、模拟器、Docker、Ollama
        let cmds = Commands.scanAll().filter { $0.size >= minSize || $0.size == 0 }
        // Ollama 能一个个模型删时, 就不再列「全部 Ollama 模型」那一整个文件夹
        if cmds.contains(where: { $0.name.hasPrefix("Ollama · ") }) {
            files.removeAll { $0.url.path == Scanner.u(".ollama/models").path }
        }
        return ScanOutput(items: files + cmds)
    }

    static var minSize: Int64 = 1_000_000

    /// 多少天没改动过 (文件夹本身和第一层里最新的改动时间)
    static func idleDays(_ u: URL) -> Int? {
        let key: Set<URLResourceKey> = [.contentModificationDateKey]
        var dates = [(try? u.resourceValues(forKeys: key))?.contentModificationDate].compactMap { $0 }
        for c in Scanner.children(u).prefix(200) {
            if let d = (try? c.resourceValues(forKeys: key))?.contentModificationDate { dates.append(d) }
        }
        guard let last = dates.max() else { return nil }
        return Int(Date().timeIntervalSince(last) / 86400)
    }

    /// 删除前的保险: 只能是上面列出的位置里的项 (和扫描时用的同一张表)
    static func allowed(_ p: String) -> Bool {
        let url = URL(fileURLWithPath: p)
        guard !isLink(url) else { return false }
        return spots.contains { s in
            let root = Safety.normalized(s.url.path)
            if s.depth == 0 { return p == root }
            guard p.hasPrefix(root + "/") else { return false }
            let extra = p.split(separator: "/").count - root.split(separator: "/").count
            return extra == s.depth && s.accept(url.lastPathComponent)
        }
    }
}
