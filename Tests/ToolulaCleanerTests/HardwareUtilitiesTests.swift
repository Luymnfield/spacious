import AppKit
import IOKit.ps
import XCTest
@testable import ToolulaCleaner

// 硬件健康、隐私指示、高负载进程、效率小工具的单元测试.
// 全部使用假的执行器 / 假的电源断言: swift test 永远不会息屏、重启访达或阻止睡眠.

final class HardwareParsingTests: XCTestCase {
    // MARK: 电池

    func testParseAppleSiliconBattery() throws {
        // Apple 芯片: CurrentCapacity/MaxCapacity 是百分比, 真实容量在 AppleRawMaxCapacity
        let d: [String: Any] = [
            "BatteryInstalled": true, "CurrentCapacity": 86, "MaxCapacity": 100,
            "AppleRawMaxCapacity": 4_800, "DesignCapacity": 5_000, "CycleCount": 142,
            "IsCharging": false, "ExternalConnected": false, "FullyCharged": false,
            "Voltage": 12_600, "InstantAmperage": NSNumber(value: UInt64(bitPattern: -900)),
            "AvgTimeToEmpty": 565,
        ]
        let b = try XCTUnwrap(HardwareReader.parseBattery(d))
        XCTAssertEqual(b.percent, 86)
        XCTAssertEqual(b.healthPercent, 96)
        XCTAssertEqual(b.cycleCount, 142)
        XCTAssertFalse(b.isCharging)
        XCTAssertFalse(b.isPluggedIn)
        XCTAssertEqual(try XCTUnwrap(b.watts), -11.34, accuracy: 0.01, "负电流 (以无符号数存储) 要还原成放电功率")
        XCTAssertEqual(b.minutesRemaining, 565)
        XCTAssertEqual(HardwareReader.batteryTitle(b), L("使用电池"))
        XCTAssertEqual(HardwareReader.batterySymbol(b), "battery.75")
    }

    func testParseIntelBatteryUsesMilliampHours() throws {
        let d: [String: Any] = [
            "CurrentCapacity": 2_000, "MaxCapacity": 4_000, "DesignCapacity": 5_000,
            "CycleCount": 812, "IsCharging": true, "ExternalConnected": true,
            "Voltage": 12_000, "Amperage": 2_500, "TimeRemaining": 65_535,
            "AdapterDetails": ["Watts": 96],
        ]
        let b = try XCTUnwrap(HardwareReader.parseBattery(d))
        XCTAssertEqual(b.percent, 50)
        XCTAssertEqual(b.healthPercent, 80, "Intel 上 MaxCapacity 本身就是满电容量 (mAh)")
        XCTAssertTrue(b.isCharging)
        XCTAssertTrue(b.isPluggedIn)
        XCTAssertEqual(try XCTUnwrap(b.watts), 30, accuracy: 0.001)
        XCTAssertEqual(b.adapterWatts, 96)
        XCTAssertNil(b.minutesRemaining, "65535 表示系统还在估算")
        XCTAssertEqual(HardwareReader.batteryTitle(b), L("正在充电"))
        XCTAssertEqual(HardwareReader.batterySymbol(b), "battery.100.bolt")
    }

    func testDesktopMacHasNoBattery() {
        XCTAssertNil(HardwareReader.parseBattery([:]))
        XCTAssertNil(HardwareReader.parseBattery(["BatteryInstalled": false, "CurrentCapacity": 0]))
        XCTAssertNil(HardwareReader.parsePowerSource(["Type": "UPS", "Current Capacity": 50]))
    }

    func testBatteryClampsBadValues() throws {
        let b = try XCTUnwrap(HardwareReader.parseBattery(["CurrentCapacity": 140, "MaxCapacity": 100,
                                                          "DesignCapacity": 100, "AppleRawMaxCapacity": 120,
                                                          "Voltage": 0, "Amperage": 0]))
        XCTAssertEqual(b.percent, 100)
        XCTAssertEqual(b.healthPercent, 100)
        XCTAssertNil(b.watts)
    }

