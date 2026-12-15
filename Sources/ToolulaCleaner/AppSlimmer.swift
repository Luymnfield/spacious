import AppKit
import Foundation

/// 单个通用二进制文件 (Mach-O Fat Binary) 的架构切片信息
struct FatBinaryInfo: Hashable, Sendable {
    let url: URL
    let fileSize: Int64
    let architectures: [String]
    let foreignArchs: [String]
    let reclaimableBytes: Int64
}

/// 可进行架构瘦身的应用
struct SlimmableApp: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let totalSize: Int64
    let reclaimableBytes: Int64
    let architectures: [String]
    let foreignArchs: [String]
    let binaries: [FatBinaryInfo]
    let isRunning: Bool
    let isWritable: Bool
    var selected: Bool = false

    var canSlim: Bool { !isRunning && isWritable && reclaimableBytes > 0 && !binaries.isEmpty }
}

struct SlimOutcome: Sendable {
    let app: SlimmableApp
    let beforeSize: Int64
    let afterSize: Int64
    let reclaimedBytes: Int64
    let filesSlimmed: Int
    let resigned: Bool
    let backupMove: Move?
}

enum AppSlimmer {
    /// 允许扫描与瘦身的应用目录 (测试时可指向假个人文件夹里的 Applications)
    nonisolated(unsafe) static var searchDirs: [URL] = [
        URL(fileURLWithPath: "/Applications"),
        Scanner.u("Applications"),
    ]

    static var hostArch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    /// 架构家族匹配: arm64 主机保留 arm64 / arm64e; x86_64 主机保留 x86_64
    static func isHostSlice(_ arch: String, host: String = hostArch) -> Bool {
        if host == "arm64" { return arch == "arm64" || arch == "arm64e" }
        return arch == host
    }

    // MARK: - Mach-O Fat Header 解析

    private static let fatMagic: UInt32 = 0xCAFEBABE
    private static let fatCigam: UInt32 = 0xBEBAFECA
    private static let fatMagic64: UInt32 = 0xCAFEBABF
    private static let fatCigam64: UInt32 = 0xBFBAFECA

    /// 从 Mach-O Fat Header 快速读取所有架构切片及各切片大小
    static func inspectBinary(at url: URL, host: String = hostArch) -> FatBinaryInfo? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        guard fileSize >= 28 else { return nil }
        try? fh.seek(toOffset: 0)
        guard let head = try? fh.read(upToCount: 8), head.count == 8 else { return nil }

        let magic = readUInt32BE(head, at: 0)
        let is64: Bool
        switch magic {
        case fatMagic, fatCigam: is64 = false
        case fatMagic64, fatCigam64: is64 = true
        default: return nil
        }

        // fat_header 始终是大端序 (FAT_MAGIC / FAT_MAGIC_64)
        let count = Int(readUInt32BE(head, at: 4))
        // 排除 Java .class 文件 (魔法数同为 0xCAFEBABE, 但 4..8 字节为版本号通常 >= 45)
        guard count >= 2, count <= 16 else { return nil }

        let entrySize = is64 ? 32 : 20
        guard let table = try? fh.read(upToCount: count * entrySize), table.count == count * entrySize else { return nil }

        var archs: [(name: String, size: Int64)] = []
        for i in 0..<count {
            let base = i * entrySize
            let cpuType = readUInt32BE(table, at: base)
            let cpuSub = readUInt32BE(table, at: base + 4)
            let offset: UInt64
            let size: UInt64
            if is64 {
                offset = readUInt64BE(table, at: base + 8)
                size = readUInt64BE(table, at: base + 16)
            } else {
                offset = UInt64(readUInt32BE(table, at: base + 8))
                size = UInt64(readUInt32BE(table, at: base + 12))
            }
            guard let name = archName(cpuType: cpuType, cpuSubType: cpuSub),
                  offset <= fileSize, size <= fileSize - offset else {
                return nil
            }
            archs.append((name, Int64(size)))
        }

        let archNames = archs.map(\.name)
        let hasHost = archNames.contains { isHostSlice($0, host: host) }
        let foreign = archs.filter { !isHostSlice($0.name, host: host) }
        guard hasHost, !foreign.isEmpty else { return nil }

