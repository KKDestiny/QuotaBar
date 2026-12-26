// 生成应用图标：暖橙→玫红渐变圆角方块 + 白色额度仪表环 + 百分比符号
// 与另一个系统监控小组件（深蓝底三色条）刻意区分开
// 用法: swift Scripts/make-icon.swift  → 输出 Resources/AppIcon.iconset/
import AppKit

let outputDir = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Resources/AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func drawIcon(_ ctx: CGContext, size: CGFloat) {
    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let inset = size * 0.09
    let body = rect.insetBy(dx: inset, dy: inset)
    let radius = size * 0.225
    let path = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
    let scale = size / 1024

    ctx.saveGState()
    path.addClip()

    // 背景：暖橙 → 珊瑚 → 玫红（左上亮、右下深）
    let gradient = NSGradient(colors: [color(0xFFC247), color(0xFF8A3D), color(0xF43F6B)], atLocations: [0.0, 0.5, 1.0], colorSpace: .sRGB)!
    gradient.draw(in: path, angle: -55)

    // 顶部柔和高光
    let glow = NSGradient(colors: [color(0xFFFFFF, 0.24), color(0xFFFFFF, 0.0)])!
    glow.draw(in: NSBezierPath(rect: CGRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2)), angle: 90)

    // 额度仪表环：底环 + 进度弧（顶部偏右留缺口）
    let center = NSPoint(x: body.midX, y: body.midY)
    let ringRadius = 236 * scale
    let ringWidth = 92 * scale

    let track = NSBezierPath()
    track.appendArc(withCenter: center, radius: ringRadius, startAngle: 0, endAngle: 360)
    track.lineWidth = ringWidth
    color(0xFFFFFF, 0.24).setStroke()
    track.stroke()

    let arc = NSBezierPath()
    arc.appendArc(withCenter: center, radius: ringRadius, startAngle: 78, endAngle: 378, clockwise: false)
    arc.lineWidth = ringWidth
    arc.lineCapStyle = .round
    color(0xFFFDF8).setStroke()
    arc.stroke()

    // 弧末端的圆点强调「当前用量」
    let endAngle = 378.0 * .pi / 180.0
    let dotR = 46 * scale
    let dotCenter = NSPoint(x: center.x + cos(endAngle) * ringRadius, y: center.y + sin(endAngle) * ringRadius)
    color(0xFFFFFF).setFill()
    NSBezierPath(ovalIn: NSRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2)).fill()
    color(0xFF8A3D).setFill()
    let innerDotR = 18 * scale
    NSBezierPath(ovalIn: NSRect(x: dotCenter.x - innerDotR, y: dotCenter.y - innerDotR, width: innerDotR * 2, height: innerDotR * 2)).fill()

    // 中央百分比符号（几何绘制，缩到 16px 仍清晰）
    let white = color(0xFFFDF8)
    white.setStroke()
    let c1 = NSPoint(x: center.x - 78 * scale, y: center.y + 74 * scale)
    let c2 = NSPoint(x: center.x + 78 * scale, y: center.y - 74 * scale)
    let pr = 43 * scale
    let pw = 34 * scale
    for c in [c1, c2] {
        let ring = NSBezierPath(ovalIn: NSRect(x: c.x - pr, y: c.y - pr, width: pr * 2, height: pr * 2))
        ring.lineWidth = pw
        ring.stroke()
    }
    let slash = NSBezierPath()
    slash.move(to: NSPoint(x: center.x - 92 * scale, y: center.y - 96 * scale))
    slash.line(to: NSPoint(x: center.x + 92 * scale, y: center.y + 96 * scale))
    slash.lineWidth = 38 * scale
    slash.lineCapStyle = .round
    slash.stroke()

    ctx.restoreGState()
}

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    drawIcon(ctx.cgContext, size: CGFloat(pixels))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for entry in entries {
    let url = URL(fileURLWithPath: outputDir).appendingPathComponent("\(entry.name).png")
    try! render(pixels: entry.pixels).write(to: url)
}
print("iconset written to \(outputDir)")
