// Draws the app's icon, the logo on a dark tile: icon LOGO.svg OUT.iconset
import AppKit

let logo = NSImage(contentsOfFile: CommandLine.arguments[1])!, out = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let n = points * scale, s = CGFloat(n)
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)!
    NSColor(srgbRed: 10 / 255, green: 10 / 255, blue: 10 / 255, alpha: 1).setFill()
    NSBezierPath(roundedRect: CGRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804), xRadius: s * 0.18, yRadius: s * 0.18).fill()
    logo.draw(in: CGRect(x: s * 0.17, y: s * 0.163, width: s * 0.66, height: s * 0.66))
    try r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
}