        let foreignNames = Array(NSOrderedSet(array: foreign.map(\.name))) as? [String] ?? foreign.map(\.name)
        let reclaimable = foreign.reduce(0) { $0 + $1.size }
        return FatBinaryInfo(url: url, fileSize: Int64(fileSize), architectures: archNames,
                             foreignArchs: foreignNames, reclaimableBytes: reclaimable)
    }

    /// 解析 `lipo -detailed_info` 的文本输出 (便于核对和单元测试)
    static func parseLipoDetailedInfo(_ output: String, host: String = hostArch) -> (archs: [String], foreign: [String], reclaimable: Int64)? {
        var slices: [(String, Int64)] = []
        var currentArch: String?
        for raw in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("architecture ") {
                currentArch = String(line.dropFirst("architecture ".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("size "), let arch = currentArch {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                let bytes = parts.last.flatMap { Int64($0) } ?? 0
                slices.append((arch, bytes))
                currentArch = nil
            }
        }
        guard slices.count >= 2 else { return nil }
        let archNames = slices.map(\.0)
        guard archNames.contains(where: { isHostSlice($0, host: host) }) else { return nil }
        let foreign = slices.filter { !isHostSlice($0.0, host: host) }
        guard !foreign.isEmpty else { return nil }
        return (archNames, foreign.map(\.0), foreign.reduce(0) { $0 + $1.1 })
    }

    private static func archName(cpuType: UInt32, cpuSubType: UInt32) -> String? {
        let sub = cpuSubType & 0x00FF_FFFF
        switch cpuType {
        case 0x0100_000C: return sub == 2 ? "arm64e" : "arm64"
        case 0x0200_000C: return "arm64_32"
        case 0x0100_0007: return "x86_64"
        case 0x0000_0007: return "i386"
        case 0x0000_000C: return "arm"
        case 0x0000_0012: return "ppc"
        case 0x0100_0012: return "ppc64"
        default: return nil
        }
    }

    private static func readUInt32BE(_ d: Data, at i: Int) -> UInt32 {
        (UInt32(d[i]) << 24) | (UInt32(d[i + 1]) << 16) | (UInt32(d[i + 2]) << 8) | UInt32(d[i + 3])
    }

    private static func readUInt64BE(_ d: Data, at i: Int) -> UInt64 {
        (UInt64(readUInt32BE(d, at: i)) << 32) | UInt64(readUInt32BE(d, at: i + 4))
    }

    // MARK: - 扫描通用应用

    static func scan(host: String = hostArch, runningBundleIDs: Set<String>? = nil) -> [SlimmableApp] {
        let fm = FileManager.default
        let runningIDs = runningBundleIDs ?? Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let runningURLs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL.map { Safety.normalized($0.path) } })
        let me = Bundle.main.bundleIdentifier ?? "com.toolula.cleaner"

        var appURLs: [URL] = []
        var seen = Set<String>()

        func walkApps(_ dir: URL, depth: Int) {
            guard depth <= 3 else { return }
            for c in Scanner.children(dir) {
                let name = c.lastPathComponent
                if name.hasPrefix(".") || Uninstaller.isLink(c) { continue }
                if c.pathExtension == "app" {
                    let norm = Safety.normalized(c.path)
                    guard !norm.hasPrefix("/System/"), !Uninstaller.isSystemProtected(c),
                          depth == 1 || !Uninstaller.isHelperName(c) else { continue }
                    if seen.insert(norm).inserted { appURLs.append(c) }
                } else if Uninstaller.isDir(c) {
                    walkApps(c, depth: depth + 1)
                }
            }
        }

        for dir in searchDirs where Uninstaller.isDir(dir) {
            walkApps(dir, depth: 1)
        }

        var results = [SlimmableApp?](repeating: nil, count: appURLs.count)
        results.withUnsafeMutableBufferPointer { buf in
            DispatchQueue.concurrentPerform(iterations: appURLs.count) { i in
                let appURL = appURLs[i]
                guard let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")),
                      let bid = info["CFBundleIdentifier"] as? String,
                      !bid.hasPrefix("com.apple."), bid != me else { return }
                // App Store 应用受收据与平台签名保护, 不进行就地瘦身
                if fm.fileExists(atPath: appURL.appendingPathComponent("Contents/_MASReceipt").path) { return }

                let bins = collectFatBinaries(in: appURL, host: host)
                guard !bins.isEmpty else { return }

                // 如果主可执行文件是 Mach-O, 确保它包含本机架构切片 (不把纯跨架构转译应用误删)
                if let execName = info["CFBundleExecutable"] as? String {
                    let mainExec = appURL.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
                    if let mainFat = bins.first(where: { $0.url.path == mainExec.path }) {
                        guard mainFat.architectures.contains(where: { isHostSlice($0, host: host) }) else { return }
                    }
                }

                let reclaimable = bins.reduce(0) { $0 + $1.reclaimableBytes }
                guard reclaimable > 0 else { return }

                let allArchs = Array(NSOrderedSet(array: bins.flatMap(\.architectures))) as? [String] ?? []
                let foreignArchs = Array(NSOrderedSet(array: bins.flatMap(\.foreignArchs))) as? [String] ?? []
                var name = fm.displayName(atPath: appURL.path)
                if name.hasSuffix(".app") { name.removeLast(4) }

                let norm = Safety.normalized(appURL.path)
                let running = runningIDs.contains(bid) || runningURLs.contains(norm)
                let writable = fm.isWritableFile(atPath: appURL.path) && fm.isWritableFile(atPath: appURL.appendingPathComponent("Contents").path)

                buf[i] = SlimmableApp(
                    url: appURL,
                    name: name,
                    bundleID: bid,
                    version: info["CFBundleShortVersionString"] as? String ?? "",
                    totalSize: FastWalker.size(appURL.path),
                    reclaimableBytes: reclaimable,
                    architectures: allArchs,
                    foreignArchs: foreignArchs,
                    binaries: bins,
                    isRunning: running,
                    isWritable: writable,
                    selected: false
                )
            }
        }
        return results.compactMap { $0 }.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
    }

    private static func collectFatBinaries(in appURL: URL, host: String) -> [FatBinaryInfo] {
        let fm = FileManager.default
        let contents = appURL.appendingPathComponent("Contents")
        guard let e = fm.enumerator(at: contents,
                                    includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
                                    options: [.skipsHiddenFiles]) else { return [] }
        var out: [FatBinaryInfo] = []
        while let obj = e.nextObject() as? URL {
            let rv = try? obj.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard rv?.isSymbolicLink != true, rv?.isRegularFile == true, (rv?.fileSize ?? 0) >= 4096 else { continue }
            if let info = inspectBinary(at: obj, host: host) {
                out.append(info)
            }
        }
        return out
    }

    // MARK: - 安全检查与瘦身执行

    static func allowed(_ url: URL) -> Bool {
        let p = Safety.normalized(url.path)
        guard url.pathExtension == "app",
              !p.hasPrefix("/System/"),
              !Uninstaller.isSystemProtected(url),
              !FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/_MASReceipt").path) else { return false }
        if let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
           let bid = info["CFBundleIdentifier"] as? String {
            let me = Bundle.main.bundleIdentifier ?? "com.toolula.cleaner"
            if bid.hasPrefix("com.apple.") || bid == me { return false }
        } else {
            return false
        }
        let inSearchDir = searchDirs.contains { d in
            let dp = Safety.normalized(d.path)
            return p.hasPrefix(dp + "/") && p.split(separator: "/").count <= dp.split(separator: "/").count + 3
        }
        guard inSearchDir else { return false }
        let runningURLs = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL.map { Safety.normalized($0.path) } })
        return !runningURLs.contains(p)
    }

    /// 执行架构瘦身: 校验安全边界 -> (可选)备份到废纸篓 -> 用 lipo 剥离非本机架构 (带事务回滚) -> ad-hoc 重签名
    static func slim(_ app: SlimmableApp, host: String = hostArch, backupToTrash: Bool = false) throws -> SlimOutcome {
        guard allowed(app.url) else {
            throw NSError(domain: "ToolulaCleaner", code: 10, userInfo: [NSLocalizedDescriptionKey: L("该应用当前不允许瘦身（可能是系统应用、App Store 应用或正在运行）：%@", app.name)])
        }
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: app.url.path) else {
            throw NSError(domain: "ToolulaCleaner", code: 11, userInfo: [NSLocalizedDescriptionKey: L("没有权限修改「%@」，可能需要管理员权限或文件被保护", app.name)])
        }

        let beforeSize = FastWalker.size(app.url.path)
        var backupMove: Move? = nil
        if backupToTrash {
            let tmpCopy = fm.temporaryDirectory.appendingPathComponent("Spacious-SlimBackup-\(UUID().uuidString)")
            try fm.createDirectory(at: tmpCopy, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tmpCopy) }
            let staged = tmpCopy.appendingPathComponent(app.url.lastPathComponent)
            try fm.copyItem(at: app.url, to: staged)
            var trashedURL: NSURL?
            try fm.trashItem(at: staged, resultingItemURL: &trashedURL)
            if let t = trashedURL as URL? {
                backupMove = Move(from: app.url.path, to: t.path)
            }
        }

        let stageDir = fm.temporaryDirectory.appendingPathComponent("Spacious-Slim-\(UUID().uuidString)")
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stageDir) }

        var rollbackList: [(original: URL, backup: URL)] = []
        var slimmedCount = 0

        do {
            for (idx, bin) in app.binaries.enumerated() {
                guard fm.fileExists(atPath: bin.url.path) else { continue }
                let foreign = bin.foreignArchs.filter { !isHostSlice($0, host: host) }
                guard !foreign.isEmpty else { continue }

                let outURL = stageDir.appendingPathComponent("thin-\(idx)-\(bin.url.lastPathComponent)")
                let backupURL = stageDir.appendingPathComponent("orig-\(idx)-\(bin.url.lastPathComponent)")
                let args = ["/usr/bin/lipo", bin.url.path] + foreign.flatMap { ["-remove", $0] } + ["-output", outURL.path]
                guard let res = Commands.run(args, timeout: 120), res.status == 0, fm.fileExists(atPath: outURL.path) else {
                    let err = Commands.run(args, timeout: 10)?.err ?? ""
                    throw NSError(domain: "ToolulaCleaner", code: 12,
                                  userInfo: [NSLocalizedDescriptionKey: L("瘦身二进制文件失败：%@", "\(bin.url.lastPathComponent) \(err)")])
                }

                // 保留原有可执行权限
                if let attrs = try? fm.attributesOfItem(atPath: bin.url.path),
                   let perms = attrs[.posixPermissions] {
                    try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: outURL.path)
                }

                try fm.copyItem(at: bin.url, to: backupURL)
                rollbackList.append((bin.url, backupURL))
                _ = try fm.replaceItemAt(bin.url, withItemAt: outURL, backupItemName: nil, options: [])
                slimmedCount += 1
            }
        } catch {
            // 任何文件失败都回滚已替换的二进制, 保证应用完整
            for entry in rollbackList.reversed() {
                try? fm.removeItem(at: entry.original)
                try? fm.copyItem(at: entry.backup, to: entry.original)
            }
            throw error
        }

        // 修改 Mach-O 后原代码签名失效, 进行本地 ad-hoc 重签名以保证 macOS 可正常启动
        var resigned = false
        if slimmedCount > 0 {
            if let signRes = Commands.run(["/usr/bin/codesign", "--force", "--deep", "--sign", "-", app.url.path], timeout: 120),
               signRes.status == 0 {
                resigned = true
            }
        }

        let afterSize = FastWalker.size(app.url.path)
        let saved = max(0, beforeSize - afterSize)
        return SlimOutcome(app: app, beforeSize: beforeSize, afterSize: afterSize,
                           reclaimedBytes: saved, filesSlimmed: slimmedCount,
                           resigned: resigned, backupMove: backupMove)
    }
}
