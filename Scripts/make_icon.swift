import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let body = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    let path = NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow()
    sh.shadowColor = NSColor.black.withAlphaComponent(0.3)
    sh.shadowBlurRadius = s * 0.025
    sh.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    sh.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    let grad = NSGradient(colors: [NSColor(calibratedRed: 0.36, green: 0.42, blue: 0.98, alpha: 1),
                                   NSColor(calibratedRed: 0.72, green: 0.32, blue: 0.92, alpha: 1),
                                   NSColor(calibratedRed: 0.98, green: 0.46, blue: 0.56, alpha: 1)])!
    grad.draw(in: path, angle: -55)

    let colors: [NSColor] = [.white]
    let inner = body.insetBy(dx: s * 0.13, dy: s * 0.13)
    let cell = inner.width / 3
    let tile = cell * 0.7
    for r in 0..<3 {
        for c in 0..<3 {
            let x = inner.minX + CGFloat(c) * cell + (cell - tile) / 2
            let y = inner.minY + CGFloat(r) * cell + (cell - tile) / 2
            let t = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: tile, height: tile), xRadius: tile * 0.26, yRadius: tile * 0.26)
            colors[0].withAlphaComponent(0.92).setFill()
            t.fill()
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
print("Иконки записаны в \(out)")
