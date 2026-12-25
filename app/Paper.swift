import AppKit

/// The note as set type on the dark desk: the pages one below the other, cropped to their text. Only pages near
/// the window exist as views, and only a page whose stamp changed is drawn again. The editor lies over them.
final class Paper: NSScrollView {
    var picture: (String) -> CGImage? = { _ in nil }
    /// Called when other links came under the pointer.
    var onMoved: (() -> Void)?
    /// The size of the type against what suits the pane.
    var zoom: CGFloat = 1 { didSet { zoom = min(max(zoom, 0.6), 2.5); arrange(keep: true) } }

    let table = Table()
    private let desk: Desk
    private var leaves: [Int: Leaf] = [:]
    private(set) var pages = 0
    /// Where each page starts on the table, and where its text starts and ends on the sheet.
    private var tops: [CGFloat] = [], texts: [(top: CGFloat, bottom: CGFloat)] = []
    private static let gap: CGFloat = 64, above: CGFloat = 26, left: CGFloat = 118.27, wide: CGFloat = 360, side: CGFloat = 42

    final class Table: NSView {
        override var isFlipped: Bool { true }
        override func isAccessibilityElement() -> Bool { false }
    }

    init(desk: Desk) {
        self.desk = desk
        super.init(frame: .zero)
        table.wantsLayer = true
        documentView = table
        hasVerticalScroller = true
        scrollerStyle = .overlay
        scrollerKnobStyle = .light
        autohidesScrollers = true
        backgroundColor = Ink.ground
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var scale: CGFloat { min(1.6 * zoom, max(0.5, (bounds.width - 40) / (Paper.wide + Paper.side))) }
    /// The narrowest pane in which the type is 13 points.
    static let least: CGFloat = (wide + side) * 1.3 + 40
    /// Where the text starts in the pane, and how wide it is.
    var column: (x: CGFloat, width: CGFloat) { let w = Paper.wide * scale; return (((bounds.width - w) / 2).rounded(), w.rounded()) }
    private var origin: CGFloat { ((table.bounds.width - Paper.wide * scale) / 2).rounded() }

    override func setFrameSize(_ s: NSSize) { let old = frame.size; super.setFrameSize(s); if old != s { arrange(keep: true) } }

    /// The note was set again and has so many pages now.
    func show(_ n: Int) { pages = n; arrange(keep: false); for (_, l) in leaves { l.refresh() } }

    private func arrange(keep: Bool) {
        let at = table.frame.height > 0 ? contentView.bounds.minY / table.frame.height : 0
        tops = []; texts = []
        var y = Paper.above
        for i in 0..<pages {
            var e = desk.extent(i)
            // The first line of a page always stands at one height, whatever letters are in it.
            e.top = min(e.top, 127.27)
            tops.append(y); texts.append(e)
            y += ((e.bottom - e.top) * scale).rounded() + Paper.gap
        }
        // Room below the last line, so that nobody writes at the very foot of the window.
        let size = NSSize(width: bounds.width, height: max(bounds.height, y - Paper.gap + bounds.height * 0.4))
        if table.frame.size != size {
            table.setFrameSize(size)
            if keep { contentView.scroll(to: CGPoint(x: 0, y: at * size.height)); reflectScrolledClipView(contentView) }
        }
        for (i, l) in leaves where i < pages { l.frame = box(i) }
        moved()
    }

    private func box(_ i: Int) -> CGRect {
        let head = i == 0 ? Paper.above : Paper.gap
        return CGRect(x: origin - Paper.side * scale, y: tops[i] - head, width: (Paper.wide + 2 * Paper.side) * scale, height: head + (texts[i].bottom - texts[i].top) * scale + 12)
    }

    @objc private func moved() {
        let see = contentView.bounds.insetBy(dx: 0, dy: -300)
        for (i, l) in leaves where i >= pages || !box(i).intersects(see) { l.removeFromSuperview(); leaves[i] = nil }
        for i in 0..<pages where leaves[i] == nil && box(i).intersects(see) {
            let l = Leaf(i, desk, self)
            l.frame = box(i)
            table.addSubview(l, positioned: .below, relativeTo: nil)
            leaves[i] = l
            l.refresh()
        }
        onMoved?()
    }

    // MARK: Places

    /// A box on a page, on the table.
    func onTable(_ page: Int, _ r: CGRect) -> CGRect {
        guard page < pages else { return .zero }
        return CGRect(x: origin + (r.minX - Paper.left) * scale, y: tops[page] + (r.minY - texts[page].top) * scale, width: r.width * scale, height: r.height * scale)
    }

    func box(of s: Desk.Spot) -> CGRect { let r = onTable(s.page, CGRect(x: s.x, y: s.top, width: 0, height: s.bottom - s.top)); return CGRect(x: r.minX.rounded() - 1, y: r.minY.rounded(), width: 2, height: r.height.rounded()) }

    /// The page a point of the table is on or nearest to, and where on it.
    func onPage(_ p: CGPoint) -> (page: Int, at: CGPoint) {
        guard pages > 0 else { return (0, .zero) }
        var i = 0
        while i + 1 < pages, p.y >= tops[i + 1] - Paper.gap / 2 { i += 1 }
        return (i, CGPoint(x: Paper.left + (p.x - origin) / scale, y: texts[i].top + (p.y - tops[i]) / scale))
    }

    /// The links in view, with where they are on the table.
    var zones: [(box: CGRect, link: Int)] { leaves.flatMap { i, l in l.sheet.zones.map { (onTable(i, $0.box), $0.link) } } }

    /// Brings a part of the table into view: to the middle when it is far, or just far enough.
    func see(_ r: CGRect, middle: Bool = false) {
        let see = contentView.bounds, room: CGFloat = 56
        if r.minY >= see.minY + (middle ? room : 12) && r.maxY <= see.maxY - room { return }
        let y = middle || r.minY > see.maxY + see.height || r.maxY < see.minY - see.height ? r.midY - see.height * 0.4 : r.minY < see.minY + room ? r.minY - room : r.maxY + room - see.height
        contentView.scroll(to: CGPoint(x: 0, y: max(0, min(y, table.frame.height - see.height)).rounded()))
        reflectScrolledClipView(contentView)
    }

    /// One page. Above all but the first runs the line where the paper will be cut.
    private final class Leaf: NSView {
        private let page: Int, desk: Desk
        private weak var paper: Paper?
        private(set) var sheet = Sheet(Data())
        private var stamp: UInt64?

        init(_ page: Int, _ desk: Desk, _ paper: Paper) {
            (self.page, self.desk, self.paper) = (page, desk, paper)
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
        }
        required init?(coder: NSCoder) { fatalError() }

        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }

        func refresh() {
            // A page may have moved down whole: its places are read again, its looks only when they changed.
            sheet = desk.page(page)
            let now = desk.stamp(page)
            if now != stamp { stamp = now; needsDisplay = true }
        }

        override func setFrameSize(_ s: NSSize) { let old = frame.size; super.setFrameSize(s); if old != s { needsDisplay = true } }

        override func draw(_ dirty: NSRect) {
            guard let c = NSGraphicsContext.current?.cgContext, let paper, page < paper.pages else { return }
            let scale = paper.scale, head = page == 0 ? Paper.above : Paper.gap
            if page > 0 {
                let t = "page \(page + 1)".ink(Ink.faint, Face.plain(11)), w = t.size().width, y: CGFloat = 26, from = Paper.side * scale, to = bounds.width - from
                Ink.line.setFill()
                CGRect(x: from, y: y, width: (to - from - w) / 2 - 12, height: 1).fill()
                CGRect(x: (from + to + w) / 2 + 12, y: y, width: (to - from - w) / 2 - 12, height: 1).fill()
                t.draw(at: CGPoint(x: ((from + to - w) / 2).rounded(), y: y - 7))
            }
            c.translateBy(x: (Paper.side - Paper.left) * scale, y: head - paper.texts[page].top * scale)
            c.scaleBy(x: scale, y: -scale)
            sheet.draw(c, .screen, picture: paper.picture)
        }
    }
}
