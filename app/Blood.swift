import AppKit

// marrow's blood: the drop, and the name that bleeds. The shapes and the screens are the ones in marrow/view/ink.blood
// and welcome.blood.

/// Squares of ink, gathered by colour so that a screen of dots is a few calls.
struct Dots {
    private var inks: [NSColor: [CGRect]] = [:]
    mutating func add(_ x: CGFloat, _ y: CGFloat, _ half: CGFloat, _ ink: NSColor) { inks[ink, default: []].append(CGRect(x: x - half, y: y - half, width: half * 2, height: half * 2)) }
    func print() {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        for (ink, dots) in inks { c.setFillColor(ink.cgColor); c.fill(dots) }
    }
}

func ease(_ t: CGFloat) -> CGFloat { let k = min(max(t, 0), 1); return k * k * (3 - 2 * k) }

/// A drop of blood, printed on a staggered screen. `dots` is its radius in dots. `hit` runs from 1 to 0 after a
/// strike and throws off a ring of ink.
enum Drop {
    static func draw(at: CGPoint, dots: CGFloat, pitch: CGFloat, lit: Bool = true, hit: CGFloat = 0) {
        var d = Dots()
        let ring = dots + 4 * (1 - hit), r = dots * pitch
        for row in 0..<26 {
            let gy = (CGFloat(row) - 13) * pitch, shift = row % 2 == 0 ? 0 : pitch * 0.5
            for col in 0..<27 {
                let gx = (CGFloat(col) - 13) * pitch + shift
                let (tone, glint) = shade(gx / r, gy / r)
                let far = (gx * gx + gy * gy).squareRoot() / pitch - ring, wave = hit > 0.02 ? hit * min(max(1 - far * far / 1.1, 0), 1) * 0.6 : 0
                let grain = CGFloat((row * 37 + col * 17) % 13) / 13 - 0.5, mark = tone <= 0 ? 0 : lit ? tone : 0.17, amount = max(mark, wave)
                if amount < 0.04 { continue }
                let heat = tone + grain * 0.09
                let ink = wave > mark ? (hit > 0.6 ? Ink.rose : Ink.accent) : !lit ? Ink.faint : glint > 0.62 ? Ink.shine : glint > 0.3 ? Ink.rose : heat > 0.66 ? Ink.coral : heat < 0.24 ? Ink.deep : Ink.accent
                d.add(at.x + gx, at.y + gy, pitch * 0.47 * amount.squareRoot(), ink)
            }
        }
        d.print()
    }

    /// How light the drop is at a place in -1...1, and how much it glints. Nothing outside it.
    private static func shade(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat) {
        let nx, ny, nz: CGFloat
        if y > -0.1 {
            nx = x / 0.72; ny = (y - 0.26) / 0.72
            let d = nx * nx + ny * ny
            if d >= 0.97 { return (0, 0) }
            nz = (1 - d).squareRoot()
        } else {
            let t = (y + 1) / 0.9
            if t <= 0 { return (0, 0) }
            let rx = x / (0.6 * t * (0.82 + 0.18 * t))
            if rx * rx >= 1 { return (0, 0) }
            nx = rx * 0.84; ny = -0.54; nz = (1 - rx * rx).squareRoot() * 0.84
        }
        let lit = min(max((-0.56 * nx - 0.58 * ny + 0.59 * nz + 0.12) / 1.12, 0), 1), glint = pow(min(max(-0.314 * nx - 0.325 * ny + 0.892 * nz, 0), 1), 24)
        return (min(max(0.1 + 0.82 * lit * (0.3 + 0.7 * lit) + glint * 0.45, 0), 1), glint)
    }
}

/// The logo, which the wordmark face has as its full stop, and the name, torn as deep as marrow's own.
enum Wordmark {
    /// Where the name bleeds: the foot of a letter, in ems from the left, and how many frames after the others.
    static let wounds: [(x: CGFloat, late: Int)] = [(0.284, 0), (0.9, 150), (1.49, 60), (1.85, 210), (2.63, 105), (3.05, 255)]