    func testParsePowerSourceFallback() throws {
        let d: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true,
            kIOPSCurrentCapacityKey: 42, kIOPSMaxCapacityKey: 100,
            kIOPSIsChargingKey: false, kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
            kIOPSTimeToEmptyKey: 125,
        ]
        let b = try XCTUnwrap(HardwareReader.parsePowerSource(d))
        XCTAssertEqual(b.percent, 42)
        XCTAssertFalse(b.isPluggedIn)
        XCTAssertEqual(b.minutesRemaining, 125)
        XCTAssertEqual(HardwareReader.duration(minutes: 125), L("%@ 小时 %@ 分", "2", "5"))
        XCTAssertEqual(HardwareReader.duration(minutes: 40), L("%@ 分钟", "40"))
    }

    func testBatteryDetailForMenuBar() {
        let b = BatteryInfo(percent: 80, isCharging: false, isPluggedIn: false, watts: -9.5, healthPercent: 93)
        XCTAssertEqual(MenuBarFormatter.batteryDetail(b), L("健康 %@", "93%") + " · " + HardwareReader.watts(-9.5))
        let bare = BatteryInfo(percent: 100, isCharging: false, isPluggedIn: true, isFullyCharged: true)
        XCTAssertEqual(MenuBarFormatter.batteryDetail(bare), L("已充满"))
    }

    // MARK: 温控与 GPU

    func testThermalLevelMapping() {
        XCTAssertEqual(ThermalLevel(.nominal), .nominal)
        XCTAssertEqual(ThermalLevel(.fair), .fair)
        XCTAssertEqual(ThermalLevel(.serious), .serious)
        XCTAssertEqual(ThermalLevel(.critical), .critical)
        for level in ThermalLevel.allCases {
            XCTAssertFalse(level.title.isEmpty)
            XCTAssertFalse(level.detail.isEmpty)
        }
    }

    func testParseGPUStatistics() throws {
        let g = try XCTUnwrap(HardwareReader.parseGPU(stats: ["Device Utilization %": 37, "In use system memory": 1_500_000_000],
                                                      name: "Apple M3"))
        XCTAssertEqual(g.utilization, 0.37, accuracy: 0.0001)
        XCTAssertEqual(g.memoryInUse, 1_500_000_000)
        XCTAssertEqual(g.name, "Apple M3")

        let intel = try XCTUnwrap(HardwareReader.parseGPU(stats: ["GPU Activity(%)": 150], name: nil))
        XCTAssertEqual(intel.utilization, 1, "超过 100% 的读数要截断")
        XCTAssertNil(intel.memoryInUse)

        XCTAssertNil(HardwareReader.parseGPU(stats: ["Something else": 1], name: nil))
    }

    func testLiveReadersAreReadOnlyAndDoNotCrash() {
        // 真实读取: 有没有电池都要返回 (台式机为 nil), 不需要权限
        let hw = HardwareReader.read()
        if let b = hw.battery { XCTAssertTrue((0...100).contains(b.percent)) }
        if let g = hw.gpu { XCTAssertTrue((0...1).contains(g.utilization)) }
    }

    func testDemoHardwareData() throws {
        let hw = Demo.hardwareSnapshot()
        let b = try XCTUnwrap(hw.battery)
        XCTAssertEqual(b.percent, 86)
        XCTAssertEqual(b.healthPercent, 97)
        XCTAssertEqual(hw.thermal, .nominal)
        XCTAssertNotNil(hw.gpu)
        let pv = Demo.privacyStatus()
        XCTAssertTrue(pv.micInUse)
        XCTAssertFalse(pv.cameraInUse)
        XCTAssertFalse(Demo.cpuGroups().isEmpty)
        XCTAssertEqual(Demo.cpuGroups().map(\.cpu), Demo.cpuGroups().map(\.cpu).sorted(by: >))
    }
}

