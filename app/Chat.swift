import AppKit

/// One request and what came of it.
final class Talk {
    enum Stage { case working, done, failed, stopped }
    struct Option { let words: String; var why: String? = nil; var see: (() -> Void)? = nil }
    /// Something to decide: with a button for each option, or by ticking any number of them, and then `go` names the
    /// button that sends them.
    struct Choice { let question: String; var options: [Option], many = false, go: (Int) -> String = { _ in "" }, picked: Set<Int> = [], sent = false
        /// How many of a group are shown one by one.
        static let most = 100
        /// Ways out that need no ticks, as buttons after the one that sends them.
        var also: [(words: String, tip: String, does: () -> Void)] = []
        /// The options from here on are one row, ticked together, until somebody wants to see each.
        var group: (from: Int, words: String, why: String)?, wide = false
        /// Whether it is about what was just done: then it is no less done when nobody answers, and it goes with an undo.
        var after = false
        /// Whether one of the ways out was taken, and not what is ticked.
        var out = false
        let then: ([Int]) -> Void
    }
    struct Row { let id: UInt32, title: String, why: String? }
    /// What a note was and what it is now.
    struct Diff { let id: UInt32, title: String, was: String, to: String; var said = "" }

    let words: String
    /// The note it was asked about, when the words only say "this".
    var on: String?
    var stage = Stage.working { didSet { if stage == .working { began = Date() } } }
    private(set) var began = Date()
    var step = "reading"
    /// How far it is, 0 to 1, when that is known.
    var full: CGFloat?
    var answer = ""
    var rows: [Row] = []
    var choices: [Choice] = []
    /// Whether nothing has been done yet, because a question comes first.
    var waits: Bool { stage == .done && asks && choices.contains { !$0.sent } }
    var asks = false
    /// How many questions nobody answered yet.
    var left: Int { stage == .done ? choices.filter { !$0.sent }.count : 0 }
    /// After an undo there is nothing to ask about what was done.
    func undone() { diffs = []; choices.removeAll { $0.after && !$0.sent } }
    var diffs: [Diff] = []
    var stop: (() -> Void)?
    /// Takes back what was done; tells what it could not take back.
    var undo: ((@escaping (String) -> Void) -> Void)?
    /// What the button for that says.
    var undoes = "undo"
    /// The notes Claude had for its answer or made with it, and nil when Claude had no part in it.
    var used: Set<UInt32>?
    /// What Claude is told of this request later. Which notes it was allowed to read names others, and is left out.
    var said: String { ([answer] + choices.filter { $0.also.isEmpty }.map { "asked: \($0.question) (\($0.options.map(\.words).joined(separator: " | ")))" }).filter { !$0.isEmpty }.joined(separator: "\n") }
    init(_ words: String) { self.words = words }
}

/// The box to ask in, always at the foot of the window, and over it what was asked, newest first.
final class Chat: Pane {
    var onAsk: ((String) -> Void)?, onOpen: ((UInt32) -> Void)?
    var onSize: (() -> Void)?, onLeave: (() -> Void)?
    var onSee: ((Talk.Diff) -> Void)?
    /// Where the text of the page starts and how wide it is: the box stands on the same edges.
    var column: (x: CGFloat, width: CGFloat) = (28, 400) { didSet { if column != oldValue { needsLayout = true } } }
    let box = Box("ask about your notes", hint: "⌘K", icon: .voice)
    private(set) var talks: [Talk] = []
    var open = false { didSet { fold.words = open ? "hide answers" : "show answers"; onSize?() } }
    private lazy var fold = Press("show answers", nil, .boxed, tip: "Hide or show the answers") { [weak self] in self?.open.toggle() }
    private let scroll = NSScrollView(), list = Rolls(), edge = Fade()
    private var views: [TalkView] = []
    /// What the box takes at the foot, and the air over the first answer.
    private static let foot: CGFloat = 52, air: CGFloat = 10

