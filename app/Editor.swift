import AppKit

extension NSAttributedString.Key {
    /// On words typed since the last formatting; their lines may still be given marks.
    static let rough = NSAttributedString.Key("galley.rough")
    /// On words typed since the note was opened.
    fileprivate static let typed = NSAttributedString.Key("galley.typed")
    /// What a line ends inside of: 1 code, 2 displayed math.
    fileprivate static let within = NSAttributedString.Key("galley.within")
}

/// Where the note is written. It holds the Markdown, the undo steps and the keyboard, and lies unseen over the
/// set page: what is seen, the caret and marked text as well, is where the engine says the words are.
final class Editor: NSTextView, NSTextStorageDelegate, NSViewToolTipOwner {
    var onEdit: (() -> Void)?
    /// The caret came to rest somewhere else.
    var onCaret: (() -> Void)?
    /// The number of a link that was pressed, from 1.
    var onLink: ((Int) -> Void)?
    /// What a link says when the pointer rests on it, and whether it takes the Command key to follow it.
    var link: ((Int) -> (tip: String, found: Bool)?)?
    var likely: (String, @escaping ([String]) -> Void) -> Void = { _, _ in }
    /// The same, waited for: when one is taken before the list has caught up with the letters.
    var likelyNow: (String) -> [String] = { _ in [] }
    /// What was typed when the titles that are shown were found.
    private var asked = ""
    /// Takes a picture that was dropped or pasted and answers what a note calls it.
    var takePicture: ((Data, String, String) -> String?)?
    /// Lines whose formatting was undone. They stay as they were typed.
    private(set) var declined: Set<String> = []
    private var fresh: NSRange?
    private var loading = false
    private var formatted: [String] = []

    private static let plain: [NSAttributedString.Key: Any] = [.font: Face.plain(14), .foregroundColor: NSColor.clear]

    private var paper: Paper!, desk: Desk!
    private let stick = CALayer()
    private var glows: [CALayer] = [], lines_: [CALayer] = [], flags: [CALayer] = [], finds: [CALayer] = []
    /// Words that need a look, and those that were searched for. Both are marked where they stand.
    private var flagged: [String] = [], sought: String?
    /// Whether somebody clicked or typed since the note was opened. Until then it is only read, and shows no marks.
    private var touched = false
    private static let invite = "The first line names the note. A $ starts a formula."
    /// What the page says while no note is open.
    var nothing = "No note is open." { didSet { if nothing != oldValue { point() } } }
    private let hint = Label("", Ink.faint)
    private let picks = Picks()
    var picking: Bool { !picks.isHidden }

    /// An editor over a page.
    static func make(_ paper: Paper, _ desk: Desk) -> Editor {
        let storage = NSTextStorage(), layout = NSLayoutManager(), box = NSTextContainer(size: NSSize(width: 800, height: CGFloat.greatestFiniteMagnitude))
        box.widthTracksTextView = false
        layout.allowsNonContiguousLayout = true
        layout.backgroundLayoutEnabled = false
        storage.addLayoutManager(layout)
        layout.addTextContainer(box)
        let e = Editor(frame: paper.table.bounds, textContainer: box)
        (e.paper, e.desk) = (paper, desk)
        e.isVerticallyResizable = false
        e.isHorizontallyResizable = false
        e.autoresizingMask = [.width, .height]
        e.drawsBackground = false
        e.wantsLayer = true
        e.insertionPointColor = .clear
        e.selectedTextAttributes = [:]
        e.typingAttributes = plain
        e.allowsUndo = true
        e.isRichText = false
        e.importsGraphics = false
        e.usesFindBar = true
        e.focusRingType = .none
        e.inlinePredictionType = .no
        if #available(macOS 15, *) { e.writingToolsBehavior = .none }
        for off in [\NSTextView.isAutomaticQuoteSubstitutionEnabled, \.isAutomaticDashSubstitutionEnabled, \.isAutomaticTextReplacementEnabled, \.isAutomaticSpellingCorrectionEnabled, \.isAutomaticLinkDetectionEnabled, \.isAutomaticDataDetectionEnabled, \.isContinuousSpellCheckingEnabled, \.smartInsertDeleteEnabled] { e[keyPath: off] = false }
        e.setAccessibilityLabel("Note, in Markdown")
        storage.delegate = e
        e.stick.backgroundColor = Ink.red.cgColor
        e.stick.zPosition = 10
        e.stick.actions = Editor.still
        paper.table.layer!.addSublayer(e.stick)
        paper.table.addSubview(e.hint)
        paper.table.addSubview(e)
        paper.table.addSubview(e.picks)
        e.hint.font = Type.font(0, 17.5).map { $0 as NSFont } ?? Face.plain(14)
        e.hint.stringValue = Editor.invite
        e.picks.onPick = { [weak e] in e?.take($0) }
        paper.onMoved = { [weak e] in e?.rest() }
        NotificationCenter.default.addObserver(e, selector: #selector(undone), name: .NSUndoManagerDidUndoChange, object: nil)
        return e
    }

    private static let still: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "frame": NSNull(), "contents": NSNull()]

    // Nothing of it is drawn.
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func draw(_ r: NSRect) {}
    override func drawBackground(in r: NSRect) {}
    override func drawInsertionPoint(in r: NSRect, color: NSColor, turnedOn: Bool) {}

    // MARK: Places

    /// The text as the engine counts it.
    private(set) var bytes = Data()
    private var wide = false
    /// Set between a change of the text and its reading: until then no place in it can be asked for.
    private var stale = false

    /// Reads the text again for the engine. Called once after each change.
    func measure() { stale = false; bytes = Data(string.utf8); wide = bytes.count != text.length }

