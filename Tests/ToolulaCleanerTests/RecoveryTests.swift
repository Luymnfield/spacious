import Foundation
import XCTest
@testable import ToolulaCleaner

/// 找回中心: 找到废纸篓和清理记录里的东西, 放回去时从不覆盖
final class RecoveryTests: FakeHomeTestCase {

    func testFindsTrashAndCleanupHistoryWithoutDuplicates() throws {
        let fromSpacious = try file(".Trash/data.bin", bytes: 4000)
        try file(".Trash/Report.pdf", bytes: 2000)
        try file(".Trash/.DS_Store")
        let history = [CleanRecord(date: Date(), bytes: 4000, count: 1, kinds: ["x"],
                                   moves: [Move(from: home.appendingPathComponent("Library/Caches/data.bin").path, to: fromSpacious.path)])]
        let r = Recovery.scan(history: history)
        XCTAssertFalse(r.needsAccess)
        XCTAssertEqual(r.items.count, 2, "Spacious 清理的那项只出现一次, .DS_Store 不算")
        let mine = try XCTUnwrap(r.items.first { $0.path == fromSpacious.path })
        XCTAssertEqual(mine.original, home.appendingPathComponent("Library/Caches/data.bin").path)
        XCTAssertGreaterThanOrEqual(mine.size, 4000, "按占用的磁盘块算")
        XCTAssertNil(r.items.first { $0.name == "Report.pdf" }?.original)
    }

    func testUndoneHistoryIsSkipped() throws {
        let f = try file(".Trash/a.bin")
        var rec = CleanRecord(date: Date(), bytes: 1, count: 1, kinds: [], moves: [Move(from: "/x/a.bin", to: f.path)])
        rec.undone = true
        XCTAssertTrue(Recovery.fromHistory([rec]).isEmpty)
    }

    func testMissingTrashMeansNeedsAccess() {
        XCTAssertTrue(Recovery.trash(skipping: []).needsAccess)
    }

    func testFilterByName() throws {
        try file(".Trash/Budget 2026.xlsx")
        try file(".Trash/photo.jpg")
        let items = Recovery.scan(history: []).items
        XCTAssertEqual(Recovery.filter(items, "budget").map(\.name), ["Budget 2026.xlsx"])
        XCTAssertEqual(Recovery.filter(items, "  ").count, 2)
    }

    func testMoveNeverOverwrites() throws {
        try file(".Trash/Notes.txt", bytes: 10)
        let desk = try dir("Desktop")
        try file("Desktop/Notes.txt", bytes: 99)
        let item = try XCTUnwrap(Recovery.scan(history: []).items.first)
        let dest = try Recovery.move(item, into: desk)
        XCTAssertEqual(dest.lastPathComponent, "Notes 2.txt")
        XCTAssertEqual(try Data(contentsOf: desk.appendingPathComponent("Notes.txt")).count, 99, "原来的不动")
        XCTAssertEqual(try Data(contentsOf: dest).count, 10)
        XCTAssertFalse(fm.fileExists(atPath: home.appendingPathComponent(".Trash/Notes.txt").path))
    }

    func testSnapshotDate() throws {
        let d = try XCTUnwrap(Recovery.snapshotDate("com.apple.TimeMachine.2026-12-16-081500.local"))
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        XCTAssertEqual([c.year, c.month, c.day, c.hour, c.minute], [2026, 12, 16, 8, 15])
        XCTAssertNil(Recovery.snapshotDate("nothing"))
    }
}

/// 防误删保管区: 清空的废纸篓先留 7 天
final class VaultTests: FakeHomeTestCase {

    func testKeepListsAndPurgesAfterSevenDays() throws {
        let a = try file(".Trash/old.txt")
        let b = try file(".Trash/new.txt")
        let now = Date()
        let oldBatch = Vault.newBatch(now.addingTimeInterval(-8 * 86_400))
        let newBatch = Vault.newBatch(now.addingTimeInterval(-86_400))
        let ka = try Vault.keep(a, batch: oldBatch)
        let kb = try Vault.keep(b, batch: newBatch)
        XCTAssertFalse(fm.fileExists(atPath: a.path))
        XCTAssertTrue(Vault.contains(ka.path))
        XCTAssertEqual(Set(Vault.items().map(\.name)), ["old.txt", "new.txt"])
        XCTAssertEqual(Vault.purgeExpired(now: now), 1)
        XCTAssertFalse(fm.fileExists(atPath: ka.path), "超过 7 天的删掉")
        XCTAssertTrue(fm.fileExists(atPath: kb.path), "没到期的留着")
    }

    func testSameNameInOneBatchIsNotOverwritten() throws {
        let batch = Vault.newBatch()
        let one = try Vault.keep(try file(".Trash/a/x.txt", bytes: 1), batch: batch)
        let two = try Vault.keep(try file(".Trash/b/x.txt", bytes: 2), batch: batch)
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(Vault.items().count, 2)
    }

    func testVaultItemsShowInRecoveryOnceAndUndoGoesBackToTrash() throws {
        let f = try file(".Trash/report.pdf")
        let to = try Vault.keep(f, batch: Vault.newBatch())
        let rec = CleanRecord(date: Date(), bytes: 1, count: 1, kinds: [], moves: [Move(from: f.path, to: to.path)])
        let items = Recovery.scan(history: [rec]).items
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].source, .vault)
        XCTAssertEqual(CleanerStore.restore(rec.moves).restored, 1)
        XCTAssertTrue(fm.fileExists(atPath: f.path), "撤销把它放回废纸篓")
    }

    func testEmptyNow() throws {
        _ = try Vault.keep(try file(".Trash/big.bin", bytes: 50_000), batch: Vault.newBatch())
        XCTAssertGreaterThanOrEqual(Vault.emptyNow(), 50_000)
        XCTAssertTrue(Vault.items().isEmpty)
    }
}
