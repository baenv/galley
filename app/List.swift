import AppKit

/// A list in marrow's hand: capitals for headings, a red mark at the chosen row, grey for the rest.
final class List: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    enum Row {
        case head(String, Int)
        case note(id: UInt32, title: String, when: String, far: Bool)
        case hit(Shelf.Hit)
        case near(Shelf.Near, Icon, String?)
        case say(String)
        /// Something to press that is no note.
        case act(String, Icon, () -> Void)
        var id: UInt32? { switch self { case .note(let i, _, _, _): return i; case .hit(let h): return h.id; case .near(let n, _, _): return n.id; default: return nil } }
    }

    /// Rows that are made when they are asked for.
    struct Rows: RandomAccessCollection {
        let startIndex = 0, endIndex: Int
        private let make: (Int) -> Row
        init(_ count: Int, _ make: @escaping (Int) -> Row) { (endIndex, self.make) = (count, make) }
        subscript(i: Int) -> Row { make(i) }
    }

    var onPick: ((UInt32) -> Void)?
    var menuFor: ((UInt32) -> NSMenu?)?
    private(set) var rows = Rows(0) { _ in .say("") }
    /// Which row the chosen note has.
    private var spot: Int?
    /// All rows are of one kind but the first, so that they need not be looked at to know how tall they are.
    private var plain = false
    private let table = Inner()
    private var chosen: UInt32?
    private var quiet = false
    /// The heading of a long list, which stays when its rows move on under it.
    private let cap = Cap()
    /// Whether a picked row stays picked, as in the list of notes.
    private let keeps: Bool

    init(_ name: String, keeps: Bool) {
        self.keeps = keeps
        super.init(frame: .zero)
        let c = NSTableColumn(identifier: .init("row"))
        c.resizingMask = .autoresizingMask
        table.addTableColumn(c)
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.focusRingType = .none
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.setAccessibilityLabel(name)
        table.list = self
        documentView = table
        addSubview(cap)
        drawsBackground = false
        hasVerticalScroller = true
        scrollerStyle = .overlay
        scrollerKnobStyle = .light
        automaticallyAdjustsContentInsets = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override func reflectScrolledClipView(_ c: NSClipView) { super.reflectScrolledClipView(c); hat() }
    override func tile() { super.tile(); hat() }
    private func hat() {
        cap.isHidden = !plain || contentView.bounds.minY <= 0
        cap.frame = CGRect(x: 0, y: 0, width: contentView.frame.width, height: 34)
        guard !cap.isHidden, case .head(let s, let n) = rows[0], cap.says != (s, n) else { return }
        cap.says = (s, n)
    }

    func show(_ r: [Row], chosen c: UInt32?) { put(Rows(r.count) { r[$0] }, c, c == nil ? nil : r.firstIndex { $0.id == c }, false) }
    /// A long list of notes, with the chosen one at a row that is known.
    func show(_ r: Rows, chosen c: UInt32?, at: Int?) { put(r, c, at, true) }

    private func put(_ r: Rows, _ c: UInt32?, _ at: Int?, _ long: Bool) {
        // With as many rows as before, all as tall as before, only those in sight are made anew.
        let same = long && plain && r.count == rows.count
        (rows, chosen, spot, plain) = (r, c, at, long)
        quiet = true
        let see = contentView.bounds.origin
        if same {
            var made = IndexSet()
            table.enumerateAvailableRowViews { _, i in if i >= 0 { made.insert(i) } }
            table.reloadData(forRowIndexes: made, columnIndexes: [0])
        } else { table.reloadData() }
        contentView.scroll(to: CGPoint(x: 0, y: min(see.y, max(0, table.frame.height - contentView.bounds.height))))
        reflectScrolledClipView(contentView)
        if keeps, let i = spot { table.selectRowIndexes([i], byExtendingSelection: false) } else { table.deselectAll(nil) }
        quiet = false
    }

    /// With a row to spare below, so that the chosen one does not stand where the list fades. A long list stops at whole rows.
    func seeChosen() {
        if plain, let i = spot {
            let fit = max(1, Int((contentView.bounds.height - 34) / 30)), was = Int((contentView.bounds.minY / 30).rounded())
            let first = max(0, min(max(min(was, i - 1), i + 1 - fit), rows.count - 1 - fit))
            contentView.scroll(to: CGPoint(x: 0, y: CGFloat(first) * 30))
            reflectScrolledClipView(contentView)
            return
        }
        if let i = spot, i < table.numberOfRows { table.scrollToVisible(table.rect(ofRow: i).insetBy(dx: 0, dy: -20).intersection(table.bounds)) }
    }
    /// Whether there is more below.
    var goesOn: Bool { contentView.bounds.maxY < table.frame.height - 1 }
    func focus() { window?.makeFirstResponder(table) }
    var height: CGFloat { rows.reduce(0) { $0 + tall($1) } }

    /// As much of `most` as whole rows fill, so that no line is cut through and no heading stands last.
    func whole(_ most: CGFloat) -> CGFloat {
        if plain { return min(34 + CGFloat(rows.count - 1) * 30, 34 + max(0, ((most - 34) / 30).rounded(.down)) * 30) }
        var all: CGFloat = 0, good: CGFloat = 0
        for r in rows {
            all += tall(r)
            if all > most { break }
            if case .head = r { continue }
            good = all
        }
        return good
    }

    private func tall(_ r: Row) -> CGFloat {
        switch r {
        case .head: return 34
        case .note: return 30
        case .hit(let h): return h.snippet.isEmpty ? 30 : 66
        case .near(_, _, let why): return why == nil ? 26 : 42
        case .act: return 30
        case .say(let s): return ceil(s.ink(Ink.dim, Face.plain(12)).boundingRect(with: CGSize(width: max(60, bounds.width - 40), height: 400), options: .usesLineFragmentOrigin).height) + 14
        }
    }

    func numberOfRows(in t: NSTableView) -> Int { rows.count }
    func tableView(_ t: NSTableView, heightOfRow i: Int) -> CGFloat { plain ? (i == 0 ? 34 : 30) : tall(rows[i]) }
    func tableView(_ t: NSTableView, shouldSelectRow i: Int) -> Bool { rows[i].id != nil && (keeps || t.window?.currentEvent?.type != .leftMouseDown) }
    func tableView(_ t: NSTableView, rowViewForRow i: Int) -> NSTableRowView? { Bare() }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row i: Int) -> NSView? { Cell(rows[i], chosen: keeps && rows[i].id == chosen && chosen != nil) }

    func tableViewSelectionDidChange(_ n: Notification) {
        guard !quiet, keeps, table.selectedRow >= 0, let id = rows[table.selectedRow].id, id != chosen else { return }
        onPick?(id)
    }

    @objc private func clicked() {
        if rows.indices.contains(table.clickedRow), case .act(_, _, let does) = rows[table.clickedRow] { does(); return }
        if !keeps || rows.indices.contains(table.clickedRow) && rows[table.clickedRow].id == chosen, rows.indices.contains(table.clickedRow), let id = rows[table.clickedRow].id { onPick?(id) }
    }
    fileprivate func enter() { if table.selectedRow >= 0, let id = rows[table.selectedRow].id { onPick?(id) } }

    private final class Cap: NSView {
        var says = ("", 0) { didSet { needsDisplay = true } }
        override var isFlipped: Bool { true }
        override func draw(_ dirty: NSRect) {
            Ink.ground.setFill(); bounds.fill()
            List.head(says.0, says.1)
            Ink.line.setFill(); CGRect(x: 20, y: bounds.height - 1, width: bounds.width - 36, height: 1).fill()
        }
        override func mouseDown(with e: NSEvent) {}
    }

    fileprivate static func head(_ s: String, _ n: Int) {
        let t = s.uppercased().ink(Ink.white, Face.cond(14))
        t.draw(at: CGPoint(x: 20, y: 11))
        if n >= 0 { "[\(n)]".ink(Ink.faint, Face.plain(12)).draw(at: CGPoint(x: 28 + t.size().width, y: 12)) }
    }

    private final class Bare: NSTableRowView { override func drawBackground(in r: NSRect) {}; override func drawSelection(in r: NSRect) {} }

    private final class Inner: NSTableView {
        weak var list: List?
        override func menu(for e: NSEvent) -> NSMenu? {
            let i = row(at: convert(e.locationInWindow, from: nil))
            guard let list, list.rows.indices.contains(i), let id = list.rows[i].id else { return nil }
            return list.menuFor?(id)
        }
        override func keyDown(with e: NSEvent) { if e.keyCode == 36 { list?.enter() } else { super.keyDown(with: e) } }
    }

    private final class Cell: NSView {
        private let row: Row, chosen: Bool
        private var near = false { didSet { needsDisplay = true } }

        init(_ row: Row, chosen: Bool) {
            (self.row, self.chosen) = (row, chosen)
            super.init(frame: .zero)
            setAccessibilityElement(true)
            var acts = row.id != nil
            if case .act = row { acts = true }
            setAccessibilityRole(acts ? .button : .staticText)
            switch row {
            case .head(let s, let n): setAccessibilityLabel("\(s), \(n)")
            case .note(_, let t, let w, _): setAccessibilityLabel("\(t), \(w)"); toolTip = t
            case .hit(let h): setAccessibilityLabel("\(h.title). \(h.snippet)")
            case .near(let n, let icon, let why): setAccessibilityLabel(why.map { "\(n.title), \($0)" } ?? n.title); toolTip = icon == .spine ? "\(n.title)\nBoth say: \(n.why)" : n.title
            case .say(let s), .act(let s, _, _): setAccessibilityLabel(s)
            }
            if acts { addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)) }
        }
        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override func accessibilityPerformPress() -> Bool { if case .act(_, _, let does) = row { does(); return true }; return super.accessibilityPerformPress() }
        override func mouseEntered(with e: NSEvent) { near = true }
        override func mouseExited(with e: NSEvent) { near = false }

        override func draw(_ dirty: NSRect) {
            let w = bounds.width, left: CGFloat = 32, right: CGFloat = 16
            let cut = NSString.DrawingOptions([.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            if chosen { Ink.line.setFill(); bounds.fill(); point() }
            let ink = chosen || near ? Ink.white : Ink.dim
            switch row {
            case .head(let s, let n): List.head(s, n)
            case .note(_, let title, let when, let far):
                let t = when.ink(far ? Ink.red : Ink.faint, Face.plain(11)), tw = t.size().width
                t.draw(at: CGPoint(x: w - right - tw, y: 9))
                title.name(ink, Face.plain(13)).draw(in: CGRect(x: left, y: 7, width: w - left - right - tw - 10, height: 18))
            case .hit(let h):
                let t = NSMutableAttributedString(attributedString: h.title.name(chosen || near ? Ink.white : Ink.body, Face.plain(13))), name = h.title as NSString, all = Array(h.snippet)
                for k in stride(from: 0, to: h.marks.count - 1, by: 2) where h.marks[k] < h.marks[k + 1] && h.marks[k + 1] <= all.count {
                    let word = String(all[h.marks[k]..<h.marks[k + 1]])
                    func next(_ from: Int) -> NSRange { name.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: NSRange(location: from, length: name.length - from)) }
                    var r = next(0)
                    // Only where a word begins.
                    while r.location != NSNotFound, r.location > 0, name.substring(with: name.rangeOfComposedCharacterSequence(at: r.location - 1)).first.map({ $0.isLetter || $0.isNumber }) == true { r = next(NSMaxRange(r)) }
                    if r.location != NSNotFound { t.addAttribute(.foregroundColor, value: Ink.coral, range: r) }
                }
                t.draw(in: CGRect(x: left, y: 7, width: w - left - right, height: 18))
                let s = NSMutableAttributedString(attributedString: h.snippet.ink(Ink.faint, Face.plain(11)))
                let chars = Array(h.snippet)
                for k in stride(from: 0, to: h.marks.count - 1, by: 2) where h.marks[k] < h.marks[k + 1] && h.marks[k + 1] <= chars.count {
                    let a = String(chars[..<h.marks[k]]).utf16.count, b = String(chars[h.marks[k]..<h.marks[k + 1]]).utf16.count
                    s.addAttribute(.foregroundColor, value: Ink.coral, range: NSRange(location: a, length: b))
                }
                s.draw(with: CGRect(x: left, y: 26, width: w - left - right, height: 34), options: cut)
            case .near(let n, let icon, let why):
                icon.draw(in: CGRect(x: 20, y: 7, width: 13, height: 13), near ? .wet : .dry)
                n.title.name(near ? Ink.white : Ink.dim, Face.plain(12)).draw(in: CGRect(x: left + 9, y: 5, width: w - 9 - left - right, height: 18))
                if let why { why.ink(Ink.faint, Face.plain(11)).draw(with: CGRect(x: left + 9, y: 21, width: w - 9 - left - right, height: 16), options: cut) }
            case .act(let s, let icon, _):
                icon.draw(in: CGRect(x: 20, y: 8, width: 13, height: 13), .wet)
                s.name(near ? Ink.white : Ink.body, Face.plain(12)).draw(in: CGRect(x: left + 9, y: 7, width: w - 9 - left - right, height: 18))
            case .say(let s):
                s.ink(Ink.dim, Face.plain(12)).draw(with: CGRect(x: 20, y: 4, width: w - 40, height: bounds.height), options: [.usesLineFragmentOrigin])
            }
        }

        /// The small red mark at the chosen row.
        private func point() {
            let p = NSBezierPath()
            p.move(to: CGPoint(x: 19, y: 11)); p.line(to: CGPoint(x: 24, y: 15.5)); p.line(to: CGPoint(x: 19, y: 20)); p.close()
            Ink.red.setFill(); p.fill()
        }
    }
}

