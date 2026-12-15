import AppKit
import UserNotifications

/// 每周: 自动清理 (可选, 默认关) 和总结通知 (可选, 默认关).
/// 自动清理只动「删了会自动重新生成」的: 应用缓存、日志、开发者缓存、浏览器缓存里默认勾选的项,
/// 不动正在运行的应用、不运行任何命令、不碰你自己的文件, 也不在你正看着窗口的时候做.
@MainActor
enum Weekly {
    static let autoKey = "weeklyAutoClean"
    static let summaryKey = "weeklySummary"
    static let autoKinds: [CategoryKind] = [.appCaches, .logs, .developer, .browser]
    static let week: TimeInterval = 7 * 86400

    static var autoClean: Bool {
        get { CleanerStore.defaults.bool(forKey: autoKey) }
        set { CleanerStore.defaults.set(newValue, forKey: autoKey); if newValue { askNotifications() } }
    }
    static var summary: Bool {
        get { CleanerStore.defaults.bool(forKey: summaryKey) }
        set { CleanerStore.defaults.set(newValue, forKey: summaryKey); if newValue { askNotifications() } }
    }

    static func askNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func notify(_ title: String, _ body: String, id: String) {
        guard !Demo.on else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    private static var timer: Timer?

    /// 打开 App 后调用: 现在看一次, 之后每 6 小时看一次
    static func start(_ store: CleanerStore) {
        guard timer == nil, !Demo.on else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            Task { @MainActor in tick(store) }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(90))
            tick(store)
        }
    }

    static func due(_ last: Date?, now: Date = Date()) -> Bool { last.map { now.timeIntervalSince($0) >= week } ?? true }

    static func tick(_ store: CleanerStore) {
        let h = ScanHistory.shared
        if summary, due(h.file.lastSummary), let g = h.weeklyGrowth(), h.baseline() != nil {
            h.setLastSummary(Date())
            if g >= 2_000_000_000 {
                let top = h.topGrowth(store.states, limit: 1).first
                var body = L("和上周比多占了 %@。", Scanner.bytes(g))
                if let top { body += L("涨得最多的是「%@」（+%@）。", top.name, Scanner.bytes(top.delta)) }
                notify(L("这周的变化"), body, id: "weeklySummary")
            }
        }
        // 自动清理: 你正在用窗口时不做, 下次再看
        guard autoClean, due(h.file.lastAutoClean), !NSApp.isActive, !store.cleaning, !store.isScanning else { return }
        store.scan(autoKinds)
        Task { @MainActor in
            for _ in 0..<600 where store.isScanning { try? await Task.sleep(for: .milliseconds(200)) }
            guard !store.isScanning, !store.cleaning, !NSApp.isActive else { return }
            let n = store.selectForAutoClean(autoKinds)
            h.setLastAutoClean(Date())
            guard n > 0 else { return }
            let size = store.selectedTotal
            store.clean(autoKinds)
            notify(L("每周自动清理"), L("清理了 %@ 项会自动重新生成的缓存，腾出 %@。", "\(n)", Scanner.bytes(size)), id: "weeklyClean")
        }
    }
}

extension CleanerStore {
    /// 自动清理只选「删了会自动重新生成」且不在运行的项, 返回选了几项
    func selectForAutoClean(_ kinds: [CategoryKind]) -> Int {
        var n = 0
        for k in CategoryKind.allCases {
            guard let items = states[k]?.items else { continue }
            states[k]?.items = items.map { x in
                var x = x
                x.selected = kinds.contains(k) && x.safe && x.command == nil && x.note == nil
                if x.selected { n += 1 }
                return x
            }
        }
        return n
    }
}
