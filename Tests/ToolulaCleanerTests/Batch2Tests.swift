import Foundation
import XCTest
@testable import ToolulaCleaner

/// 命令清理、隐藏、按天数选、记住变化、压缩而不删除
@MainActor
final class Batch2Tests: FakeHomeTestCase {

    func testOnlyKnownCommandsAreAllowed() {
        XCTAssertTrue(Commands.allowed(Command(args: ["/usr/bin/tmutil", "deletelocalsnapshots", "2026-12-01-101010"], admin: true)))
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/tmutil", "deletelocalsnapshots", "2026-12-01-101010"])), "快照必须用管理员权限")
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/tmutil", "deletelocalsnapshots", "/"], admin: true)))
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/tmutil", "disable"], admin: true)))
        XCTAssertTrue(Commands.allowed(Command(args: ["/usr/bin/xcrun", "simctl", "delete", "unavailable"])))
        XCTAssertTrue(Commands.allowed(Command(args: ["/usr/bin/xcrun", "simctl", "runtime", "delete", "7728B887-9876-491C-B3C0-344814D33BC3"])))
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/xcrun", "simctl", "erase", "all"])))
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/xcrun", "simctl", "runtime", "delete", "all"])))
        XCTAssertFalse(Commands.allowed(Command(args: ["/bin/rm", "-rf", "/"])))
        XCTAssertFalse(Commands.allowed(Command(args: ["/bin/sh", "-c", "echo hi"], admin: true)))
        XCTAssertThrowsError(try Commands.execute(Command(args: ["/bin/rm", "-rf", "/tmp/x"])))
    }

    func testShellQuoting() {
        XCTAssertEqual(Commands.shellQuote("2026-12-01-101010"), "2026-12-01-101010")
        XCTAssertEqual(Commands.shellQuote("a b"), "'a b'")
        XCTAssertEqual(Commands.shellQuote("it's"), "'it'\\''s'")
    }

    func testParseSize() {
        XCTAssertEqual(Commands.parseSize("1.5GB"), 1_500_000_000)
        XCTAssertEqual(Commands.parseSize("512 MB"), 512_000_000)
        XCTAssertEqual(Commands.parseSize("4.7GB"), 4_700_000_000)
        XCTAssertEqual(Commands.parseSize("0B"), 0)
        XCTAssertEqual(Commands.parseSize(""), 0)
    }

    func testCommandItemsHaveOwnIDs() {
        let a = Commands.item("a", "", size: 1, command: Command(args: ["/usr/bin/xcrun", "simctl", "delete", "unavailable"]), note: "")
        let b = Commands.item("b", "", size: 1, command: Command(args: ["/usr/bin/tmutil", "deletelocalsnapshots", "2026-12-01-101010"], admin: true), note: "")
        XCTAssertNotEqual(a.id, b.id, "命令项不能因为都用 / 当路径而重复")
    }

