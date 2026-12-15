import Foundation

/// 产品截图用的展示模式: ToolulaCleaner --demo
/// 只改显示的电脑信息 (MacBook Pro 16 英寸 · M4 Max · 128 GB 内存 · 2 TB 硬盘), 不读也不改真实设置
enum Demo {
    static let on = CommandLine.arguments.contains("--demo")

    static let memoryTotal: Int64 = 128 * 1_073_741_824
    static let diskTotal: Int64 = 2_000_000_000_000
    static let diskFree: Int64 = 1_412_000_000_000
    static let diskPurgeable: Int64 = 28_400_000_000

    /// 内存使用随时间轻轻波动, 内存页面的曲线看起来是活的
    static func memorySnapshot(at time: TimeInterval? = nil) -> MemorySnapshot {
        let t = time ?? Date().timeIntervalSince1970
        let wave = (sin(t / 9) + sin(t / 3.7) * 0.4) * 1.6
        var s = MemorySnapshot()
        s.total = memoryTotal
        s.app = Int64((26.0 + wave) * 1_073_741_824)
        s.wired = Int64(6.4 * 1_073_741_824)
        s.compressed = Int64(1.8 * 1_073_741_824)
        s.cached = Int64(33.5 * 1_073_741_824)
        s.pressure = .normal
        return s
    }

    /// 内存页面「占用内存最多的应用」(不显示真实的进程)
    static func memoryGroups() -> [MemoryGroup] {
        let gb: Int64 = 1_073_741_824
        func app(_ name: String, _ path: String, _ size: Double, _ count: Int) -> MemoryGroup {
            MemoryGroup(id: path, name: name, iconPath: FileManager.default.fileExists(atPath: path) ? path : nil,
                        bytes: Int64(size * Double(gb)), pids: Array(repeating: 0, count: count), isApp: true, canQuit: true)
        }
        var node = MemoryGroup(id: "node", name: "node", iconPath: nil, bytes: Int64(1.4 * Double(gb)), pids: [0], isApp: false, canQuit: true)
        node.detail = "vite · website"
        node.parentApp = "Visual Studio Code"
        return [
            app("Xcode", "/Applications/Xcode.app", 6.8, 3),
            app("Google Chrome", "/Applications/Google Chrome.app", 4.6, 22),
            app("Blender", "/Applications/Blender.app", 3.2, 1),
            app("Adobe Lightroom Classic", "/Applications/Adobe Lightroom Classic/Adobe Lightroom Classic.app", 2.7, 2),
            app("Visual Studio Code", "/Applications/Visual Studio Code.app", 1.9, 11),
            node,
            app("Safari", "/Applications/Safari.app", 1.2, 6),
            app("Claude", "/Applications/Claude.app", 0.9, 8),
        ]
    }

    /// 「高负载进程」的 CPU 列表 (不显示真实的进程)
    static func cpuGroups() -> [MemoryGroup] {
        let gb = 1_073_741_824.0
        func g(_ name: String, _ path: String, cpu: Double, mem: Double, pids: Int, isApp: Bool = true, canQuit: Bool = true) -> MemoryGroup {
            var m = MemoryGroup(id: path, name: name, iconPath: isApp && FileManager.default.fileExists(atPath: path) ? path : nil,
                                bytes: Int64(mem * gb), pids: Array(repeating: 0, count: pids), isApp: isApp, canQuit: canQuit)
            m.cpu = cpu
            return m
        }
        return [
            g("Xcode", "/Applications/Xcode.app", cpu: 0.784, mem: 6.8, pids: 3),
            g("Google Chrome", "/Applications/Google Chrome.app", cpu: 0.412, mem: 4.6, pids: 22),
            g("WindowServer", "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", cpu: 0.186, mem: 0.9, pids: 1, isApp: false, canQuit: false),
            g("Blender", "/Applications/Blender.app", cpu: 0.124, mem: 3.2, pids: 1),
            g("Visual Studio Code", "/Applications/Visual Studio Code.app", cpu: 0.071, mem: 1.9, pids: 11),
            g("Safari", "/Applications/Safari.app", cpu: 0.032, mem: 1.2, pids: 6),
        ]
    }

