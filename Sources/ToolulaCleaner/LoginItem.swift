import ServiceManagement

/// 登录时启动: 用 App 里自带的 LaunchAgent (Contents/Library/LaunchAgents) 启动 `ToolulaCleaner --background`,
/// 一开机就是只有菜单栏的轻量进程, 不弹窗口、不扫描.
/// 开关的真实状态以系统为准 (用户也可能在「系统设置 › 通用 › 登录项」里关掉).
enum LoginItem {
    static let plistName = "com.toolula.cleaner.login.plist"
    static var service: SMAppService { .agent(plistName: plistName) }

    /// 演示模式和 `swift run` 出来的可执行文件 (没有 .app) 都不能用
    static var available: Bool { !Demo.on && Bundle.main.bundleURL.pathExtension == "app" }

    static var enabled: Bool {
        guard available else { return false }
        return service.status == .enabled
    }

    /// 要在「系统设置 › 登录项」里允许一下
    static var needsApproval: Bool { available && service.status == .requiresApproval }

    /// 打开 / 关闭. 失败时返回原因
    @discardableResult
    static func set(_ on: Bool) -> String? {
        guard available else { return nil }
        do {
            if on {
                // App 换了位置 (比如从下载文件夹拖进了「应用程序」), 先注销旧的再注册
                if service.status == .enabled { try? service.unregister() }
                try service.register()
            } else {
                try service.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