    /// The outline at one point high, feet at 0 and heads above it.
    static let path = outline(".GALLEY")
    private static func outline(_ words: String) -> CGPath {
        let out = CGMutablePath(), letters = CTFontCreateWithName("MarrowTorn-Regular" as CFString, 1, nil), mark = CTFontCreateWithName("MarrowWordmark-Regular" as CFString, 1, nil)
        var x: CGFloat = 0
        for (i, u) in words.utf16.enumerated() {
            let drop = u == 46, f = drop ? mark : letters
            var ch = u, g = CGGlyph(0), wide = CGSize.zero
            guard CTFontGetGlyphsForCharacters(f, &ch, &g, 1), let p = CTFontCreatePathForGlyph(f, g, nil) else { continue }
            CTFontGetAdvancesForGlyphs(f, .horizontal, &g, &wide, 1)
            out.addPath(drop ? p : torn(p, i), transform: CGAffineTransform(translationX: x, y: 0))
            x += wide.width + (drop ? 0 : 0.03)
        }
        return out
    }

    /// Tears the edge of a letter: every place on it moves in or out by a noise that closes on itself.
    private static func torn(_ p: CGPath, _ seed: Int) -> CGPath {
        let out = CGMutablePath()
        var ring: [CGPoint] = []
        func close() {
            defer { ring = [] }
            guard ring.count > 2 else { return }
            var far: [CGFloat] = [0]
            for i in 0..<ring.count { let a = ring[i], b = ring[(i + 1) % ring.count]; far.append(far[i] + hypot(b.x - a.x, b.y - a.y)) }
            let all = far[ring.count], n = max(8, Int(all / 0.012))
            var even: [CGPoint] = [], k = 0
            for i in 0..<n {
                let at = all * CGFloat(i) / CGFloat(n)
                while k + 1 < ring.count, far[k + 1] <= at { k += 1 }
                let a = ring[k], b = ring[(k + 1) % ring.count], t = (at - far[k]) / max(far[k + 1] - far[k], 1e-6)
                even.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
            func noise(_ i: Int, _ wave: CGFloat, _ salt: Int) -> CGFloat {
                let cells = max(4, Int(all / wave)), at = CGFloat(i) / CGFloat(n) * CGFloat(cells), c = Int(at), u = ease(at - CGFloat(c))
                return (Stroke.speck(c % cells, seed * 31 + salt) * (1 - u) + Stroke.speck((c + 1) % cells, seed * 31 + salt) * u) * 2 - 1
            }
            for i in 0..<n {
                let a = even[(i + n - 2) % n], b = even[(i + 2) % n], h = max(hypot(b.x - a.x, b.y - a.y), 1e-6)
                let by = 0.020 * noise(i, 0.085, 3) + 0.011 * noise(i, 0.034, 11)
                let q = CGPoint(x: even[i].x + (b.y - a.y) / h * by, y: even[i].y - (b.x - a.x) / h * by)
                i == 0 ? out.move(to: q) : out.addLine(to: q)
            }
            out.closeSubpath()
        }
        p.applyWithBlock { e in
            switch e.pointee.type {
            case .moveToPoint: close(); ring = [e.pointee.points[0]]
            case .addLineToPoint: ring.append(e.pointee.points[0])
            case .closeSubpath: close()
            default: break
            }
        }
        close()
        return out
    }

    /// Draws the name on a flipped view, its feet at `at`.
    static func draw(at: CGPoint, size: CGFloat, _ path: CGPath = path) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        c.translateBy(x: at.x, y: at.y)
        c.scaleBy(x: size, y: -size)
        c.addPath(path)
        c.setFillColor(Ink.accent.cgColor)
        c.fillPath()
        c.restoreGState()
    }

    static let gathers = 84, period = 330