    /// The last place that was asked for, in letters and in bytes. The next one is mostly near, so it is walked to
    /// from here and not from the start of the note.
    private var near = (unit: 0, byte: 0)

    private func walk(_ on: (_ unit: Int, _ byte: Int) -> Bool) {
        bytes.withUnsafeBytes { p in
            var (u, i) = near
            while i > 0, !on(u, i) { i -= 1; while i > 0, p[i] & 0xC0 == 0x80 { i -= 1 }; u -= p[i] >= 0xF0 ? 2 : 1 }
            while i < p.count, on(u, i) { let b = p[i]; i += b < 0x80 ? 1 : b < 0xE0 ? 2 : b < 0xF0 ? 3 : 4; u += b >= 0xF0 ? 2 : 1 }
            near = (u, i)
        }
    }

    /// The byte at a place in the text, and the place of a byte.
    func byte(_ at: Int) -> Int {
        guard wide else { return min(at, bytes.count) }
        walk { u, _ in u < at }
        return near.byte
    }
    func unit(_ byte: Int) -> Int {
        guard wide else { return min(byte, bytes.count) }
        walk { _, i in i < byte }
        return near.unit
    }

    /// Where the caret stands, when there is one: the marks around it are shown.
    var focus: Int? { touched && selectedRange().length == 0 && window?.firstResponder === self ? byte(selectedRange().location) : nil }

    private func rect(_ at: Int) -> CGRect? { desk.caret(byte(at)).map(paper.box(of:)) }
    private func place(_ p: CGPoint) -> Int { let q = paper.onPage(p); return unit(desk.hit(q.page, q.at)) }
    private func place(_ e: NSEvent) -> Int { place(paper.table.convert(e.locationInWindow, from: nil)) }

