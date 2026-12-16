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
