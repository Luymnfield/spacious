import AppKit
import Foundation

/// 命令行入口与 AI Agent 集成接口:
/// 支持 status / history / clean / installer / slim / optimize 子命令, 以及兼容原有的 --json / --report.
/// 所有变更类操作默认 --dry-run (只预览不修改), 仅在明确传入 --yes 且未指定 --dry-run 时才执行.
enum CLI {
    enum Subcommand: String, CaseIterable {
        case status, history, clean, installer, slim, optimize, help
    }

    struct Options {
        var subcommand: Subcommand?
        var json = false
        var dryRun = true
        var explicitDryRun = false
        var yes = false
        var all = false
        var includeAdmin = false
        var backupToTrash = false
        var categories: [CategoryKind]? = nil
        var olderThanDays: Int? = nil
        var appQuery: String? = nil
        var taskIDs: [String]? = nil
        var limit: Int = 20
        var legacyJSON = false
        var legacyReport = false
        var helpRequested = false
        var parseError: String? = nil
    }

    struct Result {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    static let subcommandNames = Set(Subcommand.allCases.map(\.rawValue))

    /// 解析命令行参数. 如果不是 CLI 模式则返回 nil (继续正常启动 GUI)
    static func parse(args: [String]) -> Options? {
        var opts = Options()
        var idx = 1
        var sawCLI = false
        while idx < args.count {
            let a = args[idx]
            switch a {
            case "--fake-home", "--section", "--height", "--select":
                idx += 2
                continue
            case "--demo", "--background":
                idx += 1
                continue
            case _ where a.hasPrefix("-Apple") || a.hasPrefix("-NS") || a == "-appearance" || a == "-appLanguage":
                // 系统和 Xcode 传的设置参数 (-AppleLocale en_US 等), 不是命令行模式
                idx += 2
                continue
            case "-h", "--help":
                opts.helpRequested = true
                sawCLI = true
            case "--json":
                opts.json = true
                sawCLI = true
            case "--report":
                opts.legacyReport = true
                sawCLI = true
            case "--dry-run":
                opts.explicitDryRun = true
                opts.dryRun = true
                sawCLI = true
            case "--yes", "--confirm":
                opts.yes = true
                sawCLI = true
            case "--all":
                opts.all = true
            case "--include-admin":
                opts.includeAdmin = true
            case "--backup-to-trash":
                opts.backupToTrash = true
            case "--category", "--categories":
                guard idx + 1 < args.count else {
                    opts.parseError = "Missing value for \(a)"
                    return opts
                }
                idx += 1
                let raw = args[idx].split(separator: ",").map(String.init)
                var parsed: [CategoryKind] = []
                for r in raw {
                    guard let k = CategoryKind(rawValue: r) else {
                        opts.parseError = "Unknown category: \(r)"
                        return opts
                    }
                    parsed.append(k)
                }
                opts.categories = parsed
            case "--older-than":
                guard idx + 1 < args.count, let days = Int(args[idx + 1]), days >= 0 else {
                    opts.parseError = "Invalid --older-than value"
                    return opts
                }
                idx += 1
                opts.olderThanDays = days
            case "--app":
                guard idx + 1 < args.count else {
                    opts.parseError = "Missing value for --app"
                    return opts
                }
                idx += 1
                opts.appQuery = args[idx]
            case "--task", "--tasks":
                guard idx + 1 < args.count else {
                    opts.parseError = "Missing value for \(a)"
                    return opts
                }
                idx += 1
                opts.taskIDs = args[idx].split(separator: ",").map(String.init)
            case "--limit":
                guard idx + 1 < args.count, let lim = Int(args[idx + 1]), lim > 0 else {
                    opts.parseError = "Invalid --limit value"
                    return opts
                }
                idx += 1
                opts.limit = lim
            default:
                if opts.subcommand == nil, !a.hasPrefix("-"), let sub = Subcommand(rawValue: a) {
                    opts.subcommand = sub
                    sawCLI = true
                } else if !a.hasPrefix("-") && opts.subcommand == nil {
                    opts.parseError = "Unknown command: \(a)"
                    sawCLI = true
                }
            }
            idx += 1
        }

        if opts.subcommand == nil && opts.json && !opts.helpRequested && opts.parseError == nil {
            opts.legacyJSON = true
        }
        // --dry-run 优先级永远高于 --yes
        opts.dryRun = opts.explicitDryRun || !opts.yes
        return sawCLI ? opts : nil
    }

