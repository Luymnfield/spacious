import Foundation

// 有些东西不能直接删文件, 要用它自己的命令清理:
// Time Machine 本地快照 (tmutil)、Xcode 模拟器 (simctl)、Docker (docker prune)、Ollama 模型 (ollama rm).
// 只会运行下面 allowed() 认得的命令, 确认框里把完整的命令写出来; 这些清理不能撤销.

struct Command: Hashable, Sendable, Codable {
    let args: [String]
    /// 要管理员权限 (会弹出系统的密码框)
    var admin = false
    var text: String { (admin ? L("以管理员身份：") : "") + args.map(Commands.quoteIfNeeded).joined(separator: " ") }
}

enum Commands {
    // MARK: 运行

    struct Result: Sendable { let status: Int32; let out: String; let err: String }

    /// 运行一个程序, 超时就结束它 (例如 Docker 没开时 docker 命令会卡住)
    static func run(_ args: [String], timeout: TimeInterval = 20) -> Result? {
        guard let exe = args.first, FileManager.default.isExecutableFile(atPath: exe) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = Array(args.dropFirst())
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        let outData = Locked(Data()), errData = Locked(Data())
        out.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; outData.mutate { $0.append(d) } }
        err.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; errData.mutate { $0.append(d) } }
        guard (try? p.run()) != nil else { return nil }
        let end = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < end { usleep(20_000) }
        if p.isRunning { p.terminate(); usleep(200_000) }
        p.waitUntilExit()
        out.fileHandleForReading.readabilityHandler = nil
        err.fileHandleForReading.readabilityHandler = nil
        outData.mutate { $0.append(out.fileHandleForReading.readDataToEndOfFile()) }
        errData.mutate { $0.append(err.fileHandleForReading.readDataToEndOfFile()) }
        return Result(status: p.terminationStatus, out: String(decoding: outData.value, as: UTF8.self),
                      err: String(decoding: errData.value, as: UTF8.self))
    }

    /// 清理时运行: 先检查是不是认得的命令. 失败时抛出带原因的错误
    static func execute(_ c: Command) throws {
        guard allowed(c) else {
            throw NSError(domain: "ToolulaCleaner", code: 2, userInfo: [NSLocalizedDescriptionKey: L("不认得的命令，没有运行：%@", c.text)])
        }
        let r: Result?
        if c.admin {
            let shell = c.args.map(shellQuote).joined(separator: " ")
            let script = "do shell script \"\(shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
            r = run(["/usr/bin/osascript", "-e", script], timeout: 300)
        } else {
            r = run(c.args, timeout: 600)
        }
        guard let r else {
            throw NSError(domain: "ToolulaCleaner", code: 3, userInfo: [NSLocalizedDescriptionKey: L("没能运行：%@", c.text)])
        }
        guard r.status == 0 else {
            let msg = (r.err.isEmpty ? r.out : r.err).trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = msg.contains("-128") || msg.contains("User canceled") ? L("取消了输入密码") : String(msg.prefix(200))
            throw NSError(domain: "ToolulaCleaner", code: 4, userInfo: [NSLocalizedDescriptionKey: reason])
        }
    }

    static func shellQuote(_ s: String) -> String {
        s.allSatisfy { $0.isLetter || $0.isNumber || "-_./:=@".contains($0) } ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    static func quoteIfNeeded(_ s: String) -> String { shellQuote(s) }

    // MARK: 只运行认得的命令

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: "^" + pattern + "$", options: .regularExpression) != nil
    }

    static func allowed(_ c: Command) -> Bool {
        let a = c.args
        guard let exe = a.first else { return false }
        switch exe {
        case "/usr/bin/tmutil":
            return c.admin && a.count == 3 && a[1] == "deletelocalsnapshots" && matches(a[2], "[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}")
        case "/usr/bin/xcrun":
            if a == ["/usr/bin/xcrun", "simctl", "delete", "unavailable"] { return !c.admin }
            return !c.admin && a.count == 5 && Array(a[1...3]) == ["simctl", "runtime", "delete"]
                && matches(a[4], "[0-9A-Fa-f-]{36}")
        case "/usr/bin/dscacheutil":
            return !c.admin && a == ["/usr/bin/dscacheutil", "-flushcache"]
        case "/usr/bin/killall":
            if c.admin { return a == ["/usr/bin/killall", "-HUP", "mDNSResponder"] }
            return a == ["/usr/bin/killall", "Finder"] || a == ["/usr/bin/killall", "Dock"]
        case "/usr/bin/qlmanage":
            return !c.admin && (a == ["/usr/bin/qlmanage", "-r"] || a == ["/usr/bin/qlmanage", "-r", "cache"])
        case "/usr/bin/atsutil":
            return !c.admin && a == ["/usr/bin/atsutil", "databases", "-removeUser"]
        case "/usr/bin/defaults":
            // 演示模式: 只允许切换访达的「桌面显示图标」
            return !c.admin && (a == ["/usr/bin/defaults", "write", "com.apple.finder", "CreateDesktop", "-bool", "false"]
                || a == ["/usr/bin/defaults", "write", "com.apple.finder", "CreateDesktop", "-bool", "true"])
        case "/usr/bin/pmset":
            return !c.admin && a == ["/usr/bin/pmset", "displaysleepnow"]
        case "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister":
            return !c.admin && (a == [exe, "-gc"] || a == [exe, "-r", "-apps", "local,user"])
        default:
            if let docker = tool("docker"), exe == docker, !c.admin {
                return [["builder", "prune", "-af"], ["image", "prune", "-af"], ["container", "prune", "-f"],
                        ["volume", "prune", "-af"]].contains(Array(a.dropFirst()))
            }
            if let ollama = tool("ollama"), exe == ollama, !c.admin {
                return a.count == 3 && a[1] == "rm" && matches(a[2], "[A-Za-z0-9._:/-]+")
            }
            return false
        }
    }

    /// 命令行工具装在哪 (Homebrew、Docker Desktop、Ollama 自带的位置)
    static func tool(_ name: String) -> String? {
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin", "/Applications/Docker.app/Contents/Resources/bin",
                    "/Applications/Ollama.app/Contents/Resources", Scanner.u(".orbstack/bin").path]
        return dirs.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// 只在真实的个人文件夹里运行外部命令 (测试用假个人文件夹时不碰真实电脑)
    static var enabled: Bool {
        Safety.normalized(Scanner.home.path) == Safety.normalized(FileManager.default.homeDirectoryForCurrentUser.path)
    }

    // MARK: 找出能清理的

    static func scanAll() -> [CleanItem] {
        guard enabled else { return [] }
        var out: [CleanItem] = []
        let parts: [() -> [CleanItem]] = [snapshots, unavailableSimulators, simulatorRuntimes, docker, ollama]
        let results = Locked([[CleanItem]](repeating: [], count: parts.count))
        DispatchQueue.concurrentPerform(iterations: parts.count) { i in
            let r = parts[i]()
            results.mutate { $0[i] = r }
        }
        for r in results.value { out += r }
        return out
    }

    static func item(_ name: String, _ detail: String, size: Int64, command: Command, note: String, icon: String? = nil,
                     url: URL = URL(fileURLWithPath: "/")) -> CleanItem {
        CleanItem(url: url, name: name, detail: detail, size: size, selected: false, note: note, iconPath: icon, command: command)
    }

    /// Time Machine 本地快照 (备份到外接硬盘之前先存在本机的)
    static func snapshots() -> [CleanItem] {
        guard let r = run(["/usr/bin/tmutil", "listlocalsnapshots", "/"], timeout: 10), r.status == 0 else { return [] }
        let tm = "/System/Applications/Time Machine.app"
        return r.out.split(separator: "\n").compactMap { line -> CleanItem? in
            guard let range = line.range(of: "[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}", options: .regularExpression) else { return nil }
            let date = String(line[range])
            return item(L("Time Machine 本地快照 · %@", date), L("快照占的空间要删掉后才知道；空间不够时 macOS 也会自己删"),
                        size: 0, command: Command(args: ["/usr/bin/tmutil", "deletelocalsnapshots", date], admin: true),
                        note: L("需要管理员密码"), icon: tm)
        }
    }

    static var hasSimulators: Bool { FileManager.default.fileExists(atPath: Scanner.u("Library/Developer/CoreSimulator").path) }
    static var xcodePath: String? { Scanner.appFor(bundleID: "com.apple.dt.Xcode")?.path }

    /// 已经不能用的模拟器 (对应的系统版本已经删掉了)
    static func unavailableSimulators() -> [CleanItem] {
        guard hasSimulators, let r = run(["/usr/bin/xcrun", "simctl", "list", "devices", "unavailable", "-j"]), r.status == 0,
              let json = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
              let devices = json["devices"] as? [String: [[String: Any]]] else { return [] }
        let all = devices.values.flatMap { $0 }
        guard !all.isEmpty else { return [] }
        let paths = all.compactMap { $0["dataPath"] as? String }.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }
        let size = FastWalker.sizes(paths).reduce(0, +)
        return [item(L("不能用的模拟器（%@ 台）", "\(all.count)"), L("对应的系统版本已经删掉了，这些模拟器再也打不开"),
                     size: size, command: Command(args: ["/usr/bin/xcrun", "simctl", "delete", "unavailable"]),
                     note: L("可以放心删"), icon: xcodePath)]
    }

    /// 模拟器的系统版本 (每个几 GB, 升级 Xcode 后旧的常常没人用)
    static func simulatorRuntimes() -> [CleanItem] {
        guard hasSimulators, let r = run(["/usr/bin/xcrun", "simctl", "runtime", "list", "-j"]), r.status == 0,
              let json = try? JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: [String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return json.compactMap { id, v -> CleanItem? in
            guard v["deletable"] as? Bool != false else { return nil }
            let platform = (v["platformIdentifier"] as? String ?? "").replacingOccurrences(of: "com.apple.platform.", with: "")
            var version = v["version"] as? String ?? ""
            if let b = v["build"] as? String { version += " (\(b))" }
            let size = (v["sizeBytes"] as? NSNumber)?.int64Value ?? 0
            var detail = L("删掉后用到时，Xcode 会提示重新下载")
            if let s = v["lastUsedAt"] as? String, let d = iso.date(from: s) ?? ISO8601DateFormatter().date(from: s) {
                let days = Int(Date().timeIntervalSince(d) / 86400)
                if days >= 1 { detail = L("%@ 天没用过", "\(days)") + " · " + detail }
            } else {
                detail = L("从来没用过") + " · " + detail
            }
            return item(L("模拟器系统 · %@ %@", platformName(platform), version), detail, size: size,
                        command: Command(args: ["/usr/bin/xcrun", "simctl", "runtime", "delete", id]),
                        note: L("要重新下载"), icon: xcodePath)
        }
    }

    static func platformName(_ p: String) -> String {
        switch p.lowercased() {
        case "iphonesimulator": return "iOS"
        case "watchsimulator": return "watchOS"
        case "appletvsimulator": return "tvOS"
        case "xrsimulator": return "visionOS"
        default: return p
        }
    }

    /// Docker: 构建缓存、没用的镜像、停了的容器、没用的数据卷
    static func docker() -> [CleanItem] {
        guard let d = tool("docker"), let r = run([d, "system", "df", "--format", "{{json .}}"], timeout: 15), r.status == 0 else { return [] }
        let icon = FileManager.default.fileExists(atPath: "/Applications/Docker.app") ? "/Applications/Docker.app" : nil
        var out: [CleanItem] = []
        for line in r.out.split(separator: "\n") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["Type"] as? String else { continue }
            let size = parseSize((obj["Reclaimable"] as? String ?? "").split(separator: " ").first.map(String.init) ?? "")
            guard size > 0 else { continue }
            switch type {
            case "Images":
                out.append(item(L("Docker 没在用的镜像"), L("没有容器在用的镜像，要用时会重新下载或构建"), size: size,
                                command: Command(args: [d, "image", "prune", "-af"]), note: L("要重新下载"), icon: icon))
            case "Containers":
                out.append(item(L("Docker 停了的容器"), L("已经停止的容器和它们里面改过的文件"), size: size,
                                command: Command(args: [d, "container", "prune", "-f"]), note: L("请确认不再需要"), icon: icon))
            case "Local Volumes":
                out.append(item(L("Docker 没在用的数据卷"), L("数据库之类的数据常放在这里，删了就没了"), size: size,
                                command: Command(args: [d, "volume", "prune", "-af"]), note: L("可能有你的数据"), icon: icon))
            case "Build Cache":
                out.append(item(L("Docker 构建缓存"), L("下次构建会重新生成，只是会慢一些"), size: size,
                                command: Command(args: [d, "builder", "prune", "-af"]), note: L("可以放心删"), icon: icon))
            default: break
            }
        }
        return out
    }

    /// Ollama: 每个模型一项 (用 ollama rm 删, 不直接删它的文件)
    static func ollama() -> [CleanItem] {
        guard let o = tool("ollama"), let r = run([o, "list"], timeout: 10), r.status == 0 else { return [] }
        return r.out.split(separator: "\n").dropFirst().compactMap { line -> CleanItem? in
            let cols = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard cols.count >= 4 else { return nil }
            let name = cols[0]
            let size = parseSize(cols[2] + cols[3])
            return item("Ollama · " + name, L("删掉后要用时需要重新 ollama pull"), size: size,
                        command: Command(args: [o, "rm", name]), note: L("要重新下载"))
        }
    }

    /// "1.23GB"、"512 MB"、"4.7 GB" → 字节
    static func parseSize(_ s: String) -> Int64 {
        let t = s.replacingOccurrences(of: " ", with: "").uppercased()
        guard let m = t.range(of: "^[0-9.]+", options: .regularExpression), let v = Double(t[m]) else { return 0 }
        let unit = t[m.upperBound...]
        let mult: Double = unit.hasPrefix("T") ? 1e12 : unit.hasPrefix("G") ? 1e9 : unit.hasPrefix("M") ? 1e6 : unit.hasPrefix("K") ? 1e3 : 1
        return Int64(v * mult)
    }
}
