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
    // A sheet of paper, and on it the G of the name, bleeding down the page.
    let page = CGRect(x: s * 0.25, y: s * 0.17, width: s * 0.5, height: s * 0.66)
    NSColor.white.setFill(); page.fill()
    let g0 = Wordmark.letter, size = s * 0.5, box = g0.boundingBox
    let foot = page.minY + s * 0.44, left = page.midX - box.midX * size
    if n >= 32 { for (x, t) in [(0.26, 84), (0.72, 62), (0.49, 102)] as [(CGFloat, Int)] { Wordmark.trickle(t, x: left + (box.minX + box.width * x) * size, y: foot - size * 0.03, size: size * 1.35, floor: page.maxY - foot + size * 0.02) } }
    Wordmark.draw(at: CGPoint(x: left, y: foot), size: size, g0)
    try r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}
