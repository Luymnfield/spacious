import Foundation
import SwiftUI

// 记住变化: 每天记一次各类别和较大项目的大小, 以及清理过什么.
// 这样就能说出「这周涨了多少」「哪个涨得最多」「清理后又长回来了」.
// 只存在这台电脑上 (~/Library/Application Support/Spacious/history.json), 设置里可以关掉并删除.

struct ScanSnapshot: Codable, Sendable {
    var date: Date
    /// 类别 → 总大小
    var totals: [String: Int64] = [:]
    /// "类别|项目 ID" → 大小 (只记 50 MB 以上的, 文件不会太大)
    var items: [String: Int64] = [:]
}

struct HistoryFile: Codable, Sendable {
    var snapshots: [ScanSnapshot] = []
    /// "类别|项目 ID" → 最近一次清理的时间
    var cleaned: [String: Date] = [:]
    /// 上次发每周总结的时间
    var lastSummary: Date?
    var lastAutoClean: Date?
}

@MainActor
final class ScanHistory {
    static let shared = ScanHistory()
    static let enabledKey = "rememberChanges"
    static let minItem: Int64 = 50_000_000

    var enabled: Bool {
        get { CleanerStore.defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            CleanerStore.defaults.set(newValue, forKey: Self.enabledKey)
            if !newValue { file = HistoryFile(); try? FileManager.default.removeItem(at: url) }
        }
    }

    private var _file = HistoryFile()
    private var loadedFor: String?
    /// 跟着个人文件夹走: 测试和端到端测试用假个人文件夹时, 不会碰到真实的记录
    var url: URL { Scanner.u("Library/Application Support/Spacious/history.json") }

    var file: HistoryFile {
        get { ensure(); return _file }
        set { ensure(); _file = newValue }
    }

    private func ensure() {
        guard loadedFor != Scanner.home.path else { return }
        loadedFor = Scanner.home.path
        _file = HistoryFile()
        if let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(HistoryFile.self, from: d) { _file = f }
    }

    func save() {
        guard enabled else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(file) { try? d.write(to: url, options: .atomic) }
    }

    static func key(_ k: CategoryKind, _ id: String) -> String { k.rawValue + "|" + id }

    /// 扫描完一个类别: 更新今天的记录 (一天只留一条, 最多 90 天)
    func record(_ k: CategoryKind, items: [CleanItem], now: Date = Date()) {
        guard enabled else { return }
        let cal = Calendar.current
        if file.snapshots.last.map({ !cal.isDate($0.date, inSameDayAs: now) }) ?? true {
            file.snapshots.append(ScanSnapshot(date: now))
        }
        var s = file.snapshots[file.snapshots.count - 1]
        s.date = now
        s.totals[k.rawValue] = items.reduce(0) { $0 + $1.size }
        s.items = s.items.filter { !$0.key.hasPrefix(k.rawValue + "|") }
        for i in items where i.size >= Self.minItem { s.items[Self.key(k, i.id)] = i.size }
        file.snapshots[file.snapshots.count - 1] = s
        file.snapshots = Array(file.snapshots.suffix(90))
        save()
    }

    func markCleaned(_ k: CategoryKind, ids: [String], now: Date = Date()) {
        guard enabled else { return }
        for id in ids { file.cleaned[Self.key(k, id)] = now }
        // 太久以前的就不记了
        file.cleaned = file.cleaned.filter { now.timeIntervalSince($0.value) < 180 * 86400 }
        save()
    }

    /// 大约 7 天前的那次记录 (没有那么久的, 用最早一条至少隔了一天的)
    func baseline(now: Date = Date(), days: Int = 7) -> ScanSnapshot? {
        let target = now.addingTimeInterval(-Double(days) * 86400)
        let older = file.snapshots.filter { $0.date <= target }
        if let b = older.last { return b }
        return file.snapshots.first { now.timeIntervalSince($0.date) >= 86400 }
    }

    func categoryGrowth(_ k: CategoryKind, now: Date = Date()) -> Int64? {
        guard let b = baseline(now: now), let old = b.totals[k.rawValue],
              let cur = file.snapshots.last?.totals[k.rawValue] else { return nil }
        return cur - old
    }

    /// 给这次扫描的结果加上「涨了多少」「清理后又长回来了」
    func annotate(_ k: CategoryKind, _ items: [CleanItem], now: Date = Date()) -> [CleanItem] {
        guard enabled else { return items }
        let base = baseline(now: now)
        return items.map { i in
            var i = i
            let key = Self.key(k, i.id)
            if let old = base?.items[key] { i.growth = i.size - old }
            else if base != nil, i.size >= Self.minItem, (base?.totals[k.rawValue] ?? 0) > 0 { i.isNew = true }
            if let c = file.cleaned[key], c < now { i.cameBack = true }
            return i
        }
    }

