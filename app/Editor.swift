import AppKit

extension NSAttributedString.Key {
    /// On words typed since the last formatting; their lines may still be given marks.
    static let rough = NSAttributedString.Key("galley.rough")
    /// On words typed since the note was opened.
    fileprivate static let typed = NSAttributedString.Key("galley.typed")
    /// What a line ends inside of: 1 code, 2 displayed math.
    fileprivate static let within = NSAttributedString.Key("galley.within")
}

/// Where the note is written: plain Markdown, with its marks printed fainter than its words.
final class Editor: NSTextView, NSTextStorageDelegate {
    var onEdit: (() -> Void)?
    var onCaret: (() -> Void)?
    var titles: () -> [String] = { [] }
    /// Takes a picture that was dropped or pasted and answers what a note calls it.
    var takePicture: ((Data, String, String) -> String?)?
    /// Lines whose formatting was undone. They stay as they were typed.
    private(set) var declined: Set<String> = []
    private var fresh: NSRange?
    private var loading = false
    private var formatted: [String] = []

    static let font = Face.plain(14)
    private static let spacing: NSParagraphStyle = { let p = NSMutableParagraphStyle(); p.lineSpacing = 6; return p }()
    private static let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Ink.body, .paragraphStyle: spacing]

    /// An editor in its scroll view.
    static func make() -> (NSScrollView, Editor) {
        let storage = NSTextStorage(), layout = NSLayoutManager(), box = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        box.widthTracksTextView = true
        layout.allowsNonContiguousLayout = true
        storage.addLayoutManager(layout)
        layout.addTextContainer(box)
        let e = Editor(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: box)
        e.minSize = .zero
        e.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        e.isVerticallyResizable = true
        e.autoresizingMask = [.width]
        e.textContainerInset = NSSize(width: 28, height: 12)
        e.backgroundColor = Ink.ground
        e.insertionPointColor = Ink.red
        e.selectedTextAttributes = [.backgroundColor: Ink.deep.withAlphaComponent(0.55)]
        e.typingAttributes = plain
        e.allowsUndo = true
        e.isRichText = false
        e.importsGraphics = false
        e.usesFindBar = true
        e.isIncrementalSearchingEnabled = true
        for off in [\NSTextView.isAutomaticQuoteSubstitutionEnabled, \.isAutomaticDashSubstitutionEnabled, \.isAutomaticTextReplacementEnabled, \.isAutomaticSpellingCorrectionEnabled, \.isAutomaticLinkDetectionEnabled, \.isAutomaticDataDetectionEnabled, \.isContinuousSpellCheckingEnabled, \.smartInsertDeleteEnabled] { e[keyPath: off] = false }
        e.setAccessibilityLabel("Note, in Markdown")
        storage.delegate = e
        let s = NSScrollView()
        s.documentView = e
        s.hasVerticalScroller = true
        s.scrollerStyle = .overlay
        s.scrollerKnobStyle = .light
        s.backgroundColor = Ink.ground
        s.drawsBackground = true
        NotificationCenter.default.addObserver(e, selector: #selector(undone), name: .NSUndoManagerDidUndoChange, object: nil)
        return (s, e)
    }

    var text: NSString { string as NSString }

    // MARK: The whole text

    /// Shows another note.
    func open(_ s: String) {
        loading = true
        textStorage!.setAttributedString(NSAttributedString(string: s, attributes: Editor.plain))
        typingAttributes = Editor.plain
        undoManager?.removeAllActions()
        declined = []
        formatted = []
        paint(NSRange(location: 0, length: text.length))
        setSelectedRange(NSRange(location: 0, length: 0))
        loading = false
        scroll(.zero)
    }

    /// Takes in what somebody else wrote to the note, and leaves the caret by the same words when it can.
    func adopt(_ s: String) {
        let caret = selectedRange().location, before = text.substring(to: min(caret, text.length))
        let common = (s as NSString).commonPrefix(with: before, options: .literal)
        let shift = (s as NSString).length - text.length
        let same = (common as NSString).length == caret
        let see = enclosingScrollView?.contentView.bounds.origin
        open(s)
        let at = same ? caret : max(0, min(caret + shift, text.length))
        setSelectedRange(NSRange(location: at, length: 0))
        if let see { scroll(see) }
    }

    // MARK: Changes

    func textStorage(_ s: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength: Int) {
        guard mask.contains(.editedCharacters), !loading else { return }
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
        onEdit?()
    }

    private var shaping = false

    /// Puts another text in place of a part, as one step that can be undone. The caret stays by its words.
    func put(_ new: String, in r: NSRange, name: String) {
        let caret = selectedRange(), old = text.substring(with: r), shift = (new as NSString).length - r.length
        guard shouldChangeText(in: r, replacementString: new) else { return }
        breakUndoCoalescing()
        shaping = true
        undoManager?.beginUndoGrouping()
        textStorage!.replaceCharacters(in: r, with: NSAttributedString(string: new, attributes: Editor.plain))
        didChangeText()
        undoManager?.setActionName(name)
        undoManager?.endUndoGrouping()
        shaping = false
        breakUndoCoalescing()
        formatted.append(old)
        let at = caret.location >= NSMaxRange(r) ? caret.location + shift : caret.location <= r.location ? caret.location : place(old as NSString, new as NSString, caret.location - r.location) + r.location
        setSelectedRange(NSRange(location: max(0, min(at, text.length)), length: caret.location >= NSMaxRange(r) || NSMaxRange(caret) <= r.location ? caret.length : 0))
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

    /// The lines that are not empty.
    struct Line { let range: NSRange, text: String, rough: Bool }
    func lines() -> [Line] {
        var out: [Line] = []
        let t = text
        var at = 0
        while at < t.length {
            var end = 0, content = 0
            t.getLineStart(nil, end: &end, contentsEnd: &content, for: NSRange(location: at, length: 0))
            let r = NSRange(location: at, length: content - at), s = t.substring(with: r)
            if !s.allSatisfy(\.isWhitespace) {
                var all = NSRange()
                let v = textStorage!.attribute(.rough, at: at, longestEffectiveRange: &all, in: r)
                out.append(Line(range: r, text: s, rough: v != nil && all.length == r.length))
            }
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

    override func insertNewline(_ sender: Any?) {
        // A list goes on by itself; Return on an empty item ends it.
        let caret = selectedRange(), t = text, line = t.lineRange(for: NSRange(location: caret.location, length: 0))
        let head = t.substring(with: NSRange(location: line.location, length: caret.location - line.location)), whole = t.substring(with: line).trimmingCharacters(in: .newlines)
        guard caret.length == 0, ending(line.location) == 0, let m = head.range(of: #"^\s*([-*+]|\d{1,4}[.)]|>)\s+"#, options: .regularExpression) else { super.insertNewline(sender); return }
        let mark = String(head[m])
        if whole.count == mark.count || whole.trimmingCharacters(in: .whitespaces) == mark.trimmingCharacters(in: .whitespaces) {
            insertText("", replacementRange: NSRange(location: line.location, length: (whole as NSString).length))
            return
        }
        var next = mark
        if let n = Int(mark.filter(\.isNumber)), let d = mark.range(of: #"\d+"#, options: .regularExpression) { next.replaceSubrange(d, with: String(n + 1)) }
        insertText("\n" + next, replacementRange: caret)
        // The mark came from us, so only what follows is new.
        settle(NSRange(location: caret.location, length: (next as NSString).length + 1))
    }

    override func insertTab(_ sender: Any?) { if !indent(1) { insertText("  ", replacementRange: selectedRange()) } }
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

    override func insertText(_ s: Any, replacementRange r: NSRange) {
        super.insertText(s, replacementRange: r)
        if (s as? String) == "[", linkStart() == selectedRange().location { complete(nil) }
    }

    /// Where the title of the link being written starts.
    private func linkStart() -> Int? {
        let at = selectedRange().location, line = text.lineRange(for: NSRange(location: at, length: 0))
        let head = text.substring(with: NSRange(location: line.location, length: at - line.location)) as NSString
        let open = head.range(of: "[[", options: .backwards)
        guard open.location != NSNotFound, head.range(of: "]]", options: [], range: NSRange(location: open.location, length: head.length - open.location)).location == NSNotFound else { return nil }
        return line.location + NSMaxRange(open)
    }

    override var rangeForUserCompletion: NSRange { linkStart().map { NSRange(location: $0, length: selectedRange().location - $0) } ?? NSRange(location: NSNotFound, length: 0) }

    override func completions(forPartialWordRange r: NSRange, indexOfSelectedItem i: UnsafeMutablePointer<Int>) -> [String]? {
        guard r.location != NSNotFound else { return nil }
        i.pointee = -1
        let part = text.substring(with: r)
        let all = titles().filter { part.isEmpty || $0.range(of: part, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return Array(all.sorted { ($0.lowercased().hasPrefix(part.lowercased()) ? 0 : 1, $0.lowercased()) < ($1.lowercased().hasPrefix(part.lowercased()) ? 0 : 1, $1.lowercased()) }.prefix(12))
    }

    override func insertCompletion(_ word: String, forPartialWordRange r: NSRange, movement: Int, isFinal: Bool) {
        let taken = isFinal && movement != NSTextMovement.cancel.rawValue && movement != NSTextMovement.left.rawValue && movement != NSTextMovement.right.rawValue
        super.insertCompletion(word, forPartialWordRange: r, movement: movement, isFinal: isFinal)
        guard taken else { return }
        let at = selectedRange()
        let after = NSMaxRange(at)
        if after + 2 <= text.length, text.substring(with: NSRange(location: after, length: 2)) == "]]" { setSelectedRange(NSRange(location: after + 2, length: 0)) }
        else { super.insertText("]]", replacementRange: NSRange(location: after, length: 0)) }
    }

    override func setSelectedRanges(_ r: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(r, affinity: affinity, stillSelecting: stillSelecting)
        if !stillSelecting && !loading { onCaret?() }
    }

    // MARK: Pictures

    private static let pictures = ["png", "jpg", "jpeg", "pdf", "heic", "tiff", "tif", "gif", "webp"]

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + [.fileURL, .png, .tiff] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string, .fileURL, .png, .tiff] }

    override func performDragOperation(_ d: NSDraggingInfo) -> Bool {
        let at = characterIndexForInsertion(at: convert(d.draggingLocation, from: nil))
        if place(d.draggingPasteboard, NSRange(location: at, length: 0)) { return true }
        return super.performDragOperation(d)
    }

    override func paste(_ sender: Any?) {
        let b = NSPasteboard.general
        if b.string(forType: .string) == nil || !(b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ?? []).isEmpty, place(b, selectedRange()) { return }
        pasteAsPlainText(sender)
    }

    /// Puts pictures into the note. Kinds that LaTeX cannot read become PNG.
    private func place(_ b: NSPasteboard, _ r: NSRange) -> Bool {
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
        let line = text.lineRange(for: NSRange(location: r.location, length: 0)), starts = line.location == r.location
        insertText((starts ? "" : "\n\n") + names.map { "![](\($0))" }.joined(separator: "\n\n") + "\n\n", replacementRange: r)
        return true
    }

    // MARK: Colour

    private static func find(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    private static let fence = find("^\\s*(```|~~~)"), heading = find("^(#{1,6})\\s+(.*)$"), mark = find("^\\s*([-*+]|\\d{1,4}[.)])\\s"), quote = find("^\\s*>+\\s?"), rule = find("^\\s*(-{3,}|\\*{3,})\\s*$")
    private static let code = find("`[^`\n]+`"), math = find("\\$\\$[^\n]*?\\$\\$|(?<![\\\\$])\\$(?!\\s)[^$\n]*?(?<![\\s\\\\])\\$"), bold = find("(\\*\\*|__)(?=\\S)(.+?)(?<=\\S)\\1"), slant = find("(?<![*\\w])\\*(?=[^\\s*])([^*\n]+?)(?<=[^\\s*])\\*(?![*\\w])")
    private static let link = find("\\[\\[[^\\]\n]+\\]\\]"), web = find("!?\\[([^\\]\n]*)\\]\\([^)\n]*\\)"), foot = find("\\[\\^[^\\]\n]+\\]:?")

    private func ending(_ at: Int) -> Int { at > 0 ? textStorage!.attribute(.within, at: at - 1, effectiveRange: nil) as? Int ?? 0 : 0 }

    /// Colours the lines of a range, and the lines after it for as long as they read differently than before.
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
        let s = textStorage!, t = string
        s.addAttributes(Editor.plain, range: line)
        s.removeAttribute(.backgroundColor, range: line)
        func ink(_ c: NSColor, _ r: NSRange, _ f: NSFont? = nil) { s.addAttribute(.foregroundColor, value: c, range: r); if let f { s.addAttribute(.font, value: f, range: r) } }
        func hit(_ e: NSRegularExpression) -> NSTextCheckingResult? { e.firstMatch(in: t, range: line) }
        func each(_ e: NSRegularExpression, _ use: (NSTextCheckingResult) -> Void) { e.enumerateMatches(in: t, range: line) { m, _, _ in if let m { use(m) } } }
        func end(_ n: Int) -> Int { s.addAttribute(.within, value: n, range: line); return n }
        let words = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
        if inside == 1 || hit(Editor.fence) != nil {
            let edge = hit(Editor.fence) != nil
            ink(edge ? Ink.faint : Ink.rose, line)
            return end(edge ? 1 - inside : 1)
        }
        if inside == 2 { ink(Ink.coral, line); return end(words.hasSuffix("$$") || words.hasSuffix("\\]") ? 0 : 2) }
        if words.hasPrefix("$$") && (words.count < 4 || !words.dropFirst(2).contains("$$")) || words.hasPrefix("\\[") && !words.contains("\\]") { ink(Ink.coral, line); return end(2) }
        if let m = hit(Editor.heading) { ink(Ink.white, m.range(at: 2), Face.bold(m.range(at: 1).length == 1 ? 17 : 14)); ink(Ink.red, m.range(at: 1), m.range(at: 1).length == 1 ? Face.bold(17) : nil) }
        if hit(Editor.rule) != nil { ink(Ink.faint, line); return end(0) }
        if let m = hit(Editor.quote) { ink(Ink.dim, line); ink(Ink.red, m.range) }
        if let m = hit(Editor.mark) { ink(Ink.red, m.range(at: 1)) }
        each(Editor.bold) { m in ink(Ink.white, m.range(at: 2), Face.bold(14)); for p in [m.range.location, NSMaxRange(m.range) - 2] { ink(Ink.faint, NSRange(location: p, length: 2)) } }
        each(Editor.slant) { m in ink(Ink.white, m.range(at: 1)); for p in [m.range.location, NSMaxRange(m.range) - 1] { ink(Ink.faint, NSRange(location: p, length: 1)) } }
        each(Editor.web) { m in ink(Ink.faint, m.range); ink(Ink.rose, m.range(at: 1)) }
        each(Editor.foot) { ink(Ink.faint, $0.range) }
        each(Editor.link) { ink(Ink.red, $0.range) }
        each(Editor.math) { ink(Ink.coral, $0.range) }
        each(Editor.code) { ink(Ink.rose, $0.range) }
        return end(0)
    }
}
