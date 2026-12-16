import AppKit
import Darwin
import IOKit
import SwiftUI

/// 内存压力: 和「活动监视器」一样分三档
enum MemoryPressure: Int {
    case normal = 1, warning = 2, critical = 4

    var title: String {
        switch self {
        case .normal: return L("正常")
        case .warning: return L("偏高")
        case .critical: return L("紧张")
        }
    }
    var color: Color {
        switch self {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }
    var advice: String {
        switch self {
        case .normal:
            return L("内存够用，什么都不用做。「已使用」看起来高是正常的：macOS 会把空闲的内存拿来缓存文件，应用要用时马上让出来。")
        case .warning:
            return L("系统正在大量压缩内存，可能偶尔会卡一下。可以退出下面暂时不用的应用，或者关掉一些浏览器标签页。")
        case .critical:
            return L("内存不够了，系统在频繁使用硬盘上的交换文件，会明显变慢。请退出下面占内存最多、暂时不用的应用。")
        }
    }
}

/// 一组进程 (同一个应用的所有进程算在一起, 例如 Chrome 和它的几十个 Helper)
struct MemoryGroup: Identifiable, Hashable {
    let id: String          // 应用路径或程序路径
    let name: String
    let iconPath: String?
    let bytes: Int64
    let pids: [pid_t]
    let isApp: Bool
    /// 可以退出 (不是系统进程, 也不是本 App)
    let canQuit: Bool
    /// 后台程序在跑什么 (例如 "vite · my-project")
    var detail: String? = nil
    /// 后台程序是哪个应用启动的 (例如 "Bionic")
    var parentApp: String? = nil
    /// CPU 占用 (1.0 = 一个核心跑满), 只有「高负载进程」列表会填
    var cpu: Double = 0
}

struct MemorySnapshot {
    var total: Int64 = Int64(ProcessInfo.processInfo.physicalMemory)
    var app: Int64 = 0
    var wired: Int64 = 0
    var compressed: Int64 = 0
    var cached: Int64 = 0
    var swapUsed: Int64 = 0
    var swapTotal: Int64 = 0
    var pressure: MemoryPressure = .normal
    var used: Int64 { app + wired + compressed }
    var free: Int64 { max(0, total - used - cached) }
}

struct SystemHealthSnapshot: Sendable {
    var cpuUser: Double = 0
    var cpuSystem: Double = 0
    var cpuTotal: Double { min(1, max(0, cpuUser + cpuSystem)) }
    var load1: Double = 0
    var load5: Double = 0
    var load15: Double = 0
    var diskReadPerSec: Double = 0
    var diskWritePerSec: Double = 0
    var netInPerSec: Double = 0
    var netOutPerSec: Double = 0
    var diskTotalPerSec: Double { diskReadPerSec + diskWritePerSec }
    var netTotalPerSec: Double { netInPerSec + netOutPerSec }
}

private struct RawHealthCounters {
    var timestamp: TimeInterval = 0
    var cpuUser: UInt64 = 0
    var cpuSystem: UInt64 = 0
    var cpuIdle: UInt64 = 0
    var cpuNice: UInt64 = 0
    var diskRead: UInt64 = 0
    var diskWrite: UInt64 = 0
    var netIn: UInt64 = 0
    var netOut: UInt64 = 0
}

@MainActor
final class MemoryMonitor: ObservableObject {
    static let shared = MemoryMonitor()

    @Published var snap = MemorySnapshot()
    @Published var health = SystemHealthSnapshot()
    /// 最近 3 分钟「已使用」的比例 (每 2 秒一个点)
    @Published var history: [Double] = []
    @Published var cpuHistory: [Double] = []
    @Published var diskHistory: [Double] = []
    @Published var netHistory: [Double] = []
    @Published var groups: [MemoryGroup] = []
    /// CPU 占用最高的应用 (按应用汇总)
    @Published var cpuGroups: [MemoryGroup] = []
    @Published var pendingQuit: MemoryGroup?
    /// 电池、温控、GPU
    @Published var hardware = HardwareSnapshot()
    /// 麦克风 / 摄像头是否正被某个程序使用
    @Published var privacy = PrivacyStatus()
    private var hardwareInFlight = false

    private var timer: Timer?
    private nonisolated(unsafe) static var prevCounters: RawHealthCounters?
    /// 内存页面打开时才列进程 (省电)
    var watchingProcesses = false {
        didSet { if watchingProcesses { refreshProcesses() } }
    }
    /// 菜单栏弹窗打开时也列进程
    var menuWatchingProcesses = false {
        didSet { if menuWatchingProcesses { refreshProcesses() } }
    }

