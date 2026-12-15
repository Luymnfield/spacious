import AppKit
import SwiftUI

/// 系统维护: 仅允许固定白名单命令, 运行前展示完整命令并确认
struct MaintenanceView: View {
    @EnvironmentObject var maint: MaintenanceStore

    var body: some View {
        let tasks = Maintenance.tasks
        let adminCount = tasks.filter(\.requiresAdmin).count
        VStack(spacing: 0) {
            PageHeader(icon: "wrench.and.screwdriver",
                       title: L("系统维护"),
                       desc: L("用固定的系统命令刷新服务与缓存，解决网络解析慢、预览空白或打开方式重复问题。")) {
                BigNumber(value: "\(tasks.count)", sub: L("%@ 项需管理员权限", "\(adminCount)"))
            } bar: {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "lock.shield").font(.system(size: 12.5)).foregroundStyle(Palette.ink)
                    Text(L("仅运行内置白名单命令，执行前会明确展示命令内容；不接受自定义脚本。"))
                        .font(.system(size: 12.5)).foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(MaintenanceTask.Group.allCases, id: \.self) { group in
                        let list = tasks.filter { $0.group == group }
                        if !list.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .center, spacing: 8) {
                                    Text(group.title).font(.system(size: 15, weight: .semibold)).tracking(-0.2)
                                    Text("\(list.count)")
                                        .font(.system(size: 11.5, weight: .semibold, design: .rounded)).monospacedDigit()
                                        .foregroundStyle(Palette.muted)
                                        .padding(.horizontal, 7).padding(.vertical, 1.5)
                                        .background(Capsule().fill(Palette.tint))
                                }
                                .padding(.horizontal, 4)
                                VStack(spacing: 0) {
                                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, task in
                                        if idx > 0 { InsetDivider(leading: 54, trailing: 14) }
                                        MaintenanceRow(task: task)
                                    }
                                }
                                .padding(6)
                                .card(radius: 14)
                            }
                        }
                    }
                }
                .padding(.horizontal, 30).padding(.vertical, 20)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
                .overlayScrollers()
            }
        }
        .confirmationDialog(maint.pendingTask.map { L("运行「%@」？", "\($0.title)") } ?? "",
                            isPresented: Binding(get: { maint.pendingTask != nil }, set: { if !$0 { maint.pendingTask = nil } }),
                            presenting: maint.pendingTask) { task in
            Button(task.requiresAdmin ? L("授权并运行") : L("运行")) { maint.execute(task) }
            Button(L("取消"), role: .cancel) {}
        } message: { task in
            Text(L("%@\n\n将运行以下命令：\n%@", task.detail, task.commandPreview))
        }
    }
}

struct MaintenanceRow: View {
    let task: MaintenanceTask
    @EnvironmentObject var maint: MaintenanceStore
    @State private var hover = false

    private var isBusy: Bool { maint.busyIDs.contains(task.id) }
    private var doneAt: Date? { maint.completedAt[task.id] }
    private var errorText: String? { maint.lastError[task.id] }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconBadge(icon: task.icon, size: 36)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(task.title).font(.system(size: 13.5, weight: .semibold))
                    if task.requiresAdmin {
                        Badge(text: L("需要管理员密码"), color: Palette.amber)
                    }
                    if let doneAt {
                        Badge(text: L("已于 %@ 完成", Self.timeFmt.string(from: doneAt)), color: .green)
                    }
                }
                Text(task.detail)
                    .font(.system(size: 12)).foregroundStyle(Palette.muted)
                    .lineSpacing(1.4).fixedSize(horizontal: false, vertical: true)
                Text(task.shellPreview)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Palette.text.opacity(0.8))
                    .textSelection(.enabled)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .well(radius: 8)
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 11.5)).foregroundStyle(Palette.rust)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 6) {
                if isBusy {
                    ProgressView().controlSize(.small).frame(width: 68, height: 28)
                } else {
                    Button(L("运行")) { maint.pendingTask = task }
                        .buttonStyle(SecondaryActionButtonStyle(compact: true))
                        .accessibilityIdentifier("maint-run-" + task.id)
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .background(RowBackground(hover: hover))
        .onHover { hover = $0 }
        .contextMenu {
            Button(L("拷贝命令")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(task.shellPreview, forType: .string)
            }
        }
    }

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        return f
    }()
}