    init() {
        super.init(frame: .zero)
        scroll.documentView = list
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.scrollerKnobStyle = .light
        for v in [box, fold, scroll, edge] { addSubview(v) }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: nil) { [weak self] _ in self?.dim() }
        box.holders = ["ask: format, combine, find duplicates, or anything about your notes", "format, combine, or ask about your notes", "format, combine, or ask", "ask about your notes"]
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
    func wanted(_ high: CGFloat) -> CGFloat { !open || talks.isEmpty ? Chat.foot : Chat.foot + min(list.frame.height + 8, max(150, asking ? min(560, high * 0.64) : min(360, high * 0.42))) }

    /// Whether the newest request waits for ticks: then its button is in sight with them.
    private var asking: Bool { talks.last.map { t in t.stage == .done && t.choices.contains { $0.many && !$0.sent } } ?? false }

    private func lay(_ s: CGSize) {
        fold.isHidden = talks.isEmpty
        let f = fold.isHidden ? 0 : fold.intrinsicContentSize.width
        // The button stands beside the column when there is room, and takes some of it when there is none.
        let beside = column.x + column.width + 14 + f <= s.width - 16
        let top = s.height - Chat.foot
        box.frame = CGRect(x: column.x, y: top + 10, width: max(80, column.width - (beside || f == 0 ? 0 : f + 14)), height: 32)
        fold.frame = CGRect(x: box.frame.maxX + 14, y: top + 12, width: f, height: 28)
        scroll.isHidden = !open || talks.isEmpty
        scroll.frame = CGRect(x: 0, y: 1, width: s.width, height: max(0, top - 1))
        pile()
    }

    private func pile() {
        let w = scroll.frame.width
        guard w > 0 else { return }
        var y = Chat.air
        for v in views.reversed() { let h = v.fit(column.width); v.frame = CGRect(x: column.x, y: y, width: column.width, height: h); y += h + (v.folded ? 6 : 16) }
        list.setFrameSize(CGSize(width: w, height: y))
        edge.frame = CGRect(x: 0, y: scroll.frame.maxY - 20, width: w - 14, height: 20)
        dim()
    }
    /// The last line fades where more follows below.
    private func dim() { edge.isHidden = scroll.isHidden || scroll.contentView.bounds.maxY >= list.frame.height - 8 }

    func add(_ t: Talk) {
        talks.append(t)
        let v = TalkView(t)
        v.onOpen = { [weak self] in self?.onOpen?($0) }
        v.onChange = { [weak self] in self?.show(t) }
        v.onSee = { [weak self] in self?.onSee?($0) }
        views.append(v)
        if views.count > 30 { views.removeFirst().removeFromSuperview(); talks.removeFirst() }
        list.addSubview(v)
        // Only the newest is open, so that there is one question at a time and one undo close to its answer.
        for o in views where o !== v { o.last = false; o.build() }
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
    var onOpen: ((UInt32) -> Void)?, onChange: (() -> Void)?, onSee: ((Talk.Diff) -> Void)?
    /// Whether it is the newest. The others show one line, until they are pressed.
    var last = true
    private var wanted = false
    var folded: Bool { !last && !wanted && talk.stage != .working }
    private let vein: Vein
    private var parts: [(view: NSView, high: (CGFloat) -> CGFloat)] = []
    private var stage: StageLine?, act: Press?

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
        let asked = talk.words + (talk.on.map { " (\($0))" } ?? ""), folded = folded
        if !folded { text(asked, Ink.white, Face.plain(13), gap: 2) }
        let s = StageLine(talk, vein, folded ? asked : nil)
        s.onPress = last ? nil : { [weak self] in guard let self else { return }; wanted.toggle(); onChange?() }
        act = talk.stage == .working ? talk.stop.map { f in Press("stop", nil, .boxed) { f() } } : talk.undo == nil ? nil : Press(talk.undoes, nil, last ? .boxed : .quiet, tip: "Take back what this did") { [weak self] in self?.back() }
        stage = s
        vein.onBeat = { [weak self, weak s] in s?.needsDisplay = true; self?.place() }
        let high: CGFloat = act != nil && (last || talk.stage == .working) ? 36 : 28
        parts.append((s, { _ in high }))
        let busy = talk.stage == .working
        // It stays in the tree at no height, as it also keeps the time of the drop.
        parts.append((vein, { _ in busy ? Vein.high : 0 }))
        vein.isHidden = !busy
        if !folded { more() }
        for p in parts { addSubview(p.view) }
        if let act { addSubview(act) }
        vein.refresh()
    }

