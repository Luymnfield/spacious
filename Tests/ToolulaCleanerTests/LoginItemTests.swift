import XCTest
@testable import ToolulaCleaner

final class LoginItemTests: XCTestCase {
    /// App 里打包的 LaunchAgent: 文件名和代码一致, 启动的是只有菜单栏的轻量进程
    func testLaunchAgentPlist() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/LaunchAgents/\(LoginItem.plistName)")
        let plist = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any])
        XCTAssertEqual(plist["Label"] as? String, (LoginItem.plistName as NSString).deletingPathExtension)
        XCTAssertEqual(plist["BundleProgram"] as? String, "Contents/MacOS/ToolulaCleaner")
        XCTAssertEqual(plist["ProgramArguments"] as? [String], ["Contents/MacOS/ToolulaCleaner", "--background"])
        XCTAssertEqual(plist["AssociatedBundleIdentifiers"] as? [String], ["com.toolula.cleaner"])
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertNil(plist["KeepAlive"], "退出后不能被系统拉起来")
    }

    /// 没打包成 .app (swift test / swift run) 时不能注册登录项, 也不启动自动更新
    @MainActor func testUnavailableOutsideAppBundle() {
        XCTAssertFalse(LoginItem.available)
        XCTAssertFalse(LoginItem.enabled)
        XCTAssertFalse(Updates.available)
    }

    /// 更新公钥是 32 字节的 Ed25519 公钥
    func testUpdatePublicKey() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/update-public-key.txt")
        let s = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(Data(base64Encoded: s)?.count, 32)
    }
}
