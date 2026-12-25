import AppKit

/// The faces a page is set in, in the engine's order (engine/face.blood).
enum Type {
    static let files = ["lmroman10-regular", "lmroman10-italic", "lmroman10-bold", "lmroman10-bolditalic", "lmmono10-regular", "lmroman12-bold", "lmroman17-regular", "lmroman12-regular", "lmroman9-regular", "lmroman8-regular", "latinmodern-math"]
    static let system: UInt8 = 31
    static var folder = URL(fileURLWithPath: "fonts")
    private static var faces: [CGFont?] = files.map { name in CGDataProvider(url: folder.appendingPathComponent(name + ".otf") as CFURL).flatMap { CGFont($0) } }
    private static var made: [Int: CTFont] = [:]

    static func font(_ face: UInt8, _ size: Float) -> CTFont? {
        let key = Int(face) << 32 | Int(size.bitPattern)
        if let f = made[key] { return f }
        guard Int(face) < faces.count, let g = faces[Int(face)] else { return nil }
        let f = CTFontCreateWithGraphicsFont(g, CGFloat(size), nil, nil)
        made[key] = f
        return f
    }
}

/// A set page, read from the engine's bytes (engine/sheet.blood). Places are TeX points from the top left.
struct Sheet {
    static let size = CGSize(width: 597.508, height: 845.047)
    /// One TeX point in PDF points.
    static let point: CGFloat = 72 / 72.27

    struct Run { let face: UInt8, tone: UInt8, size: Float, glyphs: [UInt32], places: [CGPoint] }
    struct Bar { let box: CGRect, tone: UInt8 }
    struct Zone { let box: CGRect, link: Int }
    struct Picture { let box: CGRect, name: String }
    var runs: [Run] = [], bars: [Bar] = [], zones: [Zone] = [], pictures: [Picture] = []
    /// Where the text starts and ends.
    var top: CGFloat = 0, bottom: CGFloat = 0

    init(_ d: Data) {
        guard d.count >= 24 else { return }
        d.withUnsafeBytes { p in
            var at = 0
            func u32() -> UInt32 { defer { at += 4 }; return p.loadUnaligned(fromByteOffset: at, as: UInt32.self) }
            func f32() -> CGFloat { CGFloat(Float(bitPattern: u32())) }
            func box() -> CGRect { let x = f32(), y = f32(), w = f32(), h = f32(); return CGRect(x: x, y: y, width: w, height: h) }
            let n = (0..<4).map { _ in Int(u32()) }
            (top, bottom) = (f32(), f32())
            runs.reserveCapacity(n[0])
            for _ in 0..<n[0] {
                let head = u32(), size = Float(bitPattern: u32()), y = f32(), count = Int(u32())
                let glyphs = (0..<count).map { _ in u32() }
                let places = (0..<count).map { _ in CGPoint(x: f32(), y: -y) }
                runs.append(Run(face: UInt8(head & 0xFF), tone: UInt8(head >> 8 & 0xFF), size: size, glyphs: glyphs, places: places))
            }
            for _ in 0..<n[1] { let b = box(); bars.append(Bar(box: b, tone: UInt8(u32()))) }
            for _ in 0..<n[2] { let b = box(); zones.append(Zone(box: b, link: Int(u32()))) }
            for _ in 0..<n[3] {
                let b = box(), count = Int(u32())
                pictures.append(Picture(box: b, name: String(decoding: p[at..<at + count], as: UTF8.self)))
                at += (count + 3) & ~3
            }
        }
    }

    /// Light ink on the dark ground of the app, or black on white paper.
    enum Look { case screen, paper }

