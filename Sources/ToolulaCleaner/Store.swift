import AppKit
import SwiftUI

enum Section: Hashable {
    case home
    case category(CategoryKind)
    case uninstall
    case startup
    case duplicates
    case diskMap
    case maintenance
    case memory
    case utilities
    case recovery
}

struct CategoryState {
    /// 改动 items 时顺手算好合计, 界面每次重绘不用再遍历几百项
    var items: [CleanItem] = [] { didSet { recount() } }
    var scanned = false
    var scanning = false
    var error: String?
    private(set) var total: Int64 = 0
    private(set) var selectedSize: Int64 = 0
    private(set) var selectedCount = 0
    var selected: [CleanItem] { items.filter(\.selected) }

    init(items: [CleanItem] = [], scanned: Bool = false, scanning: Bool = false, error: String? = nil) {
        self.items = items; self.scanned = scanned; self.scanning = scanning; self.error = error
        recount()
    }

    private mutating func recount() {
        var t: Int64 = 0, s: Int64 = 0, n = 0
        for i in items {
            t += i.size
            if i.selected { s += i.size; n += 1 }
        }
        total = t; selectedSize = s; selectedCount = n
    }
}

/// 一次移动: 原来的位置 → 废纸篓里的位置 (撤销时按这个搬回去)
struct Move: Codable, Hashable, Sendable {
    let from: String
    let to: String
}

/// 没能处理的一项, 以及原因
struct Failure: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let reason: String
    /// 是权限问题 (开启「完全磁盘访问权限」可能解决)
    var needsAccess = false
    var name: String { (path as NSString).lastPathComponent }

    init(path: String, reason: String) { self.path = path; self.reason = reason }
    init(path: String, error: Error) {
        self.path = path
        reason = Safety.reason(error)
        needsAccess = Safety.isPermission(error)
    }
}

struct CleanRecord: Codable, Identifiable {
    var id = UUID()
    let date: Date
    let bytes: Int64
    let count: Int
    let kinds: [String]
    /// 移到废纸篓的项目 (永久删除的没有, 也不能撤销)
    var moves: [Move] = []
    var undone = false

    init(date: Date, bytes: Int64, count: Int, kinds: [String], moves: [Move] = []) {
        self.date = date; self.bytes = bytes; self.count = count; self.kinds = kinds; self.moves = moves
    }

    // 兼容旧版本保存的记录 (没有 moves / undone)
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        date = try c.decode(Date.self, forKey: .date)
        bytes = try c.decode(Int64.self, forKey: .bytes)
        count = try c.decode(Int.self, forKey: .count)
        kinds = try c.decode([String].self, forKey: .kinds)
        moves = try c.decodeIfPresent([Move].self, forKey: .moves) ?? []
        undone = try c.decodeIfPresent(Bool.self, forKey: .undone) ?? false
    }

    /// 还能撤销: 没撤销过, 而且至少有一项还在废纸篓里
    var canUndo: Bool { !undone && moves.contains { FileManager.default.fileExists(atPath: $0.to) } }
}

/// 底部弹出的提示, 可以带「撤销」「查看详情」按钮
struct Toast: Equatable {
    let id = UUID()
    let text: String
    var undoID: UUID? = nil
    var hasFailures = false
}

@MainActor
final class CleanerStore: ObservableObject {
    /// 主窗口和菜单栏卡片共用一个
    static let shared = CleanerStore()
    /// 清理记录和清理设置存在这里. 端到端测试 (--fake-home) 时用单独的设置文件, 不混进真实记录
    nonisolated(unsafe) static var defaults = UserDefaults.standard

    @Published var section: Section = .home {
        didSet { if case .category(let k) = section { lastCategory = k } }
    }
    /// 上次看的清理类别 (左侧栏「清理」打开它)
    var lastCategory: CategoryKind = .appCaches
    @Published var states: [CategoryKind: CategoryState] =
        Dictionary(uniqueKeysWithValues: CategoryKind.allCases.map { ($0, CategoryState()) })
    @Published var history: [CleanRecord] = []
    @Published var lastScan: Date?
    @Published var cleaning = false
    @Published var toast: Toast?
    /// 最近一次操作里没能处理的项目 (「查看详情」里列出)
    @Published var failures: [Failure] = []
    @Published var showFailures = false
    /// 等待确认的清理 (弹出确认框)
    @Published var pendingClean: [CategoryKind]?
    @Published var hasFullDiskAccess = true

