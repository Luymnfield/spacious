import AppKit
import Foundation
import SwiftUI

/// 一项系统服务与缓存维护操作 (只包含固定的白名单命令)
struct MaintenanceTask: Identifiable, Hashable, Sendable {
    enum Group: String, CaseIterable, Sendable {
        case networkAndServices
        case cachesAndUI

        var title: String {
            switch self {
            case .networkAndServices: return L("网络与系统服务")
            case .cachesAndUI: return L("界面与缓存刷新")
            }
        }
    }

    let id: String
    let group: Group
    let icon: String
    let title: String
    let detail: String
    let commands: [Command]

    var requiresAdmin: Bool { commands.contains(where: \.admin) }
    var commandPreview: String { commands.map(\.text).joined(separator: "\n") }
    var shellPreview: String {
        commands.map { $0.args.map(Commands.shellQuote).joined(separator: " ") }.joined(separator: " && ")
    }
}

enum Maintenance {
    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    /// 所有允许的系统维护操作 (每次计算以跟随界面语言切换)
    static var tasks: [MaintenanceTask] { [
        MaintenanceTask(
            id: "dns",
            group: .networkAndServices,
            icon: "network",
            title: L("刷新 DNS 缓存"),
            detail: L("清空本机域名解析缓存并重载 mDNSResponder，解决网页解析慢或指向旧地址的问题"),
            commands: [
                Command(args: ["/usr/bin/dscacheutil", "-flushcache"], admin: false),
                Command(args: ["/usr/bin/killall", "-HUP", "mDNSResponder"], admin: true),
            ]
        ),
        MaintenanceTask(
            id: "launchServices",
            group: .networkAndServices,
            icon: "arrow.triangle.2.circlepath",
            title: L("刷新「打开方式」菜单"),
            detail: L("整理并重建应用关联数据库，去掉右键「打开方式」里的重复项和已删除应用"),
            commands: [
                Command(args: [lsregister, "-gc"], admin: false),
                Command(args: [lsregister, "-r", "-apps", "local,user"], admin: false),
            ]
        ),
        MaintenanceTask(
            id: "quicklook",
            group: .cachesAndUI,
            icon: "eye",
            title: L("重置快速查看缩略图缓存"),
            detail: L("重新加载 QuickLook 生成器并清空缩略图缓存，修复访达预览空白或图标错乱"),
            commands: [
                Command(args: ["/usr/bin/qlmanage", "-r"], admin: false),
                Command(args: ["/usr/bin/qlmanage", "-r", "cache"], admin: false),
            ]
        ),
        MaintenanceTask(
            id: "fonts",
            group: .cachesAndUI,
            icon: "character",
            title: L("清理用户字体缓存"),
            detail: L("重建当前用户的字体缓存数据库，解决字体显示异常或设计软件列表卡顿"),
            commands: [
                Command(args: ["/usr/bin/atsutil", "databases", "-removeUser"], admin: false),
            ]
        ),
        MaintenanceTask(
            id: "finderDock",
            group: .cachesAndUI,
            icon: "macwindow",
            title: L("重启访达与程序坞"),
            detail: L("温和重启 Finder 和 Dock 以刷新桌面图标缓存、角标和窗口响应"),
            commands: [
                Command(args: ["/usr/bin/killall", "Finder"], admin: false),
                Command(args: ["/usr/bin/killall", "Dock"], admin: false),
            ]
        ),
    ] }

    static func task(id: String) -> MaintenanceTask? {
        tasks.first { $0.id == id }
    }

    /// 运行前逐条校验白名单, 确保绝不执行任何非白名单命令
    static func run(_ task: MaintenanceTask, executor: (Command) throws -> Void = Commands.execute) throws {
        guard !task.commands.isEmpty, task.commands.allSatisfy(Commands.allowed) else {
            throw NSError(domain: "ToolulaCleaner", code: 20,
                          userInfo: [NSLocalizedDescriptionKey: L("包含未在白名单内的命令，已拒绝执行")])
        }
        for cmd in task.commands {
            try executor(cmd)
        }
    }
}

@MainActor
final class MaintenanceStore: ObservableObject {
    @Published var busyIDs: Set<String> = []
    @Published var completedAt: [String: Date] = [:]
    @Published var lastError: [String: String] = [:]
    @Published var pendingTask: MaintenanceTask?
    weak var cleaner: CleanerStore?

    func execute(_ task: MaintenanceTask) {
        guard !busyIDs.contains(task.id) else { return }
        if Demo.on {
            completedAt[task.id] = Date()
            lastError.removeValue(forKey: task.id)
            cleaner?.show(L("已完成「%@」", task.title))
            return
        }
        busyIDs.insert(task.id)
        lastError.removeValue(forKey: task.id)
        Task.detached(priority: .userInitiated) {
            do {
                try Maintenance.run(task)
                await MainActor.run {
                    self.busyIDs.remove(task.id)
                    self.completedAt[task.id] = Date()
                    self.cleaner?.show(L("已完成「%@」", task.title))
                }
            } catch {
                let reason = Safety.reason(error)
                await MainActor.run {
                    self.busyIDs.remove(task.id)
                    self.lastError[task.id] = reason
                    self.cleaner?.report(L("没能完成「%@」：%@", task.title, reason))
                }
            }
        }
    }
}
