import AppKit

/// The colours of marrow, which Galley shares.
enum Ink {
    static let ground = of(0x0A0A0A), wash = of(0x141312), field = of(0x171613), line = of(0x2A2A2A), edge = of(0x606060)
    static let white = of(0xFFFFFF), body = of(0xE4E4E4), dim = of(0xA2A2A2), faint = of(0x808080)
    static let accent = of(0xDC1F3A), red = of(0xFF4057), stamp = of(0xE8324C), coral = of(0xF54860), rose = of(0xFF9AA8), deep = of(0xA31429), shine = of(0xFAF1EC), stain = of(0x3A0B13)
    private static func of(_ n: Int) -> NSColor { NSColor(srgbRed: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1) }
}

enum Face {
    static func plain(_ size: CGFloat) -> NSFont { NSFont(name: "OpenMonoKinky-Regular", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular) }
    static func bold(_ size: CGFloat) -> NSFont { NSFont(name: "OpenMono-Bold", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .bold) }
    static func cond(_ size: CGFloat) -> NSFont { NSFont(name: "OpenMono-CondensedMedium", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .medium) }
    static func torn(_ size: CGFloat) -> NSFont { NSFont(name: "MarrowTorn-Regular", size: size) ?? NSFontManager.shared.font(withFamily: "Marrow Torn", traits: [], weight: 5, size: size) ?? .boldSystemFont(ofSize: size) }

    static func load(_ folder: URL) {
        for n in ["OpenMono-Kinky.ttf", "OpenMono-Bold.ttf", "OpenMono-Cond.ttf", "Marrow-Torn.ttf", "Marrow-Wordmark.ttf"] { CTFontManagerRegisterFontsForURL(folder.appendingPathComponent(n) as CFURL, .process, nil) }
    }
}

extension String {
    func ink(_ c: NSColor, _ f: NSFont) -> NSAttributedString { NSAttributedString(string: self, attributes: [.font: f, .foregroundColor: c]) }
    /// For a name on one line: what does not fit is left out of its middle, as names that begin alike differ at the end.
    func name(_ c: NSColor, _ f: NSFont) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingMiddle
        return NSAttributedString(string: self, attributes: [.font: f, .foregroundColor: c, .paragraphStyle: p])
    }
}

/// The icons made for marrow: thirteen dots square, printed in blood when lit and in dry grey when not.
enum Icon: String {
    /// Notes
    case page = ".##########...###########..##......###..###########..##.......##..###########..##.......##..###########..##.......##..###########..###########....##...........#........."
    /// Links
    case chain = ".......####........######......##...###....##.....##....##.##..##..####.##.##..####.#####..##..##.###...##..##.##....##.....##....###...##......######........####......."
    /// What is related
    case spine = ".....###......###########.##...###...###....###....#.###########.##...###...###....###....#.###########.##...###...###....###....#...#######........###...........#......"
    /// Search
    case lens = "...#####.......#######.....##.....##...##..##...##..##.##....##..##.......##..##.......##...##.....##.....########......#####.##...........###...........###...........##"
    /// Close
    case cross = "..............##.......##..###.....###...###...###.....###.###.......#####.........###.........#####.......###.###.....###...###...###.....###..##.......##.............."
    /// Something to tell
    case voice = "..#########...###########.################.##.##.######.##.##.################.###########...#########.....###..........##...........##............#....................."
    /// Format
    case needle = "..........##........#.####.......#####.......####........######......######.#....######......######.......#####........####........##..........##...........#............"
    /// The preview
    case eye = "..............................#####......###...###...##..###..##.##..#####..####..##.##..####..#####..##.##..###..##...###...###......#####.............................."
    /// Kept on this Mac
    case dish = "......#...........###..........###.........#####........#####.........###..................##.........#####.......###.###########...#########......#####................."
    /// Synced
    case vessel = "##.........#####.......###.###.....###...###...###.....###.###.......#####.........###..........###..........###..........###..........###..........###...........#......"
    /// Move to the Trash
    case skull = "...#######.....#########...###########..###########..##..###..##..##..###..##..###..#..###...####.####.....#######......#######......#.#.#.#......#.#.#.#................"
    /// Something to mend
    case stitch = ".............................#...#...#...##..##..##...#...#...#....#...#...#..##########################..#...#...#....#...#...#...##..##..##...#...#...#................"
    /// Accept
    case heart = "..###...###...#####.#####.#######################################.###########..###########...#########.....#######.......#####.........###...........#..................."
    /// A new note
    case bone = ".........##..........####.........#####.......######......######......###.##......###.......#####.......#####........#####........#####.........####..........##........."

