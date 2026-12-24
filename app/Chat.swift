import AppKit

/// One request and what came of it.
final class Talk {
    enum Stage { case working, done, failed, stopped }
    /// Something to decide. With `many`, several can be picked, and `go` names the button that sends them.
    struct Choice { let question: String, options: [(words: String, why: String?)], many: Bool, go: String; var picked: Set<Int> = [], sent = false; let then: ([Int]) -> Void }
    struct Row { let id: UInt32, title: String, why: String? }

    let words: String
    var stage = Stage.working
    var step = "reading"
    /// How full the vein is, 0 to 1.
    var full: CGFloat = 0.04
    var answer = ""
    var rows: [Row] = []
    var choices: [Choice] = []
    /// Titles of the notes that changed.
    var changed: [String] = []
    var stop: (() -> Void)?
    /// Takes back what was done; tells what it could not take back.
    var undo: ((@escaping (String) -> Void) -> Void)?
    /// What Claude is told of this request later.
    var said: String { ([answer] + choices.map { "asked: \($0.question) (\($0.options.map(\.words).joined(separator: " | ")))" }).filter { !$0.isEmpty }.joined(separator: "\n") }
    init(_ words: String) { self.words = words }
}

/// The box to ask in, and under it what was asked, newest first.
final class Chat: Pane {
    var onAsk: ((String) -> Void)?, onOpen: ((UInt32) -> Void)?
    var onSize: (() -> Void)?, onLeave: (() -> Void)?
    let box = Box("ask: format, combine, find duplicates, or anything about your notes", hint: "⌘K", icon: .voice)
    private(set) var talks: [Talk] = []
    private var open = false { didSet { fold.words = open ? "hide" : "show"; onSize?() } }
    private lazy var fold = Press("show", nil, .quiet, tip: "Hide or show the answers") { [weak self] in self?.open.toggle() }
    private let scroll = NSScrollView(), list = Rolls()
    private var views: [TalkView] = []
    private static let head: CGFloat = 52

    init() {
        super.init(frame: .zero)
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.scrollerKnobStyle = .light
        for v in [box, fold, scroll] { addSubview(v) }
        box.onEnter = { [weak self] in
            guard let self else { return }
            let w = box.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !w.isEmpty else { return }
            box.clear()
            onAsk?(w)
        }
        box.onLeave = { [weak self] in self?.onLeave?() }
        paint = { s in Ink.line.setFill(); CGRect(x: 28, y: 0, width: s.width - 56, height: 1).fill() }
        place = { [weak self] _, s in self?.lay(s) }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The room it takes at the foot of a pane this high.
    func wanted(_ high: CGFloat) -> CGFloat { !open || talks.isEmpty ? Chat.head : Chat.head + min(list.frame.height + 8, max(150, min(360, high * 0.42))) }

    private func lay(_ s: CGSize) {
        fold.isHidden = talks.isEmpty
        let f = fold.isHidden ? 0 : fold.intrinsicContentSize.width + 14
        box.frame = CGRect(x: 28, y: 10, width: max(80, s.width - 56 - f), height: 32)
        fold.frame = CGRect(x: s.width - 28 - f + 14, y: 14, width: max(0, f - 14), height: 24)
        scroll.isHidden = !open || talks.isEmpty
        scroll.frame = CGRect(x: 0, y: Chat.head, width: s.width, height: max(0, s.height - Chat.head))
        pile()
    }

    private func pile() {
        let w = scroll.frame.width
        guard w > 0 else { return }
        var y: CGFloat = 2
        for v in views.reversed() { let h = v.fit(w - 56); v.frame = CGRect(x: 28, y: y, width: w - 56, height: h); y += h + 18 }
        list.setFrameSize(CGSize(width: w, height: y))
    }

    func add(_ t: Talk) {
        talks.append(t)
        let v = TalkView(t)
        v.onOpen = { [weak self] in self?.onOpen?($0) }
        v.onChange = { [weak self] in self?.show(t) }
        views.append(v)
        if views.count > 30 { views.removeFirst().removeFromSuperview(); talks.removeFirst() }
        list.addSubview(v)
        open = true
        show(t)
        scroll.contentView.scroll(to: .zero)
    }

    /// Something about a request is new.
    func show(_ t: Talk) {
        guard let v = views.first(where: { $0.talk === t }) else { return }
        let was = list.frame.height
        v.build()
        pile()
        if list.frame.height != was { onSize?() }
        box.busy = talks.contains { $0.stage == .working }
    }

    func focus() { window?.makeFirstResponder(box) }

    private final class Rolls: NSView { override var isFlipped: Bool { true } }
}

/// A request, how it stands, and its answer.
private final class TalkView: NSView {
    let talk: Talk
    var onOpen: ((UInt32) -> Void)?, onChange: (() -> Void)?
    private let vein: Vein
    private var parts: [(view: NSView, high: (CGFloat) -> CGFloat)] = []
    private var stage: NSView?, act: Press?