    func testHideAndUnhide() async throws {
        let defaults = UserDefaults(suiteName: "trim-test-\(UUID().uuidString)")!
        let old = CleanerStore.defaults
        CleanerStore.defaults = defaults
        defer { CleanerStore.defaults = old }
        try file("Library/Caches/com.example.a/x", bytes: 5000)
        try file("Library/Caches/com.example.b/x", bytes: 5000)
        let store = CleanerStore()
        store.scan([.appCaches])
        for _ in 0..<200 where !store.state(.appCaches).scanned { try await Task.sleep(for: .milliseconds(20)) }
        let id = try XCTUnwrap(store.state(.appCaches).items.first { $0.url.lastPathComponent == "com.example.a" }?.id)
        store.hide(.appCaches, id)
        XCTAssertFalse(store.state(.appCaches).items.contains { $0.id == id })
        store.scan([.appCaches])
        try await Task.sleep(for: .milliseconds(100))
        for _ in 0..<200 where store.state(.appCaches).scanning { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(store.state(.appCaches).items.contains { $0.id == id }, "隐藏的项以后扫描也不显示")
        XCTAssertEqual(store.hiddenCounts[.appCaches], 1)
        store.unhideAll(.appCaches)
        try await Task.sleep(for: .milliseconds(100))
        for _ in 0..<200 where store.state(.appCaches).scanning { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(store.state(.appCaches).items.contains { $0.id == id })
    }

    func testSelectIdle() {
        let store = CleanerStore()
        func item(_ n: String, _ days: Int?) -> CleanItem {
            CleanItem(url: home.appendingPathComponent(n), name: n, detail: "", size: 1000, selected: true, idleDays: days)
        }
        store.states[.projects] = CategoryState(items: [item("old", 200), item("mid", 70), item("new", 3), item("none", nil)], scanned: true)
        store.selectIdle(.projects, days: 60)
        XCTAssertEqual(store.state(.projects).selected.map(\.name).sorted(), ["mid", "old"])
    }

    func testHistoryGrowthAndCameBack() {
        let h = ScanHistory.shared
        h.enabled = true
        let now = Date()
        let weekAgo = now.addingTimeInterval(-8 * 86400)
        func item(_ n: String, _ size: Int64) -> CleanItem {
            CleanItem(url: home.appendingPathComponent(n), name: n, detail: "", size: size, selected: true)
        }
        h.record(.developer, items: [item("cache", 1_000_000_000), item("gone", 600_000_000)], now: weekAgo)
        h.markCleaned(.developer, ids: [item("gone", 1).id], now: weekAgo.addingTimeInterval(3600))
        let annotated = h.annotate(.developer, [item("cache", 3_000_000_000), item("gone", 400_000_000), item("fresh", 900_000_000)], now: now)
        XCTAssertEqual(annotated[0].growth, 2_000_000_000)
        XCTAssertTrue(annotated[1].cameBack, "清理过又出现了")
        XCTAssertTrue(annotated[2].isNew)
        h.record(.developer, items: annotated, now: now)
        XCTAssertEqual(h.categoryGrowth(.developer, now: now), 3_000_000_000 + 400_000_000 + 900_000_000 - 1_600_000_000)
        XCTAssertTrue(h.url.path.hasPrefix(home.path), "测试时记录写在假个人文件夹里")
        h.enabled = false
        XCTAssertFalse(FileManager.default.fileExists(atPath: h.url.path), "关掉就删除记录")
        h.enabled = true
    }

    func testShrinkKeepsFilesAndSavesSpace() throws {
        let proj = try dir("code/app")
        try file("code/app/package.json")
        try file("code/app/src/index.js")
        // 能压缩的内容 (重复的文字)
        let text = String(repeating: "export const value = 'hello world';\n", count: 40_000)
        for i in 0..<20 { try file("code/app/node_modules/pkg\(i)/index.js"); try text.write(to: proj.appendingPathComponent("node_modules/pkg\(i)/index.js"), atomically: true, encoding: .utf8) }
        let nm = proj.appendingPathComponent("node_modules")
        let before = FastWalker.size(nm.path)
        let o = try Shrink.run(nm, kind: .projects)
        XCTAssertLessThan(o.after, before)
        XCTAssertLessThan(FastWalker.size(nm.path), before)
        // 文件一个没少, 内容一样
        for i in 0..<20 {
            XCTAssertEqual(try String(contentsOf: nm.appendingPathComponent("pkg\(i)/index.js"), encoding: .utf8), text)
        }
        let leftovers = try fm.contentsOfDirectory(atPath: proj.path).filter { $0.hasPrefix(".trim-") }
        XCTAssertEqual(leftovers, [], "临时文件夹都清掉了")
        // 不在允许位置的不压缩
        let mine = try dir("Documents/mine")
        try file("Documents/mine/a.txt", bytes: 5000)
        XCTAssertThrowsError(try Shrink.run(mine, kind: .projects))
    }

    func testShrinkSkipsHardLinks() throws {
        let proj = try dir("code/web")
        try file("code/web/package.json")
        let a = try file("code/web/node_modules/a/x.js", bytes: 100_000)
        try fm.createDirectory(at: proj.appendingPathComponent("node_modules/b"), withIntermediateDirectories: true)
        try fm.linkItem(at: a, to: proj.appendingPathComponent("node_modules/b/x.js"))
        XCTAssertThrowsError(try Shrink.run(proj.appendingPathComponent("node_modules"), kind: .projects)) { e in
            guard case Shrink.Problem.hardLinks = e else { return XCTFail("应该因为硬链接放弃: \(e)") }
        }
    }

    func testWeeklyDue() {
        let now = Date()
        XCTAssertTrue(Weekly.due(nil, now: now))
        XCTAssertFalse(Weekly.due(now.addingTimeInterval(-3 * 86400), now: now))
        XCTAssertTrue(Weekly.due(now.addingTimeInterval(-8 * 86400), now: now))
    }
}
