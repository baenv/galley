// Draws the app's icon with marrow's ink: icon OUT.iconset
import AppKit

Face.load(URL(fileURLWithPath: "fonts"))
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let n = points * scale, s = CGFloat(n)
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: r)!
    let c = g.cgContext
    c.translateBy(x: 0, y: s); c.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    let tile = CGRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    Ink.ground.setFill()
    NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18).fill()
    // A sheet of paper, and on it a bold G torn out of blood.
    let page = CGRect(x: s * 0.27, y: s * 0.19, width: s * 0.46, height: s * 0.62)
    NSColor.white.setFill(); page.fill()
    if n >= 32 {
        Ink.line.withAlphaComponent(0.35).setFill()
        for i in 0..<3 { CGRect(x: page.minX + s * 0.06, y: page.maxY - s * (0.17 - CGFloat(i) * 0.045), width: page.width - s * (i == 2 ? 0.24 : 0.12), height: max(1, s * 0.012)).fill() }
    }
    let t = "G".ink(Ink.accent, Face.torn(s * 0.44)), size = t.size()
    t.draw(at: CGPoint(x: page.midX - size.width / 2, y: page.minY + s * 0.215 - size.height / 2))
    try r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}
