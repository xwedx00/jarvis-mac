// Draws the icon: swift icon.swift <folder.iconset>
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data? {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
        let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    let size = CGFloat(pixels), middle = NSPoint(x: size / 2, y: size / 2)

    // The plate of a Mac icon leaves a tenth free on each side.
    let plate = NSRect(x: size * 0.1, y: size * 0.1, width: size * 0.8, height: size * 0.8)
    NSColor(deviceRed: 0.03, green: 0.05, blue: 0.08, alpha: 1).setFill()
    NSBezierPath(roundedRect: plate, xRadius: size * 0.18, yRadius: size * 0.18).fill()

    let light = NSColor(deviceRed: 0.45, green: 0.87, blue: 1, alpha: 1)
    NSGradient(starting: light.withAlphaComponent(0.55), ending: light.withAlphaComponent(0))?
        .draw(fromCenter: middle, radius: 0, toCenter: middle, radius: size * 0.34, options: [])
    func arc(_ radius: CGFloat, _ width: CGFloat, _ from: CGFloat, _ to: CGFloat, _ alpha: CGFloat) {
        let path = NSBezierPath()
        path.appendArc(withCenter: middle, radius: size * radius, startAngle: from, endAngle: to)
        path.lineWidth = size * width
        light.withAlphaComponent(alpha).setStroke()
        path.stroke()
    }
    for part in 0..<3 { arc(0.29, 0.022, CGFloat(part) * 120 + 8, CGFloat(part) * 120 + 104, 0.95) }
    arc(0.225, 0.008, 0, 360, 0.6)
    NSColor.white.setFill()
    let core = size * 0.085
    NSBezierPath(ovalIn: NSRect(x: middle.x - core, y: middle.y - core, width: core * 2, height: core * 2)).fill()
    context.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])
}

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try draw(points * scale)?.write(to: folder.appendingPathComponent(name))
    }
}
