import Foundation
import XCTest
@testable import ToolulaCleaner

/// 关掉窗口后留在菜单栏
@MainActor
final class BackgroundTests: XCTestCase {

    func testOnByDefaultAndCanBeTurnedOff() {
        let old = CleanerStore.defaults
        CleanerStore.defaults = UserDefaults(suiteName: "bg-test-\(UUID().uuidString)")!
        defer { CleanerStore.defaults = old }
        XCTAssertTrue(Background.enabled, "默认开启")
        Background.enabled = false
        XCTAssertFalse(Background.enabled)
    }

    func testMonitorsStopAndRestart() {
        Background.resumeMonitors()
        Background.pauseMonitors()
        // 停了之后可以再开 (不会因为 timer 还在而开不起来)
        Background.resumeMonitors()
        Background.pauseMonitors()
    }

    func testBackgroundArgumentIsNotCLI() {
        XCTAssertNil(CLI.run(args: ["ToolulaCleaner", "--background"]), "--background 是图形界面模式")
        XCTAssertNil(CLI.run(args: ["ToolulaCleaner", "--background", "--demo"]))
        XCTAssertNil(CLI.run(args: ["ToolulaCleaner", "--demo", "-AppleLocale", "en_US", "-AppleLanguages", "(en)"]),
                     "系统传的设置参数不是命令行模式")
    }
}
