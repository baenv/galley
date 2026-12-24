// Sets a note from the command line with the app's own code, to look at and to measure.
// press NOTE.md OUT  writes OUT.pdf, OUT.tex and OUT-1.png ...;  press NOTE.md --time  types into the note and times it;
// press NOTE.md OUT --caret BYTE  writes the pages as the app shows them with the caret there.
import AppKit

let args = CommandLine.arguments
guard args.count >= 3, let desk = Desk(fonts: Type.folder) else { print("usage: press NOTE.md OUT | --time"); exit(1) }
let source = try String(contentsOfFile: args[1], encoding: .utf8)

func png(_ s: Sheet, _ scale: CGFloat, _ look: Sheet.Look = .paper) -> CGImage {
    let w = Int(Sheet.size.width * scale), h = Int(Sheet.size.height * scale)
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(gray: look == .paper ? 1 : 0.04, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: scale, y: scale)
    s.draw(c, look) { _ in nil }
    return c.makeImage()!
}

if args[2] == "--time" {
    // Types a sentence into the middle of the note, one letter at a time, and draws the page it lands on.
    var text = Array(source), took: [Double] = [], set: [Double] = []
    let pages = desk.set(1, source)
    _ = png(desk.page(0), 2)
    let at = text.firstIndex(of: "\n").map { _ in text.count / 2 } ?? 0
    for (i, ch) in "Typing goes on while the page follows every single letter of it, and $x^2$ too. ".enumerated() {
        text.insert(ch, at: at + i)
        let s = String(text)
        let t0 = DispatchTime.now().uptimeNanoseconds
        let byte = s.utf8.count / 2
        let n = desk.show(1, Data(s.utf8), caret: byte)
        let facts = desk.facts, spot = desk.caret(byte)
        for p in 0..<n { _ = desk.extent(p) }
        if spot == nil { print("no caret") }
        let t1 = DispatchTime.now().uptimeNanoseconds
        _ = png(desk.page(spot?.page ?? 0), 2, .screen)
        let t2 = DispatchTime.now().uptimeNanoseconds
        set.append(Double(t1 - t0) / 1e6); took.append(Double(t2 - t0) / 1e6)
        _ = facts
    }
    took.sort(); set.sort()
    print(String(format: "%d pages, %d characters. engine: median %.2f ms, worst %.2f ms. with drawing: median %.2f ms, worst %.2f ms", pages, source.count, set[set.count / 2], set.last!, took[took.count / 2], took.last!))
    exit(0)
}
if args.count > 4, args[3] == "--caret", let at = Int(args[4]) {
    let n = desk.show(1, Data(source.utf8), caret: at < 0 ? nil : at)
    for i in 0..<n { try NSBitmapImageRep(cgImage: png(desk.page(i), 2, .screen)).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2] + "-\(i + 1).png")) }
    print(n, desk.caret(max(at, 0)) as Any)
    exit(0)
}
let n = desk.set(1, source)
let f = desk.facts
try pdf(desk, pages: n, title: f.title) { _ in nil }.write(to: URL(fileURLWithPath: args[2] + ".pdf"))
try desk.latex.write(toFile: args[2] + ".tex", atomically: true, encoding: .utf8)
for i in 0..<n {
    let r = NSBitmapImageRep(cgImage: png(desk.page(i), 2))
    try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2] + "-\(i + 1).png"))
}
print("\(n) pages, \(f.words) words, troubles: \(f.troubles.map(\.text))")
