// 生成应用图标 Resources/AppIcon.icns。
//
// 用法（在项目根目录）：
//   swift scripts/make-icon.swift            生成 Resources/AppIcon.icns
//   swift scripts/make-icon.swift <预览.png>  另外输出一张 512 像素的预览图
//
// 图形：靛蓝到蓝的渐变圆角方块，上面叠两张卡片，后一张写「文」，前一张写「A」，表示中英对照查词。
// 全部用代码画，不依赖外部素材。
import AppKit

func drawIcon(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024 // 按 1024 画布设计，等比缩放

    // 底板：macOS 图标的标准留白，内容区 824，圆角约 185
    let plate = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let platePath = NSBezierPath(roundedRect: plate, xRadius: 185 * s, yRadius: 185 * s)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 28 * s
    shadow.shadowOffset = NSSize(width: 0, height: -12 * s)
    shadow.set()
    NSColor(calibratedRed: 0.27, green: 0.35, blue: 0.95, alpha: 1).setFill()
    platePath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [NSColor(calibratedRed: 0.42, green: 0.36, blue: 0.98, alpha: 1),
                        NSColor(calibratedRed: 0.16, green: 0.52, blue: 0.98, alpha: 1)])!
        .draw(in: platePath, angle: -60)

    func card(_ rect: NSRect, fill: NSColor, glyph: String, font: NSFont, color: NSColor, shadowAlpha: CGFloat) {
        let path = NSBezierPath(roundedRect: rect, xRadius: 84 * s, yRadius: 84 * s)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(shadowAlpha)
        sh.shadowBlurRadius = 30 * s
        sh.shadowOffset = NSSize(width: 0, height: -10 * s)
        sh.set()
        fill.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        let text = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: color])
        let size = text.size()
        text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }

    // 后面的卡片：半透明白，写「文」
    card(NSRect(x: 452 * s, y: 236 * s, width: 372 * s, height: 372 * s),
         fill: NSColor.white.withAlphaComponent(0.28), glyph: "文",
         font: NSFont(name: "PingFangSC-Semibold", size: 230 * s) ?? .systemFont(ofSize: 230 * s, weight: .semibold),
         color: .white, shadowAlpha: 0)
    // 前面的卡片：实心白，写「A」
    card(NSRect(x: 200 * s, y: 416 * s, width: 372 * s, height: 372 * s),
         fill: .white, glyph: "A",
         font: .systemFont(ofSize: 268 * s, weight: .heavy),
         color: NSColor(calibratedRed: 0.30, green: 0.36, blue: 0.96, alpha: 1), shadowAlpha: 0.22)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "PNG 编码失败"])
    }
    try data.write(to: url)
}

let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let iconset = fm.temporaryDirectory.appendingPathComponent("TransPerfect-\(ProcessInfo.processInfo.processIdentifier).iconset")
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconset) }

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try writePNG(drawIcon(pixels: points * scale), to: iconset.appendingPathComponent(name))
}

let output = root.appendingPathComponent("Resources/AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    print("FAIL: iconutil 退出码 \(iconutil.terminationStatus)")
    exit(1)
}
print("已生成 \(output.path)")

if CommandLine.arguments.count > 1 {
    let preview = URL(fileURLWithPath: CommandLine.arguments[1])
    try writePNG(drawIcon(pixels: 512), to: preview)
    print("预览 \(preview.path)")
}
