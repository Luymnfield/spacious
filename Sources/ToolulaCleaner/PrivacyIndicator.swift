import CoreAudio
import CoreMediaIO
import Foundation

// 麦克风 / 摄像头使用指示: 只问系统「这个设备现在有没有被某个程序在用」
// (CoreAudio kAudioDevicePropertyDeviceIsRunningSomewhere / CoreMediaIO kCMIODevicePropertyDeviceIsRunningSomewhere).
// 从不打开设备、不录音也不拍摄, 所以不会触发系统的隐私授权弹窗.

/// 一个音频输入或视频设备的使用状态
struct CaptureDeviceUsage: Equatable, Sendable {
    enum Kind: String, Sendable { case microphone, camera }
    let kind: Kind
    let name: String
    let inUse: Bool
}

struct PrivacyStatus: Equatable, Sendable {
    var microphones: [CaptureDeviceUsage] = []
    var cameras: [CaptureDeviceUsage] = []

    var micInUse: Bool { microphones.contains(where: \.inUse) }
    var cameraInUse: Bool { cameras.contains(where: \.inUse) }
    var anyInUse: Bool { micInUse || cameraInUse }
    var activeMicNames: [String] { microphones.filter(\.inUse).map(\.name) }
    var activeCameraNames: [String] { cameras.filter(\.inUse).map(\.name) }

    /// 把设备列表按类型分开 (同名设备只留一个, 有一个在用就算在用)
    static func from(_ devices: [CaptureDeviceUsage]) -> PrivacyStatus {
        func merge(_ kind: CaptureDeviceUsage.Kind) -> [CaptureDeviceUsage] {
            var order: [String] = []
            var used: [String: Bool] = [:]
            for d in devices where d.kind == kind {
                if used[d.name] == nil { order.append(d.name) }
                used[d.name] = (used[d.name] ?? false) || d.inUse
            }
            return order.map { CaptureDeviceUsage(kind: kind, name: $0, inUse: used[$0] ?? false) }
        }
        return PrivacyStatus(microphones: merge(.microphone), cameras: merge(.camera))
    }

    /// 一句话总结
    var summary: String {
        switch (micInUse, cameraInUse) {
        case (true, true): return L("麦克风和摄像头正在使用")
        case (true, false): return L("麦克风正在使用")
        case (false, true): return L("摄像头正在使用")
        case (false, false): return L("麦克风和摄像头都没在用")
        }
    }

    func stateText(_ kind: CaptureDeviceUsage.Kind) -> String {
        let list = kind == .microphone ? microphones : cameras
        if list.isEmpty { return L("没有设备") }
        return (kind == .microphone ? micInUse : cameraInUse) ? L("使用中") : L("未使用")
    }
}

enum PrivacyMonitor {
    static func read() -> PrivacyStatus {
        if Demo.on { return Demo.privacyStatus() }
        return PrivacyStatus.from(audioInputDevices() + cameraDevices())
    }

    // MARK: CoreAudio (只读属性)

    static func audioInputDevices() -> [CaptureDeviceUsage] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id -> CaptureDeviceUsage? in
            // 只看有输入通道的设备 (麦克风)
            var streamsAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                         mScope: kAudioDevicePropertyScopeInput,
                                                         mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streamsAddr, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }

            var runAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var running: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &runAddr, 0, nil, &runSize, &running) == noErr else { return nil }

            var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                                      mScope: kAudioObjectPropertyScopeGlobal,
                                                      mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let label = AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nameSize, &name) == noErr
                ? (name?.takeRetainedValue() as String?) ?? L("麦克风") : L("麦克风")
            return CaptureDeviceUsage(kind: .microphone, name: label, inUse: running != 0)
        }
    }

    // MARK: CoreMediaIO (只读属性)

    static func cameraDevices() -> [CaptureDeviceUsage] {
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &addr, 0, nil, size, &used, &ids) == noErr else { return [] }

        return ids.compactMap { id -> CaptureDeviceUsage? in
            var runAddr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                                    mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                                    mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            guard CMIOObjectHasProperty(id, &runAddr) else { return nil }
            var running: UInt32 = 0
            var got: UInt32 = 0
            guard CMIOObjectGetPropertyData(id, &runAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &running) == noErr else { return nil }

            var nameAddr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOObjectPropertyName),
                                                     mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                     mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
            var name: Unmanaged<CFString>?
            var nameGot: UInt32 = 0
            let ok = CMIOObjectGetPropertyData(id, &nameAddr, 0, nil, UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &nameGot, &name) == noErr
            let label = ok ? (name?.takeRetainedValue() as String?) ?? L("摄像头") : L("摄像头")
            return CaptureDeviceUsage(kind: .camera, name: label, inUse: running != 0)
        }
    }
}
