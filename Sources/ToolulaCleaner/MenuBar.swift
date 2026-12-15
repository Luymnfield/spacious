import AppKit
import SwiftUI

/// 菜单栏: 显示硬盘还剩多少, 点开有常用操作
struct MenuBarLabel: View {
    @ObservedObject var info = SystemInfo.shared
    var body: some View {
        if let d = info.systemDisk {
            Text(verbatim: SystemInfo.size(d.free))
        } else {
            Image(systemName: "internaldrive")
        }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var store: CleanerStore
    @ObservedObject var info = SystemInfo.shared

    var body: some View {
        if let d = info.systemDisk {
            Text(L("硬盘（%@）可用 %@ / 共 %@", "\(d.name)", "\(SystemInfo.size(d.free))", "\(SystemInfo.size(d.total))"))
        }
        if store.anyScanned {
            Text(L("可清理 %@", Scanner.bytes(store.junkTotal)))
        }
        Divider()
        Button(L("打开 Toolula Trim")) { MainWindow.show() }
        Button(L("全面扫描")) { store.scan(CategoryKind.full); MainWindow.show() }
        Menu(L("腾出空间…")) {
            ForEach([5, 10, 20, 50, 100], id: \.self) { gb in
                Button(L("腾出 %@ GB", "\(gb)")) {
                    store.section = .category(.appCaches)
                    MainWindow.show()
                    store.selectToFree(Int64(gb) * 1_000_000_000)
                }
            }
        }
        Divider()
        Button(L("退出")) { NSApp.terminate(nil) }
    }
}
