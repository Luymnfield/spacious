import Foundation
import IOKit
import IOKit.ps
import SwiftUI

// 硬件健康: 电池、温控状态、GPU 占用.
// 只读系统公开的 IOKit 注册表与 ProcessInfo, 不加载 SMC 驱动、不写风扇转速, 不需要管理员权限.

/// 电池状态 (台式机没有电池时整个是 nil)
struct BatteryInfo: Equatable, Sendable {
    /// 当前电量 0...100
    var percent: Int
    var isCharging: Bool
    /// 接着电源 (充满后不再充电也算)
    var isPluggedIn: Bool
    var isFullyCharged: Bool = false
    /// 正在充入 (+) 或放出 (-) 的功率, 瓦
    var watts: Double?
    /// 电源适配器的额定功率, 瓦
    var adapterWatts: Int?
    /// 最大容量 / 设计容量, 0...100 (和「系统设置 › 电池 › 电池健康」同样的算法)
    var healthPercent: Int?
    var cycleCount: Int?
    /// 还能用 / 还要充多久, 分钟 (系统还在估算时为 nil)
    var minutesRemaining: Int?
}

/// 温控状态: 和 ProcessInfo.thermalState 一一对应
enum ThermalLevel: Int, Sendable, CaseIterable {
    case nominal = 0, fair, serious, critical

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    var title: String {
        switch self {
        case .nominal: return L("温度正常")
        case .fair: return L("略热")
        case .serious: return L("过热降频")
        case .critical: return L("严重过热")
        }
    }

    var detail: String {
        switch self {
        case .nominal: return L("散热充裕，性能不受影响")
        case .fair: return L("风扇可能转快一些，性能基本不受影响")
        case .serious: return L("系统正在降低性能来散热")
        case .critical: return L("性能被大幅限制，请关掉高负载的应用")
        }
    }

    var color: Color {
        switch self {
        case .nominal: return .green
        case .fair: return Palette.amber
        case .serious: return .orange
        case .critical: return .red
        }
    }
}

/// GPU 占用 (Apple 芯片与 Intel/AMD 显卡都从 IOAccelerator 的 PerformanceStatistics 里读)
struct GPUInfo: Equatable, Sendable {
    var name: String?
    /// 0...1
    var utilization: Double
    /// 显卡正在使用的内存, 字节 (读不到时 nil)
    var memoryInUse: Int64?
}

struct HardwareSnapshot: Equatable, Sendable {
    var battery: BatteryInfo?
    var thermal: ThermalLevel = .nominal
    var gpu: GPUInfo?
}

enum HardwareReader {
    // MARK: 解析 (纯函数, 便于单元测试)

    /// 把 IOKit AppleSmartBattery 的属性字典整理成 BatteryInfo. 没有电池 (台式机) 时返回 nil
    static func parseBattery(_ d: [String: Any]) -> BatteryInfo? {
        func int(_ key: String) -> Int? { (d[key] as? NSNumber)?.intValue }
        func int64(_ key: String) -> Int64? { (d[key] as? NSNumber)?.int64Value }
        func bool(_ key: String) -> Bool? { (d[key] as? NSNumber)?.boolValue }

        if bool("BatteryInstalled") == false { return nil }
        guard let current = int("CurrentCapacity") else { return nil }
        // Apple 芯片: CurrentCapacity / MaxCapacity 是百分比 (Max = 100), 真实容量在 AppleRaw* 里;
        // Intel: 两者都是 mAh
        let maxCap = max(1, int("MaxCapacity") ?? 100)
        let percent = min(100, max(0, Int((Double(current) / Double(maxCap) * 100).rounded())))

        var health: Int?
        if let design = int("DesignCapacity"), design > 0 {
            let full = int("AppleRawMaxCapacity") ?? int("NominalChargeCapacity") ?? (maxCap > 100 ? maxCap : nil)
            if let full, full > 0 {
                health = min(100, max(0, Int((Double(full) / Double(design) * 100).rounded())))
            }
        }

        var watts: Double?
        if let mv = int64("Voltage"), let ma = int64("InstantAmperage") ?? int64("Amperage"), mv > 0 {
            let w = Double(mv) * Double(ma) / 1_000_000
            if abs(w) >= 0.05 && abs(w) < 500 { watts = w }
        }

        var adapter: Int?
        if let a = d["AdapterDetails"] as? [String: Any], let w = (a["Watts"] as? NSNumber)?.intValue, w > 0 { adapter = w }

        let charging = bool("IsCharging") ?? false
        var remaining: Int?
        let rawRemaining = charging ? (int("AvgTimeToFull") ?? int("TimeRemaining")) : (int("AvgTimeToEmpty") ?? int("TimeRemaining"))
        if let r = rawRemaining, r > 0, r < 65535 { remaining = r }

        return BatteryInfo(
            percent: percent,
            isCharging: charging,
            isPluggedIn: bool("ExternalConnected") ?? charging,
            isFullyCharged: bool("FullyCharged") ?? false,
            watts: watts,
            adapterWatts: adapter,
            healthPercent: health,
            cycleCount: int("CycleCount"),
            minutesRemaining: remaining
        )
    }