    /// Start one
    case plus = "..................###..........###..........###..........###......###########..###########..###########......###..........###..........###..........###.................."

    /// To tick, and ticked
    case box = "..............###########..#.........#..#.........#..#.........#..#.........#..#.........#..#.........#..#.........#..#.........#..#.........#..###########.............."
    case tick = "..............###########..#.........#..#.......#.#..#......##.#..#.....##..#..#.#..##...#..#.##.#....#..#..###....#..#...#.....#..#.........#..###########.............."
    /// A LaTeX file
    case braces = "................###.###.....##.....##....##.....##....##.....##....##.....##...##.......##...##.....##....##.....##....##.....##....##.....##.....###.###................"
    /// The list of notes
    case rows = "...........................##.########..##.########...............##.########..##.########...............##.########..##.########........................................"
    /// A secret
    case lock = ".................#####.......##...##......#.....#......#.....#....###########..###########..#####.#####..#####.#####..###########..###########..........................."

    enum Tint { case wet, dry, near }
    private static let cut = 13

    /// Which way the bevelled surface faces at a dot, or nil where nothing is printed.
    private func carved(_ art: [UInt8], _ i: Int, _ j: Int) -> (CGFloat, CGFloat, CGFloat)? {
        func on(_ i: Int, _ j: Int) -> Bool { i >= 0 && j >= 0 && i < Icon.cut && j < Icon.cut && art[j * Icon.cut + i] == 35 }
        guard on(i, j) else { return nil }
        let nx: CGFloat = (on(i + 1, j) ? 0 : 0.52) - (on(i - 1, j) ? 0 : 0.52), ny: CGFloat = (on(i, j + 1) ? 0 : 0.52) - (on(i, j - 1) ? 0 : 0.52)
        return (nx, ny, (1 - nx * nx - ny * ny).squareRoot())
    }

    /// Prints the icon in the middle of a box of a flipped view, on half points so that small ones stay crisp.
    func draw(in box: CGRect, _ tint: Tint) {
        var d = Dots()
        let art = Array(rawValue.utf8), n = CGFloat(Icon.cut)
        let pitch = max((min(box.width, box.height) / n * 2 + 0.35).rounded(.down) / 2, 0.5)
        let left = box.minX + ((box.width - pitch * n) / 2 * 2).rounded(.down) / 2, top = box.minY + ((box.height - pitch * n) / 2 * 2).rounded(.down) / 2
        for j in 0..<Icon.cut {
            for i in 0..<Icon.cut {
                guard let (nx, ny, nz) = carved(art, i, j) else { continue }
                let lit = clamp((-0.56 * nx - 0.58 * ny + 0.59 * nz + 0.12) / 1.12)
                let tone = clamp(0.1 + 0.82 * lit * (0.3 + 0.7 * lit) + pow(clamp(-0.314 * nx - 0.325 * ny + 0.892 * nz), 28) * 0.45)
                let heat = tone + (CGFloat((j * 37 + i * 17) % 13) / 13 - 0.5) * 0.14
                let ink = tint == .near ? Ink.dim : tint == .dry ? Ink.faint : heat > 0.98 ? Ink.shine : heat > 0.86 ? Ink.rose : heat > 0.62 ? Ink.coral : heat < 0.26 ? Ink.deep : Ink.accent
                let full = tint == .wet ? 0.7 + 0.3 * tone : tint == .near ? 0.42 + 0.4 * tone : 0.2 + 0.4 * tone
                d.add(left + (CGFloat(i) + 0.5) * pitch, top + (CGFloat(j) + 0.5) * pitch, pitch * 0.48 * full.squareRoot(), ink)
            }
        }
        d.print()
    }
}

private func clamp(_ x: CGFloat) -> CGFloat { min(max(x, 0), 1) }

/// marrow's ink: torn stamps, dry brush strokes and the stain, drawn the same way from the same noise.
enum Stroke {
    static func speck(_ a: Int, _ b: Int) -> CGFloat {
        let n = (a % 9973) * 7919 + (b % 9973) * 104729 + 31
        return CGFloat((n % 65521) * (n % 251 + 17) % 1009) / 1008
    }

    static func mist(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let i = Int(x), j = Int(y), u = ease(x - x.rounded(.down)), v = ease(y - y.rounded(.down))
        return (speck(i, j) * (1 - u) + speck(i + 1, j) * u) * (1 - v) + (speck(i, j + 1) * (1 - u) + speck(i + 1, j + 1) * u) * v
    }

