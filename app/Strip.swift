import AppKit

/// The strip below the text: what happened, what needs an answer, or a formula to take or leave.
final class Strip: NSView {
    typealias Act = (words: String, does: () -> Void)
    /// What a message is about, for one that means nothing once that is over.
    enum About { case page, saving, secret, kept, lost, dropped }
    private struct Note { let words: String, acts: [Act], about: About? }

    var onSize: (() -> Void)?
    var onUse: (() -> Void)?, onLeave: (() -> Void)?
    /// What tells something and goes by itself, and what stands until it is answered.
    private var told: Note?, asked: [Note] = []
    private var note: Note? { told ?? asked.last }
    private var idea: (words: String, at: Int, of: Int, sheet: Sheet)?
    private var timer: Timer?
    private var acts: [Press] = []
    private lazy var use = Press("use it", .heart, .main, tip: "Put this formula in place of the words (Command Return)") { [weak self] in self?.onUse?() }
    private lazy var leave = Press("leave it", nil, .boxed, tip: "Keep the words as they are") { [weak self] in self?.onLeave?() }
    private lazy var shut = Press("", .cross, .quiet, tip: "Close") { [weak self] in self?.quiet() }

    var says: String? { note?.words }
    override var isFlipped: Bool { true }
    /// Whether a formula is there to be taken.
    var offers: Bool { note == nil && idea != nil }

    // MARK: Saying

    /// Tells something, for a while.
    func say(_ s: String, _ a: Act? = nil, or b: Act? = nil, about: About? = nil) {
        told = Note(words: s, acts: [a, b].compactMap { $0 }, about: about)
        timer?.invalidate()
        timer = .scheduledTimer(withTimeInterval: a == nil ? 7 : b == nil ? 14 : 45, repeats: false) { [weak self] _ in self?.quiet() }
        speak(s)
        changed()
    }

    /// Asks something. It stands until one of the answers is pressed, or until it is `over`.
    func ask(_ about: About, _ s: String, _ a: [Act]) {
        let new = !asked.contains { $0.about == about && $0.words == s }
        asked.removeAll { $0.about == about }
        asked.append(Note(words: s, acts: a, about: about))
        if new { speak(s) }
        changed()
    }