    private static func ink(_ n: Int) -> CGColor { CGColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1) }
    /// Text, web address, link, found link, link to no note, mistake, source, marks, secret.
    private static let tones: [CGColor] = [0xE4E4E4, 0xFF9AA8, 0xFF4057, 0xE4E4E4, 0xA2A2A2, 0xFF4057, 0xD0D0D0, 0x808080, 0xFF9AA8].map(ink)
    private static let edge = ink(0x606060)
    private static let black = CGColor(gray: 0, alpha: 1)

    /// Draws the page into a context whose origin is the page's top left corner, y up, in TeX points.
    func draw(_ c: CGContext, _ look: Look, picture: (String) -> CGImage?) {
        c.setShouldSmoothFonts(false)
        func ink(_ tone: UInt8) { c.setFillColor(look == .paper ? (tone == 5 ? Sheet.tones[5] : Sheet.black) : Sheet.tones[min(Int(tone), 8)]) }
        for q in pictures { if let i = picture(q.name) { c.draw(i, in: CGRect(x: q.box.minX, y: -q.box.maxY, width: q.box.width, height: q.box.height)) } }
        for b in bars { ink(b.tone); c.fill(CGRect(x: b.box.minX, y: -b.box.maxY, width: b.box.width, height: b.box.height)) }
        c.textMatrix = .identity
        for r in runs {
            ink(r.tone)
            if r.face == Type.system {
                for (g, at) in zip(r.glyphs, r.places) { Sheet.stranger(g, r.size, at, c) }
                continue
            }
            guard let f = Type.font(r.face, r.size) else { continue }
            CTFontDrawGlyphs(f, r.glyphs.map { CGGlyph(truncatingIfNeeded: $0) }, r.places, r.places.count, c)
        }
        // The name of a secret stands in a frame of its own.
        c.setStrokeColor(look == .paper ? Sheet.black : Sheet.tones[8])
        c.setLineWidth(0.4)
        for r in runs where r.tone == 8 {
            let wide = CGFloat(r.size) * 0.525
            var from: CGPoint?, last = CGPoint.zero
            func frame() { if let a = from { c.stroke(CGRect(x: a.x - 1.5, y: a.y - 3, width: last.x + wide - a.x + 3, height: CGFloat(r.size) + 1.5)) } }
            for p in r.places { if from == nil || p.y != last.y || p.x - last.x > wide * 1.5 { frame(); from = p }; last = p }
            frame()
        }
        guard look == .screen else { return }
        // A dark picture has an edge on the dark ground.
        c.setStrokeColor(Sheet.edge)
        c.setLineWidth(0.6)
        for q in pictures { c.stroke(CGRect(x: q.box.minX, y: -q.box.maxY, width: q.box.width, height: q.box.height)) }
        // A title that was found in the text gets a thin grey line below; red is for the links that were written.
        c.setStrokeColor(Sheet.tones[7])
        c.setLineWidth(0.5)
        for r in runs where r.tone == 3 {
            guard let a = r.places.first, let b = r.places.last else { continue }
            c.move(to: CGPoint(x: a.x, y: a.y - 2)); c.addLine(to: CGPoint(x: b.x + CGFloat(r.size) * 0.45, y: a.y - 2))
        }
        c.strokePath()
    }

    /// A character Latin Modern lacks, from whichever font of the system has it, in the box the engine left for it.
    private static func stranger(_ cp: UInt32, _ size: Float, _ at: CGPoint, _ c: CGContext) {
        guard let u = Unicode.Scalar(cp) else { return }
        let s = String(Character(u)) as CFString
        let base = CTFontCreateWithName("Times New Roman" as CFString, CGFloat(size), nil)
        let f = CTFontCreateForString(base, s, CFRange(location: 0, length: CFStringGetLength(s)))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s as String, attributes: [.font: f, .init(kCTForegroundColorFromContextAttributeName as String): true]))
        let w = CTLineGetTypographicBounds(line, nil, nil, nil)
        c.saveGState()
        c.translateBy(x: at.x, y: at.y)
        if w > Double(size) { c.scaleBy(x: CGFloat(size) / w, y: CGFloat(size) / w) }
        c.textPosition = CGPoint(x: max(0, (Double(size) - w) / 2), y: 0)
        CTLineDraw(line, c)
        c.restoreGState()
        c.textMatrix = .identity
    }
}

/// A note as a PDF file, black on white, with links that work. The desk holds the note as it is printed.
func pdf(_ desk: Desk, pages: Int, title: String, picture: (String) -> CGImage?) -> Data {
    let out = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: Sheet.size.width * Sheet.point, height: Sheet.size.height * Sheet.point)
    guard let to = CGDataConsumer(data: out), let c = CGContext(consumer: to, mediaBox: &box, [kCGPDFContextTitle: title, kCGPDFContextCreator: "Galley"] as CFDictionary) else { return Data() }
    let links = desk.facts.links
    for i in 0..<pages {
        let s = desk.page(i)
        c.beginPDFPage(nil)
        for z in s.zones where z.link >= 1 && z.link <= links.count && links[z.link - 1].kind == "web" {
            if let u = URL(string: links[z.link - 1].to) { c.setURL(u as CFURL, for: CGRect(x: z.box.minX * Sheet.point, y: box.height - z.box.maxY * Sheet.point, width: z.box.width * Sheet.point, height: z.box.height * Sheet.point)) }
        }
        c.translateBy(x: 0, y: box.height)
        c.scaleBy(x: Sheet.point, y: Sheet.point)
        s.draw(c, .paper, picture: picture)
        c.endPDFPage()
    }
    c.closePDF()
    return out as Data
}