    // MARK: 「变化」页面用

    struct Change: Identifiable { let id: String; let kind: CategoryKind; let name: String; let delta: Int64; let size: Int64 }

    /// 这周涨得最多的 (和 7 天前比)
    func topGrowth(_ states: [CategoryKind: CategoryState], limit: Int = 8) -> [Change] {
        guard let base = baseline() else { return [] }
        var out: [Change] = []
        for (k, st) in states {
            for i in st.items where i.size >= Self.minItem {
                let old = base.items[Self.key(k, i.id)] ?? 0
                let d = i.size - old
                if d >= 100_000_000 { out.append(Change(id: Self.key(k, i.id), kind: k, name: i.name, delta: d, size: i.size)) }
            }
        }
        return Array(out.sorted { $0.delta > $1.delta }.prefix(limit))
    }

    func cameBack(_ states: [CategoryKind: CategoryState]) -> [Change] {
        var out: [Change] = []
        for (k, st) in states {
            for i in st.items where i.cameBack && i.size >= 10_000_000 {
                out.append(Change(id: Self.key(k, i.id), kind: k, name: i.name, delta: 0, size: i.size))
            }
        }
        return out.sorted { $0.size > $1.size }
    }

    /// 所有类别加起来, 比 7 天前多了多少 (每周总结用)
    func weeklyGrowth(now: Date = Date()) -> Int64? {
        guard let b = baseline(now: now), let cur = file.snapshots.last else { return nil }
        let keys = Set(b.totals.keys).intersection(cur.totals.keys)
        guard !keys.isEmpty else { return nil }
        return keys.reduce(0) { $0 + (cur.totals[$1] ?? 0) - (b.totals[$1] ?? 0) }
    }

    func setLastSummary(_ d: Date) { file.lastSummary = d; save() }
    func setLastAutoClean(_ d: Date) { file.lastAutoClean = d; save() }
}

/// 「变化」: 这周涨得最多的、清理后又长回来的
struct ChangesView: View {
    @EnvironmentObject var store: CleanerStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let h = ScanHistory.shared
        let grew = h.topGrowth(store.states)
        let back = h.cameBack(store.states)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("变化")).font(.system(size: 20, weight: .semibold)).tracking(-0.25)
                Spacer()
                Button(L("完成")) { dismiss() }
                    .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink, compact: true))
                    .keyboardShortcut(.defaultAction)
            }
            if !h.enabled {
                Text(L("「记住变化」已关闭，打开后从下次扫描开始记录。")).font(.system(size: 13)).foregroundStyle(Palette.muted)
            } else if h.baseline() == nil {
                Text(L("还要再多扫描几天，才能看出变化。每天打开 Spacious 扫描一次就会自动记录。")).font(.system(size: 13)).foregroundStyle(Palette.muted)
            } else {
                section(L("这周涨得最多的"), grew, empty: L("这周没有明显变大的东西")) { "+" + Scanner.bytes($0.delta) }
                section(L("清理后又长回来的"), back, empty: L("没有清理后又长回来的东西")) { Scanner.bytes($0.size) }
                if !back.isEmpty {
                    Text(L("经常长回来的缓存，删了也只能空几天。可以考虑在右键菜单里选「以后不再显示这一项」。"))
                        .font(.caption).foregroundStyle(Palette.muted)
                }
            }
            Text(L("这些记录只存在这台电脑上，可以在设置里关掉「记住变化」并删除。")).font(.caption).foregroundStyle(.tertiary)
        }
        .padding(22)
        .frame(width: 520)
        .background(Palette.canvas)
    }

    func section(_ title: String, _ list: [ScanHistory.Change], empty: String, value: @escaping (ScanHistory.Change) -> String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.muted)
            VStack(spacing: 0) {
                if list.isEmpty {
                    Text(empty).foregroundStyle(Palette.muted).font(.callout).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, c in
                        if idx > 0 { InsetDivider(leading: 36, trailing: 12) }
                        HStack {
                            Image(systemName: c.kind.icon).foregroundStyle(Palette.ink).frame(width: 18)
                            Text(c.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 12)
                            Text(value(c)).font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(Palette.muted)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
            }
            .card(radius: 12)
        }
    }
}