    /// Shows the caret or what is selected, on the page as it is set now.
    func point() {
        let r = selectedRange(), on = window?.firstResponder === self
        let spot = r.length == 0 ? rect(r.location) : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let spot, on, window?.isKeyWindow == true, isEditable { if stick.frame != spot || stick.isHidden { stick.frame = spot; stick.isHidden = false; blink() } } else { stick.isHidden = true }
        let marked = hasMarkedText() ? markedRange() : NSRange()
        lay(&glows, r.length == 0 ? [] : desk.patches(byte(r.location), byte(NSMaxRange(r))).map { paper.onTable($0.page, $0.box) }, on ? Ink.deep.withAlphaComponent(0.6) : Ink.line, -1)
        lay(&lines_, marked.length == 0 ? [] : desk.patches(byte(marked.location), byte(NSMaxRange(marked))).map { let b = paper.onTable($0.page, $0.box); return CGRect(x: b.minX, y: b.maxY - 2, width: b.width, height: 1) }, Ink.dim, 5)
        lay(&flags, flagged.flatMap { patches(Secrets.place(of: $0, in: text)) }, Ink.accent.withAlphaComponent(0.42), -1)
        lay(&finds, sought.map { patches(text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive])) } ?? [], Ink.edge, -1)
        CATransaction.commit()
        hint.isHidden = !string.isEmpty
        let says = isEditable ? Editor.invite : nothing
        if hint.stringValue != says { hint.stringValue = says }
        if !hint.isHidden, let b = rect(0) { hint.frame = CGRect(x: b.minX - 2, y: b.midY - 14, width: 520, height: 28) }
        if !picks.isHidden, let spot { picks.stand(below: spot, in: paper.contentView.bounds) }
    }

    private func lay(_ layers: inout [CALayer], _ boxes: [CGRect], _ colour: NSColor, _ z: CGFloat) {
        while layers.count < boxes.count { let l = CALayer(); l.zPosition = z; l.actions = Editor.still; paper.table.layer!.addSublayer(l); layers.append(l) }
        for (i, l) in layers.enumerated() { l.isHidden = i >= boxes.count; if i < boxes.count { l.frame = boxes[i]; l.backgroundColor = colour.cgColor } }
    }

    private func patches(_ r: NSRange) -> [CGRect] { r.location == NSNotFound || stale ? [] : desk.patches(byte(r.location), byte(NSMaxRange(r))).map { paper.onTable($0.page, $0.box).insetBy(dx: -2, dy: 0) } }

    /// Marks words on the page that need a look.
    func flag(_ words: [String]) { if words != flagged { flagged = words; if !stale { point() } } }

    /// Shows where a note says what was searched for: all of it, or the first of its words that is there.
    func seek(_ words: String) {
        guard let hit = ([words] + words.split(separator: " ").map(String.init)).first(where: { !$0.isEmpty && text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]).location != NSNotFound }) else { return }
        sought = hit
        point()
        let at = text.range(of: hit, options: [.caseInsensitive, .diacriticInsensitive]).location
        if let r = rect(at) { paper.see(r, middle: true) }
    }

    /// Sets the note again, and keeps what is read where it is: the line of the caret, or when the caret came into
    /// a formula, whose source then stands above it, what follows the formula.
    func hold(_ act: () -> Void) {
        let r = selectedRange()
        var at = min(r.location, text.length)
        while at < text.length {
            let line = text.lineRange(for: NSRange(location: at, length: 0))
            guard textStorage!.attribute(.within, at: NSMaxRange(line) - 1, effectiveRange: nil) as? Int == 2 || ending(line.location) == 2 else { break }
            at = NSMaxRange(line)
        }
        let was = rect(at)
        act()
        guard let was, let now = rect(at), abs(now.minY - was.minY) > 0.5, paper.contentView.bounds.intersects(was) else { return }
        shift(now.minY - was.minY)
    }

    private func shift(_ by: CGFloat) {
        let see = paper.contentView.bounds
        paper.contentView.scroll(to: paper.contentView.constrainBoundsRect(NSRect(origin: NSPoint(x: see.minX, y: see.minY + by), size: see.size)).origin)
        paper.reflectScrolledClipView(paper.contentView)
    }

    private func blink() {
        stick.removeAllAnimations()
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [1, 1, 0, 0]; a.keyTimes = [0, 0.55, 0.6, 1]; a.duration = 1.1; a.repeatCount = .infinity
        stick.add(a, forKey: "blink")
    }

    func seeCaret(middle: Bool = false) { if let r = rect(selectedRange().location) { paper.see(r, middle: middle) } }

    override func scrollRangeToVisible(_ r: NSRange) { if !loading, !stale, let b = rect(r.location) { paper.see(b) } }
    override func showFindIndicator(for r: NSRange) { scrollRangeToVisible(r) }
    override func firstRect(forCharacterRange r: NSRange, actualRange: NSRangePointer?) -> NSRect {
        actualRange?.pointee = r
        guard let b = rect(r.location), let window else { return .zero }
        return window.convertToScreen(paper.table.convert(b, to: nil))
    }
    override func characterIndexForInsertion(at p: NSPoint) -> Int { place(paper.table.convert(p, from: self)) }
    override func characterIndex(for p: NSPoint) -> Int { window.map { place(paper.table.convert($0.convertPoint(fromScreen: p), from: nil)) } ?? 0 }
    override func accessibilityFrame(for r: NSRange) -> NSRect { firstRect(forCharacterRange: r, actualRange: nil) }

    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { DispatchQueue.main.async { self.onCaret?() } }; return ok }
    override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); if ok { picks.hide(); DispatchQueue.main.async { self.onCaret?() } }; return ok }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] { NotificationCenter.default.addObserver(self, selector: #selector(keyed), name: n, object: window) }
    }
    @objc private func keyed() { point() }

    var text: NSString { string as NSString }

    // MARK: The whole text

    /// Shows another note.
    func open(_ s: String) {
        settleLetters()
        loading = true
        touched = false; sought = nil
        textStorage!.setAttributedString(NSAttributedString(string: s, attributes: Editor.plain))
        typingAttributes = Editor.plain
        undoManager?.removeAllActions()
        declined = []
        formatted = []
        paint(NSRange(location: 0, length: text.length))
        setSelectedRange(NSRange(location: 0, length: 0))
        loading = false
        measure()
        picks.hide()
        paper.contentView.scroll(to: .zero)
        paper.reflectScrolledClipView(paper.contentView)
    }

    /// Takes in what somebody else wrote to the note, and leaves the caret by the same words when it can.
    func adopt(_ s: String) {
        let caret = selectedRange().location, before = text.substring(to: min(caret, text.length))
        let common = (s as NSString).commonPrefix(with: before, options: .literal)
        let shift = (s as NSString).length - text.length
        let same = (common as NSString).length == caret
        let see = paper.contentView.bounds.origin, was = touched
        open(s)
        let at = same ? caret : max(0, min(caret + shift, text.length))
        setSelectedRange(NSRange(location: at, length: 0))
        touched = was
        paper.contentView.scroll(to: see)
    }

    // MARK: Changes

    func textStorage(_ s: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
        guard mask.contains(.editedCharacters) else { return }
        // What stands before the change keeps its place; `bytes` is still the text before it.
        if near.unit > range.location { if stale || range.location == 0 { near = (0, 0) } else { _ = byte(range.location); if near.unit > range.location { near = (0, 0) } } }
        stale = true
        if loading { return }
        fresh = fresh.map { NSUnionRange(NSRange(location: min($0.location, range.location), length: min($0.length + max(changeInLength, 0), s.length - min($0.location, range.location))), range) } ?? range
    }

    override func didChangeText() {
        super.didChangeText()
        if let f = fresh {
            fresh = nil
            let r = NSIntersectionRange(f, NSRange(location: 0, length: text.length))
            if undoManager?.isUndoing != true && undoManager?.isRedoing != true && !shaping && r.length > 0 { textStorage!.addAttributes([.rough: true, .typed: true], range: r) }
            paint(r)
        }
        changed()
    }

    /// Letters that an input method is still putting together show on the page as well.
    override func setMarkedText(_ s: Any, selectedRange r: NSRange, replacementRange p: NSRange) {
        super.setMarkedText(s, selectedRange: r, replacementRange: p)
        changed()
    }
    override func unmarkText() { super.unmarkText(); point() }
    /// Takes the letters an input method has not finished as they stand.
    private func settleLetters() { if hasMarkedText() { unmarkText(); inputContext?.discardMarkedText() } }

    private func changed() {
        guard !loading else { return }
        if !shaping { touched = true }
        sought = nil
        measure()
        goal = nil
        onEdit?()
        seeCaret()
        offer()
    }

    private var shaping = false, dragging = false

    /// Puts another text in place of a part, as one step that can be undone. The caret stays by its words.
    func put(_ new: String, in r: NSRange, name: String) {
        settleLetters()
        let was = touched
        defer { touched = was }
        let caret = selectedRange(), old = text.substring(with: r), shift = (new as NSString).length - r.length
        breakUndoCoalescing()
        undoManager?.beginUndoGrouping()
        rest(caret)
        guard shouldChangeText(in: r, replacementString: new) else { undoManager?.endUndoGrouping(); return }
        shaping = true
        // Words that were typed stay typed when they are given marks.
        let mine = Editor.plain.merging(wasTyped(r) ? [.typed: true] : [:]) { a, _ in a }
        textStorage!.replaceCharacters(in: r, with: NSAttributedString(string: new, attributes: mine))
        didChangeText()
        rest(caret)
        undoManager?.setActionName(name)
        undoManager?.endUndoGrouping()
        shaping = false
        breakUndoCoalescing()
        formatted.append(old)
        let at = caret.location >= NSMaxRange(r) ? caret.location + shift : caret.location <= r.location ? caret.location : place(old as NSString, new as NSString, caret.location - r.location) + r.location
        setSelectedRange(NSRange(location: max(0, min(at, text.length)), length: caret.location >= NSMaxRange(r) || NSMaxRange(caret) <= r.location ? caret.length : 0))
    }

    /// Undo selects what it brings back, and the next letter would replace it all: the caret goes back to where it was instead.
    /// Asked for on both sides of a change, so that redo ends with it too.
    private func rest(_ caret: NSRange) {
        undoManager?.registerUndo(withTarget: self) { e in
            let now = e.selectedRange()
            e.setSelectedRange(NSRange(location: min(caret.location, e.text.length), length: caret.location + caret.length <= e.text.length ? caret.length : 0))
            e.rest(NSRange(location: NSMaxRange(now), length: 0))
        }
    }

    /// Makes this the text, changing only the part that differs.
    func turn(into s: String, name: String) {
        let old = text, new = s as NSString, most = min(old.length, new.length)
        var a = 0, b = 0
        while a < most, old.character(at: a) == new.character(at: a) { a += 1 }
        while b < most - a, old.character(at: old.length - 1 - b) == new.character(at: new.length - 1 - b) { b += 1 }
        // Never in the middle of a letter that takes two.
        if a > 0, UTF16.isLeadSurrogate(old.character(at: a - 1)) { a -= 1 }
        if b > 0, UTF16.isTrailSurrogate(old.character(at: old.length - b)) { b -= 1 }
        put(new.substring(with: NSRange(location: a, length: new.length - a - b)), in: NSRange(location: a, length: old.length - a - b), name: name)
    }

    /// Where a place in a text went when marks were added around its words.
    private func place(_ old: NSString, _ new: NSString, _ at: Int) -> Int {
        var i = 0, k = 0
        while i < at && k < new.length { if old.character(at: i) == new.character(at: k) { i += 1 } else if old.character(at: i) == 10 || old.character(at: i) == 32 { i += 1; continue }; k += 1 }
        return k
    }

    @objc private func undone(_ n: Notification) {
        guard (n.object as? UndoManager) === undoManager, undoManager != nil else { return }
        // What was formatted and is back as it was is not formatted again.
        for old in formatted where text.range(of: old).location != NSNotFound { for l in old.split(separator: "\n") { declined.insert(l.trimmingCharacters(in: .whitespaces)) } }
    }

    /// The lines around the caret, up to the nearest empty ones: what somebody is writing now.
    var block: NSRange {
        let at = selectedRange(), t = text
        var (from, to) = (t.lineRange(for: at).location, NSMaxRange(t.lineRange(for: at)))
        while from > 0, !blank(from - 1) { from = t.lineRange(for: NSRange(location: from - 1, length: 0)).location }
        while to < t.length, !blank(to) { to = NSMaxRange(t.lineRange(for: NSRange(location: to, length: 0))) }
        return NSRange(location: from, length: to - from)
    }

    /// Does something to the note, and leaves the caret where it was in the window.
    func steady(_ act: () -> Void) {
        let was = rect(selectedRange().location)
        act()
        guard let was, let now = rect(selectedRange().location), abs(now.minY - was.minY) > 0.5 else { return }
        shift(now.minY - was.minY)
    }

    /// The lines that are not empty.
    struct Line { let range: NSRange, text: String, rough: Bool }
    func lines() -> [Line] {
        Editor.lines(of: text).map { l in
            var all = NSRange()
            let v = textStorage!.attribute(.rough, at: l.range.location, longestEffectiveRange: &all, in: l.range)
            return Line(range: l.range, text: l.text, rough: v != nil && all.length == l.range.length)
        }
    }

    /// Those of any text. `each` hears of every line, empty ones too.
    static func lines(of t: NSString, each: (NSRange, Bool) -> Void = { _, _ in }) -> [Line] {
        var out: [Line] = []
        var at = 0
        while at < t.length {
            var end = 0, content = 0
            t.getLineStart(nil, end: &end, contentsEnd: &content, for: NSRange(location: at, length: 0))
            let r = NSRange(location: at, length: content - at), s = t.substring(with: r), empty = s.allSatisfy(\.isWhitespace)
            each(r, empty)
            if !empty { out.append(Line(range: r, text: s, rough: false)) }
            at = end
        }
        return out
    }

    /// Whether a line stands in code or in displayed math.
    func inside(_ r: NSRange) -> Bool { ending(r.location) != 0 || r.length > 0 && textStorage!.attribute(.within, at: r.location, effectiveRange: nil) as? Int ?? 0 != 0 }

    func wasTyped(_ r: NSRange) -> Bool {
        var yes = false
        textStorage!.enumerateAttribute(.typed, in: r) { v, _, stop in if v != nil { yes = true; stop.pointee = true } }
        return yes
    }

    func settle(_ r: NSRange) { textStorage!.removeAttribute(.rough, range: NSIntersectionRange(r, NSRange(location: 0, length: text.length))) }

    // MARK: Keys

    private static let item = try! NSRegularExpression(pattern: #"^\s*([-*+](\s+\[[ xX]\])?|\d{1,4}[.)]|>)\s+"#)

    /// The sign at the head of a line, as "  - ", up to where its words start.
    private func sign(_ line: NSRange) -> NSRange? {
        guard ending(line.location) == 0 else { return nil }
        return Editor.item.firstMatch(in: string, range: line)?.range
    }

    private func blank(_ at: Int) -> Bool { text.substring(with: text.lineRange(for: NSRange(location: at, length: 0))).allSatisfy(\.isWhitespace) }

    override func insertNewline(_ sender: Any?) {
        if let t = chosen() { take(t); return }
        // A list goes on by itself; Return on an empty item ends it.
        let caret = selectedRange(), t = text, line = t.lineRange(for: NSRange(location: caret.location, length: 0))
        let whole = t.substring(with: line).trimmingCharacters(in: .newlines)
        if ending(line.location) != 0 {
            // Code keeps its indent.
            insertText("\n" + whole.prefix { $0 == " " || $0 == "\t" }.prefix(caret.location - line.location), replacementRange: caret)
            return
        }
        if caret.length == 0, let m = sign(line), caret.location >= NSMaxRange(m) {
            let mark = t.substring(with: m)
            if m.length >= (whole as NSString).length {
                if mark.hasPrefix(" "), indent(-1) { return }
                // An empty line has to part what follows from the list.
                let up = line.location > 0 && !blank(line.location - 1)
                insertText(up ? "\n" : "", replacementRange: NSRange(location: line.location, length: (whole as NSString).length))
                return
            }
            var next = mark.replacingOccurrences(of: "[x]", with: "[ ]", options: .caseInsensitive)
            if let n = Int(mark.filter(\.isNumber)), let d = mark.range(of: #"\d+"#, options: .regularExpression) { next = mark.replacingCharacters(in: d, with: String(n + 1)) }
            insertText("\n" + next, replacementRange: caret)
            // The mark came from us, so only what follows is new.
            settle(NSRange(location: caret.location, length: (next as NSString).length + 1))
            return
        }
        insertText("\n", replacementRange: caret)
    }

    /// Shift Return: another line of the same item or paragraph.
    override func insertLineBreak(_ sender: Any?) {
        let caret = selectedRange(), line = text.lineRange(for: NSRange(location: caret.location, length: 0))
        insertText("\n" + String(repeating: " ", count: sign(line)?.length ?? 0), replacementRange: caret)
    }

    override func deleteBackward(_ sender: Any?) {
        let caret = selectedRange(), line = text.lineRange(for: NSRange(location: caret.location, length: 0))
        // A bullet is one thing to the eye, so it goes as one.
        if caret.length == 0, !hasMarkedText(), let m = sign(line), caret.location == NSMaxRange(m) {
            if text.substring(with: m).hasPrefix(" "), indent(-1) { return }
            // What is written there now is no part of the item above.
            insertText(line.location > 0 && !blank(line.location - 1) ? "\n" : "", replacementRange: m)
            return
        }
        super.deleteBackward(sender)
    }
    override func deleteToBeginningOfLine(_ s: Any?) { erase(to: unit(desk.edge(byte(selectedRange().location), end: false))) }
    override func deleteToEndOfLine(_ s: Any?) { erase(to: unit(desk.edge(byte(selectedRange().location), end: true))) }
    private func erase(to: Int) {
        let r = selectedRange(), at = r.location
        insertText("", replacementRange: r.length > 0 ? r : NSRange(location: min(at, to), length: abs(at - to)))
    }

    // MARK: Moving

    private var goal: CGFloat?
    private var anchor = 0

    /// The end of the selection that moves.
    private var tip: Int {
        let r = selectedRange()
        if r.length == 0 { anchor = r.location; return r.location }
        if anchor == r.location { return NSMaxRange(r) }
        if anchor != NSMaxRange(r) { anchor = r.location; return NSMaxRange(r) }
        return r.location
    }

    private func go(_ to: Int, extend: Bool, keep: Bool = false) {
        if !keep { goal = nil }
        if extend { _ = tip; setSelectedRange(NSRange(location: min(anchor, to), length: abs(anchor - to))) } else { setSelectedRange(NSRange(location: to, length: 0)) }
        if let r = rect(to) { paper.see(r) }
    }

    /// The next place to the left or right that looks different from this one.
    private func next(_ at: Int, _ by: Int) -> Int {
        let here = rect(at)
        var i = at
        while by > 0 ? i < text.length : i > 0 {
            i = by > 0 ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: i)) : text.rangeOfComposedCharacterSequence(at: i - 1).location
            if i == 0 || i == text.length { return i }
            if rect(i) == here { continue }
            return unit(desk.snap(byte(i)))
        }
        return i
    }

    private func word(_ at: Int, _ by: Int) -> Int { textStorage!.nextWord(from: at, forward: by > 0) }
    private func across(_ by: Int, extend: Bool) {
        let r = selectedRange()
        if r.length > 0 && !extend { go(by > 0 ? NSMaxRange(r) : r.location, extend: false) } else { go(next(tip, by), extend: extend) }
    }
    private func along(_ down: Bool, extend: Bool) {
        let at = selectedRange().length > 0 && !extend ? (down ? NSMaxRange(selectedRange()) : selectedRange().location) : tip
        let x = goal ?? desk.caret(byte(at))?.x ?? 0
        go(unit(desk.step(byte(at), down: down, x: x)), extend: extend, keep: true)
        goal = x
    }
    private func edge(_ end: Bool, extend: Bool) { go(unit(desk.edge(byte(tip), end: end)), extend: extend) }

    override func moveLeft(_ s: Any?) { across(-1, extend: false) }
    override func moveRight(_ s: Any?) { across(1, extend: false) }
    override func moveBackward(_ s: Any?) { across(-1, extend: false) }
    override func moveForward(_ s: Any?) { across(1, extend: false) }
    override func moveLeftAndModifySelection(_ s: Any?) { across(-1, extend: true) }
    override func moveRightAndModifySelection(_ s: Any?) { across(1, extend: true) }
    override func moveUp(_ s: Any?) { if !picks.isHidden { picks.move(-1) } else { along(false, extend: false) } }
    override func moveDown(_ s: Any?) { if !picks.isHidden { picks.move(1) } else { along(true, extend: false) } }
    override func moveUpAndModifySelection(_ s: Any?) { along(false, extend: true) }
    override func moveDownAndModifySelection(_ s: Any?) { along(true, extend: true) }
    override func moveWordLeft(_ s: Any?) { go(word(tip, -1), extend: false) }
    override func moveWordRight(_ s: Any?) { go(word(tip, 1), extend: false) }
    override func moveWordLeftAndModifySelection(_ s: Any?) { go(word(tip, -1), extend: true) }
    override func moveWordRightAndModifySelection(_ s: Any?) { go(word(tip, 1), extend: true) }
    override func moveToLeftEndOfLine(_ s: Any?) { edge(false, extend: false) }
    override func moveToRightEndOfLine(_ s: Any?) { edge(true, extend: false) }
    override func moveToBeginningOfLine(_ s: Any?) { edge(false, extend: false) }
    override func moveToEndOfLine(_ s: Any?) { edge(true, extend: false) }
    override func moveToLeftEndOfLineAndModifySelection(_ s: Any?) { edge(false, extend: true) }
    override func moveToRightEndOfLineAndModifySelection(_ s: Any?) { edge(true, extend: true) }
    override func moveToBeginningOfLineAndModifySelection(_ s: Any?) { edge(false, extend: true) }
    override func moveToEndOfLineAndModifySelection(_ s: Any?) { edge(true, extend: true) }
    override func moveToBeginningOfDocument(_ s: Any?) { go(0, extend: false) }
    override func moveToEndOfDocument(_ s: Any?) { go(text.length, extend: false) }
    override func moveToBeginningOfDocumentAndModifySelection(_ s: Any?) { go(0, extend: true) }
    override func moveToEndOfDocumentAndModifySelection(_ s: Any?) { go(text.length, extend: true) }
    override func pageUp(_ s: Any?) { leaf(-1) }
    override func pageDown(_ s: Any?) { leaf(1) }
    override func scrollPageUp(_ s: Any?) { leaf(-1) }
    override func scrollPageDown(_ s: Any?) { leaf(1) }
    private func leaf(_ by: CGFloat) {
        guard let r = rect(tip) else { return }
        go(place(CGPoint(x: r.midX, y: r.midY + by * paper.contentView.bounds.height * 0.85)), extend: false)
    }
    override func cancelOperation(_ s: Any?) { if !picks.isHidden { picks.hide() } }

    // MARK: The pointer

    private func zone(_ e: NSEvent) -> (box: CGRect, link: Int)? {
        let p = paper.table.convert(e.locationInWindow, from: nil)
        return paper.zones.first { $0.box.insetBy(dx: -1, dy: -2).contains(p) }
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        picks.hide()
        // A link is followed, but not one whose words are being changed.
        var pressed: Int?
        if e.clickCount == 1, let z = zone(e), let l = link?(z.link), !l.found || e.modifierFlags.contains(.command), !(focus != nil && !stick.isHidden && z.box.insetBy(dx: -24, dy: -4).intersects(stick.frame)) { pressed = z.link }
        let unit: NSSelectionGranularity = e.clickCount == 2 ? .selectByWord : e.clickCount > 2 ? .selectByParagraph : .selectByCharacter
        let old = selectedRange()
        var from = place(e)
        if e.modifierFlags.contains(.shift) { _ = tip; from = anchor; pressed = nil }
        func cover(_ to: Int) -> NSRange {
            let r = NSRange(location: min(from, to), length: abs(from - to))
            return unit == .selectByCharacter ? r : selectionRange(forProposedRange: r, granularity: unit)
        }
        // The page stays as it is set until the button is up, so that nothing moves under the pointer.
        dragging = true
        if pressed == nil { setSelectedRange(cover(place(e))); point() }
        let start = e.locationInWindow
        while let n = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if n.type == .leftMouseUp { break }
            if pressed != nil, hypot(n.locationInWindow.x - start.x, n.locationInWindow.y - start.y) < 4 { continue }
            pressed = nil
            _ = autoscroll(with: n)
            setSelectedRange(cover(place(n)))
            point()
        }
        dragging = false
        anchor = from
        goal = nil
        if let pressed { setSelectedRange(old); onLink?(pressed) } else { onCaret?() }
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        let at = place(e), r = selectedRange()
        if !NSLocationInRange(at, r) && at != NSMaxRange(r) { window?.makeFirstResponder(self); setSelectedRange(NSRange(location: at, length: 0)) }
        let m = NSMenu()
        for (t, s) in [("Cut", #selector(cut(_:))), ("Copy", #selector(copy(_:))), ("Paste", #selector(paste(_:))), ("Select All", #selector(selectAll(_:)))] { m.addItem(withTitle: t, action: s, keyEquivalent: "") }
        return m
    }

    override func mouseMoved(with e: NSEvent) { (zone(e) == nil ? NSCursor.iBeam : .pointingHand).set() }
    override func cursorUpdate(with e: NSEvent) { mouseMoved(with: e) }
    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .iBeam)
        for z in paper.zones { addCursorRect(z.box, cursor: .pointingHand) }
    }

    /// Links are somewhere else now: their pointers and tips go with them.
    func rest() {
        window?.invalidateCursorRects(for: self)
        removeAllToolTips()
        for z in paper.zones { addToolTip(z.box, owner: self, userData: UnsafeMutableRawPointer(bitPattern: z.link)) }
    }
    @objc func view(_ v: NSView, stringForToolTip: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String { link?(Int(bitPattern: userData))?.tip ?? "" }

    override func insertTab(_ sender: Any?) { if let t = chosen() { take(t) } else if !indent(1) { insertText("  ", replacementRange: selectedRange()) } }
    override func insertBacktab(_ sender: Any?) { _ = indent(-1) }

    /// Moves the items under the selection in or out. Answers false when there is none.
    private func indent(_ by: Int) -> Bool {
        let r = text.lineRange(for: selectedRange()), s = text.substring(with: r)
        guard s.range(of: #"^\s*([-*+]|\d{1,4}[.)])\s"#, options: .regularExpression) != nil else { return false }
        let new = s.components(separatedBy: "\n").map { l in
            if l.isEmpty { return l }
            let step = l.range(of: #"^\s*\d"#, options: .regularExpression) != nil ? 3 : 2
            return by > 0 ? String(repeating: " ", count: step) + l : String(l.dropFirst(min(step, l.prefix { $0 == " " }.count)))
        }.joined(separator: "\n")
        guard new != s, shouldChangeText(in: r, replacementString: new) else { return true }
        let caret = selectedRange(), shift = (new as NSString).length - r.length
        textStorage!.replaceCharacters(in: r, with: NSAttributedString(string: new, attributes: Editor.plain))
        didChangeText()
        settle(NSRange(location: r.location, length: (new as NSString).length))
        setSelectedRange(NSRange(location: max(r.location, caret.location + (caret.length == 0 ? shift : 0)), length: caret.length == 0 ? 0 : max(0, caret.length + shift)))
        return true
    }

    // MARK: Links to other notes

    /// Titles to choose from, while the name of a link is being written.
    private func offer() {
        guard let from = linkStart(), window?.firstResponder === self else { picks.hide(); return }
        let part = text.substring(with: NSRange(location: from, length: selectedRange().location - from))
        likely(part) { [weak self] all in
            guard let self, linkStart() == from, text.substring(with: NSRange(location: from, length: selectedRange().location - from)) == part else { return }
            if all.isEmpty { picks.hide(); return }
            asked = part
            picks.show(all, for: part)
            point()
        }
    }

    /// The title a key takes: the one that is marked, or the best one when more was typed since.
    private func chosen() -> String? {
        guard !picks.isHidden, let from = linkStart() else { return nil }
        let part = text.substring(with: NSRange(location: from, length: selectedRange().location - from))
        if part == asked { return picks.current }
        let t = likelyNow(part).first
        if t == nil { picks.hide() }
        return t
    }

    private func take(_ title: String) {
        guard let from = linkStart() else { picks.hide(); return }
        let at = selectedRange().location, closed = at + 2 <= text.length && text.substring(with: NSRange(location: at, length: 2)) == "]]"
        insertText(title + "]]", replacementRange: NSRange(location: from, length: at - from + (closed ? 2 : 0)))
        picks.hide()
    }

    /// Where the title of the link being written starts.
    private func linkStart() -> Int? {
        let at = selectedRange().location, line = text.lineRange(for: NSRange(location: at, length: 0))
        let head = text.substring(with: NSRange(location: line.location, length: at - line.location)) as NSString
        let open = head.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound, head.range(of: "]]", options: [], range: NSRange(location: open.location, length: head.length - open.location)).location == NSNotFound else { return nil }
        return line.location + NSMaxRange(open)
    }

    override func setSelectedRanges(_ r: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(r, affinity: affinity, stillSelecting: stillSelecting)
        if !loading { touched = true; if !stale { sought = nil } }
        if !stillSelecting && !stale && !loading && !dragging { onCaret?() }
    }

    // MARK: Pictures

    private static let pictures = ["png", "jpg", "jpeg", "pdf", "heic", "tiff", "tif", "gif", "webp"]

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL, .png, .tiff] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string, .fileURL, .png, .tiff] }

    override func performDragOperation(_ d: NSDraggingInfo) -> Bool {
        let at = characterIndexForInsertion(at: convert(d.draggingLocation, from: nil))
        if takePictures(d.draggingPasteboard, NSRange(location: at, length: 0)) { return true }
        return super.performDragOperation(d)
    }

    override func paste(_ sender: Any?) {
        let b = NSPasteboard.general
        if b.string(forType: .string) == nil || !(b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []).isEmpty, takePictures(b, selectedRange()) { return }
        pasteAsPlainText(sender)
    }

    /// Puts pictures into the note, each on a line of its own. Kinds that LaTeX cannot read become PNG.
    func takePictures(_ b: NSPasteboard, _ r: NSRange) -> Bool {
        var names: [String] = []
        let files = (b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []).filter { Editor.pictures.contains($0.pathExtension.lowercased()) }
        func take(_ d: Data, _ name: String, _ ext: String) {
            var (d, ext) = (d, ext == "jpeg" ? "jpg" : ext)
            if !["png", "jpg", "pdf"].contains(ext) { guard let p = NSBitmapImageRep(data: d)?.representation(using: .png, properties: [:]) else { return }; (d, ext) = (p, "png") }
            if let n = takePicture?(d, name, ext) { names.append(n) }
        }
        for u in files { if let d = try? Data(contentsOf: u) { take(d, u.deletingPathExtension().lastPathComponent, u.pathExtension.lowercased()) } }
        if files.isEmpty, b.string(forType: .string) == nil { if let d = b.data(forType: .png) { take(d, "picture", "png") } else if let d = b.data(forType: .tiff) { take(d, "picture", "tiff") } }
        guard !names.isEmpty else { return false }
        let t = text, line = t.lineRange(for: NSRange(location: r.location, length: 0))
        var r = r
        // In the middle of a line it goes below, so that no word is parted.
        if r.length == 0, r.location > line.location { r.location = NSMaxRange(line) - (NSMaxRange(line) > line.location && t.character(at: NSMaxRange(line) - 1) == 10 ? 1 : 0) }
        let rest = t.substring(from: NSMaxRange(r)), below = rest.hasPrefix("\n\n") ? "" : rest.hasPrefix("\n") ? "\n" : "\n\n"
        let above = r.location > line.location ? "\n\n" : line.location == 0 || blank(line.location - 1) ? "" : "\n"
        insertText(above + names.map { "![](\($0))" }.joined(separator: "\n\n") + below, replacementRange: r)
        return true
    }

    // MARK: Code and math

    private func ending(_ at: Int) -> Int { at > 0 ? textStorage!.attribute(.within, at: at - 1, effectiveRange: nil) as? Int ?? 0 : 0 }

    /// Notes what the lines of a range end inside of, and the lines after it for as long as that changes.
    private func paint(_ r: NSRange) {
        let s = textStorage!, t = text
        var at = t.lineRange(for: NSRange(location: min(r.location, t.length), length: 0)).location
        s.beginEditing()
        while at < t.length {
            let line = t.lineRange(for: NSRange(location: at, length: 0))
            let was = s.attribute(.within, at: NSMaxRange(line) - 1, effectiveRange: nil) as? Int ?? 0
            let now = paint(line, ending(at))
            at = NSMaxRange(line)
            if at > NSMaxRange(r) && now == was { break }
        }
        s.endEditing()
        typingAttributes = Editor.plain
    }

    private func paint(_ line: NSRange, _ inside: Int) -> Int {
        let n = Editor.after(text.substring(with: line), inside)
        textStorage!.addAttribute(.within, value: n, range: line)
        return n
    }

    /// What a line ends inside of, given what it starts in: 1 code, 2 displayed math.
    static func after(_ line: String, _ inside: Int) -> Int {
        let words = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.hasPrefix("```") || words.hasPrefix("~~~") { return 1 - min(inside, 1) }
        if inside == 1 { return 1 }
        if inside == 2 { return words.hasSuffix("$$") || words.hasSuffix("\\]") ? 0 : 2 }
        return words.hasPrefix("$$") && (words.count < 4 || !words.dropFirst(2).contains("$$")) || words.hasPrefix("\\[") && !words.contains("\\]") ? 2 : 0
    }
}