final class PrivacyAndProcessTests: XCTestCase {
    // MARK: 隐私指示

    func testPrivacyStatusMergesDevicesByName() {
        let pv = PrivacyStatus.from([
            CaptureDeviceUsage(kind: .microphone, name: "MacBook Pro Microphone", inUse: false),
            CaptureDeviceUsage(kind: .microphone, name: "AirPods", inUse: true),
            CaptureDeviceUsage(kind: .microphone, name: "MacBook Pro Microphone", inUse: false),
            CaptureDeviceUsage(kind: .camera, name: "FaceTime HD Camera", inUse: false),
            CaptureDeviceUsage(kind: .camera, name: "FaceTime HD Camera", inUse: true),
        ])
        XCTAssertEqual(pv.microphones.map(\.name), ["MacBook Pro Microphone", "AirPods"])
        XCTAssertEqual(pv.cameras.count, 1)
        XCTAssertTrue(pv.micInUse)
        XCTAssertTrue(pv.cameraInUse, "同名设备有一个在用就算在用")
        XCTAssertEqual(pv.activeMicNames, ["AirPods"])
        XCTAssertEqual(pv.summary, L("麦克风和摄像头正在使用"))
    }

    func testPrivacyStatusIdleAndEmpty() {
        let idle = PrivacyStatus.from([CaptureDeviceUsage(kind: .microphone, name: "Mic", inUse: false)])
        XCTAssertFalse(idle.anyInUse)
        XCTAssertEqual(idle.summary, L("麦克风和摄像头都没在用"))
        XCTAssertEqual(idle.stateText(.microphone), L("未使用"))
        XCTAssertEqual(idle.stateText(.camera), L("没有设备"))

        let camOnly = PrivacyStatus.from([CaptureDeviceUsage(kind: .camera, name: "Cam", inUse: true)])
        XCTAssertEqual(camOnly.summary, L("摄像头正在使用"))
        XCTAssertEqual(camOnly.stateText(.camera), L("使用中"))
    }

    func testLivePrivacyCheckNeverThrows() {
        // 只读「是否在用」属性, 不打开设备
        let pv = PrivacyMonitor.read()
        XCTAssertEqual(pv.micInUse, pv.microphones.contains(where: \.inUse))
    }

    // MARK: 高负载进程

    func testCPUFraction() {
        XCTAssertEqual(CPUSampler.cpuFraction(previousNs: nil, currentNs: 5, elapsedNs: 10), 0)
        XCTAssertEqual(CPUSampler.cpuFraction(previousNs: 100, currentNs: 50, elapsedNs: 10), 0, "进程号被复用时时间会变小")
        XCTAssertEqual(CPUSampler.cpuFraction(previousNs: 0, currentNs: 1_000_000_000, elapsedNs: 0), 0)
        XCTAssertEqual(CPUSampler.cpuFraction(previousNs: 0, currentNs: 1_000_000_000, elapsedNs: 2_000_000_000), 0.5)
        XCTAssertEqual(CPUSampler.cpuFraction(previousNs: 0, currentNs: 4_000_000_000, elapsedNs: 2_000_000_000), 2,
                       "多线程可以超过一个核心 (和活动监视器一致)")
        XCTAssertGreaterThanOrEqual(CPUSampler.nanoseconds(machTicks: 1_000), 1_000)
    }

    func testAppKeyGroupsHelpersUnderApp() {
        let helper = CPUSampler.appKey(for: "/Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")
        XCTAssertEqual(helper.key, "/Applications/Google Chrome.app")
        XCTAssertTrue(helper.isApp)
        let tool = CPUSampler.appKey(for: "/opt/homebrew/bin/node")
        XCTAssertEqual(tool.key, "/opt/homebrew/bin/node")
        XCTAssertEqual(tool.name, "node")
        XCTAssertFalse(tool.isApp)
    }

