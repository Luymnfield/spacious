// 生成 Spacious 的图标 (墨蓝香槟): 象牙白圆角方块上, 一个被「修剪」掉一段的墨蓝圆环,
// 缺口处一颗香槟金小圆点 —— 硬盘空出了一块.
// 用法: swift scripts/make_icon.swift Resources
//   生成 Resources/toolula_trim_icon.png 和 Resources/AppIcon.icns
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func hex(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: a)
}

func draw(_ S: Int) -> CGImage {
    let c = CGContext(data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S * 4, space: cs,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(S) / 1024
    c.scaleBy(x: k, y: k)
    // macOS 图标的网格: 824×824 的圆角方块, 四周留 100
    let box = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: box, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // 一点点投影, 让它在 Dock 里立起来
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: hex(0x141B2B, 0.30))
    c.addPath(shape); c.setFillColor(hex(0xF6F2EA)); c.fillPath()
    c.restoreGState()

    // 底: 从上到下非常轻的暖白 → 雾绿
    c.saveGState()
    c.addPath(shape); c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: cs, colors: [hex(0xFCFAF5), hex(0xEAE3D7)] as CFArray, locations: [0, 1])!,
                         start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // 顶部一道很淡的高光
    c.drawRadialGradient(CGGradient(colorsSpace: cs, colors: [hex(0xFFFFFF, 0.7), hex(0xFFFFFF, 0)] as CFArray, locations: nil)!,
                         startCenter: CGPoint(x: 512, y: 980), startRadius: 0, endCenter: CGPoint(x: 512, y: 980), endRadius: 620, options: [])
    c.restoreGState()
    // 细边
    c.addPath(CGPath(roundedRect: box.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 185, cornerHeight: 185, transform: nil))
    c.setStrokeColor(hex(0x1C2436, 0.10)); c.setLineWidth(3); c.strokePath()

    // 圆环: 缺口在右上
    let center = CGPoint(x: 512, y: 506)
    let r: CGFloat = 214, w: CGFloat = 92
    let gapStart: CGFloat = 20 * .pi / 180     // 缺口从 20° 开始
    let gapEnd: CGFloat = 92 * .pi / 180       // 到 92°
    let ring = CGMutablePath()
    ring.addArc(center: center, radius: r, startAngle: gapEnd, endAngle: gapStart + 2 * .pi, clockwise: false)
    // 圆环本身: 墨蓝, 上亮下暗一点点
    c.saveGState()
    c.addPath(ring.copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 10))
    c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: cs, colors: [hex(0x2E3A55), hex(0x131A29)] as CFArray, locations: nil)!,
                         start: CGPoint(x: 300, y: 760), end: CGPoint(x: 720, y: 250), options: [])
    c.restoreGState()

    // 香槟金圆点: 缺口中间, 往外飞出去一点 (带一点金属感的渐变)
    let mid = (gapStart + gapEnd) / 2
    let dot = CGPoint(x: center.x + cos(mid) * (r + 26), y: center.y + sin(mid) * (r + 26))
    let dr: CGFloat = 50
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: hex(0x8A6A3E, 0.35))
    c.addEllipse(in: CGRect(x: dot.x - dr, y: dot.y - dr, width: dr * 2, height: dr * 2))
    c.setFillColor(hex(0xC6A272)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addEllipse(in: CGRect(x: dot.x - dr, y: dot.y - dr, width: dr * 2, height: dr * 2))
    c.clip()
    c.drawLinearGradient(CGGradient(colorsSpace: cs, colors: [hex(0xE6CDA2), hex(0xB48C59)] as CFArray, locations: nil)!,
                         start: CGPoint(x: dot.x - dr, y: dot.y + dr), end: CGPoint(x: dot.x + dr, y: dot.y - dr), options: [])
    c.restoreGState()
    return c.makeImage()!
}

func png(_ img: CGImage, _ path: String) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

png(draw(1024), outDir + "/toolula_trim_icon.png")
let set = NSTemporaryDirectory() + "TrimIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    png(draw(s), "\(set)/icon_\(s)x\(s).png")
    png(draw(s * 2), "\(set)/icon_\(s)x\(s)@2x.png")
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", outDir + "/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "图标已生成" : "iconutil 失败")
