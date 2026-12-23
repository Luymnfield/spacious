import AppKit
import SwiftUI

/// 重复文件: 一组一组列出内容完全一样的文件
struct DuplicatesView: View {
    @EnvironmentObject var dup: DuplicateStore
    @State private var selectMenuHover = false

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(icon: "doc.on.doc", title: L("重复文件"), desc: L("内容完全一样的文件。每组留下一份，其余移到废纸篓。")) {
                BigNumber(value: dup.scanned ? Scanner.bytes(dup.wasted) : "—",
                          sub: dup.scanned ? L("%@ 组重复", "\(dup.groups.count)") : " ")
            } bar: {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "info.circle").font(.system(size: 12.5))
                    Text(dup.keepOrder == .newest
                         ? L("只找个人文件夹里的文件（不含资源库、隐藏文件夹和照片图库）。默认保留最新那份，开发项目里的文件默认不勾选。")
                         : L("只找个人文件夹里的文件（不含资源库、隐藏文件夹和照片图库）。默认保留最早那份，开发项目里的文件默认不勾选。"))
                        .font(.system(size: 12.5)).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Palette.muted)
                Spacer(minLength: 12)
                Picker(L("保留"), selection: $dup.keepOrder) {
                    ForEach(DupKeepOrder.allCases) { Text($0.title).tag($0) }
                }
                .fixedSize()
                .accessibilityIdentifier("dup-keep-order")
                Picker(L("大于"), selection: $dup.minSizeMB) {
                    Text("1 MB").tag(1); Text("10 MB").tag(10); Text("100 MB").tag(100)
                }
                .fixedSize()
                Button { dup.scan() } label: { Label(dup.scanned ? L("重新查找") : L("开始查找"), systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(dup.scanning)
            }
            Hairline()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !dup.groups.isEmpty { footer }
        }
        .confirmationDialog(L("把重复的文件移到废纸篓？"), isPresented: $dup.pendingClean) {
            Button(L("移到废纸篓"), role: .destructive) { dup.clean() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            let base = L("共 %@ 个文件，%@。每组都会留下一份，需要时可以从废纸篓放回去。", "\(dup.selectedFiles.count)", "\(Scanner.bytes(dup.selectedSize))")
            let proj = dup.selectedProjectCount
            Text(proj > 0 ? base + "\n" + L("其中 %@ 个在开发项目里，删除后可能影响项目运行。", "\(proj)") : base)
        }
    }

    @ViewBuilder var content: some View {
        if dup.scanning {
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(L("正在比较文件内容，文件多时需要一两分钟…")).foregroundStyle(Palette.muted)
            }
        } else if !dup.scanned {
            VStack(spacing: 20) {
                CenterNote(icon: "doc.on.doc", title: L("查找重复文件"), text: L("先按大小筛选，再逐字节比较内容，只有完全一样的才算重复。"))
                Button { dup.scan() } label: { Label(L("开始查找"), systemImage: "magnifyingglass").frame(minWidth: 140) }
                    .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink))
                    .accessibilityIdentifier("dup-scan")
            }
        } else if dup.groups.isEmpty {
            CenterNote(icon: "checkmark.seal", title: L("很干净"), text: L("没有找到重复的文件"), color: Palette.gold)
        } else {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(dup.groups) { g in GroupCard(group: g) }
                }
                .padding(.horizontal, 24).padding(.vertical, 16)
                .overlayScrollers()
            }
            .opacity(dup.cleaning ? 0.5 : 1)
        }
    }

    var footer: some View {
        HStack(spacing: 10) {
            if dup.hasProjectFiles {
                HStack(spacing: 5) {
                    Text(L("全选"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Palette.text)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selectMenuHover ? Palette.cardHover : Palette.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 0.75))
                .shadow(color: .black.opacity(selectMenuHover ? 0.06 : 0.025), radius: selectMenuHover ? 4 : 1.5, y: 1)
                .overlay {
                    Menu {
                        Button(dup.keepOrder == .newest ? L("每组留最新（跳过开发项目）") : L("每组留最早（跳过开发项目）")) {
                            dup.selectAllButOne(includeProjects: false)
                        }
                        Button(dup.keepOrder == .newest ? L("每组留最新（含开发项目）") : L("每组留最早（含开发项目）")) {
                            dup.selectAllButOne(includeProjects: true)
                        }
                    } label: {
                        Rectangle().fill(Color.clear).contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .accessibilityLabel(L("全选"))
                    .accessibilityIdentifier("dup-select-all")
                }
                .animation(.easeOut(duration: 0.12), value: selectMenuHover)
                .onHover { selectMenuHover = $0 }
                .fixedSize()
            } else {
                Button(L("全选")) { dup.selectAllButOne(includeProjects: false) }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .accessibilityIdentifier("dup-select-all")
            }
            Button(L("全不选")) { dup.selectNone() }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
            Text(L("已选 %@ 个 · %@", "\(dup.selectedFiles.count)", "\(Scanner.bytes(dup.selectedSize))"))
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted).monospacedDigit()
                .padding(.leading, 4)
            Spacer()
            Text(L("移到废纸篓")).font(.system(size: 11.5)).foregroundStyle(Palette.muted.opacity(0.8))
            Button { dup.pendingClean = true } label: {
                Label(dup.cleaning ? L("正在清理…") : L("清理所选"), systemImage: "wand.and.stars")
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 112)
            }
            .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink))
            .disabled(dup.selectedFiles.isEmpty || dup.cleaning)
            .accessibilityIdentifier("dup-clean")
        }
        .padding(.horizontal, 30).padding(.vertical, 12)
        .actionBar()
    }
}