    func testTopCPUGroupsSamplesTwice() {
        _ = CPUSampler.topCPUGroups()
        // 自己忙一下, 第二次采样应该能看到非零值
        var x = 0.0
        for i in 0..<3_000_000 { x += sqrt(Double(i)) }
        XCTAssertGreaterThan(x, 0)
        let groups = CPUSampler.topCPUGroups(limit: 50)
        XCTAssertEqual(groups.map(\.cpu), groups.map(\.cpu).sorted(by: >))
        XCTAssertTrue(groups.allSatisfy { $0.cpu > 0 })
        XCTAssertFalse(groups.contains { $0.canQuit && $0.pids.contains(getpid()) }, "不能退出自己")
    }

    func testTopProcessFormatter() {
        XCTAssertEqual(TopProcessFormatter.cpu(0), "0%")
        XCTAssertEqual(TopProcessFormatter.cpu(0.784), "78%")
        XCTAssertEqual(TopProcessFormatter.cpu(1.5), "150%")
        XCTAssertEqual(TopProcessFormatter.cpu(0.032), String(format: "%.1f%%", locale: .current, 3.2))
        XCTAssertEqual(TopProcessFormatter.memory(500 * 1_048_576), "500 MB")
        XCTAssertEqual(TopProcessFormatter.memory(3 * 1_073_741_824), String(format: "%.1f GB", locale: .current, 3.0))
        let list = Demo.cpuGroups()
        XCTAssertEqual(TopProcessFormatter.visible(list, expanded: false).count, 3)
        XCTAssertEqual(TopProcessFormatter.visible(list, expanded: true).count, 6)
        XCTAssertEqual(TopProcessFormatter.value(list[0], .cpu), "78%")
    }
}

// MARK: - 效率小工具

final class MockPower: PowerAssertionProvider {
    var next: UInt32? = 7
    var created: [String] = []
    var released: [UInt32] = []
    func create(reason: String) -> UInt32? { created.append(reason); return next }
    func release(_ id: UInt32) { released.append(id) }
}

final class RecordingRunner: UtilityCommandRunner {
    var ran: [UtilityCommand] = []
    var failOn: UtilityCommand?
    func run(_ command: UtilityCommand) throws {
        if command == failOn { throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "boom"]) }
        ran.append(command)
    }
}

final class UtilitiesTests: XCTestCase {
    @MainActor
    func testKeepAwakeCreatesAndReleasesAssertion() {
        let power = MockPower()
        let m = UtilitiesManager(power: power, runner: RecordingRunner(), readDesktopSetting: { nil })
        XCTAssertFalse(m.keepAwake)
        m.setKeepAwake(true)
        XCTAssertTrue(m.keepAwake)
        m.setKeepAwake(true)
        XCTAssertEqual(power.created.count, 1, "重复开启不会创建第二个断言")
        m.toggleKeepAwake()
        XCTAssertFalse(m.keepAwake)
        XCTAssertEqual(power.released, [7])
        m.setKeepAwake(false)
        XCTAssertEqual(power.released, [7], "没有断言时不会重复释放")
    }

    @MainActor
    func testKeepAwakeFailureStaysOff() {
        let power = MockPower()
        power.next = nil
        let m = UtilitiesManager(power: power, runner: RecordingRunner(), readDesktopSetting: { nil })
        m.setKeepAwake(true)
        XCTAssertFalse(m.keepAwake)
        XCTAssertNotNil(m.lastError)
    }

    @MainActor
    func testKeepAwakeReleasedWhenAppTerminates() {
        let power = MockPower()
        let m = UtilitiesManager(power: power, runner: RecordingRunner(), readDesktopSetting: { nil })
        m.setKeepAwake(true)
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertEqual(power.released, [7])
        XCTAssertFalse(m.keepAwake)
    }