    init(_ t: Talk) { talk = t; vein = Vein(t); super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private func text(_ s: String, _ c: NSColor, _ f: NSFont, gap: CGFloat = 6) {
        let l = Label(s, c, f)
        l.lineBreakMode = .byWordWrapping
        l.maximumNumberOfLines = 0
        l.isSelectable = true
        parts.append((l, { w in ceil(l.sizeThatFits(NSSize(width: w, height: 4000)).height) + gap }))
    }

    func build() {
        subviews.forEach { $0.removeFromSuperview() }
        parts = []
        text(talk.words, Ink.white, Face.plain(13), gap: 2)
        let s = StageLine(talk)
        act = talk.stage == .working ? talk.stop.map { f in Press("stop", nil, .quiet) { f() } } : talk.undo == nil ? nil : Press("undo", nil, .quiet, tip: "Take back what this did") { [weak self] in self?.back() }
        act?.lit = true
        stage = s
        parts.append((s, { _ in 24 }))
        parts.append((vein, { _ in Vein.high }))
        if !talk.answer.isEmpty { text(talk.answer, talk.stage == .failed ? Ink.rose : Ink.body, Face.plain(13)) }
        for r in talk.rows { let p = Line(r.title, r.why, .chain) { [weak self] in self?.onOpen?(r.id) }; parts.append((p, p.high)) }
        for (i, c) in talk.choices.enumerated() { choice(i, c) }
        if !talk.changed.isEmpty {
            let n = talk.changed.count
            text("changed: " + talk.changed.prefix(12).joined(separator: ", ") + (n > 12 ? " and \(n - 12) more" : ""), Ink.faint, Face.plain(12))
        }
        for p in parts { addSubview(p.view) }
        if let act { addSubview(act) }
        vein.refresh()
    }

    private func choice(_ i: Int, _ c: Talk.Choice) {
        text(c.question, Ink.white, Face.bold(13), gap: 4)
        for (k, o) in c.options.enumerated() {
            let p = Line(o.words, o.why, .heart) { [weak self] in self?.pick(i, k) }
            p.lit = c.picked.contains(k)
            p.isEnabled = !c.sent
            parts.append((p, p.high))
        }
        guard c.many, !c.sent else { return }
        let b = Press(c.go, .heart, .boxed) { [weak self] in self?.send(i) }
        b.isEnabled = !c.picked.isEmpty
        parts.append((Hold(b), { _ in 40 }))
    }

    private func pick(_ i: Int, _ k: Int) {
        guard talk.choices.indices.contains(i), !talk.choices[i].sent else { return }
        if talk.choices[i].many { if talk.choices[i].picked.remove(k) == nil { talk.choices[i].picked.insert(k) }; onChange?(); return }
        talk.choices[i].picked = [k]
        send(i)
    }

    private func send(_ i: Int) {
        guard talk.choices.indices.contains(i), !talk.choices[i].sent, !talk.choices[i].picked.isEmpty else { return }
        talk.choices[i].sent = true
        let c = talk.choices[i]
        onChange?()
        c.then(c.picked.sorted())
    }

    private func back() {
        guard let undo = talk.undo else { return }
        talk.undo = nil
        undo { [weak self] left in
            guard let self else { return }
            talk.changed = []
            talk.answer += (talk.answer.isEmpty ? "" : "\n\n") + (left.isEmpty ? "Undone." : left)
            onChange?()
        }
        onChange?()
    }

    func fit(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for p in parts { let h = p.high(w); p.view.frame = CGRect(x: 0, y: y, width: w, height: h); y += h }
        if let act, let stage { let a = act.intrinsicContentSize; act.frame = CGRect(x: w - a.width, y: stage.frame.minY, width: a.width, height: 24) }
        return y
    }

    /// Keeps a button at its own size at the left of a row.
    private final class Hold: NSView {
        private let b: Press
        init(_ b: Press) { self.b = b; super.init(frame: .zero); addSubview(b) }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func layout() { super.layout(); let s = b.intrinsicContentSize; b.frame = CGRect(x: 0, y: 4, width: s.width, height: s.height) }
    }

    private final class StageLine: NSView {
        private let talk: Talk
        init(_ t: Talk) { talk = t; super.init(frame: .zero); setAccessibilityElement(true); setAccessibilityRole(.staticText); setAccessibilityLabel(words) }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        private var words: String { switch talk.stage { case .working: return talk.step; case .done: return talk.choices.contains { !$0.sent } ? "your turn" : "done"; case .failed: return "didn't work"; case .stopped: return "stopped" } }
        override func draw(_ r: NSRect) {
            let good = talk.stage == .working || talk.stage == .done
            Icon.heart.draw(in: CGRect(x: 0, y: 5, width: 13, height: 13), good ? .wet : .dry)
            words.ink(good && talk.stage == .done ? Ink.dim : Ink.red, Face.plain(12)).draw(with: CGRect(x: 22, y: 4, width: bounds.width - 90, height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}

/// A row to press: an icon, words, and why in grey below them.
private final class Line: NSControl {
    private let words: String, why: String?, icon: Icon, does: () -> Void
    var lit = false { didSet { needsDisplay = true; setAccessibilityValue(lit ? "picked" : "") } }
    private var near = false { didSet { needsDisplay = true } }

    init(_ words: String, _ why: String?, _ icon: Icon, _ does: @escaping () -> Void) {
        (self.words, self.why, self.icon, self.does) = (words, why, icon, does)
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(why.map { "\(words), \($0)" } ?? words)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    private func size(_ s: String, _ f: NSFont, _ w: CGFloat) -> CGFloat { ceil(s.ink(Ink.dim, f).boundingRect(with: CGSize(width: max(40, w - 24), height: 400), options: .usesLineFragmentOrigin).height) }
    func high(_ w: CGFloat) -> CGFloat { size(words, Face.plain(13), w) + (why.map { size($0, Face.plain(11), w) + 1 } ?? 0) + 9 }

    override func draw(_ r: NSRect) {
        let on = near && isEnabled
        if on { Ink.wash.setFill(); bounds.fill() }
        icon.draw(in: CGRect(x: 2, y: 6, width: 13, height: 13), lit ? .wet : on ? .near : .dry)
        let h = size(words, Face.plain(13), bounds.width)
        words.ink(lit || on ? Ink.white : isEnabled ? Ink.body : Ink.faint, Face.plain(13)).draw(with: CGRect(x: 24, y: 4, width: bounds.width - 24, height: h), options: .usesLineFragmentOrigin)
        if let why { why.ink(Ink.faint, Face.plain(11)).draw(with: CGRect(x: 24, y: 5 + h, width: bounds.width - 24, height: bounds.height - h), options: .usesLineFragmentOrigin) }
    }

    override func mouseEntered(with e: NSEvent) { near = true }
    override func mouseExited(with e: NSEvent) { near = false }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { if isEnabled, bounds.contains(convert(e.locationInWindow, from: nil)) { does() } }
    override func accessibilityPerformPress() -> Bool { if isEnabled { does() }; return isEnabled }
}

/// The blood vessel that fills while something is at work, as in marrow.
private final class Vein: NSView {
    static let high: CGFloat = 44
    private let talk: Talk
    private var flow: CGFloat = 0, tick = 0, timer: Timer?

    init(_ t: Talk) { talk = t; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private var goal: CGFloat { talk.stage == .done ? 1 : talk.full }
    func refresh() {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { flow = goal; needsDisplay = true; return }
        guard timer == nil, talk.stage == .working || flow != goal else { needsDisplay = true; return }
        timer = .scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] t in
            guard let self, window != nil else { t.invalidate(); self?.timer = nil; return }
            tick += 1
            // While nothing is known of how far it is, the blood creeps on.
            if talk.stage == .working { talk.full = min(0.9, talk.full + (0.92 - talk.full) * 0.0009) }
            flow += (goal - flow) * 0.12
            if talk.stage != .working, abs(goal - flow) < 0.004 { flow = goal; t.invalidate(); timer = nil }
            needsDisplay = true
        }
    }

    private func y(_ x: CGFloat) -> CGFloat { Vein.high / 2 + 9 * sin(x / 41) * (0.75 + 0.25 * sin(x / 97 + 1)) + 2.4 * sin(x / 13 + 2) }

    override func draw(_ r: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let from: CGFloat = 3, to = bounds.width - 8, head = from + (to - from) * flow, pitch: CGFloat = 2.6
        func dots(_ x: CGFloat, _ y: CGFloat, _ wide: CGFloat, _ wet: Bool) {
            // The vessel is printed as a coarse screen: a few dots across, lighter where the light falls.
            let n = max(1, Int((wide * 2 / pitch).rounded()))
            for k in 0..<n {
                let off = (CGFloat(k) - CGFloat(n - 1) / 2) * pitch, lit = 1 - CGFloat(k) / CGFloat(max(n, 2))
                let pulse = talk.stage == .working && wet ? max(0, 1 - abs((x - from) - CGFloat(tick * 5).truncatingRemainder(dividingBy: max(to - from, 1) + 120)) / 26) : 0
                c.setFillColor((!wet ? Ink.line : pulse > 0.45 ? Ink.rose : lit > 0.72 ? Ink.coral : lit > 0.3 ? Ink.accent : Ink.deep).cgColor)
                let d: CGFloat = wet ? 1.05 + 0.35 * pulse : 0.7
                c.fillEllipse(in: CGRect(x: x - d, y: y + off - d, width: d * 2, height: d * 2))
            }
        }
        // Capillaries leave where the vein turns back.
        var i = 0
        var x = from + 41 * .pi / 2
        while x < to - 20 {
            let up = y(x) < Vein.high / 2, long = CGFloat([34, 22, 46, 28][i % 4]), end = up ? 4 : Vein.high - 4
            var s: CGFloat = 0
            while s < long, x + s < to { let t = s / long; dots(x + s, y(x) + (end - y(x)) * t * (2 - t), 1, x + s < head); s += pitch }
            x += 41 * .pi; i += 1
        }
        x = from
        while x < to { let wet = x < head; dots(x, y(x), wet ? 3.4 : 1.4, wet); x += pitch }
        if flow > 0.01 { let beat: CGFloat = talk.stage == .working ? 1 + 0.25 * abs(sin(CGFloat(tick) / 9)) : 1; let d = 3.6 * beat; c.setFillColor(Ink.red.cgColor); c.fillEllipse(in: CGRect(x: head - d, y: y(head) - d, width: d * 2, height: d * 2)); c.setFillColor(Ink.shine.cgColor); c.fillEllipse(in: CGRect(x: head - d * 0.5, y: y(head) - d * 0.6, width: d * 0.6, height: d * 0.6)) }
    }
}