/// 一组重复文件
struct GroupCard: View {
    let group: DupGroup
    @EnvironmentObject var dup: DuplicateStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: IconCache.icon(group.files[0].url.path)).resizable().frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.files[0].url.lastPathComponent).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(L("%@ 份，每份 %@", "\(group.files.count)", "\(Scanner.bytes(group.size))"))
                        .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Palette.muted)
                }
                Spacer()
                if group.files.count > 1 {
                    let allOthersSelected = group.files.dropFirst().allSatisfy(\.selected)
                    Button {
                        if allOthersSelected { dup.deselectGroup(group.id) }
                        else { dup.selectGroupAllButOne(group.id) }
                    } label: {
                        Text(allOthersSelected ? L("全不选") : (dup.keepOrder == .newest ? L("留最新") : L("留最早")))
                    }
                    .buttonStyle(CompactPillButtonStyle())
                    .help(allOthersSelected
                          ? L("全不选")
                          : (dup.keepOrder == .newest
                             ? L("只勾选这一组里的其他副本（含开发项目里的），只留下最新的一份")
                             : L("只勾选这一组里的其他副本（含开发项目里的），只留下最早的一份")))
                }
                Text(L("可腾出 %@", "\(Scanner.bytes(group.wasted))"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Palette.display)
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            Hairline(subtle: true)
            VStack(spacing: 0) {
                ForEach(Array(group.files.enumerated()), id: \.element.id) { idx, f in
                    if idx > 0 { InsetDivider(leading: 42, trailing: 14) }
                    FileRow(groupID: group.id, file: f)
                }
            }
            .padding(4)
        }
        .card(radius: 14)
    }
}

struct FileRow: View {
    let groupID: String
    let file: DupFile
    @EnvironmentObject var dup: DuplicateStore
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { file.selected }, set: { _ in dup.toggle(groupID, file.id) }))
                .toggleStyle(.checkbox).labelsHidden()
            Text(Scanner.short(file.url.deletingLastPathComponent()))
                .font(.system(size: 12.5))
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(file.selected ? Palette.text : Palette.muted)
            Spacer(minLength: 8)
            Text(file.created, style: .date).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Palette.muted.opacity(0.8))
            if file.inProject { Badge(text: L("在开发项目里"), color: Palette.amber) }
            if !file.selected { Badge(text: L("保留"), color: Palette.ink) }
            Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless).help(L("在访达中显示")).opacity(hover ? 1 : 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(RowBackground(hover: hover))
        .contentShape(Rectangle())
        .onTapGesture { dup.toggle(groupID, file.id) }
        .onHover { hover = $0 }
    }
}
