import AppKit

/// The set note: its pages one below the other, white on the dark desk. Only pages near the window exist as
/// views, and only a page whose stamp changed is drawn again.
final class Paper: NSScrollView {
    /// A place in the note's text, in bytes, that was clicked.
    var onPlace: ((Int) -> Void)?
    /// The number of a link of the note that was clicked, from 1.
    var onLink: ((Int) -> Void)?
    /// What a link says when the pointer rests on it.
    var tip: ((Int) -> String?)?
    var picture: (String) -> CGImage? = { _ in nil }
    /// The size of a page against the width of the pane, 1 when it fills it.
    var zoom: CGFloat = 1 { didSet { zoom = min(max(zoom, 0.5), 3); arrange(keep: true) } }

    private let desk: Desk
    private let table = Table()
    private var leaves: [Int: Leaf] = [:]
    private(set) var pages = 0
    private var caret = -1
    private static let gap: CGFloat = 18

    private final class Table: NSView {
        override var isFlipped: Bool { true }
        override func isAccessibilityElement() -> Bool { false }
    }

    init(desk: Desk) {
        self.desk = desk
        super.init(frame: .zero)
        documentView = table
        hasVerticalScroller = true
        hasHorizontalScroller = true
        scrollerStyle = .overlay
        autohidesScrollers = true
        backgroundColor = Ink.wash
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
        setAccessibilityLabel("Preview")
    }
    required init?(coder: NSCoder) { fatalError() }

    private var scale: CGFloat { max(0.2, (bounds.width - 2 * Paper.gap) / Sheet.size.width) * zoom }
    private var step: CGFloat { (Sheet.size.height * scale).rounded() + Paper.gap }
    private func box(_ i: Int) -> CGRect {
        let w = (Sheet.size.width * scale).rounded()
        return CGRect(x: max(Paper.gap, ((table.bounds.width - w) / 2).rounded()), y: Paper.gap + CGFloat(i) * step, width: w, height: step - Paper.gap)
    }

    override func setFrameSize(_ s: NSSize) { let old = frame.size; super.setFrameSize(s); if old != s { arrange(keep: true) } }

    /// The note was set again and has so many pages now.
    func show(_ n: Int) { pages = n; arrange(keep: false); for (_, l) in leaves { l.refresh() }; mark() }

    private func arrange(keep: Bool) {
        let at = table.frame.height > 0 ? contentView.bounds.minY / table.frame.height : 0
        let size = NSSize(width: max(bounds.width, Sheet.size.width * scale + 2 * Paper.gap), height: max(bounds.height, Paper.gap + CGFloat(pages) * step))
        if table.frame.size != size {
            table.setFrameSize(size)
            if keep { contentView.scroll(to: CGPoint(x: contentView.bounds.minX, y: at * size.height)); reflectScrolledClipView(contentView) }
        }
        for (i, l) in leaves { l.frame = box(i) }
        moved()
    }

    @objc private func moved() {
        let see = contentView.bounds
        let from = max(0, Int((see.minY - Paper.gap) / step) - 1), to = min(pages - 1, Int(see.maxY / step) + 1)
        for (i, l) in leaves where i < from || i > to { l.removeFromSuperview(); leaves[i] = nil }
        guard from <= to else { return }
        for i in from...to where leaves[i] == nil {
            let l = Leaf(i, desk, self)
            l.frame = box(i)
            table.addSubview(l)
            leaves[i] = l
            l.refresh()
        }
    }

    // MARK: The caret's line

