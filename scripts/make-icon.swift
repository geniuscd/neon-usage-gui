// Draws the app icon and writes Resources/AppIcon.icns.
// Run from the repository root:  swift scripts/make-icon.swift
import AppKit

func render(_ pixels: Int) -> Data {
    let size = CGFloat(pixels)
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha
        )
    }

    // The standard macOS icon body: inset from the canvas, with a continuous-looking corner.
    let inset = size * 0.098
    let body = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let shape = CGPath(roundedRect: body, cornerWidth: body.width * 0.225, cornerHeight: body.width * 0.225, transform: nil)
    context.addPath(shape)
    context.clip()
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0x242424), color(0x0B0B0B)] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: []
    )

    // Plot area inside the body.
    let plot = body.insetBy(dx: body.width * 0.17, dy: body.width * 0.2)
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: plot.minX + x * plot.width, y: plot.minY + y * plot.height)
    }

    // Hairline grid.
    context.setStrokeColor(color(0xFFFFFF, 0.10))
    context.setLineWidth(max(1, size * 0.004))
    for step in 0...3 {
        let y = CGFloat(step) / 3
        context.move(to: point(0, y))
        context.addLine(to: point(1, y))
    }
    context.strokePath()

    func line(_ values: [CGFloat], _ hex: UInt32) {
        context.setStrokeColor(color(hex))
        context.setLineWidth(size * 0.045)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for (index, value) in values.enumerated() {
            let p = point(CGFloat(index) / CGFloat(values.count - 1), value)
            if index == 0 { context.move(to: p) } else { context.addLine(to: p) }
        }
        context.strokePath()
        // End dot with a ring in the background colour.
        let end = point(1, values.last!)
        let radius = size * 0.045
        context.setFillColor(color(0x161616))
        context.fillEllipse(in: CGRect(x: end.x - radius * 1.5, y: end.y - radius * 1.5, width: radius * 3, height: radius * 3))
        context.setFillColor(color(hex))
        context.fillEllipse(in: CGRect(x: end.x - radius, y: end.y - radius, width: radius * 2, height: radius * 2))
    }
    line([0.10, 0.16, 0.12, 0.24, 0.20, 0.30], 0xE76624) // a second project, lower
    line([0.22, 0.40, 0.34, 0.62, 0.56, 0.90], 0x338CED) // the project that is costing you

    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let fileManager = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NeonUsage.iconset")
try? fileManager.removeItem(at: iconset)
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try fileManager.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
try fileManager.createDirectory(atPath: "docs", withIntermediateDirectories: true)
try render(256).write(to: URL(fileURLWithPath: "docs/icon.png"))
print(tool.terminationStatus == 0 ? "wrote Resources/AppIcon.icns" : "iconutil failed")
