import AppKit
import XCTest
@testable import ToolulaCleaner

final class MenuBarTests: XCTestCase {
    func testMenuBarLogoTemplateImageAndRetinaRepresentations() {
        let img = MenuBarLogo.templateImage
        XCTAssertTrue(img.isTemplate)
        XCTAssertEqual(img.size, NSSize(width: 18, height: 18))

        let bitmaps = img.representations.compactMap { $0 as? NSBitmapImageRep }
        let pixelSizes = Set(bitmaps.map { "\($0.pixelsWide)x\($0.pixelsHigh)" })
        XCTAssertTrue(pixelSizes.contains("18x18"), "应该包含 1x (18px) 位图")
        XCTAssertTrue(pixelSizes.contains("36x36"), "应该包含 2x Retina (36px) 位图")
        XCTAssertTrue(pixelSizes.contains("54x54"), "应该包含 3x Retina (54px) 位图")
        for rep in bitmaps {
            XCTAssertEqual(rep.size, NSSize(width: 18, height: 18))
        }
    }

    func testMenuBarLogoCGImageHasRingGapAndDotSilhouette() throws {
        XCTAssertNil(MenuBarLogo.cgImage(pixelSize: 0))
        let cg = try XCTUnwrap(MenuBarLogo.cgImage(pixelSize: 36))
        XCTAssertEqual(cg.width, 36)
        XCTAssertEqual(cg.height, 36)

        let rep = NSBitmapImageRep(cgImage: cg)
        var opaqueCount = 0
        var transparentCount = 0
        var upperRightOpaque = 0
        for y in 0..<36 {
            for x in 0..<36 {
                let alpha = rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if alpha > 0.5 {
                    opaqueCount += 1
                    // NSBitmapImageRep y=0 是顶部, 所以右上角是 x > 20 && y < 16
                    if x > 20 && y < 16 { upperRightOpaque += 1 }
                } else if alpha < 0.05 {
                    transparentCount += 1
                }
            }
        }
        XCTAssertGreaterThan(opaqueCount, 120, "图标线条与圆点应该有足够的可见像素")
        XCTAssertGreaterThan(transparentCount, 600, "模板图标四周和圆环内部必须保持透明")
        XCTAssertGreaterThan(upperRightOpaque, 8, "右上角缺口处应包含脱离出来的香槟圆点")
        // 最外圈角落像素必须是透明的, 确保有留白不贴边
        XCTAssertLessThan(rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0.05)
        XCTAssertLessThan(rep.colorAt(x: 35, y: 35)?.alphaComponent ?? 1, 0.05)
        // 圆环正中心必须是透明的
        XCTAssertLessThan(rep.colorAt(x: 18, y: 18)?.alphaComponent ?? 1, 0.05)
    }

    func testDiskFractionsClampCleanly() {
        let normal = MenuBarFormatter.diskFractions(used: 600, purgeable: 150, total: 1000)
        XCTAssertEqual(normal.used, 0.6, accuracy: 0.0001)
        XCTAssertEqual(normal.purgeable, 0.15, accuracy: 0.0001)

        // 可清除空间即使异常偏大也不能把比例条撑爆 (> 1.0)
        let overflow = MenuBarFormatter.diskFractions(used: 900, purgeable: 300, total: 1000)
        XCTAssertEqual(overflow.used, 0.9, accuracy: 0.0001)
        XCTAssertEqual(overflow.purgeable, 0.1, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(overflow.used + overflow.purgeable, 1.0 + 0.0001)

        let empty = MenuBarFormatter.diskFractions(used: 100, purgeable: 50, total: 0)
        XCTAssertEqual(empty.used, 0)
        XCTAssertEqual(empty.purgeable, 0)
    }

    func testHealthAndMemoryFormatting() {
        XCTAssertEqual(MenuBarFormatter.cpuPercent(-0.2), "0%")
        XCTAssertEqual(MenuBarFormatter.cpuPercent(0.244), "24%")
        XCTAssertEqual(MenuBarFormatter.cpuPercent(1.4), "100%")

        XCTAssertEqual(MenuBarFormatter.loadAverage(-1), "0.00")
        XCTAssertEqual(MenuBarFormatter.loadAverage(2.143), "2.14")

        var snap = MemorySnapshot()
        let gb: Int64 = 1_073_741_824
        snap.total = 128 * gb
        snap.app = 26 * gb
        snap.wired = 6 * gb
        snap.compressed = 2 * gb // used = 34 GB
        XCTAssertEqual(MenuBarFormatter.memorySummary(snap), "34 / 128 GB")
        XCTAssertEqual(MenuBarFormatter.memoryPercent(snap), 27)
        XCTAssertEqual(MenuBarFormatter.memoryGB(5 * gb), String(format: "%.1f GB", locale: .current, 5.0))
        XCTAssertEqual(MenuBarFormatter.memoryGB(34 * gb), "34 GB")

        var smallSnap = MemorySnapshot()
        smallSnap.total = 16 * gb
        smallSnap.app = Int64(6.4 * Double(gb))
        XCTAssertEqual(MenuBarFormatter.memorySummary(smallSnap), String(format: "%.1f / 16 GB", locale: .current, 6.4))
        XCTAssertEqual(MenuBarFormatter.memoryPercent(smallSnap), 40)

        var zeroSnap = MemorySnapshot()
        zeroSnap.total = 0
        XCTAssertEqual(MenuBarFormatter.memoryPercent(zeroSnap), 0)

        XCTAssertEqual(MenuBarFormatter.purgeableSize(0), "0 GB")
        XCTAssertEqual(MenuBarFormatter.purgeableSize(520_000_000), "520 MB")
        XCTAssertEqual(MenuBarFormatter.purgeableSize(28_400_000_000), String(format: "%.2f GB", locale: .current, 28.4))
    }
}