    /// Marks the line that holds a byte of the text, and brings it into view.
    func follow(_ byte: Int) {
        caret = byte
        mark()
        guard let (page, m) = find(byte) else { return }
        let b = box(page), line = CGRect(x: 0, y: b.minY + m.top * scale, width: 1, height: (m.bottom - m.top) * scale)
        let see = contentView.bounds
        if line.minY >= see.minY + 24 && line.maxY <= see.maxY - 24 { return }
        let y = max(0, min(line.midY - see.height * 0.45, table.frame.height - see.height))
        if abs(y - see.minY) > see.height * 1.5 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { contentView.scroll(to: CGPoint(x: see.minX, y: y)); reflectScrolledClipView(contentView); return }
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.18; contentView.animator().setBoundsOrigin(CGPoint(x: see.minX, y: y)) }
    }

    private func mark() { for (i, l) in leaves { l.point(caret); _ = i } }

    /// The page and the line that hold a byte. Pages follow the text, so half of them can be ruled out at a time.
    private func find(_ byte: Int) -> (Int, Sheet.Mark)? {
        var low = 0, high = pages - 1
        while low <= high {
            let mid = (low + high) / 2, marks = (leaves[mid]?.sheet ?? desk.page(mid)).marks
            if let m = Paper.line(marks, byte) { return (mid, m) }
            guard let first = marks.map(\.from).min() else { high = mid - 1; continue }
            if byte < first { high = mid - 1 } else { low = mid + 1 }
        }
        return nil
    }

    static func line(_ marks: [Sheet.Mark], _ byte: Int) -> Sheet.Mark? { marks.last { $0.from <= byte && byte <= $0.to } }

    /// One page.
    private final class Leaf: NSView {
        private let page: Int, desk: Desk
        private weak var paper: Paper?
        private(set) var sheet = Sheet(Data())
        private var stamp: UInt64?
        private let bar = CALayer()

        init(_ page: Int, _ desk: Desk, _ paper: Paper) {
            (self.page, self.desk, self.paper) = (page, desk, paper)
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            bar.backgroundColor = Ink.accent.cgColor
            bar.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
            bar.isHidden = true
            layer?.addSublayer(bar)
            setAccessibilityElement(true)
            setAccessibilityRole(.image)
            setAccessibilityLabel("Page \(page + 1)")
        }
        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        private var scale: CGFloat { bounds.width / Sheet.size.width }

        func refresh() {
            // The places in the text move with every letter, the page's looks do not.
            sheet = desk.page(page)
            let now = desk.stamp(page)
            if now != stamp { stamp = now; needsDisplay = true }
            window?.invalidateCursorRects(for: self)
        }

        func point(_ byte: Int) {
            guard let m = Paper.line(sheet.marks, byte) else { bar.isHidden = true; return }
            bar.isHidden = false
            bar.frame = CGRect(x: 0, y: m.top * scale, width: 3, height: max(6, (m.bottom - m.top) * scale))
        }

        override func setFrameSize(_ s: NSSize) { let old = frame.size; super.setFrameSize(s); if old != s { needsDisplay = true; if let paper { point(paper.caret) } } }

        override func draw(_ dirty: NSRect) {
            guard let c = NSGraphicsContext.current?.cgContext else { return }
            c.setFillColor(gray: 1, alpha: 1)
            c.fill(bounds)
            c.scaleBy(x: scale, y: -scale)
            sheet.draw(c, .screen, picture: paper?.picture ?? { _ in nil })
        }

        private func zone(_ e: NSEvent) -> Int? {
            let p = convert(e.locationInWindow, from: nil), at = CGPoint(x: p.x / scale, y: p.y / scale)
            return sheet.zones.first { $0.box.insetBy(dx: -1, dy: -2).contains(at) }?.link
        }

        override func resetCursorRects() {
            removeAllToolTips()
            for z in sheet.zones {
                let r = CGRect(x: z.box.minX * scale, y: z.box.minY * scale, width: z.box.width * scale, height: z.box.height * scale)
                addCursorRect(r, cursor: .pointingHand)
                addToolTip(r, owner: self, userData: UnsafeMutableRawPointer(bitPattern: z.link))
            }
        }

        @objc func view(_ v: NSView, stringForToolTip: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String { paper?.tip?(Int(bitPattern: userData)) ?? "" }

        override func mouseDown(with e: NSEvent) {
            if let link = zone(e) { paper?.onLink?(link); return }
            let y = convert(e.locationInWindow, from: nil).y / scale
            // The line under the pointer, or the nearest one.
            func away(_ m: Sheet.Mark) -> CGFloat { y < m.top ? m.top - y : y > m.bottom ? y - m.bottom : 0 }
            if let m = sheet.marks.min(by: { away($0) < away($1) }) { paper?.onPlace?(m.from) }
        }
    }
}