    /// 后台时停掉, 不占 CPU
    func stop() {
        timer?.invalidate(); timer = nil
    }

    func start() {
        guard timer == nil else { return }
        if Demo.on {
            // 产品截图: 曲线先填满 3 分钟的数据
            let now = Date().timeIntervalSince1970
            history = (0..<90).map { i in
                let t = now - Double(90 - i) * 2
                let s = Demo.memorySnapshot(at: t)
                return Double(s.used) / Double(s.total)
            }
            let hPoints = (0..<90).map { Demo.healthSnapshot(at: now - Double(90 - $0) * 2) }
            cpuHistory = hPoints.map(\.cpuTotal)
            diskHistory = hPoints.map(\.diskTotalPerSec)
            netHistory = hPoints.map(\.netTotalPerSec)
        }
        refresh()
        refreshHardware()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                let m = MemoryMonitor.shared
                m.refresh()
                m.refreshHardware()
                if m.watchingProcesses || m.menuWatchingProcesses { m.refreshProcesses() }
            }
        }
    }

    func refresh() {
        let s = Self.read()
        let h = Self.readHealth()
        snap = s
        health = h
        history.append(Double(s.used) / Double(max(s.total, 1)))
        cpuHistory.append(h.cpuTotal)
        diskHistory.append(h.diskTotalPerSec)
        netHistory.append(h.netTotalPerSec)
        if history.count > 90 { history.removeFirst(history.count - 90) }
        if cpuHistory.count > 90 { cpuHistory.removeFirst(cpuHistory.count - 90) }
        if diskHistory.count > 90 { diskHistory.removeFirst(diskHistory.count - 90) }
        if netHistory.count > 90 { netHistory.removeFirst(netHistory.count - 90) }
    }

    func refreshProcesses() {
        Task.detached(priority: .utility) {
            let g = Demo.on ? Demo.memoryGroups() : Self.topGroups()
            var c = Demo.on ? Demo.cpuGroups() : CPUSampler.topCPUGroups()
            // 第一次只有基准, 等半秒再采一次, 列表不会一打开全是 0
            if !Demo.on && c.isEmpty {
                try? await Task.sleep(for: .milliseconds(600))
                c = CPUSampler.topCPUGroups()
            }
            let cpu = c
            await MainActor.run { self.groups = g; self.cpuGroups = cpu }
        }
    }

    /// 电池 / 温控 / GPU / 麦克风摄像头: 在后台读 (CoreMediaIO 第一次调用可能要几十毫秒)
    func refreshHardware() {
        guard !hardwareInFlight else { return }
        hardwareInFlight = true
        Task.detached(priority: .utility) {
            let hw = HardwareReader.read()
            let pv = PrivacyMonitor.read()
            await MainActor.run {
                let m = MemoryMonitor.shared
                if m.hardware != hw { m.hardware = hw }
                if m.privacy != pv { m.privacy = pv }
                m.hardwareInFlight = false
            }
        }
    }

    // MARK: 读取系统数据 (和活动监视器同样的算法)

    nonisolated static func read() -> MemorySnapshot {
        if Demo.on { return Demo.memorySnapshot() }
        var s = MemorySnapshot()
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        if r == KERN_SUCCESS {
            let page = Int64(vm_kernel_page_size)
            s.app = (Int64(stats.internal_page_count) - Int64(stats.purgeable_count)) * page
            s.wired = Int64(stats.wire_count) * page
            s.compressed = Int64(stats.compressor_page_count) * page
            s.cached = (Int64(stats.external_page_count) + Int64(stats.purgeable_count)) * page
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            s.swapUsed = Int64(swap.xsu_used)
            s.swapTotal = Int64(swap.xsu_total)
        }
        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            s.pressure = MemoryPressure(rawValue: Int(level)) ?? .normal
        }
        return s
    }

    /// 读取实时 CPU、平均负载、磁盘 I/O 与网络流量 (不需要 root)
    nonisolated static func readHealth() -> SystemHealthSnapshot {
        if Demo.on { return Demo.healthSnapshot() }
        var out = SystemHealthSnapshot()
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            out.load1 = loads[0]; out.load5 = loads[1]; out.load15 = loads[2]
        }

        let now = Date().timeIntervalSince1970
        let cpu = readCPUTicks()
        let disk = readDiskIOBytes()
        let net = readNetBytes()
        let cur = RawHealthCounters(
            timestamp: now,
            cpuUser: cpu.user, cpuSystem: cpu.system, cpuIdle: cpu.idle, cpuNice: cpu.nice,
            diskRead: disk.read, diskWrite: disk.write,
            netIn: net.rx, netOut: net.tx
        )

        if let prev = prevCounters {
            let dt = max(0.25, now - prev.timestamp)
            let du = cur.cpuUser >= prev.cpuUser ? cur.cpuUser - prev.cpuUser : 0
            let ds = cur.cpuSystem >= prev.cpuSystem ? cur.cpuSystem - prev.cpuSystem : 0
            let di = cur.cpuIdle >= prev.cpuIdle ? cur.cpuIdle - prev.cpuIdle : 0
            let dn = cur.cpuNice >= prev.cpuNice ? cur.cpuNice - prev.cpuNice : 0
            let totalTicks = Double(du + ds + di + dn)
            if totalTicks > 0 {
                out.cpuUser = Double(du + dn) / totalTicks
                out.cpuSystem = Double(ds) / totalTicks
            }
            let dr = cur.diskRead >= prev.diskRead ? cur.diskRead - prev.diskRead : 0
            let dw = cur.diskWrite >= prev.diskWrite ? cur.diskWrite - prev.diskWrite : 0
            out.diskReadPerSec = Double(dr) / dt
            out.diskWritePerSec = Double(dw) / dt

            let ni = cur.netIn >= prev.netIn ? cur.netIn - prev.netIn : 0
            let no = cur.netOut >= prev.netOut ? cur.netOut - prev.netOut : 0
            out.netInPerSec = Double(ni) / dt
            out.netOutPerSec = Double(no) / dt
        }
        prevCounters = cur
        return out
    }

    nonisolated private static func readCPUTicks() -> (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        var count: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        var numCPU: natural_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPU, &info, &count) == KERN_SUCCESS,
              let info else { return (0, 0, 0, 0) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(count) * MemoryLayout<integer_t>.stride))
        }
        var u: UInt64 = 0, s: UInt64 = 0, idle: UInt64 = 0, n: UInt64 = 0
        let stride = Int(CPU_STATE_MAX)
        for i in 0..<Int(numCPU) {
            let base = i * stride
            guard base + Int(CPU_STATE_NICE) < Int(count) else { break }
            u += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            s += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            idle += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            n += UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
        }
        return (u, s, idle, n)
    }

    nonisolated private static func readDiskIOBytes() -> (read: UInt64, write: UInt64) {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iter) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iter) }
        var rBytes: UInt64 = 0, wBytes: UInt64 = 0
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let stats = dict["Statistics"] as? [String: Any] {
                rBytes += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                wBytes += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        return (rBytes, wBytes)
    }

    nonisolated private static func readNetBytes() -> (rx: UInt64, tx: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return (0, 0) }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return (0, 0) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var i = 0
        buf.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            while i + MemoryLayout<if_msghdr>.size <= len {
                let msg = (ptr + i).assumingMemoryBound(to: if_msghdr.self).pointee
                let step = Int(msg.ifm_msglen)
                guard step > 0 else { break }
                if Int32(msg.ifm_type) == RTM_IFINFO2, i + MemoryLayout<if_msghdr2>.size <= len {
                    let msg2 = (ptr + i).assumingMemoryBound(to: if_msghdr2.self).pointee
                    if (msg2.ifm_flags & IFF_LOOPBACK) == 0 && (msg2.ifm_flags & IFF_UP) != 0 {
                        rx += msg2.ifm_data.ifi_ibytes
                        tx += msg2.ifm_data.ifi_obytes
                    }
                }
                i += step
            }
        }
        return (rx, tx)
    }

    nonisolated static func formatRate(_ bytesPerSec: Double) -> String {
        let b = max(0, bytesPerSec)
        if b < 1000 { return String(format: "%.0f B/s", b) }
        if b < 1_000_000 { return String(format: "%.0f KB/s", b / 1000) }
        if b < 100_000_000 { return String(format: "%.1f MB/s", b / 1_000_000) }
        if b < 1_000_000_000 { return String(format: "%.0f MB/s", b / 1_000_000) }
        return String(format: "%.2f GB/s", b / 1_000_000_000)
    }

    /// 按应用汇总所有能看到的进程的内存 (和活动监视器「内存」一栏相同: phys_footprint)
    nonisolated static func topGroups(limit: Int = 15) -> [MemoryGroup] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let me = getpid()
        var sums: [String: (name: String, icon: String?, bytes: Int64, pids: [pid_t], isApp: Bool)] = [:]
        var pathBuf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))

        for pid in pids.prefix(got) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard ok == 0, info.ri_phys_footprint > 0 else { continue }
            guard proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 else { continue }
            // 在某个 .app 里面 → 算到最外层的应用上 (Chrome Helper 算 Chrome)
            let (key, name, isApp) = CPUSampler.appKey(for: String(cString: pathBuf))
            var e = sums[key] ?? (name, isApp ? key : nil, 0, [], isApp)
            e.bytes += Int64(info.ri_phys_footprint)
            e.pids.append(pid)
            sums[key] = e
        }
        let systemPrefixes = ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/", "/private/"]
        // 「应用」= 有窗口、出现在程序坞里的; 藏在别的应用里的 .app (例如 Claude Code) 算后台程序
        let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { $0.bundleURL?.path })
        let top = sums.sorted { $0.value.bytes > $1.value.bytes }.prefix(limit)
        return top.map { key, v in
            let system = systemPrefixes.contains { key.hasPrefix($0) }
            let isApp = v.isApp && regular.contains(key)
            var g = MemoryGroup(id: key, name: v.name, iconPath: v.icon, bytes: v.bytes, pids: v.pids, isApp: isApp,
                                canQuit: !system && !v.pids.contains(me))
            if !isApp, let pid = v.pids.first {
                g.detail = v.isApp ? nil : describe(args: procArgs(pid))
                g.parentApp = parentApp(of: pid)
            }
            return g
        }
    }

    // MARK: 后台程序是什么

    /// 进程的启动参数 (KERN_PROCARGS2)
    nonisolated static func procArgs(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }     // 跳过程序路径
        while i < size && buf[i] == 0 { i += 1 }
        var args: [String] = []
        while args.count < argc && i < size {
            let start = i
            while i < size && buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }

    /// node / python 这类解释器: 找出它在跑的脚本, 以及脚本所在的项目
    nonisolated static func describe(args: [String]) -> String? {
        guard let exe = args.first.map({ ($0 as NSString).lastPathComponent.lowercased() }) else { return nil }
        let interpreters = ["node", "python", "ruby", "java", "bun", "deno", "perl", "php", "uv"]
        guard interpreters.contains(where: { exe.hasPrefix($0) }) else { return nil }
        var it = args.dropFirst().makeIterator()
        while let a = it.next() {
            if a == "-e" || a == "-c" || a == "--eval" { return nil }        // 直接写在命令里的代码, 没有脚本名
            if a == "-m", let mod = it.next() { return mod }                 // python -m 模块
            if a.hasPrefix("-") { continue }
            let parts = a.split(separator: "/").map(String.init)
            let file = parts.last ?? a
            if let nm = parts.firstIndex(of: "node_modules"), nm > 0 { return "\(file) · \(parts[nm - 1])" }
            return parts.count >= 2 ? "\(file) · \(parts[parts.count - 2])" : file
        }
        return nil
    }

    /// 往上找父进程, 找到启动它的应用 (例如 LM Studio 启动的 node)
    nonisolated static func parentApp(of pid: pid_t) -> String? {
        var cur = pid
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for _ in 0..<6 {
            var info = proc_bsdinfo()
            guard proc_pidinfo(cur, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
            let ppid = pid_t(info.pbi_ppid)
            guard ppid > 1 else { return nil }
            if proc_pidpath(ppid, &buf, UInt32(buf.count)) > 0 {
                let path = String(cString: buf)
                if let r = path.range(of: ".app/") {
                    var n = FileManager.default.displayName(atPath: String(path[..<r.lowerBound]) + ".app")
                    if n.hasSuffix(".app") { n.removeLast(4) }
                    return n
                }
            }
            cur = ppid
        }
        return nil
    }

    // MARK: 退出

    func quit(_ g: MemoryGroup) {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == g.id }
        if !apps.isEmpty {
            apps.forEach { $0.terminate() }       // 正常退出, 应用会提示保存
        } else {
            for p in g.pids where p != getpid() { kill(p, SIGTERM) }   // 没有界面的后台程序
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            refresh(); refreshProcesses()
        }
    }
}
