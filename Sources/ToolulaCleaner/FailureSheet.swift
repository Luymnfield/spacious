import AppKit
import SwiftUI

/// 「查看详情」: 列出没能处理的项目和原因
struct FailureSheet: View {
    @EnvironmentObject var store: CleanerStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").font(.title2).foregroundStyle(Palette.amber)
                Text(L("%@ 项没能处理", "\(store.failures.count)")).font(.system(size: 19, weight: .semibold)).tracking(-0.2)
            }
            Text(L("其他项目已经处理好了。下面这些被跳过了，原因写在每一项下面。"))
                .font(.system(size: 13)).foregroundStyle(Palette.muted)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(store.failures.enumerated()), id: \.element.id) { idx, f in
                        if idx > 0 { InsetDivider(leading: 48, trailing: 12) }
                        HStack(spacing: 12) {
                            Image(nsImage: IconCache.icon(f.path)).resizable().frame(width: 28, height: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(Scanner.short(URL(fileURLWithPath: f.path))).font(.caption).foregroundStyle(Palette.muted)
                                    .lineLimit(1).truncationMode(.middle)
                                Text(f.reason).font(.caption).foregroundStyle(Palette.amber)
                            }
                            Spacer()
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: f.path)]) } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .buttonStyle(.borderless).help(L("在访达中显示"))
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8.5)
                    }
                }
                .padding(4)
                .card(radius: 12)
                .overlayScrollers()
            }
            .frame(minHeight: 160, maxHeight: 360)
            HStack {
                if store.failures.contains(where: \.needsAccess) {
                    Button(L("打开「完全磁盘访问权限」设置…")) { store.openFullDiskAccessSettings() }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                }
                Spacer()
                Button(L("好")) { dismiss() }
                    .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink, compact: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(Palette.canvas)
    }
}
