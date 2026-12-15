import AppKit
import SwiftUI

/// 内存页面: 内存压力、内存都用在哪、谁占得最多
struct MemoryView: View {
    @ObservedObject var mon = MemoryMonitor.shared
    @State private var showWhy = false
    @State private var topMetric = TopProcessFormatter.Metric.memory
    var s: MemorySnapshot { mon.snap }
    var h: SystemHealthSnapshot { mon.health }

    static let appColor = Color.toolula
    static let wiredColor = Palette.amber
    static let compressedColor = Palette.adaptive(0x7E6486, 0x9E82A8)
    static let cachedColor = Palette.adaptive(0x8EA3C0, 0x5B7699)
    static let freeColor = Palette.adaptive(0xDDD7CB, 0x414650)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                liveMetricsRow
                hardwareRow
                advice
                breakdown
                topApps
                why
            }
            .padding(.horizontal, 34).padding(.vertical, 26)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
            .overlayScrollers()
        }
        .onAppear { mon.watchingProcesses = true }
        .onDisappear { mon.watchingProcesses = false }
        .confirmationDialog(mon.pendingQuit.map { L("退出「%@」？", "\($0.name)") } ?? "",
                            isPresented: Binding(get: { mon.pendingQuit != nil }, set: { if !$0 { mon.pendingQuit = nil } }),
                            presenting: mon.pendingQuit) { g in
            Button(L("退出"), role: .destructive) { mon.quit(g) }
            Button(L("取消"), role: .cancel) {}
        } message: { g in
            if g.isApp {
                Text(L("应用会正常退出，有没保存的内容时它会提醒你。可以腾出约 %@。", "\(Scanner.bytes(g.bytes))"))
            } else if let p = g.parentApp {
                Text(L("这是「%@」启动的后台程序（%@ 个进程）。结束后「%@」里正在用的功能会停止（例如已加载的模型）。可以腾出约 %@。", "\(p)", "\(g.pids.count)", "\(p)", "\(Scanner.bytes(g.bytes))"))
            } else {
                Text(L("这是一个后台程序（%@ 个进程），结束后它正在做的事会中断。可以腾出约 %@。", "\(g.pids.count)", "\(Scanner.bytes(g.bytes))"))
            }
        }
    }

    var header: some View {
        HStack(spacing: 16) {
            IconBadge(icon: "waveform.path.ecg")
            VStack(alignment: .leading, spacing: 4) {
                Text(L("系统监控")).font(.system(size: 25, weight: .semibold)).tracking(-0.35)
                Text(L("实时查看 CPU、磁盘、网络、内存、电池、温控与 GPU，以及麦克风和摄像头是否正在使用"))
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
                    .lineSpacing(1.5).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 8) {
                    Circle().fill(s.pressure.color).frame(width: 10, height: 10)
                    Text(L("压力%@", "\(s.pressure.title)")).font(.system(size: 24, weight: .semibold)).tracking(-0.35)
                }
                Text(L("内存压力")).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
            }
        }
    }

    var liveMetricsRow: some View {
        HStack(spacing: 14) {
            // 1. CPU 使用率与系统负载
            healthCard(
                icon: "cpu",
                title: L("CPU 负载"),
                value: String(format: "%.0f%%", h.cpuTotal * 100),
                accent: h.cpuTotal > 0.85 ? Palette.rust : Palette.ink,
                series: mon.cpuHistory,
                scaleMax: 1.0,
                line1: L("用户 %@ · 系统 %@",
                         String(format: "%.0f%%", h.cpuUser * 100),
                         String(format: "%.0f%%", h.cpuSystem * 100)),
                line2: L("平均负载 %@ / %@ / %@",
                         String(format: "%.2f", h.load1),
                         String(format: "%.2f", h.load5),
                         String(format: "%.2f", h.load15))
            )

            // 2. 磁盘读写 I/O
            let diskScale = max(20_000_000.0, (mon.diskHistory.max() ?? 0) * 1.15)
            healthCard(
                icon: "internaldrive",
                title: L("磁盘读写"),
                value: MemoryMonitor.formatRate(h.diskTotalPerSec),
                accent: Palette.gold,
                series: mon.diskHistory.map { min(1, $0 / diskScale) },
                scaleMax: 1.0,
                line1: L("读取 %@", MemoryMonitor.formatRate(h.diskReadPerSec)),
                line2: L("写入 %@", MemoryMonitor.formatRate(h.diskWritePerSec))
            )

            // 3. 网络吞吐
            let netScale = max(2_000_000.0, (mon.netHistory.max() ?? 0) * 1.15)
            healthCard(
                icon: "network",
                title: L("网络流量"),
                value: MemoryMonitor.formatRate(h.netTotalPerSec),
                accent: Palette.amber,
                series: mon.netHistory.map { min(1, $0 / netScale) },
                scaleMax: 1.0,
                line1: L("下行 %@", MemoryMonitor.formatRate(h.netInPerSec)),
                line2: L("上行 %@", MemoryMonitor.formatRate(h.netOutPerSec))
            )
        }
    }

    // MARK: 电池 / 温控与 GPU / 麦克风摄像头

    var hardwareRow: some View {
        let hw = mon.hardware
        let pv = mon.privacy
        return HStack(alignment: .top, spacing: 14) {
            // 1. 电池 (台式机显示「使用电源适配器」)
            infoCard(icon: hw.battery.map(HardwareReader.batterySymbol) ?? "powerplug",
                     accent: hw.battery.map(HardwareReader.batteryColor) ?? Palette.ink,
                     title: L("电池"),
                     value: hw.battery.map { "\($0.percent)%" } ?? L("无电池"),
                     badge: hw.battery.map(HardwareReader.batteryTitle)) {
                if let b = hw.battery {
                    infoLine(L("健康度"), b.healthPercent.map { "\($0)%" } ?? "—")
                    infoLine(L("循环次数"), b.cycleCount.map { "\($0)" } ?? "—")
                    infoLine(b.isCharging ? L("充电功率") : L("耗电功率"), b.watts.map(HardwareReader.watts) ?? "—")
                    if let m = b.minutesRemaining {
                        infoLine(b.isCharging ? L("充满还需") : L("预计可用"), HardwareReader.duration(minutes: m))
                    }
                } else {
                    Text(L("这台 Mac 没有内置电池，一直使用电源供电。"))
                        .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // 2. 温控与 GPU
            infoCard(icon: "thermometer.medium", accent: hw.thermal.color, title: L("温控与 GPU"),
                     value: hw.thermal.title, badge: nil) {
                Text(hw.thermal.detail)
                    .font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let g = hw.gpu {
                    infoLine(L("GPU 占用"), TopProcessFormatter.cpu(g.utilization))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.well)
                            Capsule().fill(Palette.gold).frame(width: max(4, geo.size.width * g.utilization))
                        }
                    }
                    .frame(height: 6)
                    if let mem = g.memoryInUse { infoLine(L("显存占用"), Scanner.bytes(mem)) }
                } else {
                    infoLine(L("GPU 占用"), L("读不到"))
                }
            }

            // 3. 麦克风 / 摄像头
            infoCard(icon: pv.anyInUse ? "record.circle" : "hand.raised",
                     accent: pv.anyInUse ? .orange : .green,
                     title: L("麦克风与摄像头"),
                     value: pv.anyInUse ? L("使用中") : L("未使用"), badge: nil) {
                privacyLine(icon: "mic.fill", title: L("麦克风"), inUse: pv.micInUse, state: pv.stateText(.microphone),
                            names: pv.activeMicNames)
                privacyLine(icon: "video.fill", title: L("摄像头"), inUse: pv.cameraInUse, state: pv.stateText(.camera),
                            names: pv.activeCameraNames)
                Text(L("只检查设备是否被占用，不会打开麦克风或摄像头。"))
                    .font(.system(size: 11)).foregroundStyle(Palette.muted.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func infoCard<Content: View>(icon: String, accent: Color, title: String, value: String, badge: String?,
                                 @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent.opacity(0.12)))
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                if let badge { Badge(text: badge, color: accent) }
            }
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .tracking(-0.4)
                .monospacedDigit()
                .foregroundStyle(Palette.display)
                .lineLimit(1).minimumScaleFactor(0.7)
            VStack(alignment: .leading, spacing: 5) { content() }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .card(radius: 14)
    }

    func infoLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Palette.muted)
            Spacer(minLength: 6)
            Text(value).fontWeight(.medium).monospacedDigit().foregroundStyle(Palette.text.opacity(0.9))
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
    }

    func privacyLine(icon: String, title: String, inUse: Bool, state: String, names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 10.5)).foregroundStyle(inUse ? Color.orange : Palette.muted)
                    .frame(width: 14)
                Text(title).font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                Spacer(minLength: 6)
                Circle().fill(inUse ? Color.orange : Color.green.opacity(0.7)).frame(width: 6, height: 6)
                Text(state).font(.system(size: 11.5, weight: .medium)).foregroundStyle(inUse ? Color.orange : Palette.text.opacity(0.9))
            }
            if !names.isEmpty {
                Text(names.joined(separator: ", "))
                    .font(.system(size: 10.5)).foregroundStyle(Palette.muted)
                    .lineLimit(1).truncationMode(.tail)
                    .padding(.leading, 20)
            }
        }
    }

    func healthCard(icon: String, title: String, value: String, accent: Color,
                    series: [Double], scaleMax: Double, line1: String, line2: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent.opacity(0.12)))
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
            }
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .tracking(-0.4)
                .monospacedDigit()
                .foregroundStyle(Palette.display)
                .contentTransition(.numericText())
            miniSparkline(series: series, scaleMax: scaleMax, accent: accent)
                .frame(height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(line1).font(.system(size: 11.5, weight: .medium)).monospacedDigit().foregroundStyle(Palette.text.opacity(0.85))
                Text(line2).font(.system(size: 11)).monospacedDigit().foregroundStyle(Palette.muted)
            }
            .lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(radius: 14)
    }

    func miniSparkline(series: [Double], scaleMax: Double, accent: Color) -> some View {
        GeometryReader { g in
            let step = g.size.width / CGFloat(max(89, 1))
            let x0 = g.size.width - CGFloat(max(series.count - 1, 0)) * step
            let pts = series.enumerated().map { idx, val in
                let norm = max(0, min(1, val / max(scaleMax, 0.0001)))
                return CGPoint(x: x0 + CGFloat(idx) * step, y: g.size.height * (1 - CGFloat(norm)))
            }
            ZStack {
                Path { p in
                    let y = g.size.height * 0.5
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: g.size.width, y: y))
                }
                .stroke(Palette.hairline.opacity(0.55), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
                if let f = pts.first, let last = pts.last {
                    Path { p in
                        p.move(to: CGPoint(x: f.x, y: g.size.height))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: last.x, y: g.size.height))
                    }
                    .fill(LinearGradient(colors: [accent.opacity(0.24), accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    Path { p in
                        p.move(to: f)
                        pts.dropFirst().forEach { p.addLine(to: $0) }
                    }
                    .stroke(accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .well(radius: 8)
    }

    var advice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: s.pressure == .normal ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(s.pressure.color)
            Text(s.pressure.advice)
                .font(.system(size: 13))
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(s.pressure.color.opacity(0.085)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(s.pressure.color.opacity(0.24), lineWidth: 0.75))
    }

    // MARK: 内存都用在哪

    var breakdown: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("已使用")).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted)
                Text(gb(s.used)).font(.system(size: 36, weight: .semibold, design: .rounded)).tracking(-0.6).monospacedDigit()
                    .foregroundStyle(Palette.display)
                    .contentTransition(.numericText()).animation(.easeOut, value: s.used)
                Text("/ \(gb(s.total))").font(.system(size: 18, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(Palette.muted)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(L("交换文件 %@", "\(gb(s.swapUsed))")).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(s.swapUsed > s.total / 10 && s.pressure != .normal ? Palette.amber : Palette.text)
                    Text(L("写到硬盘上的内存")).font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                }
            }
            stackedBar
            HStack(alignment: .top, spacing: 12) {
                legend(MemoryView.appColor, L("应用"), s.app, L("应用和网页正在用的"))
                legend(MemoryView.wiredColor, L("系统固定"), s.wired, L("系统内核和显卡用的，不能挪走"))
                legend(MemoryView.compressedColor, L("已压缩"), s.compressed, L("暂时不用、压缩起来的"))
                legend(MemoryView.cachedColor, L("文件缓存"), s.cached, L("随时可以让出来"))
                legend(MemoryView.freeColor, L("空闲"), s.free, L("完全没用上的"))
            }
            VStack(alignment: .leading, spacing: 6) {
                sparkline.frame(height: 62)
                Text(L("最近 3 分钟的「已使用」")).font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.8))
            }
        }
        .padding(22)
        .card(radius: 16)
    }

    var stackedBar: some View {
        GeometryReader { g in
            let total = Double(max(s.total, 1))
            HStack(spacing: 2) {
                ForEach(Array([(s.app, MemoryView.appColor), (s.wired, MemoryView.wiredColor),
                               (s.compressed, MemoryView.compressedColor), (s.cached, MemoryView.cachedColor)].enumerated()), id: \.offset) { _, seg in
                    Rectangle().fill(seg.1).frame(width: max(0, g.size.width * Double(seg.0) / total - 2))
                }
                Spacer(minLength: 0)
            }
            .background(Palette.well)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.75))
            .animation(.easeOut(duration: 0.4), value: s.used)
        }
        .frame(height: 22)
    }

    func legend(_ color: Color, _ title: String, _ bytes: Int64, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color)
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .frame(width: 10, height: 10)
                Text(title).font(.system(size: 12.5, weight: .medium))
            }
            Text(gb(bytes)).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(note).font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineSpacing(1.3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var sparkline: some View {
        GeometryReader { g in
            let h = mon.history
            let step = g.size.width / CGFloat(max(89, 1))
            let x0 = g.size.width - CGFloat(max(h.count - 1, 0)) * step
            let pts = h.enumerated().map { CGPoint(x: x0 + CGFloat($0.offset) * step, y: g.size.height * (1 - CGFloat($0.element))) }
            ZStack {
                // 三条极淡的 25% / 50% / 75% 水平参照线
                ForEach([0.25, 0.5, 0.75], id: \.self) { frac in
                    Path { p in
                        let y = g.size.height * CGFloat(frac)
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: g.size.width, y: y))
                    }
                    .stroke(Palette.hairline.opacity(0.65), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))
                }
                Path { p in
                    guard let f = pts.first else { return }
                    p.move(to: CGPoint(x: f.x, y: g.size.height))
                    pts.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: pts.last!.x, y: g.size.height))
                }
                .fill(LinearGradient(colors: [Color.toolula.opacity(0.28), Color.toolula.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let f = pts.first else { return }
                    p.move(to: f)
                    pts.dropFirst().forEach { p.addLine(to: $0) }
                }
                .stroke(Color.toolula, style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .well(radius: 10)
    }

    // MARK: 谁占得最多

    var topApps: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(topMetric == .cpu ? L("占用 CPU 最多的应用") : L("占用内存最多的应用"))
                    .font(.system(size: 15, weight: .semibold)).tracking(-0.2)
                Spacer()
                Text(L("同一个应用的多个进程合在一起算"))
                    .font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.8))
                Picker("", selection: $topMetric) {
                    ForEach(TopProcessFormatter.Metric.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                let list = topMetric == .cpu ? mon.cpuGroups : mon.groups
                if list.isEmpty {
                    HStack { ProgressView().controlSize(.small); Text(L("正在统计…")).foregroundStyle(Palette.muted) }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    let maxValue = topMetric == .cpu ? max(list.first?.cpu ?? 1, 0.0001) : Double(max(list.first?.bytes ?? 1, 1))
                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, g in
                        if idx > 0 { InsetDivider(leading: 54, trailing: 14) }
                        MemoryRow(group: g,
                                  fraction: (topMetric == .cpu ? g.cpu : Double(g.bytes)) / maxValue,
                                  valueText: topMetric == .cpu ? TopProcessFormatter.cpu(g.cpu) : nil) { mon.pendingQuit = g }
                    }
                }
            }
            .padding(6)
            .card(radius: 14)
        }
    }

    var why: some View {
        DisclosureGroup(isExpanded: $showWhy) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Windows 上的「释放内存」在 Mac 上没有意义，甚至有害："))
                Text(L("· 这类工具其实是把「文件缓存」清空。数字是降下来了，但应用要重新从硬盘读文件，电脑反而会慢一阵，过一会儿缓存又满了。"))
                Text(L("· macOS 会自动把暂时不用的内存压缩，或者让出缓存，比手动清理聪明得多。"))
                Text(L("· 真正该看的是上面的「内存压力」：绿色就不用管；变黄或变红时，退出占内存最多、暂时不用的应用才有效。"))
            }
            .font(.system(size: 12.5)).foregroundStyle(Palette.muted).lineSpacing(1.5)
            .padding(.top, 8)
        } label: {
            Text(L("为什么没有「释放内存」按钮？")).font(.system(size: 13, weight: .medium))
        }
        .padding(16)
        .card(radius: 14)
    }

    func gb(_ b: Int64) -> String {
        let g = Double(b) / 1_073_741_824   // 内存用 1024 进制, 和活动监视器一致
        return g >= 10 ? String(format: "%.0f GB", locale: .current, g) : String(format: "%.1f GB", locale: .current, g)
    }
}

