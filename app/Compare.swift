import AppKit

/// Two texts side by side over the page: what was and what is, or a note and the one that says the same. Lines that
/// are only on one side carry a sign, and long stretches that are the same on both are left out.
final class Compare: Pane {
    struct Side { let title: String, under: String, text: String }
    var onClose: (() -> Void)?
    private lazy var close = Press("back to the page", nil, .boxed, tip: "Close this (Escape)") { [weak self] in self?.onClose?() }
    private let scroll = NSScrollView(), sheet: Rows, left: Side, right: Side
    static let head: CGFloat = 96

    /// The note it is about, for the mark in the list.
    let id: UInt32?

    init(_ left: Side, _ right: Side, of id: UInt32? = nil) {
        self.id = id
        (self.left, self.right) = (left, right)
        sheet = Rows(Compare.rows(left.text, right.text))
        super.init(frame: .zero)
        scroll.documentView = sheet
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.scrollerKnobStyle = .light
        for v in [close, scroll] { addSubview(v) }
        place = { [weak self] _, s in
            guard let self else { return }
            let c = close.intrinsicContentSize
            close.frame = CGRect(x: s.width - 24 - c.width, y: 14, width: c.width, height: c.height)
            scroll.frame = CGRect(x: 0, y: Compare.head, width: s.width, height: max(0, s.height - Compare.head))
            sheet.fit(s.width)
        }
        paint = { s in
            let half = s.width / 2
            for (side, x) in [(left, CGFloat(28)), (right, half + 12)] {
                side.title.name(Ink.white, Face.bold(13)).draw(in: CGRect(x: x, y: 52, width: half - 40, height: 18))
                side.under.ink(Ink.dim, Face.plain(12)).draw(with: CGRect(x: x, y: 71, width: half - 40, height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            }
            Ink.line.setFill()
            CGRect(x: 28, y: Compare.head - 1, width: s.width - 56, height: 1).fill()
        }
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("\(left.title), \(left.under), beside \(right.title), \(right.under)")
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { onClose?() } else { super.keyDown(with: e) } }
    override func cancelOperation(_ s: Any?) { onClose?() }

    /// `from` and `to` are the same line when nothing changed there. With neither, `same` lines are left out.
    struct Row: Equatable { var from: String?, to: String?, same: [String] = []
        var moved: Bool { from != to && !((from ?? "") + (to ?? "")).allSatisfy(\.isWhitespace) }
    }

    static func rows(_ a: String, _ b: String) -> [Row] {
        let old = a.components(separatedBy: "\n"), new = b.components(separatedBy: "\n")
        var gone: Set<Int> = [], come: Set<Int> = []
        // Beyond this, only what is the same at both ends is told apart.
        if old.count + new.count < 3000 {
            for c in new.difference(from: old) { switch c { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): come.insert(i) } }
        } else {
            var head = 0, tail = 0
            while head < min(old.count, new.count), old[head] == new[head] { head += 1 }
            while tail < min(old.count, new.count) - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
            gone = Set(head..<old.count - tail); come = Set(head..<new.count - tail)
        }
        var all: [Row] = [], i = 0, k = 0
        while i < old.count || k < new.count {
            var left: [String] = [], right: [String] = []
            while i < old.count, gone.contains(i) { left.append(old[i]); i += 1 }
            while k < new.count, come.contains(k) { right.append(new[k]); k += 1 }
            for n in 0..<max(left.count, right.count) { all.append(Row(from: n < left.count ? left[n] : nil, to: n < right.count ? right[n] : nil)) }
            if left.isEmpty && right.isEmpty { if i < old.count, k < new.count { all.append(Row(from: old[i], to: new[k])) }; i += 1; k += 1 }
        }
        // Two lines around a change say where it is.
        func moved(_ r: Row) -> Bool { r.from != r.to }
        var out: [Row] = [], at = 0
        while at < all.count {
            guard !moved(all[at]) else { out.append(all[at]); at += 1; continue }
            var end = at
            while end < all.count, !moved(all[end]) { end += 1 }
            let first = at == 0 ? at : at + 2, last = end == all.count ? end : end - 2
            if last - first > 4 { out += all[at..<first]; out.append(Row(from: nil, to: nil, same: all[first..<last].map { $0.from ?? "" })); out += all[last..<end] } else { out += all[at..<end] }
            at = end
        }
        return out
    }

    /// How many lines a change touched. Lines that are only space do not count, and carry no sign either.
    static func moved(_ a: String, _ b: String) -> String {
        guard a.utf8.count + b.utf8.count < 40_000 else { return "" }
        let r = rows(a, b).filter(\.moved), new = r.filter { $0.from == nil }.count, gone = r.filter { $0.to == nil }.count
        return [(new, "added"), (r.count - new - gone, "changed"), (gone, "removed")].filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? "line" : "lines") \($0.1)" }.joined(separator: ", ")
    }