    /// 电池、温控、GPU 的样例数据 (MacBook Pro 16 英寸)
    static func hardwareSnapshot() -> HardwareSnapshot {
        HardwareSnapshot(
            battery: BatteryInfo(percent: 86, isCharging: false, isPluggedIn: false, watts: -11.4, adapterWatts: nil,
                                 healthPercent: 97, cycleCount: 142, minutesRemaining: 9 * 60 + 25),
            thermal: .nominal,
            gpu: GPUInfo(name: "Apple M4 Max", utilization: 0.18, memoryInUse: 3_400_000_000)
        )
    }

    /// 麦克风正在使用 (例如视频会议), 摄像头没在用
    static func privacyStatus() -> PrivacyStatus {
        PrivacyStatus.from([
            CaptureDeviceUsage(kind: .microphone, name: "MacBook Pro Microphone", inUse: true),
            CaptureDeviceUsage(kind: .camera, name: "FaceTime HD Camera", inUse: false),
        ])
    }

    /// 实时健康监控页面在 --demo 模式下的样例曲线数据 (不暴露本机真实负载)
    static func healthSnapshot(at time: TimeInterval? = nil) -> SystemHealthSnapshot {
        let t = time ?? Date().timeIntervalSince1970
        let cpuBase = 0.22 + 0.09 * sin(t / 7) + 0.04 * cos(t / 2.9)
        let user = max(0.06, min(0.65, cpuBase * 0.72))
        let sys = max(0.03, min(0.25, cpuBase * 0.28))
        let readMB = max(8, 64 + 38 * sin(t / 6.3) + 14 * cos(t / 2.1))
        let writeMB = max(4, 24 + 16 * cos(t / 5.4))
        let netInMB = max(0.4, 8.2 + 5.1 * sin(t / 4.8) + 2.3 * cos(t / 2.3))
        let netOutMB = max(0.2, 1.8 + 1.1 * cos(t / 5.1))
        return SystemHealthSnapshot(
            cpuUser: user,
            cpuSystem: sys,
            load1: 2.14 + 0.35 * sin(t / 12),
            load5: 2.42,
            load15: 2.18,
            diskReadPerSec: readMB * 1_000_000,
            diskWritePerSec: writeMB * 1_000_000,
            netInPerSec: netInMB * 1_000_000,
            netOutPerSec: netOutMB * 1_000_000
        )
    }

    /// 架构瘦身页面在 --demo 模式下的样例应用
    static func slimmableApps() -> [SlimmableApp] {
        let mb: Int64 = 1_000_000
        return [
            SlimmableApp(
                url: URL(fileURLWithPath: "/Applications/Figma.app"),
                name: "Figma", bundleID: "com.figma.Desktop", version: "124.7.4",
                totalSize: 512 * mb, reclaimableBytes: 184 * mb,
                architectures: ["arm64", "x86_64"], foreignArchs: ["x86_64"],
                binaries: [FatBinaryInfo(url: URL(fileURLWithPath: "/Applications/Figma.app/Contents/MacOS/Figma"),
                                         fileSize: 380 * mb, architectures: ["arm64", "x86_64"],
                                         foreignArchs: ["x86_64"], reclaimableBytes: 184 * mb)],
                isRunning: false, isWritable: true, selected: false
            ),
            SlimmableApp(
                url: URL(fileURLWithPath: "/Applications/Slack.app"),
                name: "Slack", bundleID: "com.tinyspeck.slackmacgap", version: "4.41.98",
                totalSize: 428 * mb, reclaimableBytes: 146 * mb,
                architectures: ["arm64", "x86_64"], foreignArchs: ["x86_64"],
                binaries: [FatBinaryInfo(url: URL(fileURLWithPath: "/Applications/Slack.app/Contents/MacOS/Slack"),
                                         fileSize: 310 * mb, architectures: ["arm64", "x86_64"],
                                         foreignArchs: ["x86_64"], reclaimableBytes: 146 * mb)],
                isRunning: false, isWritable: true, selected: false
            ),
            SlimmableApp(
                url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"),
                name: "Visual Studio Code", bundleID: "com.microsoft.VSCode", version: "1.96.2",
                totalSize: 610 * mb, reclaimableBytes: 215 * mb,
                architectures: ["arm64", "x86_64"], foreignArchs: ["x86_64"],
                binaries: [FatBinaryInfo(url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app/Contents/MacOS/Electron"),
                                         fileSize: 430 * mb, architectures: ["arm64", "x86_64"],
                                         foreignArchs: ["x86_64"], reclaimableBytes: 215 * mb)],
                isRunning: true, isWritable: true, selected: false
            ),
        ]
    }