/// A box to type a few words into, with its key printed in it.
final class Box: NSTextField, NSTextFieldDelegate {
    var onWords: ((String) -> Void)?
    var onDown: (() -> Void)?
    /// For a box that sends its words: Return, and Escape once it is empty.
    var onEnter: (() -> Void)?, onLeave: (() -> Void)?
    var busy = false { didSet { needsDisplay = true } }
    private let hint: String, icon: Icon
    /// What it says while it is empty, the longest that fits.
    var holders: [String] { didSet { hold() } }
    private func hold() {
        let room = bounds.width - (bounds.width < 168 ? 42 : 70)
        let s = holders.first { $0.ink(Ink.dim, Face.plain(13)).size().width <= room } ?? holders.last ?? ""
        if placeholderAttributedString?.string != s { placeholderAttributedString = s.ink(Ink.dim, Face.plain(13)) }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); hold() }

    init(_ holder: String, hint: String, icon: Icon = .lens) {
        (self.hint, self.icon, holders) = (hint, icon, [holder])
        super.init(frame: .zero)
        isBezeled = false; isBordered = false; drawsBackground = false; focusRingType = .none
        font = Face.plain(13); textColor = Ink.white
        cell = Inset(textCell: "")
        isEditable = true; isSelectable = true
        font = Face.plain(13); textColor = Ink.white; focusRingType = .none
        cell?.usesSingleLineMode = true
        cell?.isScrollable = true
        placeholderAttributedString = holder.ink(Ink.dim, Face.plain(13))
        setAccessibilityLabel(holder)
        delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirty: NSRect) {
        Ink.field.setFill(); bounds.fill()
        (currentEditor() == nil ? Ink.edge : Ink.dim).setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        icon.draw(in: CGRect(x: 9, y: (bounds.height - 13) / 2, width: 13, height: 13), !busy && currentEditor() == nil && stringValue.isEmpty ? .dry : .wet)
        if stringValue.isEmpty, bounds.width < 168 {} else if stringValue.isEmpty {
            let t = hint.ink(Ink.faint, Face.plain(11))
            t.draw(at: CGPoint(x: bounds.width - t.size().width - 9, y: (bounds.height - t.size().height) / 2))
        } else { Icon.cross.draw(in: CGRect(x: bounds.width - 22, y: (bounds.height - 13) / 2, width: 13, height: 13), .near) }
        super.draw(dirty)
    }

    func controlTextDidChange(_ n: Notification) { needsDisplay = true; onWords?(stringValue) }
    func controlTextDidEndEditing(_ n: Notification) { needsDisplay = true }
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); (currentEditor() as? NSTextView)?.insertionPointColor = Ink.red; needsDisplay = true; return ok }
    /// The cross empties it.
    private func onCross(_ e: NSEvent) -> Bool { !stringValue.isEmpty && convert(e.locationInWindow, from: nil).x > bounds.width - 32 }
    override func mouseDown(with e: NSEvent) { if onCross(e) { abortEditing(); clear() } else { super.mouseDown(with: e) } }
    override func resetCursorRects() { super.resetCursorRects(); if !stringValue.isEmpty { addCursorRect(NSRect(x: bounds.width - 32, y: 0, width: 32, height: bounds.height), cursor: .pointingHand) } }
    func clear() { stringValue = ""; needsDisplay = true; onWords?("") }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(cancelOperation(_:)) { clear(); if let onLeave { onLeave() } else { window?.makeFirstResponder(nil) }; return true }
        if let onEnter { if s == #selector(insertNewline(_:)) { onEnter(); return true }; return false }
        if s == #selector(moveDown(_:)) || s == #selector(insertNewline(_:)) { onDown?(); return true }
        return false
    }

    private final class Inset: NSTextFieldCell {
        private func box(_ r: NSRect) -> NSRect { let h: CGFloat = 18; return NSRect(x: r.minX + 28, y: r.minY + ((r.height - h) / 2).rounded(), width: r.width - 28 - 36, height: h) }
        override func drawingRect(forBounds r: NSRect) -> NSRect { box(r) }
        override func edit(withFrame r: NSRect, in v: NSView, editor: NSText, delegate: Any?, event: NSEvent?) { super.edit(withFrame: box(r), in: v, editor: editor, delegate: delegate, event: event) }
        override func select(withFrame r: NSRect, in v: NSView, editor: NSText, delegate: Any?, start: Int, length: Int) { super.select(withFrame: box(r), in: v, editor: editor, delegate: delegate, start: start, length: length) }
    }
}