/// Titles of notes below the caret, to pick one from.
final class Picks: NSView {
    var onPick: ((String) -> Void)?
    private var rows: [String] = [], at = 0, part = ""
    private static let tall: CGFloat = 26, foot = "return links it, esc closes"

    override var isFlipped: Bool { true }
    init() { super.init(frame: .zero); isHidden = true; wantsLayer = true; layer?.zPosition = 20; setAccessibilityRole(.list); setAccessibilityLabel("Notes to link to") }
    required init?(coder: NSCoder) { fatalError() }

    var current: String? { rows.indices.contains(at) ? rows[at] : nil }
    /// `part` is what was typed of the title. When no title is just that, it can be linked as a note to come.
    func show(_ r: [String], for part: String) {
        let new = part.trimmingCharacters(in: .whitespaces), same = { (t: String) in t.compare(new, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        let all = new.count < 2 || r.contains(where: same) ? r : r + [new]
        if all != rows || isHidden { at = 0 }
        fresh = all.count > r.count
        self.part = part; rows = all; isHidden = false; needsDisplay = true
    }
    /// Whether the last row is a note that is not there yet.
    private var fresh = false
    func hide() { isHidden = true; rows = [] }
    func move(_ by: Int) { at = (at + by + rows.count) % rows.count; needsDisplay = true; NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: words(at)]) }
    private func words(_ i: Int) -> String { fresh && i == rows.count - 1 ? "a new note called \(rows[i])" : rows[i] }

