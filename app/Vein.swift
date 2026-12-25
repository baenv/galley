import AppKit

// The vein that fills while something is at work. The curves are the ones in marrow/view/flow.blood and proof.blood.

/// The two knocks of a heart, `at` frames into a beat: 1 at the first, half that at the second.
private func thump(_ at: Int) -> CGFloat {
    let first = exp(-CGFloat(at) / 8)
    return at < 14 ? first : max(first, 0.6 * exp(-CGFloat(at - 14) / 9))
}

/// Where a vessel runs. `sway` is how far it winds, and `thin` how much of its width it has lost by the end.
private struct Run {
    static let screen: CGFloat = 3
    enum Blood { case fresh, dry }
    var x0: CGFloat, y0: CGFloat, x1: CGFloat, y1: CGFloat, sway: CGFloat, thin: CGFloat = 0.3

    func y(_ x: CGFloat) -> CGFloat { y0 + (y1 - y0) * ease((x - x0) / (x1 - x0)) + bend(x) }

    /// Long bends and short ones, wide and shallow: the wave runs now ahead and now behind, and swells and shrinks.
    /// Both ends stay put.
    private func bend(_ x: CGFloat) -> CGFloat {
        let held = ease(min(x - x0, x1 - x) / 30), far = x - x0 + y0
        let wave = sin(far / 24 + 1.5 * sin(far / 71 + 0.6)), size = 0.68 + 0.22 * sin(far / 53 + 2.1)
        return sway * held * (size * wave + 0.1 * sin(far / 8.3))
    }

    /// Half its width at `x`: it narrows on its way, and is never quite even.
    private func girth(_ thick: CGFloat, _ x: CGFloat) -> CGFloat { thick * (0.94 + 0.12 * sin(x / 19)) * (1 - thin * min(max((x - x0) / (x1 - x0), 0), 1)) }

    private func slope(_ x: CGFloat) -> CGFloat {
        let t = min(max((x - x0) / (x1 - x0), 0), 1)
        return 6 * t * (1 - t) * (y1 - y0) / (x1 - x0) + (bend(x + 1) - bend(x - 1)) * 0.5
    }

    /// Where it turns back, from `x` on.
    func turn(_ x: CGFloat) -> CGFloat {
        var at = x
        while at < x1, (slope(at) > 0) == (slope(at + 2) > 0) { at += 2 }
        return at
    }

    /// Prints it as far as `grown`: a round tube of ink, or a dry trace of one.
    func tube(_ d: inout Dots, _ thick: CGFloat, _ blood: Blood, _ grown: CGFloat) {
        let s = Run.screen
        var i = 0
        while true {
            let x = x0 + (CGFloat(i) + 0.5) * s
            guard x <= x1, x < grown + s else { break }
            let y = y(x), fall = slope(x), steep = abs(fall)
            let half = blood == .dry ? max(steep, 1) * s * 0.5 : girth(thick, x) * (1 + fall * fall).squareRoot()
            for line in max(Int(((y - half) / s).rounded(.down)) + 1, 0)..<max(Int((y + half) / s) + 1, Int(((y - half) / s).rounded(.down)) + 1, 0) {
                let gy = CGFloat(line) * s
                if blood == .dry { if (steep > 1 ? line : i) % 2 == 0 { d.add(x, gy, 0.8, Ink.faint) }; continue }
                let k = (gy - y) / half
                if k * k >= 1 { continue }
                let tone = min(max(0.16 + 0.74 * (1 - k * k) - 0.42 * k + 0.14 * (Stroke.mist(x / 17 + 3, y0 + 9) - 0.5), 0), 1)
                d.add(x + (line % 2 == 1 ? s * 0.5 : 0), gy, s * 0.47 * tone.squareRoot(), tone > 0.9 ? Ink.coral : tone < 0.4 ? Ink.deep : Ink.accent)
            }
            i += 1
        }
    }

    /// A pulse with its front at `head`: the vessel swells and lights up as the blood goes by, with a short front
    /// and a long tail.
    func pulse(_ d: inout Dots, _ thick: CGFloat, _ head: CGFloat) {
        let s = Run.screen, n = min(max(Int((x1 - x0) / s / 4), 3), 24), front = CGFloat(n) * 0.2 + 1, tail = CGFloat(n) * 0.8 + 1
        let first = ((head - x0) / s + front - 1).rounded(.down)
        for k in 0..<n {
            let i = first - CGFloat(k)
            if i < 0 { break }
            let x = x0 + (i + 0.5) * s
            if x > x1 { continue }
            let away = (x - head) / s, f = ease(away > 0 ? 1 - away / front : 1 + away / tail)
            if f < 0.04 { continue }
            let y = y(x), fall = slope(x), half = (girth(thick, x) * (1 + 0.6 * f) + 1.4 * f) * (1 + fall * fall).squareRoot()
            let top = max(Int(((y - half) / s).rounded(.down)) + 1, 0)
            for line in top..<max(Int((y + half) / s) + 1, top) {
                let gy = CGFloat(line) * s, k = (gy - y) / half
                if k * k >= 1 { continue }
                let tone = min(max(0.3 + 0.7 * (1 - k * k) - 0.3 * k, 0), 1), heat = f * (0.45 + 0.55 * tone), glint = heat - 0.48 * (k + 0.35) * (k + 0.35)
                d.add(x + (line % 2 == 1 ? s * 0.5 : 0), gy, s * 0.48 * tone.squareRoot(), glint > 0.86 ? Ink.shine : heat > 0.66 ? Ink.rose : heat > 0.2 ? Ink.coral : Ink.accent)
            }
        }
    }
}

