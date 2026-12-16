import AppKit
import SwiftUI

/// 菜单栏品牌图标: 由 Spacious 当前圆环缺口 + 香槟圆点向量路径生成 18×18pt 模板图,
/// 在浅色/深色菜单栏和 Retina 屏幕上都保持锐利。
enum MenuBarLogo {
    static let pointSize: CGFloat = 18

    /// 生成指定像素尺寸的 Spacious 单色矢量图标 (黑底透明遮罩, 供 macOS 模板图着色)
    static func cgImage(pixelSize: Int) -> CGImage? {
        guard pixelSize > 0 else { return nil }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: pixelSize * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let scale = CGFloat(pixelSize) / pointSize
        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let ink = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        let center = CGPoint(x: 8.8, y: 8.6)
        let radius: CGFloat = 5.7
        let lineWidth: CGFloat = 2.4
        let gapStart: CGFloat = 18 * .pi / 180
        let gapEnd: CGFloat = 92 * .pi / 180

        let ring = CGMutablePath()
        ring.addArc(center: center, radius: radius, startAngle: gapEnd, endAngle: gapStart + 2 * .pi, clockwise: false)
        ctx.addPath(ring)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()

        let mid = (gapStart + gapEnd) / 2
        let dotDist = radius + 1.0
        let dotRadius: CGFloat = 1.5
        let dotCenter = CGPoint(x: center.x + cos(mid) * dotDist, y: center.y + sin(mid) * dotDist)
        ctx.addEllipse(in: CGRect(
            x: dotCenter.x - dotRadius,
            y: dotCenter.y - dotRadius,
            width: dotRadius * 2,
            height: dotRadius * 2
        ))
        ctx.setFillColor(ink)
        ctx.fillPath()

        return ctx.makeImage()
    }

    static func makeTemplateImage() -> NSImage {
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize))
        for factor in [1, 2, 3] {
            let px = Int(pointSize) * factor
            if let cg = cgImage(pixelSize: px) {
                let rep = NSBitmapImageRep(cgImage: cg)
                rep.size = NSSize(width: pointSize, height: pointSize)
                image.addRepresentation(rep)
            }
        }
        image.isTemplate = true
        return image
    }

    static let templateImage: NSImage = makeTemplateImage()
}

/// 菜单栏弹窗的数据格式化与比例计算 (独立出来便于单元测试)
enum MenuBarFormatter {
    static func diskFractions(used: Int64, purgeable: Int64, total: Int64) -> (used: Double, purgeable: Double) {
        guard total > 0 else { return (0, 0) }
        let u = min(1, max(0, Double(used) / Double(total)))
        let p = min(max(0, 1 - u), max(0, Double(purgeable) / Double(total)))
        return (u, p)
    }

    static func cpuPercent(_ cpuTotal: Double) -> String {
        let clamped = min(1, max(0, cpuTotal))
        return String(format: "%.0f%%", clamped * 100)
    }

    static func loadAverage(_ load1: Double) -> String {
        String(format: "%.2f", max(0, load1))
    }

    static func memoryGB(_ bytes: Int64) -> String {
        let g = max(0, Double(bytes)) / 1_073_741_824
        return g >= 10 ? String(format: "%.0f GB", locale: .current, g) : String(format: "%.1f GB", locale: .current, g)
    }

    static func memorySummary(_ snap: MemorySnapshot) -> String {
        let used = max(0, Double(snap.used)) / 1_073_741_824
        let total = max(1, Double(snap.total)) / 1_073_741_824
        let uStr = used >= 10 ? String(format: "%.0f", locale: .current, used) : String(format: "%.1f", locale: .current, used)
        let tStr = String(format: "%.0f", locale: .current, total)
        return "\(uStr) / \(tStr) GB"
    }

    static func memoryPercent(_ snap: MemorySnapshot) -> Int {
        guard snap.total > 0 else { return 0 }
        return Int((min(1, max(0, Double(snap.used) / Double(snap.total))) * 100).rounded())
    }

    static func purgeableSize(_ bytes: Int64) -> String {
        let clamped = max(0, bytes)
        return clamped >= 1_000_000 ? Scanner.bytes(clamped) : SystemInfo.size(clamped)
    }

    @MainActor
    static func appBrandIcon() -> NSImage {
        if let app = NSApp, let icon = app.applicationIconImage, icon.size.width > 0 {
            return icon
        }
        return MenuBarLogo.templateImage
    }