    func stand(below r: CGRect, in see: CGRect) {
        let w = min(420, max(230, (rows.indices.map { words($0).ink(Ink.body, Face.plain(13)).size().width }.max() ?? 100) + 56)), h = CGFloat(rows.count) * Picks.tall + 12 + 22
        let y = r.maxY + 6 + h > see.maxY ? r.minY - 6 - h : r.maxY + 6
        frame = CGRect(x: min(r.minX - 12, see.maxX - w - 12).rounded(), y: y.rounded(), width: w.rounded(.up), height: h)
    }

    override func draw(_ dirty: NSRect) {
        Ink.field.setFill(); bounds.fill()
        Ink.edge.setStroke(); NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        for i in rows.indices {
            let y = 6 + CGFloat(i) * Picks.tall, new = fresh && i == rows.count - 1
            if i == at { Ink.line.setFill(); CGRect(x: 1, y: y, width: bounds.width - 2, height: Picks.tall).fill() }
            (new ? Icon.plus : .chain).draw(in: CGRect(x: 12, y: y + 7, width: 13, height: 13), i == at ? .wet : .dry)
            let t = NSMutableAttributedString(attributedString: words(i).name(i == at ? Ink.white : Ink.dim, Face.plain(13)))
            let hit = new ? NSRange(location: NSNotFound, length: 0) : (rows[i] as NSString).range(of: part, options: [.caseInsensitive, .diacriticInsensitive])
            if hit.location != NSNotFound { t.addAttribute(.foregroundColor, value: Ink.coral, range: hit) }
            t.draw(in: CGRect(x: 34, y: y + 5, width: bounds.width - 46, height: 18))
        }
        Picks.foot.ink(Ink.faint, Face.plain(11)).draw(at: CGPoint(x: 12, y: bounds.height - 21))
    }

    override func mouseDown(with e: NSEvent) { let i = Int((convert(e.locationInWindow, from: nil).y - 6) / Picks.tall); if rows.indices.contains(i) { onPick?(rows[i]) } }
}