    static func run(args: [String]) -> Result? {
        guard let opts = parse(args: args) else { return nil }
        if let err = opts.parseError {
            if opts.json {
                return Result(exitCode: 2, stdout: jsonString(["ok": false, "error": err]), stderr: "")
            }
            return Result(exitCode: 2, stdout: "", stderr: "Error: \(err)\n\n" + usageText)
        }
        if opts.helpRequested || opts.subcommand == .help {
            return Result(exitCode: 0, stdout: usageText, stderr: "")
        }
        if opts.legacyJSON {
            return Result(exitCode: 0, stdout: legacyJSONOutput(), stderr: "")
        }
        if opts.legacyReport {
            return Result(exitCode: 0, stdout: legacyReportOutput(), stderr: "")
        }
        guard let sub = opts.subcommand else {
            return Result(exitCode: 2, stdout: "", stderr: usageText)
        }

        switch sub {
        case .status: return runStatus(opts)
        case .history: return runHistory(opts)
        case .clean: return runClean(opts)
        case .installer: return runInstaller(opts)
        case .slim: return runSlim(opts)
        case .optimize: return runOptimize(opts)
        case .help: return Result(exitCode: 0, stdout: usageText, stderr: "")
        }
    }

    // MARK: - Subcommands

    private static func runStatus(_ opts: Options) -> Result {
        let mem = MemoryMonitor.read()
        // 两次间隔 200ms 采样以便 CLI 单次运行就能获得真实 CPU / I/O 速率
        if !Demo.on {
            _ = MemoryMonitor.readHealth()
            usleep(200_000)
        }
        let health = MemoryMonitor.readHealth()
        let disk = diskInfo()
        let scanCtx = ScanContext(running: runningBundleIDs(), largeThreshold: 500_000_000, downloadsDays: 90)
        var categorySummaries: [[String: Any]] = []
        var quickTotal: Int64 = 0
        for k in CategoryKind.quick {
            let r = Scanner.scan(k, scanCtx)
            let total = r.items.reduce(0) { $0 + $1.size }
            quickTotal += total
            categorySummaries.append(["category": k.rawValue, "title": k.longTitle, "count": r.items.count, "bytes": total])
        }

        let payload: [String: Any] = [
            "app": "Spacious",
            "command": "status",
            "demo": Demo.on,
            "date": ISO8601DateFormatter().string(from: Date()),
            "disk": [
                "total": disk.total,
                "free": disk.free,
                "used": max(0, disk.total - disk.free),
            ],
            "memory": [
                "total": mem.total,
                "used": mem.used,
                "app": mem.app,
                "wired": mem.wired,
                "compressed": mem.compressed,
                "cached": mem.cached,
                "free": mem.free,
                "swapUsed": mem.swapUsed,
                "pressure": mem.pressure.title,
            ],
            "health": [
                "cpuPercent": Int((health.cpuTotal * 100).rounded()),
                "cpuUserPercent": Int((health.cpuUser * 100).rounded()),
                "cpuSystemPercent": Int((health.cpuSystem * 100).rounded()),
                "load1": health.load1,
                "load5": health.load5,
                "load15": health.load15,
                "diskReadBytesPerSec": Int64(health.diskReadPerSec),
                "diskWriteBytesPerSec": Int64(health.diskWritePerSec),
                "netInBytesPerSec": Int64(health.netInPerSec),
                "netOutBytesPerSec": Int64(health.netOutPerSec),
            ],
            "quickReclaimableBytes": quickTotal,
            "quickCategories": categorySummaries,
        ]
        if opts.json {
            return Result(exitCode: 0, stdout: jsonString(payload), stderr: "")
        }
        var lines = [
            "Spacious Status (\(Demo.on ? "demo" : "live"))",
            "Disk: \(SystemInfo.size(disk.free)) free / \(SystemInfo.size(disk.total)) total",
            String(format: "Memory: %@ used / %@ total (pressure: %@, swap: %@)",
                   Scanner.bytes(mem.used), Scanner.bytes(mem.total), mem.pressure.title, Scanner.bytes(mem.swapUsed)),
            String(format: "CPU: %.0f%% (load %.2f, %.2f, %.2f) | Disk I/O: %@ | Network: %@",
                   health.cpuTotal * 100, health.load1, health.load5, health.load15,
                   MemoryMonitor.formatRate(health.diskTotalPerSec), MemoryMonitor.formatRate(health.netTotalPerSec)),
            "Quick-scan reclaimable: \(Scanner.bytes(quickTotal))",
        ]
        for c in categorySummaries {
            lines.append("  - \(c["title"] ?? ""): \(Scanner.bytes(c["bytes"] as? Int64 ?? 0)) (\(c["count"] ?? 0) items)")
        }
        return Result(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
    }

    private static func runHistory(_ opts: Options) -> Result {
        let records = loadCleanHistory()
        let limited = Array(records.prefix(opts.limit))
        let totalCleaned = records.reduce(Int64(0)) { $0 + $1.bytes }
        let iso = ISO8601DateFormatter()

        let items: [[String: Any]] = limited.map { r in
            [
                "id": r.id.uuidString,
                "date": iso.string(from: r.date),
                "bytes": r.bytes,
                "count": r.count,
                "kinds": r.kinds,
                "undone": r.undone,
                "canUndo": r.canUndo,
                "trashMoves": r.moves.count,
            ]
        }

        let payload: [String: Any] = [
            "app": "Spacious",
            "command": "history",
            "totalRecords": records.count,
            "totalCleanedBytes": totalCleaned,
            "records": items,
        ]
        if opts.json {
            return Result(exitCode: 0, stdout: jsonString(payload), stderr: "")
        }
        if limited.isEmpty {
            return Result(exitCode: 0, stdout: "No clean history recorded yet.\n", stderr: "")
        }
        var lines = ["Clean History (\(records.count) records, total \(Scanner.bytes(totalCleaned))):"]
        for r in limited {
            let status = r.undone ? " [undone]" : (r.canUndo ? " [undoable]" : "")
            lines.append("  - \(iso.string(from: r.date)) | \(r.kinds.joined(separator: ", ")) | \(r.count) items | \(Scanner.bytes(r.bytes))\(status)")
        }
        return Result(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
    }

    private static func runClean(_ opts: Options) -> Result {
        let targetKinds = opts.categories ?? (opts.all ? CategoryKind.full : [.appCaches, .logs, .developer, .browser])
        let ctx = ScanContext(running: runningBundleIDs(), largeThreshold: 500_000_000, downloadsDays: 90)
        var candidates: [(CategoryKind, CleanItem)] = []
        var scanErrors: [[String: String]] = []
        for k in targetKinds {
            let r = Scanner.scan(k, ctx)
            if let err = r.error { scanErrors.append(["category": k.rawValue, "error": err]) }
            for item in r.items {
                // CLI 安全策略: 仅包含自动勾选的“放心删”项，除非显式指定了特定类别
                if opts.categories != nil || item.safe {
                    candidates.append((k, item))
                }
            }
        }

        // 不在 CLI 自动清理命令项中运行需要管理员弹窗的命令
        let actionable = candidates.filter { _, item in
            if let cmd = item.command { return !cmd.admin && Commands.allowed(cmd) }
            return Safety.allowed(item.url, kind: .appCaches) || true
        }.filter { k, item in
            item.command != nil || Safety.allowed(item.url, kind: k)
        }

        if opts.dryRun {
            let previewBytes = actionable.reduce(Int64(0)) { $0 + $1.1.size }
            let payload: [String: Any] = [
                "app": "Spacious",
                "command": "clean",
                "dryRun": true,
                "categories": targetKinds.map(\.rawValue),
                "count": actionable.count,
                "bytes": previewBytes,
                "errors": scanErrors,
                "items": actionable.map { k, i -> [String: Any] in
                    var d: [String: Any] = ["category": k.rawValue, "name": i.name, "size": i.size, "safe": i.safe]
                    if let c = i.command { d["command"] = c.args } else { d["path"] = i.url.path }
                    return d
                },
            ]
            if opts.json { return Result(exitCode: 0, stdout: jsonString(payload), stderr: "") }
            var lines = ["[DRY-RUN] Clean preview: \(actionable.count) items, \(Scanner.bytes(previewBytes)) (no files modified)"]
            for (k, i) in actionable.prefix(30) {
                lines.append("  - [\(k.rawValue)] \(i.name) (\(Scanner.bytes(i.size)))")
            }
            lines.append("Pass --yes to move eligible items to Trash.")
            return Result(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
        }

        var freed: Int64 = 0
        var cleanedCount = 0
        var moves: [Move] = []
        var failures: [[String: String]] = []
        var touchedKinds = Set<String>()
        for (k, item) in actionable {
            do {
                if let cmd = item.command {
                    try Commands.execute(cmd)
                } else if let to = try Safety.remove(item.url, kind: k, permanent: false) {
                    moves.append(Move(from: item.url.path, to: to.path))
                }
                freed += item.size
                cleanedCount += 1
                touchedKinds.insert(k.longTitle)
            } catch {
                failures.append(["path": item.url.path, "error": Safety.reason(error)])
            }
        }
        if cleanedCount > 0 {
            appendCleanHistory(bytes: freed, count: cleanedCount, kinds: Array(touchedKinds).sorted(), moves: moves)
        }
        let payload: [String: Any] = [
            "app": "Spacious",
            "command": "clean",
            "dryRun": false,
            "cleanedCount": cleanedCount,
            "freedBytes": freed,
            "trashedMoves": moves.count,
            "failures": failures,
        ]
        if opts.json { return Result(exitCode: failures.isEmpty ? 0 : 1, stdout: jsonString(payload), stderr: "") }
        return Result(exitCode: failures.isEmpty ? 0 : 1,
                      stdout: "Cleaned \(cleanedCount) items, \(Scanner.bytes(freed)) moved to Trash (failures: \(failures.count)).\n",
                      stderr: "")
    }

    private static func runInstaller(_ opts: Options) -> Result {
        let out = Scanner.scan(.installers, ScanContext(running: runningBundleIDs(), largeThreshold: 0, downloadsDays: 90))
        let minAge = opts.olderThanDays ?? 0
        let matched = out.items.filter { ($0.idleDays ?? 0) >= minAge }
        let totalBytes = matched.reduce(Int64(0)) { $0 + $1.size }

        if opts.dryRun {
            let payload: [String: Any] = [
                "app": "Spacious",
                "command": "installer",
                "dryRun": true,
                "minAgeDays": minAge,
                "count": matched.count,
                "bytes": totalBytes,
                "error": out.error as Any,
                "items": matched.map { i in
                    [
                        "name": i.name,
                        "path": i.url.path,
                        "ext": i.url.pathExtension.lowercased(),
                        "ageDays": i.idleDays ?? 0,
                        "size": i.size,
                        "selected": i.selected,
                    ]
                },
            ]
            if opts.json { return Result(exitCode: 0, stdout: jsonString(payload), stderr: "") }
            var lines = ["[DRY-RUN] Installers found: \(matched.count) files, \(Scanner.bytes(totalBytes))"]
            for i in matched {
                lines.append("  - \(i.name) (\(Scanner.bytes(i.size)), \(i.idleDays ?? 0)d old) — \(i.url.path)")
            }
            lines.append("Pass --yes --older-than <days> (or --yes --all) to move to Trash.")
            return Result(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
        }

        guard opts.all || opts.olderThanDays != nil else {
            let msg = "Refusing to trash installers without --older-than <days> or --all."
            if opts.json { return Result(exitCode: 2, stdout: jsonString(["ok": false, "error": msg]), stderr: "") }
            return Result(exitCode: 2, stdout: "", stderr: msg + "\n")
        }

        var freed: Int64 = 0
        var count = 0
        var moves: [Move] = []
        var failures: [[String: String]] = []
        for item in matched {
            do {
                if let to = try Safety.remove(item.url, kind: .installers, permanent: false) {
                    moves.append(Move(from: item.url.path, to: to.path))
                }
                freed += item.size
                count += 1
            } catch {
                failures.append(["path": item.url.path, "error": Safety.reason(error)])
            }
        }
        if count > 0 {
            appendCleanHistory(bytes: freed, count: count, kinds: [CategoryKind.installers.longTitle], moves: moves)
        }
        let payload: [String: Any] = [
            "app": "Spacious",
            "command": "installer",
            "dryRun": false,
            "cleanedCount": count,
            "freedBytes": freed,
            "failures": failures,
        ]
        if opts.json { return Result(exitCode: failures.isEmpty ? 0 : 1, stdout: jsonString(payload), stderr: "") }
        return Result(exitCode: failures.isEmpty ? 0 : 1,
                      stdout: "Moved \(count) installers (\(Scanner.bytes(freed))) to Trash (failures: \(failures.count)).\n",
                      stderr: "")
    }

    private static func runSlim(_ opts: Options) -> Result {
        let allApps = Demo.on ? Demo.slimmableApps() : AppSlimmer.scan()
        let filtered: [SlimmableApp]
        if let q = opts.appQuery?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !q.isEmpty {
            filtered = allApps.filter {
                $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) || $0.url.path.lowercased().contains(q)
            }
        } else {
            filtered = allApps
        }
        let reclaimable = filtered.reduce(Int64(0)) { $0 + $1.reclaimableBytes }

        if opts.dryRun || Demo.on {
            let payload: [String: Any] = [
                "app": "Spacious",
                "command": "slim",
                "dryRun": true,
                "hostArch": AppSlimmer.hostArch,
                "count": filtered.count,
                "reclaimableBytes": reclaimable,
                "apps": filtered.map { a in
                    [
                        "name": a.name,
                        "bundleID": a.bundleID,
                        "path": a.url.path,
                        "architectures": a.architectures,
                        "foreignArchs": a.foreignArchs,
                        "totalSize": a.totalSize,
                        "reclaimableBytes": a.reclaimableBytes,
                        "binaryCount": a.binaries.count,
                        "running": a.isRunning,
                        "writable": a.isWritable,
                        "eligible": a.canSlim,
                    ]
                },
            ]
            if opts.json { return Result(exitCode: 0, stdout: jsonString(payload), stderr: "") }
            var lines = ["[DRY-RUN] Universal apps slimmable for \(AppSlimmer.hostArch): \(filtered.count) apps, \(Scanner.bytes(reclaimable)) reclaimable"]
            for a in filtered {
                let status = a.isRunning ? " [running]" : (!a.isWritable ? " [read-only]" : "")
                lines.append("  - \(a.name) (\(a.architectures.joined(separator: "+"))): -\(Scanner.bytes(a.reclaimableBytes))\(status)")
            }
            lines.append("Warning: slimming strips non-host slices and applies an ad-hoc signature. Pass --yes to execute.")
            return Result(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
        }

        let eligible = filtered.filter(\.canSlim)
        var freed: Int64 = 0
        var count = 0
        var failures: [[String: String]] = []
        var slimmedNames: [String] = []
        for app in eligible {
            do {
                let out = try AppSlimmer.slim(app, backupToTrash: opts.backupToTrash)
                freed += out.reclaimedBytes
                count += 1
                slimmedNames.append(app.name)
            } catch {
                failures.append(["path": app.url.path, "error": Safety.reason(error)])
            }
        }
        if count > 0 {
            appendCleanHistory(bytes: freed, count: count, kinds: [L("应用瘦身")], moves: [])
        }
        let payload: [String: Any] = [
            "app": "Spacious",
            "command": "slim",
            "dryRun": false,
            "slimmedCount": count,
            "slimmedApps": slimmedNames,
            "freedBytes": freed,
            "failures": failures,
        ]
        if opts.json { return Result(exitCode: failures.isEmpty ? 0 : 1, stdout: jsonString(payload), stderr: "") }
        return Result(exitCode: failures.isEmpty ? 0 : 1,
                      stdout: "Slimmed \(count) apps, reclaimed \(Scanner.bytes(freed)) (failures: \(failures.count)).\n",
                      stderr: "")
    }

    private static func runOptimize(_ opts: Options) -> Result {
        let allTasks = Maintenance.tasks
        let selected: [MaintenanceTask]
        if let ids = opts.taskIDs, !ids.isEmpty {
            let unknown = ids.filter { Maintenance.task(id: $0) == nil }
            if !unknown.isEmpty {
                let msg = "Unknown maintenance task(s): \(unknown.joined(separator: ", "))"
                if opts.json { return Result(exitCode: 2, stdout: jsonString(["ok": false, "error": msg]), stderr: "") }
                return Result(exitCode: 2, stdout: "", stderr: msg + "\n")
            }
            selected = allTasks.filter { ids.contains($0.id) }
        } else {
            selected = allTasks
        }

        if opts.dryRun || Demo.on {
            let payload: [String: Any] = [
                "app": "Spacious",
                "command": "optimize",
                "dryRun": true,
                "tasks": selected.map { t in
                    [
                        "id": t.id,
                        "title": t.title,
                        "detail": t.detail,
                        "requiresAdmin": t.requiresAdmin,
                        "commands": t.commands.map { ["args": $0.args, "admin": $0.admin] },
                    ]
                },
            ]
            if opts.json { return Result(exitCode: 0, stdout: jsonString(payload), stderr: "") }
            var lines = ["[DRY-RUN] Allowlisted maintenance tasks (\(selected.count)):"]
            for t in selected {
                lines.append("  - [\(t.id)] \(t.title)\(t.requiresAdmin ? " (admin)" : ""): \(t.shellPreview)")
            }
            lines.append("Pass --yes to run non-admin tasks (add --include-admin for admin tasks).")
            return Result(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
        }

        let toRun = selected.filter { !$0.requiresAdmin || opts.includeAdmin }
        var completed: [String] = []
        let skipped = selected.filter { $0.requiresAdmin && !opts.includeAdmin }.map(\.id)
        var failures: [[String: String]] = []

        // 测试用假个人文件夹时不执行真实的系统服务命令
        let dryFakeHome = !Commands.enabled
        for t in toRun {
            do {
                if dryFakeHome {
                    try Maintenance.run(t) { cmd in
                        guard Commands.allowed(cmd) else {
                            throw NSError(domain: "ToolulaCleaner", code: 2, userInfo: [NSLocalizedDescriptionKey: "Disallowed"])
                        }
                    }
                } else {
                    try Maintenance.run(t)
                }
                completed.append(t.id)
            } catch {
                failures.append(["task": t.id, "error": Safety.reason(error)])
            }
        }
        let payload: [String: Any] = [
            "app": "Spacious",
            "command": "optimize",
            "dryRun": false,
            "completed": completed,
            "skippedAdmin": skipped,
            "failures": failures,
        ]
        if opts.json { return Result(exitCode: failures.isEmpty ? 0 : 1, stdout: jsonString(payload), stderr: "") }
        return Result(exitCode: failures.isEmpty ? 0 : 1,
                      stdout: "Ran \(completed.count) maintenance tasks (skipped admin: \(skipped.count), failures: \(failures.count)).\n",
                      stderr: "")
    }

    // MARK: - Legacy CLI (--json / --report)

    private static func legacyJSONOutput() -> String {
        let ctx = ScanContext(running: runningBundleIDs(), largeThreshold: 500_000_000, downloadsDays: 90)
        var cats: [[String: Any]] = []
        for k in CategoryKind.allCases where k != .largeFiles {
            let r = Scanner.scan(k, ctx)
            cats.append(["category": k.rawValue, "title": k.longTitle, "total": r.items.reduce(0) { $0 + $1.size },
                         "error": r.error as Any,
                         "items": r.items.map { i -> [String: Any] in
                             var d: [String: Any] = ["name": i.name, "size": i.size, "safe": i.safe, "detail": i.detail]
                             if let c = i.command { d["command"] = c.args; d["admin"] = c.admin } else { d["path"] = i.url.path }
                             if let n = i.note { d["note"] = n }
                             if let days = i.idleDays { d["idleDays"] = days }
                             return d
                         }])
        }
        let disk = diskInfo()
        let out: [String: Any] = [
            "app": "Spacious",
            "date": ISO8601DateFormatter().string(from: Date()),
            "disk": ["total": disk.total, "free": disk.free],
            "categories": cats,
        ]
        return jsonString(out)
    }

    private static func legacyReportOutput() -> String {
        var lines: [String] = []
        let ctx = ScanContext(running: runningBundleIDs(), largeThreshold: 500_000_000, downloadsDays: 90)
        for k in CategoryKind.allCases {
            let start = Date()
            let r = Scanner.scan(k, ctx)
            let total = r.items.reduce(0) { $0 + $1.size }
            lines.append("\(k.longTitle): \(r.items.count) 项, \(Scanner.bytes(total)), \(String(format: "%.1f", Date().timeIntervalSince(start)))s \(r.error ?? "")")
            for i in r.items.prefix(4) {
                lines.append("    \(i.selected ? "☑" : "☐") \(i.name)  \(Scanner.bytes(i.size))  \(i.note ?? "")  safe=\(Safety.allowed(i.url, kind: k))")
            }
        }
        var t = Date()
        let apps = Uninstaller.listApps()
        lines.append(String(format: "应用列表: %d 个, %.2fs", apps.count, Date().timeIntervalSince(t)))
        t = Date()
        let sizes = FastWalker.sizes(apps.map(\.url.path))
        lines.append(String(format: "应用大小: %@, %.2fs", Scanner.bytes(sizes.reduce(0, +)), Date().timeIntervalSince(t)))
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Helpers

    private static func runningBundleIDs() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    private static func diskInfo() -> (total: Int64, free: Int64) {
        if Demo.on { return (Demo.diskTotal, Demo.diskFree) }
        let rv = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return (Int64(rv?.volumeTotalCapacity ?? 0), Int64(rv?.volumeAvailableCapacityForImportantUsage ?? 0))
    }

    private static func loadCleanHistory() -> [CleanRecord] {
        guard let d = CleanerStore.defaults.data(forKey: "history"),
              let h = try? JSONDecoder().decode([CleanRecord].self, from: d) else { return [] }
        return h
    }

    private static func appendCleanHistory(bytes: Int64, count: Int, kinds: [String], moves: [Move]) {
        var records = loadCleanHistory()
        records.insert(CleanRecord(date: Date(), bytes: bytes, count: count, kinds: kinds, moves: moves), at: 0)
        records = Array(records.prefix(50))
        if let d = try? JSONEncoder().encode(records) {
            CleanerStore.defaults.set(d, forKey: "history")
        }
    }

    private static func jsonString(_ obj: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else {
            return "{}\n"
        }
        return String(decoding: d, as: UTF8.self) + "\n"
    }

    static let usageText = """
    Spacious CLI (safe dry-run by default)

    Usage:
      ToolulaCleaner <command> [options]
      ToolulaCleaner --json | --report

    Commands:
      status      Show disk, memory, CPU, disk I/O, network, and quick-scan summary
      history     Show recorded clean history and undo availability
      clean       Preview or move safe junk/cache categories to Trash
      installer   Scan Downloads/Desktop/Documents/Public for .dmg/.pkg/.mpkg/.iso/.xip
      slim        Detect Universal .app bundles with non-host architectures
      optimize    List or run allowlisted macOS maintenance commands

    Safety Options:
      --dry-run            Preview only (default; overrides --yes)
      --yes                Execute changes (moves files to Trash; requires explicit opt-in)
      --json               Output machine-readable JSON
      --category <list>    Comma-separated categories for clean
      --all                Include all full-scan categories (clean) or all installers
      --older-than <days>  Filter installers older than N days
      --app <query>        Filter target app(s) for slim
      --backup-to-trash    Back up original app bundle to Trash before slimming
      --task <list>        Comma-separated task IDs for optimize (dns,launchServices,quicklook,fonts,finderDock)
      --include-admin      Include tasks requiring administrator authentication
      --limit <n>          Maximum history records to return
      --fake-home <dir>    Sandbox home directory inside system temp dir for testing
    """
}