    @Published var deleteDirectly = CleanerStore.defaults.bool(forKey: "deleteDirectly") {
        didSet { CleanerStore.defaults.set(deleteDirectly, forKey: "deleteDirectly") }
    }
    @Published var largeThresholdMB = CleanerStore.defaults.object(forKey: "largeThresholdMB") as? Int ?? 500 {
        didSet { CleanerStore.defaults.set(largeThresholdMB, forKey: "largeThresholdMB"); scan([.largeFiles]) }
    }
    @Published var downloadsDays = CleanerStore.defaults.object(forKey: "downloadsDays") as? Int ?? 90 {
        didSet { CleanerStore.defaults.set(downloadsDays, forKey: "downloadsDays"); scan([.downloads]) }
    }

    init() {
        if let d = CleanerStore.defaults.data(forKey: "history"), let h = try? JSONDecoder().decode([CleanRecord].self, from: d) {
            history = h
        }
    }

    func state(_ k: CategoryKind) -> CategoryState { states[k] ?? CategoryState() }

    var isScanning: Bool { states.values.contains { $0.scanning } }
    /// 垃圾总量 (不含下载和大文件, 那些是你自己的文件)
    var junkTotal: Int64 { CategoryKind.allCases.filter { !$0.isUserData }.reduce(0) { $0 + state($1).total } }
    var selectedTotal: Int64 { CategoryKind.allCases.reduce(0) { $0 + state($1).selectedSize } }
    var selectedCount: Int { CategoryKind.allCases.reduce(0) { $0 + state($1).selectedCount } }
    var anyScanned: Bool { states.values.contains { $0.scanned } }
    var totalCleaned: Int64 { history.reduce(0) { $0 + $1.bytes } }
    // 主页的三档: 放心删 / 看一眼再删 / 你自己的文件
    static let yourKinds: Set<CategoryKind> = [.downloads, .installers, .largeFiles, .trash]
    func tierTotal(safe: Bool) -> Int64 {
        CategoryKind.allCases.filter { !Self.yourKinds.contains($0) }
            .reduce(0) { $0 + state($1).items.filter { $0.safe == safe }.reduce(0) { $0 + $1.size } }
    }
    var safeTotal: Int64 { tierTotal(safe: true) }
    var reviewTotal: Int64 { tierTotal(safe: false) }
    var yourTotal: Int64 { Self.yourKinds.reduce(0) { $0 + state($1).total } }
    /// 「看一眼再删」最多的类别
    var biggestReviewKind: CategoryKind? {
        CategoryKind.allCases.filter { !Self.yourKinds.contains($0) }
            .max { a, b in state(a).items.filter { !$0.safe }.reduce(0) { $0 + $1.size } < state(b).items.filter { !$0.safe }.reduce(0) { $0 + $1.size } }
    }
    /// 只勾选「放心删」的
    func selectSafeOnly() {
        for k in CategoryKind.allCases {
            guard let items = states[k]?.items else { continue }
            states[k]?.items = items.map { var x = $0; x.selected = x.safe && !Self.yourKinds.contains(k); return x }
        }
    }
    var scanningTitle: String? { CategoryKind.allCases.first { state($0).scanning }?.longTitle }

    // MARK: 扫描

    func checkAccess() {
        hasFullDiskAccess = (try? FileManager.default.contentsOfDirectory(atPath: Scanner.u(".Trash").path)) != nil
    }