    /// Black capitals on a block of red with torn edges. Answers its width.
    @discardableResult
    static func stamp(_ words: String, at: CGPoint, size: CGFloat, draws: Bool = true) -> CGFloat {
        let t = words.uppercased().ink(Ink.ground, Face.bold(size)), h = (size * 1.62).rounded(.down), w = t.size().width + size * 0.95
        guard draws, let c = NSGraphicsContext.current?.cgContext else { return w }
        let seed = words.utf8.count * 7 + Int(words.utf8.first ?? 0)
        c.saveGState()
        c.translateBy(x: at.x, y: at.y)
        c.setFillColor(Ink.stamp.cgColor)
        c.fill(CGRect(x: 2, y: 2.5, width: w - 4, height: h - 5))
        for i in 0..<min(Int((w - 3) / 3), 90) {
            let x = 1.5 + CGFloat(i) * 3, up = 2.5 - 2.6 * mist(CGFloat(i) * 0.42 + 3, CGFloat(seed)), down = 2.5 - 2.6 * mist(CGFloat(i) * 0.42 + 40, CGFloat(seed))
            c.fill(CGRect(x: x, y: up, width: 3, height: 3 - up))
            c.fill(CGRect(x: x, y: h - 3, width: 3, height: 3 - down))
        }
        for j in 0..<Int((h - 5) / 2) {
            let y = 2.5 + CGFloat(j) * 2, l = 2 * speck(j, seed + 5), r = 2 * speck(j, seed + 9)
            c.fill(CGRect(x: l, y: y, width: 2 - l + 0.2, height: 2))
            c.fill(CGRect(x: w - 2.2, y: y, width: 2.2 - r, height: 2))
        }
        c.restoreGState()
        t.draw(at: CGPoint(x: at.x + size * 0.475, y: at.y + (h - t.size().height) / 2))
        return w
    }

    /// A dry brush stroke.
    static func brush(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.setFillColor(Ink.accent.cgColor)
        for i in 0..<Int((w / 3).rounded(.up)) {
            let at = CGFloat(i), thick = 1.7 + 1.5 * mist(at * 0.23 + 7, w), mid = 2.3 + 1.1 * (mist(at * 0.11 + 60, w) - 0.5)
            c.fill(CGRect(x: x + at * 3, y: y + mid - thick / 2, width: min(3, w - at * 3), height: thick))
        }
    }

    /// A stain soaking down from the top left corner, printed as a coarse screen.
    static func stain(_ w: CGFloat, _ h: CGFloat, creep: CGFloat = 1.2) {
        var d = Dots()
        for row in 0..<Int(h / 5) {
            for i in 0..<Int(w / 5) {
                let x = (CGFloat(i) + (row % 2 == 0 ? 0.25 : 0.75)) * 5, y = CGFloat(row) * 5 + 2.5
                let wet = (1 - (x * x / (w * w) + y * y / (h * h)).squareRoot()) * (0.35 + 1.1 * mist(x / 46 + 2, y / 62 + 5 + creep)) - 0.12
                guard wet > 0.05 else { continue }
                d.add(x, y, 2.4 * clamp(wet).squareRoot(), Ink.stain)
            }
        }
        d.print()
    }
}