    private func more() {
        if !talk.answer.isEmpty { text(talk.answer, talk.stage == .failed ? Ink.rose : Ink.body, Face.plain(13)) }
        for d in talk.diffs.prefix(6) { let p = Line(d.title, d.was.isEmpty ? "new note" : d.said + (d.said.isEmpty ? "" : ", ") + "press to see what changed", d.was.isEmpty ? .plus : .eye) { [weak self] in d.was.isEmpty ? self?.onOpen?(d.id) : self?.onSee?(d) }; parts.append((p, p.high)) }
        if talk.diffs.count > 6 { text("and \(talk.diffs.count - 6) more", Ink.dim, Face.plain(12)) }
        // What it was made from comes after what was made.
        for r in talk.rows { let p = Line(r.title, r.why, .page) { [weak self] in self?.onOpen?(r.id) }; parts.append((p, p.high)) }
        for (i, c) in talk.choices.enumerated() { choice(i, c) }
    }

    private func choice(_ i: Int, _ c: Talk.Choice) {
        // What it is about stands apart from what was done.
        if i == 0, !talk.rows.isEmpty || !talk.diffs.isEmpty { parts.append((NSView(), { _ in 8 })) }
        text(c.question, c.sent ? Ink.dim : Ink.white, c.sent ? Face.plain(13) : Face.bold(13), gap: 4)
        if c.sent {
            if c.out { return }
            let n = c.picked.count
            if c.many { text("\(n) picked", Ink.dim, Face.plain(12)) } else if let k = c.picked.first, c.options.indices.contains(k) { text(c.options[k].words, Ink.dim, Face.plain(12)) }
            return
        }
        if c.many {
            let from = c.group?.from ?? c.options.count, rest = from..<c.options.count
            func line(_ on: Bool, _ p: Line) { p.ticks = true; p.short = from > 3 || c.wide; p.lit = on; parts.append((p, p.high)) }
            func each(_ k: Int) { let o = c.options[k], on = c.picked.contains(k); line(on, Line(o.words, o.why, on ? .tick : .box, see: o.see.map { ("compare", $0) }) { [weak self] in self?.pick(i, k) }) }
            for k in 0..<from { each(k) }
            if let g = c.group, !rest.isEmpty {
                let some = c.picked.filter(rest.contains).count, on = some == rest.count
                line(on, Line(g.words, some == 0 || on ? g.why : "\(some) of \(rest.count) ticked", on ? .tick : .box, see: (c.wide ? "hide them" : "show each", { [weak self] in self?.talk.choices[i].wide.toggle(); self?.onChange?() })) { [weak self] in
                    guard let self, talk.choices.indices.contains(i), !talk.choices[i].sent else { return }
                    if on { talk.choices[i].picked.subtract(rest) } else { talk.choices[i].picked.formUnion(rest) }
                    onChange?()
                })
                if c.wide {
                    for k in rest.prefix(Talk.Choice.most) { each(k) }
                    if rest.count > Talk.Choice.most { text("The other \(rest.count - Talk.Choice.most) are only ticked all together.", Ink.dim, Face.plain(12)) }
                }
            }
            let b = Press(c.go(c.picked.count), nil, .main) { [weak self] in self?.send(i) }
            b.isEnabled = !c.picked.isEmpty
            let h = Hold([b] + c.also.enumerated().map { k, a in Press(a.words, nil, .boxed, tip: a.tip) { [weak self] in self?.other(i, k) } })
            parts.append((h, h.high))
            return
        }
        let all = c.options.enumerated().map { k, o in Press(o.words, nil, k == 0 && talk.asks ? .main : .boxed, tip: o.why) { [weak self] in if let f = o.see { f() } else { self?.pick(i, k) } } }
        let h = Hold(all)
        parts.append((h, h.high))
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

    private func other(_ i: Int, _ k: Int) {
        guard talk.choices.indices.contains(i), !talk.choices[i].sent, talk.choices[i].also.indices.contains(k) else { return }
        let c = talk.choices[i]
        talk.choices[i].sent = true
        talk.choices[i].out = true
        c.also[k].does()
    }

    private func back() {
        guard let undo = talk.undo else { return }
        talk.undo = nil
        undo { [weak self] left in
            guard let self else { return }
            talk.undone()
            talk.answer += (talk.answer.isEmpty ? "" : "\n\n") + (left.isEmpty ? "Undone." : left)
            onChange?()
        }
        onChange?()
    }

    func fit(_ w: CGFloat) -> CGFloat {
        var y: CGFloat = 0
        for p in parts { let h = p.high(w); p.view.frame = CGRect(x: 0, y: y, width: w, height: h); y += h }
        place()
        return y
    }

    /// The button stands right after the words about how it is.
    private func place() {
        guard let act, let stage else { return }
        let a = act.intrinsicContentSize
        stage.room = a.width + 16
        let to = CGRect(x: stage.end + 16, y: stage.frame.minY + (stage.frame.height - a.height) / 2, width: a.width, height: a.height)
        if act.frame != to { act.frame = to }
    }

    /// Buttons at their own size, one after the other, on as many rows as they need.
    private final class Hold: NSView {
        private let all: [Press]
        init(_ b: [Press]) { all = b; super.init(frame: .zero); b.forEach(addSubview) }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        private func lay(_ w: CGFloat, _ each: (Press, CGRect) -> Void) -> CGFloat {
            var x: CGFloat = 0, y: CGFloat = 4
            for b in all {
                let s = b.intrinsicContentSize
                if x > 0, x + s.width > w { x = 0; y += 36 }
                each(b, CGRect(x: x, y: y, width: s.width, height: s.height))
                x += s.width + 10
            }
            return y + 36
        }
        func high(_ w: CGFloat) -> CGFloat { lay(w) { _, _ in } }
        override func layout() { super.layout(); _ = lay(bounds.width) { $0.frame = $1 } }
    }

    private final class StageLine: NSView {
        private let talk: Talk, vein: Vein, asked: String?
        var onPress: (() -> Void)?
        /// What the button after it takes.
        var room: CGFloat = 0
        init(_ t: Talk, _ v: Vein, _ asked: String?) {
            (talk, vein, self.asked) = (t, v, asked)
            super.init(frame: .zero)
            setAccessibilityElement(true); setAccessibilityRole(asked == nil ? .staticText : .button); setAccessibilityLabel((asked.map { $0 + ", " } ?? "") + words)
            if asked != nil { toolTip = "Show the answer" }
        }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        private var words: String {
            switch talk.stage {
            case .working: let n = Int(Date().timeIntervalSince(talk.began)); return talk.step + (n < 2 ? "" : n < 60 ? ", \(n) s" : ", \(n / 60) min \(n % 60) s")
            case .done:
                let n = talk.left, idle = talk.undo == nil && talk.diffs.isEmpty
                if n == 0 { return "done" }
                if asked != nil { return idle ? "not answered" : "\(n) \(n == 1 ? "question" : "questions") not answered" }
                return talk.waits ? "nothing done yet, this needs your answer" : idle ? "waiting for your answer" : "done, and \(n == 1 ? "a question is" : "\(n) questions are") left"
            case .failed: return "didn't work"
            case .stopped: return "stopped"
            }
        }
        private var state: NSAttributedString { words.ink(talk.stage == .failed ? Ink.rose : talk.stage == .working || talk.left > 0 ? Ink.body : Ink.dim, Face.plain(12)) }
        private var head: CGFloat { asked.map { min(bounds.width - 26 - state.size().width - 24 - room, $0.ink(Ink.dim, Face.plain(13)).size().width) + 14 } ?? 0 }
        /// Where its words end.
        var end: CGFloat { min(26 + head + ceil(state.size().width), bounds.width - room + 16) }
        override func draw(_ r: NSRect) {
            let good = talk.stage == .working || talk.stage == .done, b = vein.beat, down = ((bounds.height - 28) / 2).rounded()
            Drop.draw(at: CGPoint(x: 9, y: 14 + down), dots: b.dots, pitch: 1.1, lit: good, hit: b.hit)
            if let asked { asked.ink(Ink.dim, Face.plain(13)).draw(with: CGRect(x: 26, y: 5 + down, width: head - 14, height: 18), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]) }
            state.draw(with: CGRect(x: 26 + head, y: 6 + down, width: max(0, bounds.width - 26 - head - room), height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        override func mouseUp(with e: NSEvent) { onPress?() }
        override func mouseDown(with e: NSEvent) {}
        override func accessibilityPerformPress() -> Bool { onPress?(); return onPress != nil }
        override func resetCursorRects() { if onPress != nil { addCursorRect(bounds, cursor: .pointingHand) } }
    }
}

/// A row to press: an icon, words, and why in grey below them. At its right it may have a button to look at what it is about.
private final class Line: NSControl {
    private let words: String, why: String?, icon: Icon, does: () -> Void, see: Press?
    /// Whether the grey words keep to one line, in a long row of these.
    var short = false
    var ticks = false { didSet { setAccessibilityRole(.checkBox) } }
    var lit = false { didSet { needsDisplay = true; setAccessibilityValue(ticks ? (lit ? 1 : 0) as Any : lit ? "picked" : "") } }
    private var near = false { didSet { needsDisplay = true } }

    init(_ words: String, _ why: String?, _ icon: Icon, see: (words: String, does: () -> Void)? = nil, _ does: @escaping () -> Void) {
        (self.words, self.why, self.icon, self.does) = (words, why, icon, does)
        self.see = see.map { f in Press(f.words, .eye, .quiet, tip: f.words == "compare" ? "See both side by side" : nil, f.does) }
        super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(why.map { "\(words), \($0)" } ?? words)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        if let v = self.see { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    private var side: CGFloat { see.map { $0.intrinsicContentSize.width + 16 } ?? 0 }
    override func layout() { super.layout(); if let see { let s = see.intrinsicContentSize; see.frame = CGRect(x: bounds.width - s.width - 6, y: 2, width: s.width, height: 24) } }
    private func size(_ s: String, _ f: NSFont, _ w: CGFloat) -> CGFloat { ceil(s.ink(Ink.dim, f).boundingRect(with: CGSize(width: max(40, w - 24 - side), height: 400), options: .usesLineFragmentOrigin).height) }
    func high(_ w: CGFloat) -> CGFloat { size(words, Face.plain(13), w) + (why.map { short ? 17 : size($0, Face.plain(12), w) + 1 } ?? 0) + 9 }

    override func draw(_ r: NSRect) {
        if near { Ink.wash.setFill(); bounds.fill() }
        icon.draw(in: CGRect(x: 2, y: 6, width: 13, height: 13), lit ? .wet : ticks || near ? .near : .dry)
        let h = size(words, Face.plain(13), bounds.width), w = bounds.width - 24 - side
        words.ink(lit || near ? Ink.white : Ink.body, Face.plain(13)).draw(with: CGRect(x: 24, y: 4, width: w, height: h), options: .usesLineFragmentOrigin)
        if let why { why.ink(Ink.dim, Face.plain(12)).draw(with: CGRect(x: 24, y: 5 + h, width: w, height: short ? 17 : bounds.height - h), options: short ? [.usesLineFragmentOrigin, .truncatesLastVisibleLine] : .usesLineFragmentOrigin) }
    }

    override func mouseEntered(with e: NSEvent) { near = true }
    override func mouseExited(with e: NSEvent) { near = false }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { if isEnabled, bounds.contains(convert(e.locationInWindow, from: nil)) { does() } }
    override func accessibilityPerformPress() -> Bool { if isEnabled { does() }; return isEnabled }
    override func accessibilityChildren() -> [Any]? { see.map { [$0] } ?? [] }
}