    /// 菜单栏 AI 编程助手用量卡片在 --demo 模式下的合成数据 (不读取本机真实日志)
    static func agentUsageSnapshot(at now: Date = Date()) -> AgentUsageSnapshot {
        let resetAt = now.addingTimeInterval(52 * 60)
        let claudeLimit = AgentRateLimitWarning(
            agent: .claude,
            agentLabel: AgentKind.claude.displayName,
            active: true,
            message: "You've hit your 5-hour limit · resets soon",
            rateLimitType: "five_hour",
            occurredAt: now.addingTimeInterval(-8 * 60),
            resetsAt: resetAt,
            sourceFile: nil
        )

        let claude5h = AgentWindowStats(
            tokens: AgentTokenBreakdown(input: 82_000, output: 198_000, cacheCreation: 1_240_000, cacheRead: 10_900_000),
            requests: 38,
            sessions: 2
        )
        let claudeToday = AgentWindowStats(
            tokens: AgentTokenBreakdown(input: 210_000, output: 540_000, cacheCreation: 3_150_000, cacheRead: 27_900_000),
            requests: 94,
            sessions: 4
        )
        let agy5h = AgentWindowStats(
            tokens: AgentTokenBreakdown(input: 164_000, output: 112_000, cacheCreation: 0, cacheRead: 4_344_000),
            requests: 22,
            sessions: 1
        )
        let agyToday = AgentWindowStats(
            tokens: AgentTokenBreakdown(input: 412_000, output: 288_000, cacheCreation: 0, cacheRead: 10_500_000),
            requests: 51,
            sessions: 3
        )
        let codex5h = AgentWindowStats(
            tokens: AgentTokenBreakdown(input: 96_000, output: 44_000, cacheCreation: 0, cacheRead: 1_700_000),
            requests: 11,
            sessions: 1
        )
        let codexToday = AgentWindowStats(
            tokens: AgentTokenBreakdown(input: 235_000, output: 115_000, cacheCreation: 0, cacheRead: 4_170_000),
            requests: 27,
            sessions: 2
        )

        let total5h = AgentWindowStats(
            tokens: AgentTokenBreakdown(
                input: claude5h.tokens.input + agy5h.tokens.input + codex5h.tokens.input,
                output: claude5h.tokens.output + agy5h.tokens.output + codex5h.tokens.output,
                cacheCreation: claude5h.tokens.cacheCreation,
                cacheRead: claude5h.tokens.cacheRead + agy5h.tokens.cacheRead + codex5h.tokens.cacheRead
            ),
            requests: 71,
            sessions: 4
        )
        let totalToday = AgentWindowStats(
            tokens: AgentTokenBreakdown(
                input: claudeToday.tokens.input + agyToday.tokens.input + codexToday.tokens.input,
                output: claudeToday.tokens.output + agyToday.tokens.output + codexToday.tokens.output,
                cacheCreation: claudeToday.tokens.cacheCreation,
                cacheRead: claudeToday.tokens.cacheRead + agyToday.tokens.cacheRead + codexToday.tokens.cacheRead
            ),
            requests: 172,
            sessions: 9
        )

        return AgentUsageSnapshot(
            scannedAt: now,
            hasDetectedAgents: true,
            last5h: total5h,
            today: totalToday,
            totalSessionsSeen: 14,
            activeSessions: 2,
            agents: [
                AgentSourceSummary(
                    agent: .claude, label: AgentKind.claude.displayName, available: true,
                    last5h: claude5h, today: claudeToday, totalSessionsSeen: 6,
                    activeSessions: 2, lastActivityAt: now.addingTimeInterval(-8 * 60),
                    activeRateLimit: claudeLimit
                ),
                AgentSourceSummary(
                    agent: .antigravity, label: AgentKind.antigravity.displayName, available: true,
                    last5h: agy5h, today: agyToday, totalSessionsSeen: 5,
                    activeSessions: 0, lastActivityAt: now.addingTimeInterval(-12 * 60),
                    activeRateLimit: nil
                ),
                AgentSourceSummary(
                    agent: .gemini, label: AgentKind.gemini.displayName, available: false,
                    last5h: AgentWindowStats(), today: AgentWindowStats(), totalSessionsSeen: 0,
                    activeSessions: 0, lastActivityAt: nil, activeRateLimit: nil
                ),
                AgentSourceSummary(
                    agent: .codex, label: AgentKind.codex.displayName, available: true,
                    last5h: codex5h, today: codexToday, totalSessionsSeen: 3,
                    activeSessions: 0, lastActivityAt: now.addingTimeInterval(-25 * 60),
                    activeRateLimit: nil
                ),
            ],
            models: [
                AgentModelUsage(
                    agent: .claude, agentLabel: AgentKind.claude.displayName, model: "claude-opus-4-6",
                    last5h: AgentWindowStats(
                        tokens: AgentTokenBreakdown(input: 58_000, output: 142_000, cacheCreation: 900_000, cacheRead: 7_840_000),
                        requests: 25, sessions: 2
                    ),
                    today: AgentWindowStats(
                        tokens: AgentTokenBreakdown(input: 145_000, output: 380_000, cacheCreation: 2_200_000, cacheRead: 19_375_000),
                        requests: 61, sessions: 3
                    ),
                    lastActivityAt: now.addingTimeInterval(-8 * 60)
                ),
                AgentModelUsage(
                    agent: .antigravity, agentLabel: AgentKind.antigravity.displayName, model: "gemini-4-hydrogen-high",
                    last5h: agy5h, today: agyToday, lastActivityAt: now.addingTimeInterval(-12 * 60)
                ),
                AgentModelUsage(
                    agent: .claude, agentLabel: AgentKind.claude.displayName, model: "claude-sonnet-4-6",
                    last5h: AgentWindowStats(
                        tokens: AgentTokenBreakdown(input: 24_000, output: 56_000, cacheCreation: 340_000, cacheRead: 3_060_000),
                        requests: 13, sessions: 1
                    ),
                    today: AgentWindowStats(
                        tokens: AgentTokenBreakdown(input: 65_000, output: 160_000, cacheCreation: 950_000, cacheRead: 8_525_000),
                        requests: 33, sessions: 2
                    ),
                    lastActivityAt: now.addingTimeInterval(-40 * 60)
                ),
                AgentModelUsage(
                    agent: .codex, agentLabel: AgentKind.codex.displayName, model: "gpt-5-codex",
                    last5h: codex5h, today: codexToday, lastActivityAt: now.addingTimeInterval(-25 * 60)
                ),
            ],
            rateLimits: [claudeLimit],
            quotaReadings: [],
            orcaStats: nil
        )
    }
}
