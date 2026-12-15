import Foundation
import XCTest
@testable import ToolulaCleaner

/// 系统数据 (AI 模型、备份、虚拟机、旧工具链…)、腾出空间、空间不足提醒
@MainActor
final class SystemDataTests: FakeHomeTestCase {

    override func setUpWithError() throws { try super.setUpWithError(); SystemData.minSize = 0 }
    override func tearDownWithError() throws { SystemData.minSize = 1_000_000; try super.tearDownWithError() }

    func testFindsSystemDataAndOnlyThoseAreAllowed() throws {
        try file(".cache/huggingface/hub/models--org--tiny/blobs/x", bytes: 5000)
        try file(".cache/huggingface/hub/version.txt")                       // 不是模型
        try file(".lmstudio/models/pub/Model-A/weights.safetensors", bytes: 5000)
        try file("Library/Application Support/MobileSync/Backup/ABC123/Manifest.db", bytes: 5000)
        NSDictionary(dictionary: ["Device Name": "Test iPhone"])
            .write(to: home.appendingPathComponent("Library/Application Support/MobileSync/Backup/ABC123/Info.plist"), atomically: true)
        try file("Parallels/Win.pvm/disk.hdd", bytes: 5000)
        try file("Parallels/notes.txt")                                         // 不是虚拟机
        try file(".nvm/versions/node/v18.0.0/bin/node", bytes: 5000)
        try file(".cache/uv/wheels/x", bytes: 5000)

        let items = SystemData.scan().items
        let names = Set(items.map(\.name))
        XCTAssertTrue(names.contains("Hugging Face · org/tiny"))
        XCTAssertTrue(names.contains("LM Studio · Model-A"))
        XCTAssertTrue(names.contains(L("设备备份 · %@", "Test iPhone")))
        XCTAssertTrue(names.contains("Parallels · Win"))
        XCTAssertTrue(names.contains("Node.js v18.0.0"))
        XCTAssertTrue(names.contains(L("uv 缓存")))
        XCTAssertEqual(items.count, 6)
        // 只有会自动重新下载的缓存默认勾选
        XCTAssertEqual(items.filter(\.selected).map(\.name), [L("uv 缓存")])
        XCTAssertTrue(items.allSatisfy { Safety.allowed($0.url, kind: .systemData) })

        // 不在表里的位置一律不许删
        for bad in [".cache/huggingface/hub/version.txt", "Parallels/notes.txt", ".cache/huggingface", ".lmstudio/models/pub",
                    "Library/Application Support/MobileSync/Backup", "Documents/x", ".cache/uv/wheels"] {
            XCTAssertFalse(Safety.allowed(home.appendingPathComponent(bad), kind: .systemData), bad)
        }
    }

    func testRemoveGoesThroughSafety() throws {
        let m = try dir(".lmstudio/models/pub/Model-B")
        try file(".lmstudio/models/pub/Model-B/w.bin", bytes: 5000)
        let to = try XCTUnwrap(try Safety.remove(m, kind: .systemData, permanent: false))
        trashed.append(to)
        XCTAssertFalse(fm.fileExists(atPath: m.path))
        XCTAssertThrowsError(try Safety.remove(home.appendingPathComponent(".lmstudio"), kind: .systemData, permanent: false))
    }

    func testSelectToFreePicksSafeFirstThenOthers() {
        let store = CleanerStore()
        func item(_ n: String, _ size: Int64, safe: Bool) -> CleanItem {
            CleanItem(url: home.appendingPathComponent(n), name: n, detail: "", size: size, selected: false, safe: safe)
        }
        for k in CategoryKind.allCases { store.states[k] = CategoryState(items: [], scanned: true) }
        store.states[.appCaches] = CategoryState(items: [item("c1", 3_000_000_000, safe: true), item("c2", 1_000_000_000, safe: true)], scanned: true)
        store.states[.systemData] = CategoryState(items: [item("model", 8_000_000_000, safe: false)], scanned: true)
        store.states[.downloads] = CategoryState(items: [item("mine.zip", 50_000_000_000, safe: false)], scanned: true)

        store.selectToFree(2_000_000_000)
        XCTAssertEqual(store.state(.appCaches).selected.map(\.name), ["c1"], "先选会自动重新生成的, 从大到小, 够了就停")
        XCTAssertEqual(store.state(.systemData).selectedCount, 0)

        store.selectToFree(5_000_000_000)
        XCTAssertEqual(store.state(.appCaches).selectedCount, 2)
        XCTAssertEqual(store.state(.systemData).selectedCount, 1, "不够再加要确认的")
        XCTAssertEqual(store.state(.downloads).selectedCount, 0, "你自己的文件永远不自动选")
    }

    func testLowSpaceFiresOnceUntilRecovered() {
        let total: Int64 = 1_000_000_000_000           // 1 TB → 线是 50 GB
        var fired = false
        var r = LowSpace.shouldFire(free: 100_000_000_000, total: total, alreadyFired: fired); fired = r.fired
        XCTAssertFalse(r.fire)
        r = LowSpace.shouldFire(free: 40_000_000_000, total: total, alreadyFired: fired); fired = r.fired
        XCTAssertTrue(r.fire)
        r = LowSpace.shouldFire(free: 30_000_000_000, total: total, alreadyFired: fired); fired = r.fired
        XCTAssertFalse(r.fire, "还在线下, 不重复提醒")
        r = LowSpace.shouldFire(free: 52_000_000_000, total: total, alreadyFired: fired); fired = r.fired
        XCTAssertTrue(fired, "刚回到线上一点, 还不算恢复")
        r = LowSpace.shouldFire(free: 60_000_000_000, total: total, alreadyFired: fired); fired = r.fired
        XCTAssertFalse(fired)
        r = LowSpace.shouldFire(free: 40_000_000_000, total: total, alreadyFired: fired)
        XCTAssertTrue(r.fire, "恢复后再掉下去, 再提醒")
    }
}