    /// 菜单栏电池格子下面的一行: 健康度 · 功率 (读不到的部分不显示)
    static func batteryDetail(_ b: BatteryInfo) -> String {
        var parts: [String] = []
        if let h = b.healthPercent { parts.append(L("健康 %@", "\(h)%")) }
        if let w = b.watts { parts.append(HardwareReader.watts(w)) }
        if parts.isEmpty { parts.append(HardwareReader.batteryTitle(b)) }
        return parts.joined(separator: " · ")
    }

    /// 弹窗最高多少: 屏幕可用高度减去一点边距, 但不低于 420
    static func maxPopoverHeight(screenHeight: CGFloat?) -> CGFloat {
        max(420, (screenHeight ?? 900) - 24)
    }

    static func shouldShowAgentCard(settingEnabled: Bool, snapshot: AgentUsageSnapshot, isDemo: Bool) -> Bool {
        settingEnabled && (isDemo || snapshot.hasDetectedAgents)
    }

    struct AgentRowDisplay: Identifiable, Equatable {
        let id: String
        let agent: AgentKind
        let title: String
        let modelName: String?
        let tokens5h: Int64
        let tokensToday: Int64
        let isRateLimited: Bool
    }

    static func topAgentRows(from snapshot: AgentUsageSnapshot, limit: Int = 3) -> [AgentRowDisplay] {
        let active = snapshot.agents
            .filter { $0.available && ($0.last5h.tokens.allTotal > 0 || $0.today.tokens.allTotal > 0 || $0.activeRateLimit != nil) }
            .sorted { a, b in
                if a.last5h.tokens.allTotal != b.last5h.tokens.allTotal {
                    return a.last5h.tokens.allTotal > b.last5h.tokens.allTotal
                }
                if a.today.tokens.allTotal != b.today.tokens.allTotal {
                    return a.today.tokens.allTotal > b.today.tokens.allTotal
                }
                return a.label < b.label
            }

        return active.prefix(limit).map { summary in
            let topModel = snapshot.models
                .first { $0.agent == summary.agent }
                .map { AgentUsageFormatter.shortModelName($0.model) }
            let compactTitle = summary.agent == .antigravity ? "Antigravity" : summary.label
            return AgentRowDisplay(
                id: summary.agent.rawValue,
                agent: summary.agent,
                title: compactTitle,
                modelName: topModel,
                tokens5h: summary.last5h.tokens.allTotal,
                tokensToday: summary.today.tokens.allTotal,
                isRateLimited: summary.activeRateLimit?.active == true
            )
        }
    }
}

/// 菜单栏入口: 显示 Crisp Spacious 18×18pt 模板 Logo
struct MenuBarLabel: View {
    var body: some View {
        Image(nsImage: MenuBarLogo.templateImage)
            .accessibilityLabel(Text(verbatim: "Spacious"))
    }
}

/// 点击菜单栏 Logo 弹出的墨蓝香槟风格实时状态卡片
struct MenuBarContent: View {
    @EnvironmentObject var store: CleanerStore
    @ObservedObject var info = SystemInfo.shared
    @ObservedObject var mem = MemoryMonitor.shared
    @ObservedObject var agentUsage = AgentUsageMonitor.shared
    private func dismiss() { MenuBarPanel.close() }
    @AppStorage("menuBarExtra") private var menuBar = true
    @AppStorage(AgentUsageMonitor.settingKey) private var showAgentUsage = true
    @AppStorage(MenuBarStyle.opacityKey) private var opacity = 1.0
    @ObservedObject var utilities = UtilitiesManager.shared
    @State private var pressureHover = false
    @State private var junkHover = false
    @State private var processesExpanded = false
    @State private var processMetric = TopProcessFormatter.Metric.cpu
    /// 第一次点「退出」只是确认, 再点一次才真的退出
    @State private var confirmQuitID: String?

    /// 内容的实际高度; 超过屏幕可用高度时 (例如 13 英寸屏幕) 改为滚动
    @State private var contentHeight: CGFloat = 0
    /// 屏幕不够高时收紧间距
    @State private var compact = false
    @State private var atBottom = false

