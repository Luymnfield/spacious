import AppKit
import Darwin
import Foundation

// 高负载进程: 按应用汇总 CPU 占用 (和「活动监视器 › CPU」一样: 100% = 占满一个核心).
// 两次采样之间的 CPU 时间差 ÷ 经过的时间. 只读 proc_pid_rusage, 不需要 root.

enum CPUSampler {
    /// 上一次采样: 每个进程累计的 CPU 时间 (纳秒) 与采样时刻
    private static let previous = Locked<(at: UInt64, times: [pid_t: UInt64])>((0, [:]))

    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return (UInt64(max(tb.numer, 1)), UInt64(max(tb.denom, 1)))
    }()

    /// proc_pid_rusage 的时间单位是 mach 时钟 (Apple 芯片上不是纳秒), 换算成纳秒
    static func nanoseconds(machTicks: UInt64) -> UInt64 {
        machTicks.multipliedReportingOverflow(by: timebase.numer).partialValue / timebase.denom
    }

    /// CPU 占用比例: 1.0 = 一个核心跑满
    static func cpuFraction(previousNs: UInt64?, currentNs: UInt64, elapsedNs: UInt64) -> Double {
        guard let prev = previousNs, elapsedNs > 0, currentNs >= prev else { return 0 }
        return Double(currentNs - prev) / Double(elapsedNs)
    }

    /// 把进程路径归到应用上 (Chrome Helper 算 Chrome). 返回 (分组键, 显示名, 是不是 .app 里的)
    static func appKey(for path: String) -> (key: String, name: String, isApp: Bool) {
        if let r = path.range(of: ".app/") {
            let key = String(path[..<r.lowerBound]) + ".app"
            var n = FileManager.default.displayName(atPath: key)
            if n.hasSuffix(".app") { n.removeLast(4) }
            return (key, n, true)
        }
        return (path, (path as NSString).lastPathComponent, false)
    }

    /// 按应用汇总的 CPU 占用最高的几项. 第一次调用只记下基准 (结果都是 0)
    static func topCPUGroups(limit: Int = 8) -> [MemoryGroup] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let me = getpid()
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let prev = previous.value
        let elapsed = prev.at > 0 && now > prev.at ? now - prev.at : 0

        var times: [pid_t: UInt64] = [:]
        var sums: [String: (name: String, icon: String?, cpu: Double, bytes: Int64, pids: [pid_t], isApp: Bool)] = [:]
        var pathBuf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))

        for pid in pids.prefix(got) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard ok == 0 else { continue }
            let cpuNs = nanoseconds(machTicks: info.ri_user_time &+ info.ri_system_time)
            times[pid] = cpuNs
            let frac = cpuFraction(previousNs: prev.times[pid], currentNs: cpuNs, elapsedNs: elapsed)
            guard proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 else { continue }
            let k = appKey(for: String(cString: pathBuf))
            var e = sums[k.key] ?? (k.name, k.isApp ? k.key : nil, 0, 0, [], k.isApp)
            e.cpu += frac
            e.bytes += Int64(info.ri_phys_footprint)
            e.pids.append(pid)
            sums[k.key] = e
        }
        previous.mutate { $0 = (now, times) }

        let systemPrefixes = ["/System/", "/usr/", "/sbin/", "/bin/", "/Library/Apple/", "/private/"]
        let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { $0.bundleURL?.path })
        return sums.filter { $0.value.cpu > 0.001 }
            .sorted { $0.value.cpu != $1.value.cpu ? $0.value.cpu > $1.value.cpu : $0.key < $1.key }
            .prefix(limit)
            .map { key, v in
                let system = systemPrefixes.contains { key.hasPrefix($0) }
                var g = MemoryGroup(id: key, name: v.name, iconPath: v.icon, bytes: v.bytes, pids: v.pids,
                                    isApp: v.isApp && regular.contains(key), canQuit: !system && !v.pids.contains(me))
                g.cpu = v.cpu
                return g
            }
    }
}

/// 菜单栏 / 监控页里「高负载进程」的显示文字
enum TopProcessFormatter {
    enum Metric: String, CaseIterable, Identifiable {
        case cpu, memory
        var id: String { rawValue }
        var title: String { self == .cpu ? "CPU" : L("内存") }
    }

    static func cpu(_ fraction: Double) -> String {
        let pct = max(0, fraction) * 100
        return pct < 10 && pct > 0 ? String(format: "%.1f%%", locale: .current, pct) : String(format: "%.0f%%", pct)
    }

    static func memory(_ bytes: Int64) -> String {
        let g = Double(max(0, bytes)) / 1_073_741_824
        if g < 1 { return String(format: "%.0f MB", Double(max(0, bytes)) / 1_048_576) }
        return String(format: "%.1f GB", locale: .current, g)
    }

    static func value(_ g: MemoryGroup, _ metric: Metric) -> String {
        metric == .cpu ? cpu(g.cpu) : memory(g.bytes)
    }

    /// 收起时显示几行, 展开时显示几行
    static func visible(_ list: [MemoryGroup], expanded: Bool) -> [MemoryGroup] {
        Array(list.prefix(expanded ? 6 : 3))
    }
}
