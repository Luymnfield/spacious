import AppKit
import SwiftUI

/// 空间地图: 方块越大占的空间越多, 点文件夹进去看
struct DiskMapView: View {
    @EnvironmentObject var map: DiskMapStore
    @ObservedObject var info = SystemInfo.shared
    @State private var hovered: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(icon: "square.grid.2x2", title: L("空间地图"), desc: L("方块越大，占的空间越多。点文件夹进去看，右键可以在访达中显示。")) {
                BigNumber(value: map.nodes.isEmpty && map.loading ? "—" : Scanner.bytes(map.total),
                          sub: info.systemDisk.map { L("硬盘还剩 %@", "\(SystemInfo.size($0.free))") } ?? " ")
            } bar: {
                breadcrumb
                Spacer(minLength: 12)
                Button { map.refresh() } label: { Label(L("重新计算"), systemImage: "arrow.clockwise") }
                    .buttonStyle(SecondaryActionButtonStyle(compact: true))
                    .disabled(map.loading)
            }
            Hairline()
            HStack(spacing: 0) {
                treemap.padding(16)
                Hairline()
                list.frame(width: 312)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if map.loading {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.large)
                        Text(L("正在计算大小…")).foregroundStyle(Palette.muted)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.hairline, lineWidth: 0.75))
                }
            }
        }
        .onAppear { map.start() }
        .confirmationDialog(map.pendingTrash.map { L("把「%@」移到废纸篓？", "\($0.name)") } ?? "",
                            isPresented: Binding(get: { map.pendingTrash != nil }, set: { if !$0 { map.pendingTrash = nil } }),
                            presenting: map.pendingTrash) { n in
            Button(L("移到废纸篓"), role: .destructive) { map.trash(n) }
            Button(L("取消"), role: .cancel) {}
        } message: { n in
            Text(L("%@，需要时可以从废纸篓放回去。", "\(Scanner.bytes(n.size))"))
        }
    }

    /// 个人文件夹 › 文稿 › …
    var breadcrumb: some View {
        HStack(spacing: 6) {
            ForEach(Array(map.trail.enumerated()), id: \.offset) { i, url in
                if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary) }
                Button { map.back(to: i) } label: {
                    HStack(spacing: 4) {
                        if i == 0 { Image(systemName: "house.fill").font(.system(size: 11)) }
                        Text(i == 0 ? L("个人文件夹") : FileManager.default.displayName(atPath: url.path))
                    }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12.5, weight: i == map.trail.count - 1 ? .semibold : .regular))
                .foregroundStyle(i == map.trail.count - 1 ? Palette.text : Palette.muted)
                .lineLimit(1)
                .disabled(i == map.trail.count - 1)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .well(radius: 8)
    }

    var treemap: some View {
        let shown = DiskMap.forMap(map.nodes)
        return GeometryReader { geo in
            let rects = DiskMap.layout(shown.map { Double($0.size) }, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, n in
                    Tile(node: n, color: tileColor(n, i), hovered: hovered == n.id, total: map.total)
                        .frame(width: max(0, rects[i].width - 4), height: max(0, rects[i].height - 4))
                        .offset(x: rects[i].minX, y: rects[i].minY)
                        .onHover { hovered = $0 ? n.id : (hovered == n.id ? nil : hovered) }
                        .onTapGesture { map.open(n) }
                        .contextMenu { menu(n) }
                }
            }
        }
    }

    var list: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(map.nodes.prefix(200).enumerated()), id: \.element.id) { idx, n in
                    if idx > 0 { InsetDivider(leading: 38, trailing: 10) }
                    Button { map.open(n) } label: {
                        HStack(spacing: 9) {
                            Image(nsImage: IconCache.icon(n.url.path)).resizable().frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(n.name).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    Text(Scanner.bytes(n.size)).font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(Palette.muted)
                                }
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Palette.hairline)
                                        Capsule().fill(Color.toolula.opacity(0.8))
                                            .frame(width: max(3, g.size.width * CGFloat(Double(n.size) / Double(max(map.total, 1)))))
                                    }
                                }
                                .frame(height: 4)
                            }
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).opacity(n.isDir ? 1 : 0)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RowBackground(hover: hovered == n.id))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .onHover { hovered = $0 ? n.id : (hovered == n.id ? nil : hovered) }
                    .contextMenu { menu(n) }
                    .accessibilityIdentifier("map-row-" + n.url.lastPathComponent)
                }
            }
            .padding(8)
            .overlayScrollers()
        }
        .background(Palette.column)
    }

    @ViewBuilder func menu(_ n: MapNode) -> some View {
        if n.others == 0 {
            if n.isDir { Button(L("打开")) { map.open(n) } }
            Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([n.url]) }
            if map.canTrash(n) {
                Divider()
                Button(L("移到废纸篓…")) { map.pendingTrash = n }
            }
        }
    }

    static let palette: [Color] = [
        Palette.ink, Palette.gold,
        Palette.adaptive(0x6F86A8, 0x8197BB), Palette.adaptive(0x9C815E, 0xBCA27F), Palette.adaptive(0x4E6C7A, 0x6A8A99),
        Palette.adaptive(0x8C6F8E, 0xA488A6), Palette.adaptive(0x748764, 0x93A582), Palette.adaptive(0xA67358, 0xC4927A),
        Palette.adaptive(0x5C6B8A, 0x7887A6), Palette.adaptive(0xA48B66, 0xC4AD89),
    ]
    func tileColor(_ n: MapNode, _ i: Int) -> Color {
        if n.others > 0 { return Palette.adaptive(0x8C877E, 0x565B64) }
        if !n.isDir { return Palette.adaptive(0x7B7770, 0x646973) }
        return Self.palette[i % Self.palette.count]
    }
}

/// 地图上的一块
struct Tile: View {
    let node: MapNode
    let color: Color
    let hovered: Bool
    let total: Int64

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                shape.fill(
                    LinearGradient(
                        colors: [
                            color.opacity(hovered ? 0.98 : 0.90),
                            color.opacity(hovered ? 0.88 : 0.78),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(hovered ? 0.72 : 0.24),
                            Color.white.opacity(hovered ? 0.45 : 0.08),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: hovered ? 1.5 : 0.75
                )
                if g.size.width > 56 && g.size.height > 30 {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            if node.isDir { Image(systemName: "folder.fill").font(.system(size: 10)) }
                            Text(node.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        }
                        if g.size.height > 46 {
                            Text(Scanner.bytes(node.size)).font(.system(size: 11, weight: .medium)).monospacedDigit().opacity(0.92)
                        }
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.28), radius: 1.5, y: 0.5)
                    .padding(8)
                }
            }
        }
        .contentShape(Rectangle())
        .help("\(node.name) · \(Scanner.bytes(node.size)) · \(String(format: "%.1f%%", Double(node.size) / Double(max(total, 1)) * 100))")
        .accessibilityElement()
        .accessibilityLabel("\(node.name) \(Scanner.bytes(node.size))")
        .accessibilityIdentifier("map-tile-" + node.url.lastPathComponent)
        .accessibilityAddTraits(.isButton)
    }
}
