import Sparkle
import Combine

/// 自动更新 (Sparkle). 更新源是 GitHub 最新 Release 里的 appcast.xml,
/// 每个安装包都用 Ed25519 签过名, 签名对不上就不装.
/// 轻量后台进程不加载更新器, 打开窗口时才启动, 省内存.
@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = Updates()

    @Published private(set) var canCheck = false
    @Published var automatic = true {
        didSet { if controller?.updater.automaticallyChecksForUpdates != automatic { controller?.updater.automaticallyChecksForUpdates = automatic } }
    }

    private var controller: SPUStandardUpdaterController?
    private var bag: Set<AnyCancellable> = []

    /// 打包时写进了更新源和公钥才能用 (swift run、演示模式都不用)
    static var available: Bool {
        !Demo.on && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
            && Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
    }

    func start() {
        guard controller == nil, Self.available else { return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        controller = c
        automatic = c.updater.automaticallyChecksForUpdates
        c.updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main)
            .sink { [weak self] in self?.canCheck = $0 }.store(in: &bag)
    }

    /// 装好更新要重启 App: 这时的退出是真退出, 不能被「关闭后留在菜单栏」拦下来
    nonisolated func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        MainActor.assumeIsolated { Background.allowTerminate() }
    }

    func check() {
        start()
        controller?.checkForUpdates(nil)
    }
}