    /// Blood out of the foot of a letter: it runs down as a thread with a bead at its end. Then the thread snaps,
    /// and the bead falls to `floor` and is spent there. `t` counts frames.
    static func trickle(_ t: Int, x: CGFloat, y: CGFloat, size: CGFloat, floor: CGFloat) {
        guard t < gathers + 26, let c = NSGraphicsContext.current?.cgContext else { return }
        let grown = ease(CGFloat(t) / CGFloat(gathers)), after = CGFloat(max(t - gathers, 0)), kept = 1 - ease(after / 13)
        let long = size * 0.3 * grown * kept, tip = after > 0 ? size * (0.3 + 0.0016 * after * after) : long
        let bead = size * 0.058 * (0.35 + 0.65 * grown) * (1 - ease((tip / floor - 0.75) / 0.25)), step: CGFloat = 0.5
        var edge: [CGPoint] = []
        /// Fills what is gathered, both sides of it.
        func fill() {
            if edge.count > 1 { c.addLines(between: edge.map { CGPoint(x: x - $0.x, y: $0.y) } + edge.reversed().map { CGPoint(x: x + $0.x, y: $0.y) }); c.closePath() }
            edge = []
        }
        for i in 0..<Int(floor / step) {
            let at = (CGFloat(i) + 0.5) * step
            // The root is as wide as the foot and narrows to a thread, rough like the edge of the letter.
            let root = at < long ? size * (0.012 + 0.075 * grown * kept * exp(-at / (size * 0.05))) * (0.8 + 0.4 * Stroke.mist(at * 39.6 / size + 3, 44)) : 0
            let off = at - (tip - bead), k = 1 + off / (bead * 2.6)
            let round = off >= bead || off < -bead * 2.6 ? 0 : off >= 0 ? (bead * bead - off * off).squareRoot() : bead * k * max(k, 0).squareRoot()
            let half = max(root, round)
            if half >= 0.2 { edge.append(CGPoint(x: half, y: y + at)) } else { fill() }
        }
        fill()
        c.setFillColor(Ink.accent.cgColor)
        c.fillPath()
    }
}

/// The head of the sidebar: the stain, never quite still, and over it the name, which bleeds slowly.
final class Masthead: NSView {
    /// How large the name is, where its feet stand, and how far the blood falls.
    fileprivate struct Cut { var size: CGFloat = 44, feet: CGFloat = 78, floor: CGFloat = 34 }
    /// For a low window.
    var small = false { didSet { if small != oldValue { let c = small ? Cut(size: 26, feet: 58, floor: 12) : Cut(); name.cut = c; letters.cut = c; needsLayout = true } } }
    private let name = Name(), ground = Ground(), letters = Letters()
    private var timer: Timer?, seen: [NSObjectProtocol] = []
    private var beat = 0

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
    init() {
        super.init(frame: .zero)
        for v in [ground, name, letters] { v.wantsLayer = true; addSubview(v) }
        setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("Galley")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        ground.frame = bounds
        name.frame = CGRect(x: 0, y: 0, width: bounds.width, height: name.cut.feet + name.cut.floor)
        letters.frame = name.frame
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        seen.forEach(NotificationCenter.default.removeObserver)
        seen = window.map { w in
            [(NSWindow.didChangeOcclusionStateNotification, w as Any?), (NSApplication.didBecomeActiveNotification, nil), (NSApplication.didResignActiveNotification, nil)].map {
                NotificationCenter.default.addObserver(forName: $0.0, object: $0.1, queue: .main) { [weak self] _ in self?.run() }
            }
        } ?? []
        run()
    }

    /// It moves only while the window can be seen and somebody works in it. Time runs as in marrow, sixty beats a second, but this
    /// stands open all day, so only every fourth is drawn.
    private func run() {
        guard let window, NSApp.isActive, window.occlusionState.contains(.visible), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        let t = Timer(timeInterval: 4 / 60, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            beat += 4
            name.beat = beat
            if beat % 36 == 0 { ground.phase = beat / 9 % 160 }
        }
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private final class Ground: NSView {
        var phase = 0 { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ r: NSRect) { Stroke.stain(bounds.width, bounds.height, creep: 1.2 + 1.2 * sin(CGFloat(phase) * 0.0392699)) }
    }

    private final class Name: NSView {
        var cut = Cut() { didSet { needsDisplay = true } }
        var beat = 0 { didSet { if Wordmark.wounds.contains(where: { (beat + $0.late) % Wordmark.period <= Wordmark.gathers + 27 }) { needsDisplay = true } } }
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ r: NSRect) {
            let s = cut.size
            for w in Wordmark.wounds { Wordmark.trickle((beat + w.late) % Wordmark.period, x: 18 + s * w.x, y: cut.feet - s * 0.03, size: s, floor: cut.floor) }
        }
    }

    /// The letters stand still over what runs from them, so they are drawn once.
    private final class Letters: NSView {
        var cut = Cut() { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func draw(_ r: NSRect) { Wordmark.draw(at: CGPoint(x: 18, y: cut.feet), size: cut.size) }
    }
}
