import Foundation
import XCTest
@testable import ToolulaCleaner

final class MoleFeaturesTests: FakeHomeTestCase {
    private nonisolated(unsafe) var savedSearchDirs: [URL]!
    private nonisolated(unsafe) var savedDefaults: UserDefaults!
    private nonisolated(unsafe) var suiteName: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedSearchDirs = AppSlimmer.searchDirs
        savedDefaults = CleanerStore.defaults
        suiteName = "mole-tests-\(UUID().uuidString)"
        CleanerStore.defaults = UserDefaults(suiteName: suiteName)!
        AppSlimmer.searchDirs = [home.appendingPathComponent("Applications")]
    }

    override func tearDownWithError() throws {
        AppSlimmer.searchDirs = savedSearchDirs
        CleanerStore.defaults = savedDefaults
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        try super.tearDownWithError()
    }

    // MARK: - 1. App Binary Slimming

    func testInspectBinaryRejectsJavaClassAndDetectsFatMachO() throws {
        // Java .class 文件魔数同样是 0xCAFEBABE, 版本号为 0x00000041 (65)
        var javaBytes = Data([0xCA, 0xFE, 0xBA, 0xBE, 0x00, 0x00, 0x00, 0x41])
        javaBytes.append(Data(repeating: 0, count: 64))
        let javaURL = try file("Tmp/Hello.class", bytes: 0)
        try javaBytes.write(to: javaURL)
        XCTAssertNil(AppSlimmer.inspectBinary(at: javaURL), "不能把 Java .class 误判成 Mach-O Fat Binary")

        // 复制系统 /usr/bin/true 到假目录测试真实 Fat Binary 解析
        let fatURL = home.appendingPathComponent("Tmp/true-copy")
        try fm.createDirectory(at: fatURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: fatURL)
        let info = try XCTUnwrap(AppSlimmer.inspectBinary(at: fatURL))
        XCTAssertTrue(info.architectures.count >= 2)
        XCTAssertFalse(info.foreignArchs.isEmpty)
        XCTAssertGreaterThan(info.reclaimableBytes, 0)
    }

    func testParseLipoDetailedInfo() throws {
        let sample = """
        Fat header in: /Applications/Foo.app/Contents/MacOS/Foo
        fat_magic 0xcafebabe
        nfat_arch 2
        architecture x86_64
            cputype CPU_TYPE_X86_64
            offset 16384
            size 10485760
        architecture arm64
            cputype CPU_TYPE_ARM64
            offset 10502144
            size 9437184
        """
        let arm = try XCTUnwrap(AppSlimmer.parseLipoDetailedInfo(sample, host: "arm64"))
        XCTAssertEqual(arm.archs, ["x86_64", "arm64"])
        XCTAssertEqual(arm.foreign, ["x86_64"])
        XCTAssertEqual(arm.reclaimable, 10_485_760)

        let intel = try XCTUnwrap(AppSlimmer.parseLipoDetailedInfo(sample, host: "x86_64"))
        XCTAssertEqual(intel.foreign, ["arm64"])
        XCTAssertEqual(intel.reclaimable, 9_437_184)
    }

    func testScanAndSlimFakeUniversalAppAndExclusions() throws {
        // 1) 正常可瘦身应用
        let appURL = home.appendingPathComponent("Applications/UniversalTool.app")
        try fm.createDirectory(at: appURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let plist: NSDictionary = [
            "CFBundleIdentifier": "com.example.universal",
            "CFBundleExecutable": "UniversalTool",
            "CFBundleShortVersionString": "2.1",
        ]
        plist.write(to: appURL.appendingPathComponent("Contents/Info.plist"), atomically: true)
        let execURL = appURL.appendingPathComponent("Contents/MacOS/UniversalTool")
        try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true")).write(to: execURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

        // 2) App Store 应用应被排除
        let masURL = home.appendingPathComponent("Applications/StoreApp.app")
        try fm.createDirectory(at: masURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: masURL.appendingPathComponent("Contents/_MASReceipt"), withIntermediateDirectories: true)
        NSDictionary(dictionary: ["CFBundleIdentifier": "com.example.store", "CFBundleExecutable": "StoreApp"])
            .write(to: masURL.appendingPathComponent("Contents/Info.plist"), atomically: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: masURL.appendingPathComponent("Contents/MacOS/StoreApp"))

        // 3) Apple bundleID 应被排除
        let appleURL = home.appendingPathComponent("Applications/AppleFake.app")
        try fm.createDirectory(at: appleURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        NSDictionary(dictionary: ["CFBundleIdentifier": "com.apple.FakeApp", "CFBundleExecutable": "AppleFake"])
            .write(to: appleURL.appendingPathComponent("Contents/Info.plist"), atomically: true)
        try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: appleURL.appendingPathComponent("Contents/MacOS/AppleFake"))

        let found = AppSlimmer.scan(runningBundleIDs: [])
        XCTAssertEqual(found.map(\.bundleID), ["com.example.universal"])
        let target = try XCTUnwrap(found.first)
        XCTAssertFalse(target.selected, "瘦身默认不勾选")
        XCTAssertTrue(target.canSlim)

        let outcome = try AppSlimmer.slim(target, backupToTrash: true)
        if let m = outcome.backupMove { trashed.append(URL(fileURLWithPath: m.to)) }
        XCTAssertGreaterThan(outcome.reclaimedBytes, 0)
        XCTAssertLessThan(outcome.afterSize, outcome.beforeSize)
        XCTAssertEqual(outcome.filesSlimmed, 1)
        XCTAssertTrue(outcome.resigned)
        XCTAssertNil(AppSlimmer.inspectBinary(at: execURL), "剥离后不再包含非本机架构")
        XCTAssertTrue(AppSlimmer.scan(runningBundleIDs: []).isEmpty, "瘦身完成后不再重复列出")

        // 系统路径绝不允许瘦身
        XCTAssertFalse(AppSlimmer.allowed(URL(fileURLWithPath: "/System/Applications/Safari.app")))
        XCTAssertFalse(AppSlimmer.allowed(masURL))
    }

    // MARK: - 2. System Maintenance Allowlist

    func testMaintenanceCommandsAreStrictlyAllowlisted() throws {
        XCTAssertGreaterThanOrEqual(Maintenance.tasks.count, 5)
        for task in Maintenance.tasks {
            XCTAssertFalse(task.commands.isEmpty)
            for cmd in task.commands {
                XCTAssertTrue(Commands.allowed(cmd), "内置维护命令必须通过白名单: \(cmd.args)")
            }
        }

        // 拒绝任何篡改参数或权限的命令
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/killall", "-HUP", "mDNSResponder"], admin: false)))
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/killall", "-9", "Finder"], admin: false)))
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/qlmanage", "-p", "/etc/passwd"], admin: false)))
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/atsutil", "databases", "-remove"], admin: false)))
        XCTAssertFalse(Commands.allowed(Command(args: ["/bin/zsh", "-c", "echo pwned"], admin: true)))

        let badTask = MaintenanceTask(
            id: "bad", group: .cachesAndUI, icon: "xmark", title: "Bad", detail: "",
            commands: [Command(args: ["/bin/rm", "-rf", "/"], admin: false)]
        )
        XCTAssertThrowsError(try Maintenance.run(badTask) { _ in XCTFail("不应执行未白名单命令") })

        let goodTask = try XCTUnwrap(Maintenance.task(id: "quicklook"))
        var ran: [[String]] = []
        try Maintenance.run(goodTask) { ran.append($0.args) }
        XCTAssertEqual(ran.count, goodTask.commands.count)
    }

    // MARK: - 3. Installer File Cleanup

    @MainActor
    func testInstallerScannerAndSafetyAndTrashUndo() throws {
        let now = Date()
        let old = now.addingTimeInterval(-45 * 86400)
        let dmg = try file("Downloads/App-1.0.dmg", bytes: 4096, modified: old)
        _ = try file("Desktop/Tool.pkg", bytes: 4096, modified: now.addingTimeInterval(-5 * 86400))
        let iso = try file("Documents/Linux/ubuntu.iso", bytes: 4096, modified: old)
        _ = try file("Public/Xcode.xip", bytes: 4096, modified: now)
        _ = try file("Downloads/Suite.mpkg/Contents/PkgInfo", bytes: 4096, modified: old)
        let doc = try file("Downloads/notes.pdf", bytes: 4096, modified: old)

        let out = Scanner.installers(now: now)
        let names = Set(out.items.map(\.name))
        XCTAssertEqual(names, ["App-1.0.dmg", "Tool.pkg", "ubuntu.iso", "Xcode.xip", "Suite.mpkg"])
        XCTAssertFalse(names.contains("notes.pdf"))
        XCTAssertTrue(out.items.allSatisfy { !$0.selected && !$0.safe }, "安装包默认不勾选")
        XCTAssertEqual(out.items.first { $0.name == "App-1.0.dmg" }?.idleDays, 45)

        // Safety 只允许白名单位置里的安装包后缀
        XCTAssertTrue(Safety.allowed(dmg, kind: .installers))
        XCTAssertTrue(Safety.allowed(iso, kind: .installers))
        XCTAssertFalse(Safety.allowed(doc, kind: .installers), "非安装包文件不能按 installers 删除")
        XCTAssertFalse(Safety.allowed(home.appendingPathComponent("Library/Caches/fake.dmg"), kind: .installers))

        // 安装包属于用户数据, 即使 deleteDirectly 打开也必须只移到废纸篓且可撤销
        let store = CleanerStore()
        store.deleteDirectly = true
        XCTAssertFalse(store.permanent(.installers))
        let trashURL = try XCTUnwrap(Safety.remove(dmg, kind: .installers, permanent: store.permanent(.installers)))
        trashed.append(trashURL)
        XCTAssertFalse(fm.fileExists(atPath: dmg.path))
        let restoreResult = CleanerStore.restore([Move(from: dmg.path, to: trashURL.path)])
        XCTAssertEqual(restoreResult.restored, 1)
        XCTAssertTrue(fm.fileExists(atPath: dmg.path))
    }

    // MARK: - 4. Live System Health Monitoring

    func testHealthMonitorAndDemoMetrics() {
        _ = MemoryMonitor.readHealth()
        usleep(50_000)
        let live = MemoryMonitor.readHealth()
        XCTAssertGreaterThanOrEqual(live.cpuTotal, 0)
        XCTAssertLessThanOrEqual(live.cpuTotal, 1.0)
        XCTAssertGreaterThanOrEqual(live.diskReadPerSec, 0)
        XCTAssertGreaterThanOrEqual(live.netInPerSec, 0)

        let demo = Demo.healthSnapshot(at: 100)
        XCTAssertGreaterThan(demo.cpuTotal, 0)
        XCTAssertGreaterThan(demo.diskTotalPerSec, 0)
        XCTAssertGreaterThan(demo.netTotalPerSec, 0)
        XCTAssertFalse(Demo.slimmableApps().isEmpty)

        XCTAssertEqual(MemoryMonitor.formatRate(512), "512 B/s")
        XCTAssertEqual(MemoryMonitor.formatRate(45_000), "45 KB/s")
        XCTAssertEqual(MemoryMonitor.formatRate(12_500_000), "12.5 MB/s")
        XCTAssertEqual(MemoryMonitor.formatRate(2_500_000_000), "2.50 GB/s")
    }

    // MARK: - 5. CLI Commands & Dry-Run Safety

    func testCLIStatusDryRunCleanInstallerSlimOptimizeHistory() throws {
        // 准备假缓存和假安装包
        let cache = try file("Library/Caches/com.cli.test/data.bin", bytes: 8192)
        let oldDmg = try file("Downloads/OldInstaller.dmg", bytes: 8192, modified: Date().addingTimeInterval(-60 * 86400))
        let newDmg = try file("Downloads/NewInstaller.dmg", bytes: 8192, modified: Date())

        // 1) status --json
        let statusRes = try XCTUnwrap(CLI.run(args: ["Spacious", "status", "--json"]))
        XCTAssertEqual(statusRes.exitCode, 0)
        let statusJSON = try JSONSerialization.jsonObject(with: Data(statusRes.stdout.utf8)) as! [String: Any]
        XCTAssertEqual(statusJSON["command"] as? String, "status")
        XCTAssertNotNil(statusJSON["health"])
        XCTAssertNotNil(statusJSON["memory"])

        // 2) clean 默认 dry-run, 且 --dry-run 优先于 --yes
        let dryClean = try XCTUnwrap(CLI.run(args: ["Spacious", "clean", "--yes", "--dry-run", "--json"]))
        XCTAssertEqual(dryClean.exitCode, 0)
        let dryCleanJSON = try JSONSerialization.jsonObject(with: Data(dryClean.stdout.utf8)) as! [String: Any]
        XCTAssertEqual(dryCleanJSON["dryRun"] as? Bool, true)
        XCTAssertTrue(fm.fileExists(atPath: cache.path), "--dry-run 下绝不能删除缓存")

        // 3) clean --yes 真正移到废纸篓并记入历史
        let realClean = try XCTUnwrap(CLI.run(args: ["Spacious", "clean", "--yes", "--category", "appCaches", "--json"]))
        XCTAssertEqual(realClean.exitCode, 0)
        XCTAssertFalse(fm.fileExists(atPath: cache.path))

        // 4) history --json 可读到刚才的清理记录
        let histRes = try XCTUnwrap(CLI.run(args: ["Spacious", "history", "--json"]))
        XCTAssertEqual(histRes.exitCode, 0)
        let histJSON = try JSONSerialization.jsonObject(with: Data(histRes.stdout.utf8)) as! [String: Any]
        let records = histJSON["records"] as? [[String: Any]] ?? []
        XCTAssertFalse(records.isEmpty)

        // 清理测试时移到真实废纸篓的文件夹
        if let d = CleanerStore.defaults.data(forKey: "history"),
           let h = try? JSONDecoder().decode([CleanRecord].self, from: d) {
            for r in h { trashed += r.moves.map { URL(fileURLWithPath: $0.to) } }
        }

        // 5) installer --yes 没有指定 --older-than 或 --all 时拒绝执行
        let unsafeInst = try XCTUnwrap(CLI.run(args: ["Spacious", "installer", "--yes", "--json"]))
        XCTAssertEqual(unsafeInst.exitCode, 2)
        XCTAssertTrue(fm.fileExists(atPath: oldDmg.path))

        // 6) installer --yes --older-than 30 只清理旧安装包
        let instRes = try XCTUnwrap(CLI.run(args: ["Spacious", "installer", "--yes", "--older-than", "30", "--json"]))
        XCTAssertEqual(instRes.exitCode, 0)
        XCTAssertFalse(fm.fileExists(atPath: oldDmg.path))
        XCTAssertTrue(fm.fileExists(atPath: newDmg.path))
        if let d = CleanerStore.defaults.data(forKey: "history"),
           let h = try? JSONDecoder().decode([CleanRecord].self, from: d) {
            for r in h { trashed += r.moves.map { URL(fileURLWithPath: $0.to) } }
        }

        // 7) optimize --dry-run & --yes (跳过 admin)
        let optDry = try XCTUnwrap(CLI.run(args: ["Spacious", "optimize", "--dry-run", "--json"]))
        XCTAssertEqual(optDry.exitCode, 0)
        let optYes = try XCTUnwrap(CLI.run(args: ["Spacious", "optimize", "--yes", "--json"]))
        XCTAssertEqual(optYes.exitCode, 0)
        let optJSON = try JSONSerialization.jsonObject(with: Data(optYes.stdout.utf8)) as! [String: Any]
        XCTAssertEqual(optJSON["skippedAdmin"] as? [String], ["dns"])

        // 8) slim --dry-run
        let slimDry = try XCTUnwrap(CLI.run(args: ["Spacious", "slim", "--dry-run", "--json"]))
        XCTAssertEqual(slimDry.exitCode, 0)

        // 9) 未知命令返回退出码 2
        let badCmd = try XCTUnwrap(CLI.run(args: ["Spacious", "unknowncmd"]))
        XCTAssertEqual(badCmd.exitCode, 2)
    }
}
