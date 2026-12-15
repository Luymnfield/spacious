import SwiftUI

/// 「清理」页面: 左边是所有清理类别, 右边是选中类别的详情
struct CleanView: View {
    let kind: CategoryKind
    @EnvironmentObject var store: CleanerStore
    @State private var showChanges = false

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: 248)
            Hairline()
            CategoryView(kind: kind).id(kind)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var list: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(CategoryKind.allCases) { k in
                        Button { store.section = .category(k) } label: {
                            CategoryListRow(kind: k, state: store.state(k), selected: k == kind)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .accessibilityLabel(k.longTitle)
                        .accessibilityIdentifier("cat-" + k.rawValue)
                    }
                }
                .padding(8)
                .overlayScrollers()
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Text(L("可清理")).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
                    Button { showChanges = true } label: {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.tint.opacity(0.75)))
                    }
                    .buttonStyle(.plain)
                    .help(L("变化：这周涨得最多的、清理后又长回来的"))
                    .accessibilityIdentifier("changes")
                    Spacer(minLength: 4)
                    Text(Scanner.bytes(store.junkTotal))
                        .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(Palette.display)
                }
                Button { store.scan(CategoryKind.full) } label: {
                    Label(L("全面扫描"), systemImage: "arrow.clockwise")
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryActionButtonStyle(compact: true))
                .disabled(store.isScanning)
                // 「我要腾出 20 GB」: 自动勾选代价最小的一组
                Menu {
                    ForEach([5, 10, 20, 50, 100], id: \.self) { gb in
                        Button(L("腾出 %@ GB", "\(gb)")) { store.selectToFree(Int64(gb) * 1_000_000_000) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gauge.with.dots.needle.33percent")
                        Text(L("腾出空间…")).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.muted)
                    }
                }
                .secondaryMenuChrome(compact: true, fullWidth: true)
                .disabled(store.isScanning)
                .help(L("选一个大小，自动勾选删了代价最小的一组：先选会自动重新生成的，不够再加别的。只勾选，不会马上删除"))
                .accessibilityIdentifier("free-up")
                if store.selectedCount > 0 {
                    Button { store.requestClean(CategoryKind.allCases) } label: {
                        Text(L("清理所选 %@", "\(Scanner.bytes(store.selectedTotal))"))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .monospacedDigit()
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryActionButtonStyle(tint: Palette.ink, compact: true))
                    .disabled(store.cleaning)
                }
            }
            .padding(14)
            .overlay(alignment: .top) { Hairline() }
        }
        .background(Palette.column)
        .sheet(isPresented: $showChanges) { ChangesView().environmentObject(store) }
    }
}

/// 清理类别列表里的一行: 图标 + 名字 + 大小
struct CategoryListRow: View {
    let kind: CategoryKind
    let state: CategoryState
    let selected: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: kind.icon)
                .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Palette.ink : Palette.muted)
                .frame(width: 20)
            Text(kind.longTitle).font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Palette.text : Palette.text.opacity(0.88))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            trailing
        }
        .padding(.horizontal, 10).padding(.vertical, 8.5)
        .background(RowBackground(selected: selected, hover: hover))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.12), value: hover)
    }

    @ViewBuilder var trailing: some View {
        if state.scanning {
            ProgressView().controlSize(.mini)
        } else if state.error != nil {
            Image(systemName: "lock").font(.caption).foregroundStyle(.orange)
        } else if !state.scanned {
            Text(L("未扫描")).font(.caption).foregroundStyle(.tertiary)
        } else {
            Text(state.total > 0 ? Scanner.bytes(state.total) : L("很干净")).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                .foregroundStyle(state.total > 0 ? Palette.muted : Palette.gold)
        }
    }
}