    var body: some View {
        let limit = MenuBarFormatter.maxPopoverHeight(screenHeight: NSScreen.main?.visibleFrame.height)
        ScrollView(.vertical) {
            content
                .background(GeometryReader { g in
                    Color.clear.preference(key: MenuBarHeightKey.self, value: g.size.height)
                })
        }
        .scrollIndicators(contentHeight > limit ? .automatic : .never)
        .scrollDisabled(contentHeight <= limit)
        .modifier(ScrolledToBottom(atBottom: $atBottom))
        // 放不下、还没滚到底: 底部渐隐, 看得出下面还有内容 (不是被截断了)
        .mask {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .black.opacity(contentHeight > limit && !atBottom ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 36)
            }
        }
        .frame(width: 348, height: contentHeight > 0 ? min(contentHeight, limit) : nil)
        .onPreferenceChange(MenuBarHeightKey.self) { h in
            contentHeight = h
            // 屏幕不够高: 先把间距收紧, 尽量不用滚动
            if h > limit && !compact { compact = true }
        }
        .modifier(MenuBarChrome(opacity: MenuBarStyle.demoOpacity ?? opacity))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            header
            if let disk = info.systemDisk {
                diskCard(disk)
            }
            healthCard
            if MenuBarFormatter.shouldShowAgentCard(settingEnabled: showAgentUsage, snapshot: agentUsage.snapshot, isDemo: Demo.on) {
                agentUsageCard
            }
            topProcessesCard
            utilitiesGrid
            quickActions
            Hairline(subtle: true)
            footerBar
        }
        .padding(.horizontal, 14)
        .padding(.vertical, compact ? 10 : 14)
        .frame(width: 348)
        .foregroundStyle(Palette.text)
        .tint(Palette.ink)
        .onAppear {
            Background.popover(open: true)
            SystemInfo.shared.updateMemory()
            SystemInfo.shared.updateDisks()
            MemoryMonitor.shared.refresh()
            AgentUsageMonitor.shared.refresh()
            MemoryMonitor.shared.menuWatchingProcesses = true
            MemoryMonitor.shared.refreshHardware()
        }
        .onDisappear {
            MemoryMonitor.shared.menuWatchingProcesses = false
            Background.popover(open: false)
            confirmQuitID = nil
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: MenuBarFormatter.appBrandIcon())
                .resizable()
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(verbatim: "Spacious")
                    .font(.system(size: 14, weight: .semibold))
                    .tracking(-0.2)
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.isScanning ? Palette.amber : Palette.gold)
                        .frame(width: 6, height: 6)
                    Text(statusSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button {
                openSection(.memory)
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(mem.snap.pressure.color).frame(width: 6.5, height: 6.5)
                    Text(L("压力%@", mem.snap.pressure.title))
                        .font(.system(size: 11, weight: .medium))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .card(hover: pressureHover, radius: 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .onHover { pressureHover = $0 }
        }
    }

    private var statusSubtitle: String {
        if store.isScanning { return L("正在扫描…") }
        if store.anyScanned {
            return store.junkTotal > 0 ? L("可清理 %@", Scanner.bytes(store.junkTotal)) : L("很干净")
        }
        return L("安全清理你的 Mac")
    }

    private func diskCard(_ d: DiskInfo) -> some View {
        let fractions = MenuBarFormatter.diskFractions(used: d.used, purgeable: d.purgeable, total: d.total)
        let usedPct = Int((d.usedFraction * 100).rounded())
        let barColor = UsageBar(fraction: d.usedFraction).color

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: d.isInternal ? "internaldrive" : "externaldrive")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(d.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(L("已用 %@", "\(usedPct)%"))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(SystemInfo.size(d.free))
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .tracking(-0.5)
                    .monospacedDigit()
                    .foregroundStyle(Palette.display)
                Text(L("可用 · 共 %@", SystemInfo.size(d.total)))
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    HStack(spacing: 1.5) {
                        if fractions.used > 0 {
                            Capsule()
                                .fill(barColor)
                                .frame(width: max(4, w * fractions.used))
                        }
                        if fractions.purgeable > 0 {
                            Capsule()
                                .fill(Palette.gold.opacity(0.75))
                                .frame(width: max(3, w * fractions.purgeable))
                        }
                    }
                }
            }
            .frame(height: 7)

            Hairline(subtle: true)

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle().fill(Palette.gold).frame(width: 6, height: 6)
                    Text(L("可清除 %@", MenuBarFormatter.purgeableSize(d.purgeable)))
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Button {
                    openSection(.category(store.lastCategory))
                } label: {
                    HStack(spacing: 5) {
                        if store.isScanning {
                            ProgressView().controlSize(.mini)
                            Text(L("扫描中"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Palette.muted)
                        } else if store.anyScanned {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(store.junkTotal > 0 ? Palette.ink : Palette.muted)
                            Text(store.junkTotal > 0 ? L("可清理 %@", Scanner.bytes(store.junkTotal)) : L("很干净"))
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(store.junkTotal > 0 ? Palette.ink : Palette.muted)
                        } else {
                            Text(L("未扫描"))
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(RowBackground(hover: junkHover, radius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { junkHover = $0 }
            }
        }
        .padding(13)
        .card(radius: 13)
    }

    private var healthCard: some View {
        let h = mem.health
        let s = mem.snap
        let memPct = MenuBarFormatter.memoryPercent(s)

        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(L("系统实时状态"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                Spacer()
                privacyIndicator
                Button {
                    openSection(.memory)
                } label: {
                    HStack(spacing: 3) {
                        Text(L("详情"))
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.ink)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)

            Hairline(subtle: true)

            HStack(spacing: 0) {
                metricCell(
                    icon: "cpu",
                    accent: h.cpuTotal > 0.85 ? Palette.rust : Palette.ink,
                    title: "CPU",
                    value: MenuBarFormatter.cpuPercent(h.cpuTotal),
                    detail: L("负载 %@", MenuBarFormatter.loadAverage(h.load1))
                )
                verticalDivider
                metricCell(
                    icon: "memorychip",
                    accent: s.pressure.color,
                    title: L("内存"),
                    value: MenuBarFormatter.memorySummary(s),
                    detail: L("压力%@ · %@", s.pressure.title, "\(memPct)%"),
                    statusDot: s.pressure.color
                )
            }

            Hairline(subtle: true)

            HStack(spacing: 0) {
                metricCell(
                    icon: "internaldrive",
                    accent: Palette.gold,
                    title: L("磁盘读写"),
                    value: MemoryMonitor.formatRate(h.diskTotalPerSec),
                    detail: L("读 %@ · 写 %@", MemoryMonitor.formatRate(h.diskReadPerSec), MemoryMonitor.formatRate(h.diskWritePerSec))
                )
                verticalDivider
                metricCell(
                    icon: "network",
                    accent: Palette.amber,
                    title: L("网络流量"),
                    value: MemoryMonitor.formatRate(h.netTotalPerSec),
                    detail: "↓ \(MemoryMonitor.formatRate(h.netInPerSec)) · ↑ \(MemoryMonitor.formatRate(h.netOutPerSec))"
                )
            }

            Hairline(subtle: true)

            HStack(spacing: 0) {
                let hw = mem.hardware
                if let b = hw.battery {
                    metricCell(
                        icon: HardwareReader.batterySymbol(b),
                        accent: HardwareReader.batteryColor(b),
                        title: L("电池"),
                        value: "\(b.percent)%",
                        detail: MenuBarFormatter.batteryDetail(b)
                    )
                } else {
                    metricCell(icon: "powerplug", accent: Palette.ink, title: L("电源"), value: L("无电池"), detail: L("使用电源适配器"))
                }
                verticalDivider
                metricCell(
                    icon: "thermometer.medium",
                    accent: hw.thermal.color,
                    title: L("温控与 GPU"),
                    value: hw.thermal.title,
                    detail: hw.gpu.map { L("GPU %@", TopProcessFormatter.cpu($0.utilization)) } ?? L("GPU 读不到"),
                    statusDot: hw.thermal.color
                )
            }
        }
        .card(radius: 13)
    }

    /// 麦克风 / 摄像头小图标: 有程序在用时变成橙色 (和系统菜单栏的圆点同色)
    private var privacyIndicator: some View {
        let pv = mem.privacy
        return HStack(spacing: 5) {
            Image(systemName: pv.micInUse ? "mic.fill" : "mic.slash")
                .foregroundStyle(pv.micInUse ? Color.orange : Palette.muted.opacity(0.7))
            Image(systemName: pv.cameraInUse ? "video.fill" : "video.slash")
                .foregroundStyle(pv.cameraInUse ? Color.orange : Palette.muted.opacity(0.7))
        }
        .font(.system(size: 10, weight: .semibold))
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(pv.anyInUse ? Color.orange.opacity(0.12) : Palette.well))
        .help(pv.summary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pv.summary)
        .padding(.trailing, 6)
    }

    // MARK: 高负载进程

    private var topProcessesCard: some View {
        let list = processMetric == .cpu ? mem.cpuGroups : mem.groups
        let rows = TopProcessFormatter.visible(list, expanded: processesExpanded)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "flame")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(L("高负载进程"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 6)
                Picker("", selection: $processMetric) {
                    ForEach(TopProcessFormatter.Metric.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)
                .fixedSize()
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { processesExpanded.toggle() }
                } label: {
                    Image(systemName: processesExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(processesExpanded ? L("收起") : L("展开"))
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)

            Hairline(subtle: true)

            if rows.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(L("正在统计…")).font(.system(size: 11)).foregroundStyle(Palette.muted)
                    Spacer()
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, g in
                        if idx > 0 { InsetDivider(leading: 36, trailing: 13) }
                        processRow(g)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .card(radius: 13)
    }

    private func processRow(_ g: MemoryGroup) -> some View {
        let confirming = confirmQuitID == g.id
        return HStack(spacing: 8) {
            Image(nsImage: g.iconPath.map(IconCache.icon) ?? IconCache.icon("/System/Applications/Utilities/Terminal.app"))
                .resizable()
                .frame(width: 16, height: 16)
                .opacity(g.iconPath == nil ? 0.6 : 1)
            Text(g.name)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            Text(TopProcessFormatter.value(g, processMetric))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(processMetric == .cpu && g.cpu > 0.8 ? Palette.rust : Palette.display)
            if g.canQuit {
                Button {
                    if confirming {
                        mem.quit(g)
                        confirmQuitID = nil
                    } else {
                        confirmQuitID = g.id
                    }
                } label: {
                    Text(confirming ? L("确认退出") : (g.isApp ? L("退出") : L("结束")))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(confirming ? Palette.rust : Palette.text.opacity(0.85))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .frame(height: 19)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(confirming ? Palette.rust.opacity(0.12) : Palette.well))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(confirming ? Palette.rust.opacity(0.35) : Palette.hairline, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(g.isApp ? L("正常退出，有没保存的内容时应用会提醒你") : L("结束这个后台程序"))
            } else {
                Text(L("系统"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.muted.opacity(0.7))
                    .frame(minWidth: 30, alignment: .trailing)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 5)
    }

    // MARK: 效率小工具

    private var utilitiesGrid: some View {
        HStack(spacing: 6) {
            ForEach(UtilityKind.allCases) { kind in
                UtilityTile(kind: kind, isOn: kind.isOn(utilities)) {
                    if kind == .cleanScreen || kind == .displaySleep { dismiss() }
                    kind.perform(utilities)
                }
            }
        }
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(Palette.hairlineSubtle)
            .frame(width: 0.75)
    }

    private func metricCell(
        icon: String,
        accent: Color,
        title: String,
        value: String,
        detail: String,
        statusDot: Color? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 15.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.display)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(spacing: 4) {
                if let statusDot {
                    Circle().fill(statusDot).frame(width: 5.5, height: 5.5)
                }
                Text(detail)
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var agentUsageCard: some View {
        let snap = agentUsage.snapshot
        let now = Date()
        let activeLimit = snap.activeRateLimits.first
        let rows = MenuBarFormatter.topAgentRows(from: snap)

        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "terminal")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(L("AI 编程助手"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 6)
                if let limit = activeLimit,
                   let countdown = AgentUsageFormatter.countdown(until: limit.resetsAt, occurredAt: limit.occurredAt, now: now) {
                    rateLimitBadge(agent: limit.agent.shortName, countdown: countdown, urgent: limit.resetsAt != nil)
                } else if snap.activeSessions > 0 {
                    HStack(spacing: 4) {
                        Circle().fill(Palette.gold).frame(width: 5.5, height: 5.5)
                        Text(L("%@ 个活跃", "\(snap.activeSessions)"))
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)

            Hairline(subtle: true)

            HStack(spacing: 0) {
                metricCell(
                    icon: "clock",
                    accent: activeLimit != nil ? Palette.amber : Palette.ink,
                    title: L("近 5 小时"),
                    value: AgentUsageFormatter.compactTokens(snap.last5h.tokens.allTotal),
                    detail: L("%@ 次请求 · %@ 会话", "\(snap.last5h.requests)", "\(snap.last5h.sessions)")
                )
                verticalDivider
                metricCell(
                    icon: "calendar",
                    accent: Palette.gold,
                    title: L("今日累计"),
                    value: AgentUsageFormatter.compactTokens(snap.today.tokens.allTotal),
                    detail: L("%@ 次请求 · %@ 会话", "\(snap.today.requests)", "\(snap.today.sessions)")
                )
            }

            Hairline(subtle: true)

            if rows.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.muted)
                    Text(L("今日暂无本地助手活动"))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                    Spacer()
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { idx, row in
                        if idx > 0 {
                            InsetDivider(leading: 13, trailing: 13)
                        }
                        agentRow(row)
                    }
                }
            }
        }
        .card(radius: 13)
    }

    private func rateLimitBadge(agent: String, countdown: String, urgent: Bool) -> some View {
        let tone = urgent ? Palette.rust : Palette.amber
        let shape = Capsule()
        return HStack(spacing: 4) {
            Image(systemName: "hourglass")
                .font(.system(size: 9.5, weight: .semibold))
            Text(L("%@ 5h 限流 · %@", agent, countdown))
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(tone)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(shape.fill(tone.opacity(0.12)))
        .overlay(shape.strokeBorder(tone.opacity(0.32), lineWidth: 0.75))
    }

    private func agentRow(_ row: MenuBarFormatter.AgentRowDisplay) -> some View {
        let dotColor: Color = row.isRateLimited ? Palette.rust : (row.tokens5h > 0 ? Palette.gold : Palette.mist)
        return HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 5.5, height: 5.5)
            Text(row.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .layoutPriority(1)
            if let model = row.modelName, !model.isEmpty {
                Text(model)
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            HStack(spacing: 3) {
                Text(AgentUsageFormatter.compactTokens(row.tokens5h))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(row.isRateLimited ? Palette.rust : Palette.display)
                Text(verbatim: "/")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.mist)
                Text(AgentUsageFormatter.compactTokens(row.tokensToday))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
            }
            .layoutPriority(2)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
    }

    private var quickActions: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    MainWindow.show()
                    dismiss()
                } label: {
                    Label(L("打开 Spacious"), systemImage: "macwindow")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryActionButtonStyle(compact: true))

                Menu {
                    ForEach([5, 10, 20, 50, 100], id: \.self) { gb in
                        Button(L("腾出 %@ GB", "\(gb)")) {
                            store.section = .category(.appCaches)
                            MainWindow.show()
                            store.selectToFree(Int64(gb) * 1_000_000_000)
                            dismiss()
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "gauge.with.dots.needle.33percent")
                        Text(L("腾出空间…"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                    }
                    .foregroundStyle(Palette.text.opacity(store.isScanning ? 0.42 : 1))
                    .frame(maxWidth: .infinity)
                }
                .tint(Palette.text)
                .secondaryMenuChrome(compact: true, fullWidth: true)
                .disabled(store.isScanning)
            }

            HStack(spacing: 8) {
                Button {
                    store.scan(CategoryKind.quick)
                } label: {
                    Label(L("快速扫描"), systemImage: "bolt")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
                .disabled(store.isScanning)

                Button {
                    store.scan(CategoryKind.full)
                    store.section = .home
                    MainWindow.show()
                    dismiss()
                } label: {
                    Label(L("全面扫描"), systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
                .disabled(store.isScanning)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                openSection(.memory)
            } label: {
                Label(L("系统监控"), systemImage: "waveform.path.ecg")
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(CompactPillButtonStyle())

            Spacer(minLength: 4)

            Button {
                menuBar = false
            } label: {
                Text(L("隐藏图标"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(CompactPillButtonStyle())
            .help(L("可在 Spacious「设置」中重新开启"))

            Button {
                Background.quit()
            } label: {
                Text(L("退出"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(CompactPillButtonStyle())
        }
    }

    private func openSection(_ section: Section) {
        store.section = section
        MainWindow.show()
        dismiss()
    }
}

/// 菜单栏里的小工具快捷开关: 图标 + 名字, 开启时香槟色底
struct UtilityTile: View {
    let kind: UtilityKind
    let isOn: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: kind.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOn ? Palette.buttonPrimaryText : Palette.ink)
                    .frame(width: 30, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isOn ? Palette.ink : Palette.tint.opacity(hover ? 1 : 0.7))
                    )
                Text(kind.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(isOn ? Palette.text : Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .card(hover: hover, radius: 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hover = $0 }
        .help(kind.detail)
        .accessibilityLabel(kind.title)
        .accessibilityValue(kind.isToggle ? (isOn ? L("已开启") : L("已关闭")) : "")
        .accessibilityIdentifier("menubar-utility-" + kind.rawValue)
    }
}

private struct MenuBarHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// 菜单栏卡片滚到底了没有 (macOS 15 起; 更早的系统一直当作没到底)
private struct ScrolledToBottom: ViewModifier {
    @Binding var atBottom: Bool
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.containerSize.height >= g.contentSize.height - 4
            } action: { _, v in atBottom = v }
        } else {
            content
        }
    }
}
