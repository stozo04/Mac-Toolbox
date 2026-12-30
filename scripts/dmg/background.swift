import AppKit

let file = URL(fileURLWithPath: CommandLine.arguments[1])
let width = CGFloat(Int(CommandLine.arguments[2])!)
let height = CGFloat(Int(CommandLine.arguments[3])!)
let center = width / 2
let arrowY = height - CGFloat(Int(CommandLine.arguments[4])!)
let bounds = NSRect(x: 0, y: 0, width: width, height: height)

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func glow(_ rgb: Int, _ opacity: CGFloat, at point: NSPoint, radius: CGFloat) {
    NSGradient(starting: color(rgb, opacity), ending: color(rgb, 0))!
        .draw(fromCenter: point, radius: 0, toCenter: point, radius: radius, options: [])
}

func sweep(_ path: NSBezierPath, from: NSPoint, to: NSPoint, tint: Int) {
    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [color(tint, 0.8), color(tint, 0.2), color(tint, 0)])!
        .draw(from: from, to: to, options: [.drawsBeforeStartingLocation])
    NSGraphicsContext.restoreGraphicsState()
    color(0xBCEEFF, 0.28).setStroke()
    path.lineWidth = 0.8
    path.stroke()
}

func text(_ title: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, tint: NSColor) {
    let label = NSAttributedString(string: title, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: tint
    ])
    label.draw(at: NSPoint(x: (center - label.size().width / 2).rounded(), y: height - y - label.size().height))
}

func draw() {
    NSGradient(colors: [color(0xD4E9FF), color(0xE8F3FF), color(0xABCFFC), color(0x285AC6), color(0x152E65), color(0x142040)])!
        .draw(in: bounds, angle: 90)
    glow(0x146AF2, 0.58, at: NSPoint(x: 80, y: height), radius: 345)
    glow(0x6354FE, 0.44, at: NSPoint(x: width, y: height - 82), radius: 330)
    let left = NSBezierPath()
    left.move(to: NSPoint(x: -10, y: 203))
    left.curve(to: NSPoint(x: 215, y: height + 8), controlPoint1: NSPoint(x: 89, y: 228),
               controlPoint2: NSPoint(x: 100, y: 345))
    left.line(to: NSPoint(x: -10, y: height + 8))
    sweep(left, from: NSPoint(x: 89, y: 272), to: NSPoint(x: 24, y: height), tint: 0x37B2FF)
    let bottom = NSBezierPath()
    bottom.move(to: NSPoint(x: -5, y: 96))
    bottom.curve(to: NSPoint(x: width + 5, y: 149), controlPoint1: NSPoint(x: 168, y: -12),
                 controlPoint2: NSPoint(x: 482, y: -24))
    bottom.line(to: NSPoint(x: width + 5, y: -5))
    bottom.line(to: NSPoint(x: -5, y: -5))
    sweep(bottom, from: NSPoint(x: width - 41, y: 92), to: NSPoint(x: width + 14, y: 12), tint: 0x7EACFF)
    text("Install Mac Toolbox", y: 39, size: 32, weight: .bold, tint: .white)
    text("Drag Mac Toolbox to the Applications folder.", y: 85, size: 16, weight: .regular, tint: color(0xDFEBFF))
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: center - 42, y: arrowY))
    arrow.line(to: NSPoint(x: center + 42, y: arrowY))
    arrow.move(to: NSPoint(x: center + 20, y: arrowY + 22))
    arrow.line(to: NSPoint(x: center + 42, y: arrowY))
    arrow.line(to: NSPoint(x: center + 20, y: arrowY - 22))
    arrow.lineWidth = 6
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    color(0x16346C).setStroke()
    arrow.stroke()
}

let image = NSImage(size: bounds.size)
for scale in [1, 2] {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width) * scale, pixelsHigh: Int(height) * scale,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    draw()
    NSGraphicsContext.restoreGraphicsState()
    bitmap.size = bounds.size
    image.addRepresentation(bitmap)
}
try image.tiffRepresentation(using: .lzw, factor: 1)!.write(to: file)