    private final class Rows: NSView {
        private var rows: [Row]
        private var tops: [CGFloat] = [0]
        init(_ r: [Row]) { rows = r; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }

        private func ink(_ s: String, _ c: NSColor) -> NSAttributedString { (s.isEmpty ? " " : s).ink(c, Face.plain(13)) }
        func fit(_ w: CGFloat) {
            guard frame.width != w || tops.count == 1 else { return }
            let room = CGSize(width: max(60, w / 2 - 58), height: 10_000)
            tops = [8]
            for r in rows {
                let h = [r.from, r.to].compactMap { $0 }.map { ceil(ink($0, Ink.dim).boundingRect(with: room, options: .usesLineFragmentOrigin).height) }.max() ?? 22
                tops.append(tops.last! + h + 4)
            }
            setFrameSize(CGSize(width: w, height: tops.last! + 24))
            needsDisplay = true
        }

        private func folded(at p: NSPoint) -> Int? { rows.indices.first { rows[$0].from == nil && rows[$0].to == nil && tops[$0] <= p.y && p.y < tops[$0 + 1] } }
        override func mouseUp(with e: NSEvent) { if let i = folded(at: convert(e.locationInWindow, from: nil)) { unfold(i) } }
        override func resetCursorRects() { for i in rows.indices where rows[i].from == nil && rows[i].to == nil && i + 1 < tops.count { addCursorRect(CGRect(x: 0, y: tops[i], width: bounds.width, height: tops[i + 1] - tops[i]), cursor: .pointingHand) } }
        /// Shows the lines that were left out at a row.
        func unfold(_ i: Int) {
            rows.replaceSubrange(i...i, with: rows[i].same.map { Row(from: $0, to: $0) })
            tops = [0]
            fit(frame.width)
            window?.invalidateCursorRects(for: self)
        }

        override func draw(_ dirty: NSRect) {
            let half = bounds.width / 2, wide = half - 58
            for (i, r) in rows.enumerated() where tops[i + 1] > dirty.minY && tops[i] < dirty.maxY {
                let y = tops[i], h = tops[i + 1] - y
                if r.from == nil, r.to == nil { "\(r.same.count) lines are the same. Press to show them".ink(Ink.dim, Face.plain(12)).draw(at: CGPoint(x: 46, y: y + 4)); continue }
                let moved = r.moved
                for (s, x, sign) in [(r.from, CGFloat(28), "-"), (r.to, half + 12, "+")] {
                    guard let s else { continue }
                    if moved {
                        (sign == "+" ? Ink.line : Ink.stain).setFill()
                        CGRect(x: x - 8, y: y, width: half - 28, height: h).fill()
                        sign.ink(sign == "+" ? Ink.white : Ink.rose, Face.bold(13)).draw(at: CGPoint(x: x, y: y + 2))
                    }
                    ink(s, !moved ? Ink.dim : sign == "+" ? Ink.white : Ink.rose).draw(with: CGRect(x: x + 18, y: y + 2, width: wide, height: h), options: .usesLineFragmentOrigin)
                }
            }
        }
    }
}