    func scan(_ kinds: [CategoryKind]) {
        checkAccess()
        let ctx = ScanContext(running: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)),
                              largeThreshold: Int64(largeThresholdMB) * 1_000_000,
                              downloadsDays: downloadsDays)
        for k in kinds where !state(k).scanning {
            states[k]?.scanning = true
            Task.detached(priority: .userInitiated) {
                let out = Scanner.scan(k, ctx)
                await self.finish(k, out)
            }
        }
    }

    private func finish(_ k: CategoryKind, _ out: ScanOutput) {
        let hidden = hiddenIDs(k)
        let items = ScanHistory.shared.annotate(k, out.items.filter { !hidden.contains($0.id) })
        if out.error == nil { ScanHistory.shared.record(k, items: items) }
        withAnimation(.easeOut(duration: 0.25)) {
            states[k] = CategoryState(items: items, scanned: true, scanning: false, error: out.error)
            hiddenCounts[k] = out.items.count - items.count
        }
        if !isScanning { lastScan = Date() }
    }

    // MARK: 隐藏 (以后扫描不再显示, 例如想留着的模型)

    @Published var hiddenCounts: [CategoryKind: Int] = [:]
    static let hiddenKey = "hiddenItems"

    func hiddenIDs(_ k: CategoryKind) -> Set<String> {
        let all = CleanerStore.defaults.stringArray(forKey: Self.hiddenKey) ?? []
        return Set(all.filter { $0.hasPrefix(k.rawValue + "|") }.map { String($0.dropFirst(k.rawValue.count + 1)) })
    }

    func hide(_ k: CategoryKind, _ id: String) {
        var all = CleanerStore.defaults.stringArray(forKey: Self.hiddenKey) ?? []
        all.append(k.rawValue + "|" + id)
        CleanerStore.defaults.set(Array(Set(all)).sorted(), forKey: Self.hiddenKey)
        withAnimation { states[k]?.items.removeAll { $0.id == id } }
        hiddenCounts[k, default: 0] += 1
    }

    func unhideAll(_ k: CategoryKind) {
        let all = CleanerStore.defaults.stringArray(forKey: Self.hiddenKey) ?? []
        CleanerStore.defaults.set(all.filter { !$0.hasPrefix(k.rawValue + "|") }, forKey: Self.hiddenKey)
        hiddenCounts[k] = 0
        scan([k])
    }

    /// 选中很久没动过的 (项目、系统数据)
    func selectIdle(_ k: CategoryKind, days: Int) {
        guard let items = states[k]?.items else { return }
        states[k]?.items = items.map { var x = $0; x.selected = (x.idleDays ?? -1) >= days; return x }
        let n = state(k).selectedCount
        show(n > 0 ? L("选中了 %@ 项超过 %@ 天没动过的", "\(n)", "\(days)") : L("没有超过 %@ 天没动过的", "\(days)"))
    }

    // MARK: 勾选

    func toggle(_ k: CategoryKind, _ id: String) {
        guard let i = states[k]?.items.firstIndex(where: { $0.id == id }) else { return }
        states[k]?.items[i].selected.toggle()
    }

    func selectAll(_ k: CategoryKind, _ on: Bool) {
        guard let items = states[k]?.items else { return }
        states[k]?.items = items.map { var x = $0; x.selected = on; return x }   // 一次赋值, 只重算一次合计
    }

    // MARK: 腾出空间

    /// 「我要腾出 20 GB」: 自动勾选代价最小的一组, 加起来够这么多. 只勾选, 不删除 (还要点清理、确认).
    /// 先选删了会自动重新生成的 (从大到小), 不够再加项目垃圾和系统数据里要确认的, 最后才是废纸篓.
    /// 下载和大文件是你自己的文件, 永远不自动选.
    func selectToFree(_ target: Int64) {
        let need = CategoryKind.full.filter { !state($0).scanned }
        if !need.isEmpty {
            scan(need)
            show(L("先把所有类别扫描一遍，扫描完再选一次"))
            return
        }
        let auto: [CategoryKind] = CategoryKind.allCases.filter { $0 != .downloads && $0 != .installers && $0 != .largeFiles && $0 != .trash }
        var tiers: [[(CategoryKind, CleanItem)]] = [[], [], []]
        for k in auto {
            for i in state(k).items where i.note != L("正在运行") && !(i.note ?? "").contains(L("正在运行")) {
                tiers[i.safe ? 0 : 1].append((k, i))
            }
        }
        tiers[2] = state(.trash).items.map { (.trash, $0) }
        var picked = Set<String>()
        var sum: Int64 = 0
        outer: for t in tiers {
            for (k, i) in t.sorted(by: { $0.1.size > $1.1.size }) {
                if sum >= target { break outer }
                picked.insert(k.rawValue + "|" + i.id)
                sum += i.size
            }
        }
        for k in CategoryKind.allCases {
            guard let items = states[k]?.items else { continue }
            states[k]?.items = items.map { var x = $0; x.selected = picked.contains(k.rawValue + "|" + x.id); return x }
        }
        if sum >= target {
            show(L("已勾选 %@，够腾出 %@。看一眼再点「清理所选」", "\(Scanner.bytes(sum))", "\(Scanner.bytes(target))"))
        } else {
            show(L("能自动选的加起来只有 %@，还差 %@", "\(Scanner.bytes(sum))", "\(Scanner.bytes(target - sum))"))
        }
    }

    // MARK: 清理

    /// 是否永久删除: 废纸篓清空时永久 (开着保管区时先留 7 天); 你自己的文件永远只移到废纸篓
    func permanent(_ k: CategoryKind) -> Bool { k == .trash ? !keepEmptiedTrash : (deleteDirectly && !k.isUserData) }

    /// 用 Spacious 清空废纸篓时, 东西先在保管区留 7 天
    @Published var keepEmptiedTrash = Vault.enabled {
        didSet { Vault.enabled = keepEmptiedTrash }
    }

    func requestClean(_ kinds: [CategoryKind]) {
        let ks = kinds.filter { state($0).selectedCount > 0 }
        guard !ks.isEmpty, !cleaning else { return }
        pendingClean = ks
    }

    func confirmText(_ kinds: [CategoryKind]) -> String {
        let items = kinds.flatMap { state($0).selected }
        let size = Scanner.bytes(items.reduce(0) { $0 + $1.size })
        let perm = kinds.filter { permanent($0) }
        let soft = kinds.filter { !permanent($0) }
        var parts: [String] = []
        if !soft.isEmpty { parts.append(L("移到废纸篓：%@", soft.map(\.longTitle).joined(separator: L("、")))) }
        if !perm.isEmpty { parts.append(L("永久删除（无法恢复）：%@", perm.map(\.longTitle).joined(separator: L("、")))) }
        if kinds.contains(.trash) && keepEmptiedTrash {
            parts.append(L("清空废纸篓：先在保管区留 %@ 天，可以在「找回」里放回；空间 %@ 天后才腾出", "\(Vault.keepDays)", "\(Vault.keepDays)"))
        }
        // 用命令清理的: 把要运行的命令原样写出来
        let cmds = items.compactMap(\.command)
        if !cmds.isEmpty {
            parts.append(L("会运行这些命令（不能撤销）：") + "\n" + cmds.map { "  " + $0.text }.joined(separator: "\n"))
        }
        return L("共 %@ 项，%@\n", "\(items.count)", "\(size)") + parts.joined(separator: "\n")
    }

    func clean(_ kinds: [CategoryKind]) {
        let jobs = kinds.flatMap { k in state(k).selected.map { (k, $0, permanent(k)) } }
        guard !jobs.isEmpty else { return }
        cleaning = true
        let batch = Vault.newBatch()
        Task.detached(priority: .userInitiated) {
            var freed: Int64 = 0
            var done: [String] = []
            var moves: [Move] = []
            var failures: [Failure] = []
            for (k, item, perm) in jobs {
                do {
                    if let c = item.command {
                        try Commands.execute(c)
                    } else if k == .trash && !perm {
                        // 清空废纸篓, 开着保管区: 搬进保管区, 撤销时搬回废纸篓
                        guard Safety.allowed(item.url, kind: .trash) else {
                            throw NSError(domain: "ToolulaCleaner", code: 1,
                                          userInfo: [NSLocalizedDescriptionKey: L("不在允许清理的位置：%@", item.url.path)])
                        }
                        let to = try Vault.keep(item.url, batch: batch)
                        moves.append(Move(from: item.url.path, to: to.path))
                    } else if let to = try Safety.remove(item.url, kind: k, permanent: perm) {
                        moves.append(Move(from: item.url.path, to: to.path))
                    }
                    freed += item.size
                    done.append(item.id)
                } catch {
                    failures.append(Failure(path: item.url.path, error: error))
                }
            }
            let result = (freed, done, moves, failures)
            await MainActor.run {
                self.cleaned(kinds: kinds, removed: Set(result.1), freed: result.0, moves: result.2, failures: result.3)
            }
        }
    }

    private func cleaned(kinds: [CategoryKind], removed: Set<String>, freed: Int64, moves: [Move], failures: [Failure]) {
        cleaning = false
        for k in kinds {
            ScanHistory.shared.markCleaned(k, ids: state(k).items.map(\.id).filter { removed.contains($0) })
        }
        withAnimation {
            for k in kinds { states[k]?.items.removeAll { removed.contains($0.id) } }
        }
        var undoID: UUID?
        if !removed.isEmpty { undoID = record(bytes: freed, count: removed.count, kinds: kinds.map(\.longTitle), moves: moves) }
        var msg = L("已清理 %@ 项，%@", "\(removed.count)", "\(Scanner.bytes(freed))")
        if !moves.isEmpty { msg += L("（在废纸篓里，清空后才真正腾出空间）") }
        if !failures.isEmpty { msg += L("；%@ 项没能处理", "\(failures.count)") }
        report(msg, undoID: moves.isEmpty ? nil : undoID, failures: failures)
        // 废纸篓的内容变了, 重新看一下
        if !moves.isEmpty || kinds.contains(.trash) { scan([.trash]) }
    }

    /// 记一笔清理记录 (主页「清理记录」里显示), 返回它的 ID (撤销用)
    @discardableResult
    func record(bytes: Int64, count: Int, kinds: [String], moves: [Move] = []) -> UUID {
        let r = CleanRecord(date: Date(), bytes: bytes, count: count, kinds: kinds, moves: moves)
        history.insert(r, at: 0)
        history = Array(history.prefix(50))
        saveHistory()
        return r.id
    }

    private func saveHistory() {
        if let d = try? JSONEncoder().encode(history) { CleanerStore.defaults.set(d, forKey: "history") }
    }

    func show(_ text: String) { report(text) }

    /// 显示结果提示. 有撤销 / 失败时多停留一会儿
    func report(_ text: String, undoID: UUID? = nil, failures: [Failure] = []) {
        self.failures = failures
        let t = Toast(text: text, undoID: undoID, hasFailures: !failures.isEmpty)
        withAnimation { toast = t }
        Task {
            try? await Task.sleep(for: .seconds(undoID != nil || !failures.isEmpty ? 12 : 6))
            if toast == t { withAnimation { toast = nil } }
        }
    }

    // MARK: 撤销

    /// 把一次清理 / 卸载移到废纸篓的东西全部放回原处.
    /// 原来的位置已经有同名的东西 (例如应用已经重新生成了缓存) 时跳过, 并说明原因
    func undo(_ id: UUID, then: (@MainActor () -> Void)? = nil) {
        guard let rec = history.first(where: { $0.id == id }), !rec.undone else { return }
        withAnimation { toast = nil }
        Task.detached(priority: .userInitiated) {
            let r = Self.restore(rec.moves)
            await MainActor.run {
                if let i = self.history.firstIndex(where: { $0.id == id }) {
                    self.history[i].undone = true
                    self.saveHistory()
                }
                var msg = L("已放回 %@ 项", "\(r.restored)")
                if !r.failures.isEmpty { msg += L("；%@ 项没能处理", "\(r.failures.count)") }
                self.report(msg, failures: r.failures)
                self.scan(CategoryKind.allCases.filter { self.state($0).scanned })
                NotificationCenter.default.post(name: .toolulaUndoFinished, object: nil)
                then?()
            }
        }
    }

    /// 真正搬回去 (测试也直接调用这个)
    nonisolated static func restore(_ moves: [Move]) -> (restored: Int, failures: [Failure]) {
        let fm = FileManager.default
        var restored = 0
        var failures: [Failure] = []
        for m in moves {
            guard fm.fileExists(atPath: m.to) else {
                failures.append(Failure(path: m.from, reason: L("已经不在废纸篓里了"))); continue
            }
            guard !fm.fileExists(atPath: m.from) else {
                failures.append(Failure(path: m.from, reason: L("原来的位置已经有同名的东西（可能已经重新生成）"))); continue
            }
            do {
                try fm.createDirectory(at: URL(fileURLWithPath: m.from).deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(atPath: m.to, toPath: m.from)
                restored += 1
            } catch {
                failures.append(Failure(path: m.from, error: error))
            }
        }
        return (restored, failures)
    }

    /// 切换语言后: 已经扫描过的类别重新扫一遍 (名字、提示用新语言)
    func relocalize() {
        scan(CategoryKind.allCases.filter { state($0).scanned })
    }

    func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}

extension Notification.Name {
    /// 撤销完成 (卸载页面收到后刷新应用列表)
    static let toolulaUndoFinished = Notification.Name("ToolulaUndoFinished")
}