struct MemoryRow: View {
    let group: MemoryGroup
    let fraction: Double
    /// 右边显示的数值 (默认是内存大小)
    var valueText: String? = nil
    let quit: () -> Void
    @State private var hover = false

    var subtitle: String {
        var parts: [String] = []
        if let d = group.detail { parts.append(d) }
        if let p = group.parentApp { parts.append(L("由 %@ 启动", "\(p)")) }
        if group.pids.count > 1 { parts.append(L("%@ 个进程", "\(group.pids.count)")) }
        if parts.isEmpty { parts.append(group.isApp ? L("应用") : L("后台程序")) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: group.iconPath.map(IconCache.icon) ?? IconCache.icon("/System/Applications/Utilities/Terminal.app"))
                .resizable().frame(width: 28, height: 28)
                .opacity(group.iconPath == nil ? 0.6 : 1)
            VStack(alignment: .leading, spacing: 2.5) {
                Text(group.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            .frame(width: 270, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.well)
                    Capsule().fill(Color.toolula.opacity(0.8)).frame(width: max(4, g.size.width * fraction))
                }
                .frame(height: 7)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 28)
            Text(valueText ?? String(format: "%.1f GB", locale: .current, Double(group.bytes) / 1_073_741_824))
                .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                .frame(width: 76, alignment: .trailing)
            Group {
                if group.canQuit {
                    Button(group.isApp ? L("退出") : L("结束"), action: quit)
                        .buttonStyle(CompactPillButtonStyle())
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text(L("系统")).font(.caption).foregroundStyle(.tertiary)
                }
            }
            .frame(minWidth: 68, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 8.5)
        .background(RowBackground(hover: hover))
        .onHover { hover = $0 }
    }
}