/// A word to press, with an icon when it has one. The one that matters most in a place is `main` and red.
final class Press: NSControl {
    enum Kind { case quiet, boxed, main, loud }
    var words: String { didSet { setAccessibilityLabel(words); invalidateIntrinsicContentSize(); needsDisplay = true } }
    var icon: Icon? { didSet { needsDisplay = true } }
    var lit = false { didSet { needsDisplay = true } }
    /// For a switch: whether it is on.
    var on: Bool? { didSet { setAccessibilityRole(.checkBox); setAccessibilityValue(on == true ? 1 : 0); invalidateIntrinsicContentSize(); needsDisplay = true } }
    /// Whether it shows its icon alone, where there is no room for the words.
    var brief = false { didSet { if brief != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } } }
    private var seen: String { brief ? "" : words }
    private var framed: Bool { kind == .boxed || kind == .main }
    private let kind: Kind
    private let does: () -> Void
    private var near = false { didSet { needsDisplay = true } }
    private var down = false { didSet { needsDisplay = true } }

    init(_ words: String, _ icon: Icon? = nil, _ kind: Kind = .quiet, tip: String? = nil, _ does: @escaping () -> Void) {
        (self.words, self.icon, self.kind, self.does) = (words, icon, kind, does)
        super.init(frame: .zero)
        toolTip = tip
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(words)
        setAccessibilityHelp(tip)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled }
    override var mouseDownCanMoveWindow: Bool { false }
    override var isEnabled: Bool { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize {
        if kind == .loud { return NSSize(width: Stroke.stamp(words, at: .zero, size: 12, draws: false), height: 24) }
        let w = seen.ink(Ink.dim, Face.plain(13)).size().width + (icon == nil ? 0 : seen.isEmpty ? 13 : 20) + (on == nil ? 0 : 32)
        return NSSize(width: w.rounded(.up) + (framed ? 24 : 0), height: framed ? 28 : 24)
    }

    override func draw(_ dirty: NSRect) {
        let hot = (near || down) && isEnabled
        if kind == .loud {
            Stroke.stamp(words, at: CGPoint(x: 0, y: down ? 3 : 2), size: 12)
            return
        }
        let colour = !isEnabled ? Ink.edge : lit ? Ink.red : hot ? Ink.white : kind == .main ? Ink.red : kind == .boxed ? Ink.body : Ink.dim
        if framed {
            (!isEnabled ? Ink.line : hot ? Ink.dim : Ink.edge).setStroke()
            NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
        var x: CGFloat = !framed ? 0 : brief ? ((bounds.width - 13) / 2).rounded(.down) : 12
        if let on {
            let r = CGRect(x: x, y: ((bounds.height - 12) / 2).rounded(), width: 24, height: 12)
            if on { Ink.accent.setFill(); r.fill() } else { Ink.edge.setStroke(); NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)).stroke() }
            (on ? Ink.white : Ink.dim).setFill()
            CGRect(x: on ? r.maxX - 10 : r.minX + 2, y: r.minY + 2, width: 8, height: 8).fill()
            x += 32
        }
        if let icon { icon.draw(in: CGRect(x: x, y: (bounds.height - 13) / 2, width: 13, height: 13), !isEnabled ? .dry : lit || kind == .main ? .wet : hot || kind == .boxed ? .near : .dry); x += 20 }
        let t = seen.ink(colour, Face.plain(13))
        t.draw(at: CGPoint(x: x, y: ((bounds.height - t.size().height) / 2).rounded() + (down ? 1 : 0)))
        if window?.firstResponder === self { Stroke.brush(brief ? x - 20 : x, bounds.height - 5, brief ? 13 : t.size().width) }
    }

    override func mouseEntered(with e: NSEvent) { near = true }
    override func mouseExited(with e: NSEvent) { near = false }
    override func mouseDown(with e: NSEvent) { if isEnabled { down = true } }
    override func mouseUp(with e: NSEvent) {
        guard down else { return }
        down = false
        if bounds.contains(convert(e.locationInWindow, from: nil)) { does() }
    }
    override func keyDown(with e: NSEvent) { if isEnabled, e.charactersIgnoringModifiers == " " || e.charactersIgnoringModifiers == "\r" { does() } else { super.keyDown(with: e) } }
    override func accessibilityPerformPress() -> Bool { if isEnabled { does() }; return isEnabled }
}

/// A line of text that is only read.
final class Label: NSTextField {
    init(_ words: String = "", _ c: NSColor = Ink.dim, _ f: NSFont = Face.plain(12)) {
        super.init(frame: .zero)
        isEditable = false; isSelectable = false; isBezeled = false; drawsBackground = false
        lineBreakMode = .byTruncatingTail; font = f; textColor = c; stringValue = words
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// A flat field of colour that lays its children out by hand.
class Pane: NSView {
    var ground: NSColor = Ink.ground { didSet { needsDisplay = true } }
    var place: ((Pane, CGSize) -> Void)?
    var paint: ((CGSize) -> Void)?
    /// An icon at the foot of the pane.
    var icon: (Icon, Icon.Tint)?
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    override func layout() { super.layout(); place?(self, bounds.size) }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); needsLayout = true; needsDisplay = true }
    override func draw(_ dirty: NSRect) { ground.setFill(); bounds.fill(); paint?(bounds.size); if let icon { icon.0.draw(in: CGRect(x: 20, y: bounds.height - 45, width: 13, height: 13), icon.1) } }
}

/// Where what is above goes on below the edge: its last line fades instead of being cut through.
final class Fade: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) { NSGradient(starting: Ink.ground.withAlphaComponent(0), ending: Ink.ground)?.draw(in: bounds, angle: 90) }
}