    @MainActor
    func testPresentationModeRunsFixedCommandsInOrder() {
        let runner = RecordingRunner()
        let m = UtilitiesManager(power: MockPower(), runner: runner, readDesktopSetting: { true })
        XCTAssertFalse(m.desktopIconsHidden)
        m.togglePresentationMode()
        XCTAssertTrue(m.desktopIconsHidden)
        XCTAssertEqual(runner.ran, [.hideDesktopIcons, .relaunchFinder])
        m.togglePresentationMode()
        XCTAssertFalse(m.desktopIconsHidden)
        XCTAssertEqual(runner.ran, [.hideDesktopIcons, .relaunchFinder, .showDesktopIcons, .relaunchFinder])
    }

    @MainActor
    func testPresentationModeFailureRereadsRealSetting() {
        let runner = RecordingRunner()
        runner.failOn = .relaunchFinder
        let m = UtilitiesManager(power: MockPower(), runner: runner, readDesktopSetting: { nil })
        m.setPresentationMode(true)
        XCTAssertFalse(m.desktopIconsHidden, "失败时按真实设置显示")
        XCTAssertEqual(m.lastError, "boom")
    }

    @MainActor
    func testInitialStateReadsFinderSetting() {
        XCTAssertTrue(UtilitiesManager(power: MockPower(), runner: RecordingRunner(), readDesktopSetting: { false }).desktopIconsHidden)
        XCTAssertFalse(UtilitiesManager(power: MockPower(), runner: RecordingRunner(), readDesktopSetting: { nil }).desktopIconsHidden)
        XCTAssertEqual(UtilitiesManager.parseBool(NSNumber(value: false)), false)
        XCTAssertEqual(UtilitiesManager.parseBool("TRUE"), true)
        XCTAssertEqual(UtilitiesManager.parseBool("0"), false)
        XCTAssertNil(UtilitiesManager.parseBool("maybe"))
        XCTAssertNil(UtilitiesManager.parseBool(nil))
    }

    @MainActor
    func testDisplaySleepUsesRunner() {
        let runner = RecordingRunner()
        let m = UtilitiesManager(power: MockPower(), runner: runner, readDesktopSetting: { nil })
        m.sleepDisplay()
        XCTAssertEqual(runner.ran, [.displaySleep])
        UtilityKind.displaySleep.perform(m)
        XCTAssertEqual(runner.ran, [.displaySleep, .displaySleep])
        XCTAssertFalse(UtilityKind.displaySleep.isToggle)
        XCTAssertTrue(UtilityKind.keepAwake.isToggle)
    }

    // MARK: 安全护栏

    func testRealExecutorsRefuseToRunUnderTests() {
        XCTAssertFalse(UtilitiesManager.mayTouchSystem, "单元测试里绝不碰真实系统")
        for c in UtilityCommand.allCases {
            XCTAssertThrowsError(try SystemUtilityRunner().run(c), "\(c) 不应在测试中运行")
        }
        XCTAssertNil(IOKitPowerAssertions().create(reason: "test"), "测试中不创建真实的电源断言")
    }

    func testUtilityCommandsAreAllowlistedExactly() {
        for c in UtilityCommand.allCases {
            XCTAssertTrue(Commands.allowed(c.command), "\(c.command.text) 应该在白名单里")
            XCTAssertFalse(c.command.admin)
        }
        let rejected: [[String]] = [
            ["/usr/bin/pmset", "sleepnow"],
            ["/usr/bin/pmset", "displaysleepnow", "extra"],
            ["/usr/bin/defaults", "write", "com.apple.dock", "autohide", "-bool", "true"],
            ["/usr/bin/defaults", "write", "com.apple.finder", "CreateDesktop", "-string", "x"],
            ["/usr/bin/defaults", "delete", "com.apple.finder", "CreateDesktop"],
            ["/usr/bin/killall", "SystemUIServer"],
        ]
        for args in rejected {
            XCTAssertFalse(Commands.allowed(Command(args: args)), args.joined(separator: " "))
        }
        XCTAssertFalse(Commands.allowed(Command(args: ["/usr/bin/pmset", "displaysleepnow"], admin: true)))
    }