    /// IOPSCopyPowerSourcesInfo 的一项 (读不到 AppleSmartBattery 时的备用)
    static func parsePowerSource(_ d: [String: Any]) -> BatteryInfo? {
        guard (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
              (d[kIOPSIsPresentKey] as? Bool) ?? true,
              let cur = (d[kIOPSCurrentCapacityKey] as? NSNumber)?.intValue else { return nil }
        let maxCap = max(1, (d[kIOPSMaxCapacityKey] as? NSNumber)?.intValue ?? 100)
        let charging = (d[kIOPSIsChargingKey] as? Bool) ?? false
        let plugged = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        let minutes = (d[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? NSNumber)?.intValue
        return BatteryInfo(
            percent: min(100, max(0, Int((Double(cur) / Double(maxCap) * 100).rounded()))),
            isCharging: charging,
            isPluggedIn: plugged,
            isFullyCharged: (d[kIOPSIsChargedKey] as? Bool) ?? false,
            minutesRemaining: (minutes ?? -1) > 0 ? minutes : nil
        )
    }

    /// IOAccelerator 的 PerformanceStatistics → GPU 占用
    static func parseGPU(stats: [String: Any], name: String?) -> GPUInfo? {
        let keys = ["Device Utilization %", "GPU Activity(%)", "Renderer Utilization %"]
        guard let pct = keys.lazy.compactMap({ (stats[$0] as? NSNumber)?.doubleValue }).first else { return nil }
        let mem = (stats["In use system memory"] as? NSNumber)?.int64Value ?? (stats["vramUsedBytes"] as? NSNumber)?.int64Value
        return GPUInfo(name: name, utilization: min(1, max(0, pct / 100)), memoryInUse: mem.flatMap { $0 > 0 ? $0 : nil })
    }

    // MARK: 格式化

    static func batteryTitle(_ b: BatteryInfo) -> String {
        if b.isCharging { return L("正在充电") }
        if b.isPluggedIn { return b.isFullyCharged || b.percent >= 100 ? L("已充满") : L("已接电源") }
        return L("使用电池")
    }

    static func watts(_ w: Double) -> String {
        String(format: "%.1f W", locale: .current, abs(w))
    }

    static func duration(minutes m: Int) -> String {
        m >= 60 ? L("%@ 小时 %@ 分", "\(m / 60)", "\(m % 60)") : L("%@ 分钟", "\(m)")
    }

    static func batteryColor(_ b: BatteryInfo) -> Color {
        if b.isCharging || b.isPluggedIn { return .green }
        if b.percent <= 10 { return .red }
        if b.percent <= 20 { return .orange }
        return Palette.ink
    }

    static func batterySymbol(_ b: BatteryInfo) -> String {
        if b.isCharging { return "battery.100.bolt" }
        switch b.percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }

    // MARK: 读取系统数据 (只读)

    static func read() -> HardwareSnapshot {
        if Demo.on { return Demo.hardwareSnapshot() }
        return HardwareSnapshot(
            battery: readBattery(),
            thermal: ThermalLevel(ProcessInfo.processInfo.thermalState),
            gpu: readGPU()
        )
    }

    static func readBattery() -> BatteryInfo? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if svc != 0 {
            defer { IOObjectRelease(svc) }
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let b = parseBattery(dict) {
                return b
            }
        }
        // 备用: 电源信息 (没有电池的台式机这里也是空的)
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            if let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
               let b = parsePowerSource(d) { return b }
        }
        return nil
    }

    static func readGPU() -> GPUInfo? {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iter) }
        var best: GPUInfo?
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               let stats = dict["PerformanceStatistics"] as? [String: Any] {
                let name = (dict["model"] as? String) ?? (dict["model"] as? Data).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if let g = parseGPU(stats: stats, name: name), g.utilization >= (best?.utilization ?? -1) { best = g }
            }
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        return best
    }
}