/// A winding vein with a pulse in it, there while something is at work. It fills only when it is known how much there
/// is to do; otherwise the blood runs through all of it and says nothing of how far it is.
final class Vein: NSView {
    static let high: CGFloat = 60
    /// How long the capillary at each turn is. Some turns have none.
    private static let twigs: [CGFloat] = [74, 0, 52, 96, 0, 66, 40]
    private static let settle = 120, period = 66
    private let talk: Talk
    private var flow: CGFloat = 0, tick = 0, ended = 0, timer: Timer?
    /// Told at each frame, for the drop before the stage.
    var onBeat: (() -> Void)?

    init(_ t: Talk) { talk = t; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var goal: CGFloat { talk.stage == .done ? 1 : talk.full ?? 1 }

    func refresh() {
        needsDisplay = true
        if still { flow = goal }
        guard timer == nil, talk.stage == .working || ended < Vein.settle else { return }
        let t = Timer(timeInterval: still ? 1 : 1 / 60, repeats: true) { [weak self] t in
            guard let self, window != nil else { t.invalidate(); self?.timer = nil; return }
            step()
            needsDisplay = true
            onBeat?()
            if talk.stage != .working, ended >= Vein.settle { t.invalidate(); timer = nil }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { refresh() } }

    /// One frame. The answer may be there already, but the vein first runs full, and only then does the drop burst.
    private func step() {
        tick += 1
        if talk.stage == .working {
            ended = 0
            flow = talk.full == nil ? 1 : flow + (goal - flow) * 0.05
        } else if talk.stage == .done, flow < 1 { flow = min(flow + max((1 - flow) * 0.08, 0.012), 1) } else { ended += 1 }
    }

    /// How hard the drop before the stage beats, and the ring it throws off at the end.
    var beat: (dots: CGFloat, hit: CGFloat) {
        let busy = talk.stage == .working, hit = still || busy || ended == 0 || ended >= 44 || talk.stage != .done ? 0 : exp(-CGFloat(ended) / 9)
        return (5.4 + 1.6 * (busy && !still ? thump(tick % Vein.period) : 0) + 1.4 * hit, hit)
    }

    override func draw(_ r: NSRect) {
        let run = Run(x0: 2, y0: Vein.high / 2, x1: bounds.width - 13, y1: Vein.high / 2, sway: 17)
        guard run.x1 > run.x0 + 40 else { return }
        let known = talk.full != nil, head = run.x0 + (run.x1 - run.x0) * flow, thick: CGFloat = known ? 4.6 : 3
        var d = Dots()
        // Capillaries go straight on where the vein turns back, and fill as the blood passes them.
        var x = run.x0 + 24, i = 0
        while true {
            x = run.turn(x) - 6
            if x + 30 > run.x1 { break }
            let long = Vein.twigs[i % Vein.twigs.count], y = run.y(x)
            if long > 0 {
                let twig = Run(x0: x, y0: y, x1: min(x + long, run.x1), y1: y < Vein.high / 2 ? 6 : Vein.high - 6, sway: 3.4)
                twig.tube(&d, 1.6, .dry, bounds.width)
                if known, head > x { twig.tube(&d, 2.9, .fresh, head) }
            }
            x += 20; i += 1
        }
        run.tube(&d, 2, .dry, bounds.width)
        d.print()
        d = Dots()
        if head > run.x0 + Run.screen { run.tube(&d, thick, .fresh, head) }
        d.print()
        guard flow > 0 || talk.stage == .working else { return }
        let ebb = 1 - ease(CGFloat(ended) / 40)
        if !still, ebb > 0.05 {
            d = Dots()
            let lap = run.x1 - run.x0 + 90
            for m in 0..<3 {
                let x = run.x0 + (CGFloat(tick) * 3.4 + CGFloat(m) * lap / 3).truncatingRemainder(dividingBy: lap)
                if x < head { run.pulse(&d, thick * ebb, x) }
            }
            d.print()
        }
        guard known else { return }
        let beat = still ? 0 : talk.stage == .working ? thump(tick % Vein.period) : talk.stage == .done && flow >= 1 && ended < 44 ? 1.6 * exp(-CGFloat(ended) / 9) : 0
        Drop.draw(at: CGPoint(x: head, y: run.y(head)), dots: 4 + 1.5 * beat, pitch: 2.1)
    }
}
