import Foundation
import UserNotifications

/// 硬盘快满时提醒 (默认关闭, 在设置里打开). 空间掉到线以下时提醒一次,
/// 回到线以上 5 GB 之后才会再提醒, 不会反复打扰.
@MainActor
enum LowSpace {
    static let key = "lowSpaceAlert"
    static let firedKey = "lowSpaceFired"
    /// 提醒线: 剩下不到 20 GB, 或者不到总量的 5%
    static func threshold(total: Int64) -> Int64 { max(20_000_000_000, total / 20) }

    static var enabled: Bool {
        get { CleanerStore.defaults.bool(forKey: key) }
        set {
            CleanerStore.defaults.set(newValue, forKey: key)
            if newValue {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            }
        }
    }

    /// 返回这次要不要提醒 (纯逻辑, 方便测试)
    static func shouldFire(free: Int64, total: Int64, alreadyFired: Bool) -> (fire: Bool, fired: Bool) {
        let line = threshold(total: total)
        if free < line { return (!alreadyFired, true) }
        if free > line + 5_000_000_000 { return (false, false) }
        return (false, alreadyFired)
    }

    /// 每次刷新磁盘信息后调用
    static func check(_ disk: DiskInfo?) {
        guard enabled, let d = disk, !Demo.on else { return }
        let r = shouldFire(free: d.free, total: d.total, alreadyFired: CleanerStore.defaults.bool(forKey: firedKey))
        CleanerStore.defaults.set(r.fired, forKey: firedKey)
        guard r.fire else { return }
        let c = UNMutableNotificationContent()
        c.title = L("硬盘空间快不够了")
        c.body = L("只剩 %@。打开 Toolula Trim，用「腾出空间」挑一组可以安全删除的东西。", "\(SystemInfo.size(d.free))")
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "lowSpace", content: c, trigger: nil))
    }
}