    private func speak(_ s: String) { NSAccessibility.post(element: NSApp.mainWindow ?? self, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.medium.rawValue]) }

    /// Takes away what only tells something.
    func quiet() { timer?.invalidate(); guard told != nil else { return }; told = nil; changed() }
    /// Takes away what is about this, a question as well.
    func over(_ a: About) {
        let n = asked.count
        asked.removeAll { $0.about == a }
        if told?.about == a { quiet() } else if asked.count != n { changed() }
    }

    func offer(_ w: String?, _ at: Int, _ of: Int, _ s: Sheet?) {
        if let w, let s {
            idea = (w, at, of, s)
            // What only tells something makes room for what asks something.
            if told?.acts.isEmpty ?? false { timer?.invalidate(); told = nil }
        } else if idea == nil { return } else { idea = nil }
        changed()
    }

    private func press(_ n: Note, _ k: Int) {
        if told != nil { timer?.invalidate(); told = nil } else { asked.removeAll { $0.about == n.about } }
        changed()
        n.acts[k].does()
    }

    private func changed() {
        subviews.forEach { $0.removeFromSuperview() }
        acts = []
        if let n = note {
            // Red is the answer to a question. A way back is only there, and throwing words away does not call for a press.
            acts = n.acts.indices.map { k in Press(n.acts[k].words, nil, told != nil || n.about == .dropped ? .boxed : k == 0 ? .main : n.about == .lost ? .quiet : .boxed) { [weak self] in self?.press(n, k) } }
            acts.forEach(addSubview)
            if told != nil { addSubview(shut) }
        } else if idea != nil { addSubview(use); addSubview(leave) }
        needsLayout = true; needsDisplay = true
        onSize?()
    }

    // MARK: Room

    private var wide: CGFloat { superview?.bounds.width ?? bounds.width }
    private var cross: CGFloat { told == nil ? 0 : 32 }
    private var held: CGFloat { acts.reduce(0) { $0 + $1.intrinsicContentSize.width + 10 } }
    /// The buttons go below the words when they would leave those too little room, or more than three lines.
    private var below: Bool { !acts.isEmpty && (wide - 52 - 24 - cross - held < 260 || note.map { tall($0.words, wide - 52 - 24 - cross - held - 6) > 48 } ?? false) }
    private var room: CGFloat { max(120, wide - 52 - 24 - cross - (below ? 0 : held + 6)) }
    private func tall(_ s: String, _ w: CGFloat? = nil) -> CGFloat { ceil(words(s).boundingRect(with: CGSize(width: w ?? room, height: 400), options: .usesLineFragmentOrigin).height) }
    private func words(_ s: String) -> NSAttributedString { s.ink(Ink.body, Face.plain(12)) }
    var wanted: CGFloat {
        if let n = note { return max(52, tall(n.words) + 30 + (below ? 38 : 0)) }
        return idea == nil ? 0 : max(64, paper.height + 24)
    }

    /// Where the formula stands on its sheet, and the room it is shown in.
    private var ink: CGRect {
        guard let s = idea?.sheet else { return .zero }
        var r = CGRect.null
        for n in s.runs { for p in n.places { r = r.union(CGRect(x: p.x, y: -p.y - CGFloat(n.size), width: CGFloat(n.size) * 0.62, height: CGFloat(n.size) * 1.35)) } }
        for b in s.bars { r = r.union(b.box) }
        return r
    }
    private var paper: CGSize { let r = ink; let k = min(1.45, max(0.4, (bounds.width - 48) * 0.5 / max(r.width, 1))); return CGSize(width: r.width * k + 20, height: r.height * k + 10) }

    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        if let n = note {
            shut.frame = CGRect(x: w - 38, y: below ? 14 : (h - 24) / 2, width: 20, height: 24)
            var x = below ? 52 : w - 24 - cross - held + 10
            let y = below ? 15 + tall(n.words) + 10 : (h - 28) / 2
            // The answer that is meant stands first, right after the words.
            for a in acts { let s = a.intrinsicContentSize.width; a.frame = CGRect(x: x, y: y, width: s, height: 28); x += s + 10 }
        } else {
            let u = use.intrinsicContentSize, l = leave.intrinsicContentSize
            leave.frame = CGRect(x: w - 24 - l.width, y: (h - 28) / 2, width: l.width, height: 28)
            use.frame = CGRect(x: leave.frame.minX - 10 - u.width, y: (h - 28) / 2, width: u.width, height: 28)
        }
    }

    override func draw(_ dirty: NSRect) {
        Ink.field.setFill(); bounds.fill()
        Ink.line.setFill(); CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        let h = bounds.height
        if let note {
            let high = tall(note.words), y = below ? 15 : (h - high) / 2
            (note.about == .secret || note.about == .kept ? Icon.lock : .voice).draw(in: CGRect(x: 28, y: (y + high / 2 - 6.5).rounded(), width: 13, height: 13), .wet)
            words(note.words).draw(with: CGRect(x: 52, y: y, width: room, height: high + 2), options: .usesLineFragmentOrigin)
            return
        }
        guard let idea, let c = NSGraphicsContext.current?.cgContext else { return }
        let r = ink, p = paper, k = (p.width - 20) / max(r.width, 1)
        let sheet = CGRect(x: 28, y: ((h - p.height) / 2).rounded(), width: p.width, height: p.height)
        Ink.ground.setFill(); sheet.fill()
        c.saveGState()
        c.clip(to: sheet)
        c.translateBy(x: sheet.minX + 10 - r.minX * k, y: sheet.minY + 5 - r.minY * k)
        c.scaleBy(x: k, y: -k)
        idea.sheet.draw(c, .screen) { _ in nil }
        c.restoreGState()
        let x = sheet.maxX + 14, wide = use.frame.minX - x - 12
        guard wide > 60 else { return }
        "for \"\(idea.words)\"".ink(Ink.dim, Face.plain(12)).draw(with: CGRect(x: x, y: h / 2 - (idea.of > 1 ? 18 : 9), width: wide, height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if idea.of > 1 { "\(idea.of - 1) more".ink(Ink.faint, Face.plain(11)).draw(at: CGPoint(x: x, y: h / 2 + 2)) }
    }
}