    // MARK: 擦屏锁解锁状态机

    func testCleanScreenEarlyReleaseResets() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var s = CleanScreenUnlock(startedAt: t0)
        s.press(at: t0)
        XCTAssertTrue(s.isHolding)
        XCTAssertEqual(s.progress(at: t0.addingTimeInterval(0.75)), 0.5, accuracy: 0.001)
        XCTAssertFalse(s.tick(at: t0.addingTimeInterval(1.0)))
        s.release(at: t0.addingTimeInterval(1.0))
        XCTAssertFalse(s.isHolding)
        XCTAssertEqual(s.progress(at: t0.addingTimeInterval(1.2)), 0)
        XCTAssertFalse(s.tick(at: t0.addingTimeInterval(2)))
    }

    func testCleanScreenUnlocksAfterFullHold() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var s = CleanScreenUnlock(startedAt: t0)
        s.press(at: t0.addingTimeInterval(5))
        s.press(at: t0.addingTimeInterval(6))   // 按键自动重复不会重新计时
        XCTAssertFalse(s.tick(at: t0.addingTimeInterval(6.4)))
        XCTAssertTrue(s.tick(at: t0.addingTimeInterval(6.5)))
        XCTAssertEqual(s.progress(at: t0.addingTimeInterval(6.5)), 1)
        // 已经解锁后再按也保持解锁
        s.press(at: t0.addingTimeInterval(7))
        XCTAssertTrue(s.tick(at: t0.addingTimeInterval(7)))
    }

    func testCleanScreenReleaseAtFullHoldUnlocks() {
        let t0 = Date(timeIntervalSince1970: 0)
        var s = CleanScreenUnlock(startedAt: t0)
        s.press(at: t0)
        s.release(at: t0.addingTimeInterval(CleanScreenUnlock.holdDuration + 0.01))
        XCTAssertTrue(s.unlocked)
    }

    func testCleanScreenAutoExitFailSafe() {
        let t0 = Date(timeIntervalSince1970: 0)
        var s = CleanScreenUnlock(startedAt: t0)
        XCTAssertEqual(s.secondsUntilAutoExit(at: t0), Int(CleanScreenUnlock.maxDuration))
        XCTAssertFalse(s.tick(at: t0.addingTimeInterval(CleanScreenUnlock.maxDuration - 1)))
        XCTAssertTrue(s.tick(at: t0.addingTimeInterval(CleanScreenUnlock.maxDuration)), "到最长时间自动退出, 永远不会被锁住")
        XCTAssertEqual(s.secondsUntilAutoExit(at: t0.addingTimeInterval(500)), 0)
    }

    func testUtilityKindsDescribeThemselves() {
        for k in UtilityKind.allCases {
            XCTAssertFalse(k.title.isEmpty)
            XCTAssertFalse(k.detail.isEmpty)
            XCTAssertFalse(k.icon.isEmpty)
            XCTAssertTrue(k.commands.allSatisfy(Commands.allowed))
        }
        XCTAssertTrue(UtilityKind.keepAwake.commands.isEmpty)
        XCTAssertTrue(UtilityKind.cleanScreen.commands.isEmpty)
    }
}

final class MenuBarHeightTests: XCTestCase {
    func testPopoverHeightFitsSmallScreens() {
        XCTAssertEqual(MenuBarFormatter.maxPopoverHeight(screenHeight: 875), 851)
        XCTAssertEqual(MenuBarFormatter.maxPopoverHeight(screenHeight: 300), 420)
        XCTAssertEqual(MenuBarFormatter.maxPopoverHeight(screenHeight: nil), 876)
    }
}
