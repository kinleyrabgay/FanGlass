import AppKit
// usage: swift make-icon.swift <output.iconset>
let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let px = points * scale, s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let body = NSRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * 0.1, dy: s * 0.1)
    NSGradient(starting: NSColor(red: 0.35, green: 0.85, blue: 0.95, alpha: 1),
               ending: NSColor(red: 0.12, green: 0.25, blue: 0.7, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18), angle: -60)
    let r = s * 0.3
    for i in 0..<7 {
        let blade = NSBezierPath()
        blade.move(to: NSPoint(x: -r * 0.04, y: r * 0.2))
        blade.curve(to: NSPoint(x: r * 0.5, y: r * 0.84),
                    controlPoint1: NSPoint(x: -r * 0.2, y: r * 0.6), controlPoint2: NSPoint(x: r * 0.1, y: r))
        blade.curve(to: NSPoint(x: r * 0.12, y: r * 0.16),
                    controlPoint1: NSPoint(x: r * 0.34, y: r * 0.66), controlPoint2: NSPoint(x: r * 0.12, y: r * 0.5))
        blade.close()
        let t = NSAffineTransform()
        t.translateX(by: s / 2, yBy: s / 2)
        t.rotate(byDegrees: CGFloat(i) * 360 / 7)
        NSColor.white.withAlphaComponent(0.92).setFill()
        t.transform(blade).fill()
    }
    NSBezierPath(ovalIn: NSRect(x: s / 2 - r * 0.2, y: s / 2 - r * 0.2, width: r * 0.4, height: r * 0.4)).fill()
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
}
