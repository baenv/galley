import AppKit

/// The one window: notes on the left, the text in the middle, the set page on the right.
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSSplitViewDelegate {
    private let desk: Desk, proof: Desk, shelf = Shelf()
    private var store: Store
    private var place: Place

    private var window: NSWindow!
    private let split = Split()
    private let side = Pane(), middle = Pane(), right = Pane()
    private let search = Box("search notes", hint: "⌘⇧O")
    private let list = List("Notes", keeps: true), kin = List("Links of this note", keeps: false)
    private let scroll: NSScrollView, editor: Editor
    private let paper: Paper
    private let state = Label(), counts = Label()
    private let strip = Strip()
    private var auto: Press!, move: Press!, make: Press!, format: Press!, pdfs: Press!, texs: Press!
    private let place_ = Label("", Ink.faint, Face.plain(11))

    // The open note.
    private var now: UInt32?
    private var seen: Data?
    private var named: String?
    private var dirty = false
    private var saving = 0
    private var facts = Desk.Facts()
    private var pictures: [String: CGImage] = [:], missing: Set<String> = []

    private var titles: [UInt32: Shelf.Title] = [:]
    private var known = ""
    private var hits: [Shelf.Hit]?
    private var near = Shelf.Kin()
    private var started = false
    private var saver: Timer?, pauser: Timer?
    private var asked: Set<String> = []
    private var ideas: [(line: String, idea: Idea)] = []
    private var asking: Task<Void, Never>?

    private static let watch = ProcessInfo.processInfo.environment["GALLEY_TIME"] != nil
    private var took: [Double] = []

    private var types: Bool { get { UserDefaults.standard.object(forKey: "types") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "types") } }
    private var suggests: Bool { get { UserDefaults.standard.object(forKey: "suggests") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "suggests") } }

    init?(fonts: URL, first: URL) {
        guard let d = Desk(fonts: fonts), let p = Desk(fonts: fonts) else { return nil }
        (desk, proof) = (d, p)
        paper = Paper(desk: d)
        (scroll, editor) = Editor.make()
        let (where_, folder) = Place.find()
        place = where_
        // A new folder starts with a few notes that show what can be done.
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for u in (try? FileManager.default.contentsOfDirectory(at: first, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.copyItem(at: u, to: folder.appendingPathComponent(u.lastPathComponent)) }
        }
        store = Store(folder: folder)
        super.init()
    }

    // MARK: Building

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = menus()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Galley"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Ink.ground
        window.minSize = NSSize(width: 820, height: 480)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("main")
        build()
        window.contentView = split
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        layOut()
        listen()
        store.look()
    }

    private func build() {
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        for p in [side, middle, right] { split.addArrangedSubview(p) }
        split.setHoldingPriority(.init(260), forSubviewAt: 0)
        split.setHoldingPriority(.init(250), forSubviewAt: 1)
        split.setHoldingPriority(.init(249), forSubviewAt: 2)

        make = Press("new note", .bone, .boxed, tip: "Start a note (Command N)") { [weak self] in self?.newNote(nil) }
        move = Press("", nil, .quiet) { [weak self] in self?.moveToCloud() }
        side.paint = { s in
            Stroke.stain(min(s.width, 260), 230)
            "GALLEY".ink(Ink.accent, Face.torn(46)).draw(at: CGPoint(x: 18, y: 34))
            Ink.line.setFill()
            CGRect(x: 20, y: s.height - 58, width: s.width - 40, height: 1).fill()
        }
        for v in [search, make!, list, kin, place_, move!] { side.addSubview(v) }
        side.place = { [weak self] _, s in self?.placeSide(s) }

        format = Press("format", .needle, .boxed, tip: "Give the lines of this note their marks, words untouched (Shift Command F)") { [weak self] in self?.formatNote(nil) }
        auto = Press("format as i type", nil, .quiet, tip: "Marks are added a moment after you stop typing. Undo takes them off.") { [weak self] in self?.toggleTyping(nil) }
        for v in [format!, auto!, state, scroll, strip] { middle.addSubview(v) }
        state.alignment = .right
        middle.place = { [weak self] _, s in
            guard let self else { return }
            let f = format.intrinsicContentSize, a = auto.intrinsicContentSize
            format.frame = CGRect(x: 28, y: 14, width: f.width, height: 28)
            auto.frame = CGRect(x: 28 + f.width + 18, y: 16, width: a.width, height: 24)
            let from = auto.frame.maxX + 12
            state.frame = CGRect(x: from, y: 19, width: max(0, s.width - from - 24), height: 18)
            let h = strip.wanted
            strip.frame = CGRect(x: 0, y: s.height - h, width: s.width, height: h)
            strip.isHidden = h == 0
            scroll.frame = CGRect(x: 0, y: 56, width: s.width, height: max(0, s.height - 56 - h))
        }
        strip.onSize = { [weak self] in self?.middle.needsLayout = true }

        pdfs = Press("save pdf", .page, .boxed, tip: "The pages below as a PDF (Command E)") { [weak self] in self?.savePDF(nil) }
        texs = Press("save tex", .spine, .boxed, tip: "The note as a LaTeX file (Shift Command E)") { [weak self] in self?.saveTeX(nil) }
        right.ground = Ink.wash
        for v in [counts, pdfs!, texs!, paper] { right.addSubview(v) }
        right.place = { [weak self] _, s in
            guard let self else { return }
            let p = pdfs.intrinsicContentSize, t = texs.intrinsicContentSize
            texs.frame = CGRect(x: s.width - 18 - t.width, y: 14, width: t.width, height: 28)
            pdfs.frame = CGRect(x: texs.frame.minX - 10 - p.width, y: 14, width: p.width, height: 28)
            counts.frame = CGRect(x: 20, y: 19, width: max(0, pdfs.frame.minX - 32), height: 18)
            paper.frame = CGRect(x: 0, y: 56, width: s.width, height: max(0, s.height - 56))
        }
        showPlace()
        showTyping()
    }

    private func layOut() {
        let w = window.frame.width
        split.setPosition(250, ofDividerAt: 0)
        split.setPosition(250 + ((w - 250) * 0.5).rounded(), ofDividerAt: 1)
        split.autosaveName = "panes"
    }

    private func placeSide(_ s: CGSize) {
        search.frame = CGRect(x: 20, y: 104, width: s.width - 40, height: 32)
        make.frame = CGRect(x: 20, y: 146, width: make.intrinsicContentSize.width, height: 28)
        let foot: CGFloat = 58, top: CGFloat = 184, room = s.height - foot - top
        let k = hits == nil && now != nil ? min(kin.height + 8, max(80, room * 0.45)) : 0
        kin.isHidden = k == 0
        kin.frame = CGRect(x: 0, y: s.height - foot - k, width: s.width, height: k)
        list.frame = CGRect(x: 0, y: top, width: s.width, height: max(0, room - k))
        place_.frame = CGRect(x: 42, y: s.height - 46, width: s.width - 56, height: 16)
        move.frame = CGRect(x: 42, y: s.height - 30, width: min(move.intrinsicContentSize.width, s.width - 50), height: 22)
    }

    func splitView(_ v: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { i == 0 ? 210 : split.subviews[0].frame.width + 300 }
    func splitView(_ v: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { i == 0 ? 360 : v.bounds.width - 260 }

    private func listen() {
        editor.onEdit = { [weak self] in self?.edited() }
        editor.onCaret = { [weak self] in self?.follow() }
        editor.titles = { [weak self] in self.map { s in s.titles.values.filter { $0.id != s.now }.map(\.title) } ?? [] }
        editor.takePicture = { [weak self] d, name, ext in
            guard let self else { return nil }
            do { return try store.picture(d, name, ext) } catch { strip.say("That picture could not be kept: \(error.localizedDescription)"); return nil }
        }
        paper.onPlace = { [weak self] byte in
            guard let self, let at = Range(NSRange(location: 0, length: editor.text.length), in: editor.string) else { return }
            let utf8 = editor.string.utf8
            guard let i = utf8.index(at.lowerBound, offsetBy: byte, limitedBy: utf8.endIndex) else { return }
            let r = NSRange(location: i.utf16Offset(in: editor.string), length: 0)
            window.makeFirstResponder(editor)
            editor.setSelectedRange(r)
            editor.scrollRangeToVisible(r)
        }
        paper.onLink = { [weak self] in self?.followLink($0) }
        paper.tip = { [weak self] i in
            guard let self, facts.links.indices.contains(i - 1) else { return nil }
            let l = facts.links[i - 1]
            return l.kind == "web" ? l.to : l.id == 0 ? "\(l.to) is not written yet. Press to start it." : l.kind == "found" ? "Its title stands in your text. Press to open it." : "Open \(titles[l.id]?.title ?? l.to)"
        }
        paper.picture = { [weak self] in self?.pictures[$0] }
        list.onPick = { [weak self] id in self?.open(id) }
        kin.onPick = { [weak self] id in self?.open(id) }
        for l in [list, kin] { l.menuFor = { [weak self] id in self?.menu(for: id) } }
        search.onWords = { [weak self] in self?.find($0) }
        search.onDown = { [weak self] in
            guard let self else { return }
            if let h = hits, let first = h.first { open(first.id); list.focus() } else { list.focus() }
        }
        hear()
    }

    private func hear() {
        store.onList = { [weak self] in self?.listed() }
        store.onSay = { [weak self] in self?.strip.say($0) }
        store.onTexts = { [weak self] texts, gone in
            guard let self else { return }
            shelf.change(put: texts.map { ($0.id, $0.file, $0.text.text) }, drop: gone) { self.learn($0) }
            for t in texts where t.id == now {
                if editor.string == t.text.text { seen = t.text.print; named = t.file; continue }
                // With words of our own still on their way to the file, the store keeps both.
                if dirty || saving > 0 { dirty = true; save() } else { seen = t.text.print; editor.adopt(t.text.text); set() }
            }
            if let id = now, gone.contains(id) {
                if dirty { now = store.add(); seen = nil; save(name: title()) }
                else { now = nil; editor.open(""); strip.say("That note was removed from its folder."); listed() }
            }
        }
    }

    // MARK: The list

    private func listed() {
        let notes = store.notes.values.sorted { ($0.changed, $0.id) > ($1.changed, $1.id) }
        if !started, !notes.isEmpty {
            started = true
            let last = UserDefaults.standard.string(forKey: "open")
            open((notes.first { $0.name == last } ?? notes.first { $0.name.hasPrefix("Welcome") } ?? notes[0]).id)
        } else if now == nil, started, let first = notes.first { open(first.id) }
        if let hits { show(hits); return }
        var rows: [List.Row] = [.head("notes", notes.count)]
        rows += notes.map { .note(id: $0.id, title: label($0), when: $0.pending ? "coming" : App.ago($0.changed), far: $0.pending) }
        if notes.isEmpty { rows.append(.say("No notes yet. Start one with new note, or put Markdown files in the folder.")) }
        list.show(rows, chosen: now)
    }

    private func label(_ n: Store.Note) -> String { titles[n.id]?.title ?? n.name }

    private static func ago(_ d: Date) -> String {
        let s = max(0, Date().timeIntervalSince(d))
        return s < 90 ? "now" : s < 5400 ? "\(Int(s / 60 + 0.5))m" : s < 129_600 ? "\(Int(s / 3600 + 0.5))h" : s < 86400 * 60 ? "\(Int(s / 86400 + 0.5))d" : "\(Int(s / 86400 / 30.4))mo"
    }

    private func find(_ words: String) {
        if words.trimmingCharacters(in: .whitespaces).isEmpty { hits = nil; listed(); side.needsLayout = true; return }
        shelf.search(words) { [weak self] h in
            guard let self, search.stringValue == words else { return }
            hits = h
            show(h)
            side.needsLayout = true
        }
    }

    private func show(_ h: [Shelf.Hit]) {
        list.show([.head("found", h.count)] + (h.isEmpty ? [.say("No note has these words. Fewer words, or the start of one, find more.")] : h.map { .hit($0) }), chosen: now)
    }

    /// Takes in the titles of all notes, which is what links go by.
    private func learn(_ t: [Shelf.Title]) {
        titles = Dictionary(t.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let list = t.sorted { $0.id < $1.id }.map { "\($0.id)\t\($0.spoken ? 1 : 0)\t\($0.title)\n" }.joined()
        if list != known { known = list; desk.know(list); if now != nil { set() }; listed() }
        relate()
        if let _ = hits { find(search.stringValue) }
    }

    private func relate() {
        guard let id = now else { return }
        shelf.kin(id) { [weak self] k in
            guard let self, now == id else { return }
            near = k
            var rows: [List.Row] = []
            if !k.back.isEmpty { rows.append(.head("linked here", k.back.count)); rows += k.back.map { .near($0, .chain, nil) } }
            if !k.links.isEmpty { rows.append(.head("leads to", k.links.count)); rows += k.links.map { .near($0, .chain, nil) } }
            if !k.related.isEmpty { rows.append(.head("related", k.related.count)); rows += k.related.map { .near($0, .spine, "both about \($0.why)") } }
            if rows.isEmpty { rows = [.head("links", 0), .say("Type [[ to link another note. A title that stands in your text is linked by itself.")] }
            kin.show(rows, chosen: nil)
            side.needsLayout = true
        }
    }

    private func menu(for id: UInt32) -> NSMenu {
        let m = NSMenu()
        for (t, s) in [("Show in Finder", #selector(finder(_:))), ("Move to Trash", #selector(trash(_:)))] { let i = m.addItem(withTitle: t, action: s, keyEquivalent: ""); i.target = self; i.tag = Int(id) }
        return m
    }

    // MARK: Opening and keeping

    private func open(_ id: UInt32) {
        guard id != now else { return }
        leave()
        now = id
        listed()
        guard store.notes[id]?.pending != true else {
            editor.open("")
            editor.isEditable = false
            state.stringValue = "still coming from iCloud"
            set()
            return
        }
        store.read(id) { [weak self] t in
            guard let self, now == id else { return }
            editor.isEditable = true
            seen = t?.print
            named = nil
            editor.open(t?.text ?? "")
            set()
            named = facts.title
            state.stringValue = ""
            relate()
            UserDefaults.standard.set(store.notes[id]?.name, forKey: "open")
        }
    }

    /// Before another note is shown: this one is saved, and its file takes the name of its title.
    private func leave() {
        saver?.invalidate(); pauser?.invalidate(); asking?.cancel()
        ideas = []; asked = []
        strip.offer(nil, 0, 0, nil)
        guard let id = now else { return }
        let name = fileName()
        if dirty { save(name: name) } else if let name { store.rename(id, name) }
        if editor.string.allSatisfy(\.isWhitespace), seen == nil { store.forget(id) }
        now = nil
        near = Shelf.Kin()
    }

    /// What the file should be called now, or nil when its name was given by hand.
    private func fileName() -> String? {
        guard let id = now, let n = store.notes[id], !n.pending else { return nil }
        guard Store.isUntitled(n.name) || named.map({ !$0.isEmpty && Store.clean($0) == n.name }) ?? false else { return nil }
        let t = title()
        return t.isEmpty || Store.clean(t) == n.name ? nil : t
    }

    /// The title, or the first words of a note without one.
    private func title() -> String {
        if !facts.title.isEmpty { return facts.title }
        let line = editor.string.split(separator: "\n").first { !$0.allSatisfy(\.isWhitespace) } ?? ""
        return line.split(separator: " ").filter { $0.contains { $0.isLetter || $0.isNumber } }.prefix(6).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "#*>-$. "))
    }

    private func edited() {
        guard now != nil else { return }
        dirty = true
        set()
        state.stringValue = ""
        saver?.invalidate()
        saver = .scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.save() }
        pauser?.invalidate()
        pauser = .scheduledTimer(withTimeInterval: 1.4, repeats: false) { [weak self] _ in self?.paused() }
    }

    private func save(name: String? = nil) {
        guard let id = now, dirty else { return }
        saver?.invalidate()
        dirty = false
        saving += 1
        let text = editor.string
        store.save(id, text, seen: seen, name: name) { [weak self] r in
            guard let self else { return }
            saving -= 1
            switch r {
            case .done(let p): if now == id { seen = p; if !dirty { state.stringValue = "saved" } }
            case .empty: break
            case .failed(let why):
                strip.say("\(titles[id]?.title ?? "This note") could not be saved: \(why)")
                if now == id { dirty = true; state.stringValue = "not saved" }
            }
        }
        shelf.change(put: [(id, store.notes[id]?.name ?? "Untitled", text)]) { [weak self] in self?.learn($0) }
    }

    /// Sets the note and shows its pages.
    private func set() {
        let t0 = DispatchTime.now().uptimeNanoseconds
        let text = editor.string
        var n = desk.set(now ?? 0, text)
        facts = desk.facts
        if fetch() { n = desk.set(now ?? 0, text); facts = desk.facts }
        paper.show(n)
        follow()
        counts.stringValue = "\(facts.words) \(facts.words == 1 ? "word" : "words"), \(facts.pages) \(facts.pages == 1 ? "page" : "pages")"
        if let t = facts.troubles.first { counts.stringValue = "check the math: \(t.text)"; counts.textColor = Ink.red } else { counts.textColor = Ink.dim }
        guard App.watch else { return }
        paper.displayIfNeeded()
        took.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        if took.count % 50 == 0 { let s = took.suffix(50).sorted(); FileHandle.standardError.write(Data(String(format: "50 keys: median %.2f ms, worst %.2f ms\n", s[25], s[49]).utf8)) }
    }

    /// Reads pictures the note shows for the first time. Only files of the notes folder are read, nothing from the net.
    private func fetch() -> Bool {
        var got = false
        for name in facts.images where pictures[name] == nil && !missing.contains(name) {
            let path = name.removingPercentEncoding ?? name, u = store.folder.appendingPathComponent(path).standardizedFileURL
            guard !name.contains("://"), u.path.hasPrefix(store.folder.standardizedFileURL.path + "/"), let i = NSImage(contentsOf: u), let c = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { missing.insert(name); continue }
            pictures[name] = c
            desk.image(name, i.size)
            got = true
        }
        return got
    }

    private func follow() {
        guard now != nil else { return }
        paper.follow(editor.text.substring(to: min(editor.selectedRange().location, editor.text.length)).utf8.count)
    }

    private func followLink(_ i: Int) {
        guard facts.links.indices.contains(i - 1) else { return }
        let l = facts.links[i - 1]
        if l.kind == "web" { if let u = URL(string: l.to), ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(u) }; return }
        if l.id != 0 { open(l.id); return }
        start("# \(l.to)\n\n")
    }

    private func start(_ text: String) {
        search.stringValue.isEmpty ? () : search.clear()
        leave()
        let id = store.add()
        now = id
        started = true
        seen = nil
        named = ""
        editor.isEditable = true
        editor.open(text)
        editor.setSelectedRange(NSRange(location: editor.text.length, length: 0))
        window.makeFirstResponder(editor)
        near = Shelf.Kin()
        if !text.isEmpty { dirty = true; set(); save() } else { set() }
        state.stringValue = ""
        listed(); list.seeChosen(); relate()
    }

    // MARK: Formatting

    private func paused() {
        if types { shape(all: false) }
        if suggests { suggest(all: false) }
    }

    /// Lines that carry marks of their own, or stand inside code, math or a list item, are never touched.
    private static let marked = try! NSRegularExpression(pattern: #"^\s*(#{1,6}\s|>|[-*+•]\s|\d{1,4}[.)]\s|\||\$\$|```|~~~|-{3,}|\[\^|\\\[|\\\]|!\[)|^\s{2,}"#)

    /// Gives lines their marks. As somebody types, that is only the lines they just wrote and left.
    private func shape(all: Bool) {
        let lines = editor.lines(), read = desk.guess(editor.string)
        guard !lines.isEmpty, lines.count == read.count else { return }
        let caret = editor.selectedRange().location
        func open(_ i: Int) -> Bool {
            let l = lines[i], own = caret >= l.range.location && caret <= NSMaxRange(l.range)
            if App.marked.firstMatch(in: l.text, range: NSRange(location: 0, length: (l.text as NSString).length)) != nil || editor.inside(l.range) { return false }
            return all || l.rough && !own && !editor.declined.contains(l.text.trimmingCharacters(in: .whitespaces))
        }
        var parts: [Range<Int>] = []
        var i = 0
        while i < lines.count {
            guard open(i) else { i += 1; continue }
            var k = i + 1
            while k < lines.count, open(k) { k += 1 }
            parts.append(i..<k)
            i = k
        }
        var refused = false, did = 0
        // From the last part to the first, so that places before a change stay right.
        for part in parts.reversed() {
            var end = part.upperBound
            if !all {
                // A line is left open while what follows could still tell what it is.
                while end > part.lowerBound {
                    let r = read[end - 1], after = lines.count - end, plain = r.kind == "paragraph" || r.kind == "more"
                    let going = r.kind == "code" && caret == NSMaxRange(lines[end - 1].range) + 1
                    if plain && after < 2 || r.sure < 60 && after < 3 || going { end -= 1 } else { break }
                }
            }
            guard end > part.lowerBound else { continue }
            let first = lines[part.lowerBound].range, r = NSRange(location: first.location, length: NSMaxRange(lines[end - 1].range) - first.location)
            var plan = (part.lowerBound..<end).map { read[$0].kind }
            // The first line may go on from the line above it.
            var before = ""
            if part.lowerBound > 0, NSMaxRange(lines[part.lowerBound - 1].range) + 1 == first.location {
                let up = read[part.lowerBound - 1].kind, k = plan[0]
                if k == "number", up == "number", let n = Int(lines[part.lowerBound - 1].text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) { plan[0] = "number \(n + 1)" }
                if k != up && k != "more" || k == "paragraph" { before = "\n" }
            }
            guard let new = desk.shape(editor.text.substring(with: r), plan: plan.joined(separator: "\n")) else { refused = true; continue }
            editor.settle(r)
            guard new != editor.text.substring(with: r) else { continue }
            let next = end < lines.count && NSMaxRange(r) + 1 == lines[end].range.location && read[end].kind != read[end - 1].kind && read[end].kind != "more"
            editor.put(before + new + (next ? "\n" : ""), in: r, name: "Format")
            did += 1
        }
        guard all else { return }
        let words = refused ? "Some lines were left as they are: marks would have changed a word." : did == 0 ? "Nothing to add: this note has its marks." : "Formatted. Every word is as you typed it."
        let undo: () -> Void = { [weak self] in self?.editor.undoManager?.undo() }
        if did > 0 { strip.say(words, ("undo", undo)) } else { strip.say(words) }
    }

    private func suggest(all: Bool) {
        guard Writer.off == nil else { if all, let why = Writer.off { strip.say(why) }; return }
        let caret = editor.selectedRange().location
        let todo = editor.lines().filter { l in
            (all || editor.wasTyped(l.range) && !(caret > l.range.location && caret < NSMaxRange(l.range))) && !asked.contains(l.text) && !editor.inside(l.range) && !Formulae.spans(l.text).isEmpty
        }.prefix(30).map(\.text)
        guard !todo.isEmpty, let id = now else { return }
        for l in todo { asked.insert(l) }
        let was = asking
        asking = Task { [weak self] in
            await was?.value
            for line in todo {
                if Task.isCancelled { return }
                let got = await Writer.ideas(in: line)
                guard let self, now == id, !Task.isCancelled else { return }
                for i in got where picture(of: i) != nil { ideas.append((line, i)) }
                offer()
            }
        }
    }

    /// A formula as it would be set, or nil when it cannot be.
    private func picture(of i: Idea) -> Sheet? {
        guard proof.set(1, "$\(i.latex)$") == 1, proof.facts.troubles.isEmpty else { return nil }
        let s = proof.page(0)
        return s.runs.isEmpty ? nil : s
    }

    private func offer() {
        // What no longer stands in the note is no longer offered.
        ideas.removeAll { i in place(of: i) == nil }
        guard let i = ideas.first, let s = picture(of: i.idea) else { strip.offer(nil, 0, 0, nil); return }
        strip.offer(i.idea.words, 1, ideas.count, s)
        strip.onUse = { [weak self] in
            guard let self, let at = place(of: i) else { return }
            ideas.removeFirst()
            editor.put("$\(i.idea.latex)$", in: at, name: "Formula")
            // The rest of the line is the same line.
            let line = i.line.replacingOccurrences(of: i.idea.words, with: "$\(i.idea.latex)$", range: i.line.range(of: i.idea.words))
            asked.insert(line)
            ideas = ideas.map { $0.line == i.line ? (line, $0.idea) : $0 }
            offer()
        }
        strip.onLeave = { [weak self] in guard let self, !ideas.isEmpty else { return }; ideas.removeFirst(); offer() }
    }

    private func place(of i: (line: String, idea: Idea)) -> NSRange? {
        // Formatting may have put a mark before the line since.
        let r = editor.text.range(of: i.line)
        guard r.location != NSNotFound else { return nil }
        let w = editor.text.range(of: i.idea.words, options: [], range: r)
        return w.location == NSNotFound ? nil : w
    }

    // MARK: Where the notes are

    private func showPlace() {
        let cloud = Place.hasCloud
        place_.stringValue = place == .cloud ? "in iCloud Drive" : place == .given ? "in \(store.folder.lastPathComponent)" : "on this Mac only"
        side.icon = place == .cloud ? (.vessel, .wet) : (.dish, .near)
        move.words = place == .here ? (cloud ? "move to icloud" : "how to turn on icloud") : "show the folder"
        side.needsLayout = true
        side.needsDisplay = true
    }

    private func moveToCloud() {
        if place != .here { NSWorkspace.shared.open(store.folder); return }
        if !Place.hasCloud {
            strip.say("iCloud Drive is off on this Mac. Turn it on in System Settings, under your name, iCloud. Then your notes can move there.", ("open settings", { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings")!) }))
            return
        }
        leave()
        editor.open("")
        store.close()
        let from = store.folder
        do { try Place.move(from: from, to: Place.inCloud); strip.say("Your notes are in iCloud Drive now, in the folder Galley.") }
        catch { strip.say("Not all notes could move: \(error.localizedDescription). The rest are still in \(from.path).") }
        shelf.change(put: [], drop: Array(store.notes.keys)) { _ in }
        store = Store(folder: Place.inCloud)
        place = .cloud
        started = false
        titles = [:]; known = ""
        hear()
        showPlace()
        store.look()
    }

    func applicationDidBecomeActive(_ n: Notification) { if window != nil { showPlace(); store.look() } }
    func applicationDidResignActive(_ n: Notification) { save() }

    // MARK: Commands

    @objc func newNote(_ s: Any?) { start("") }
    @objc func findNotes(_ s: Any?) { window.makeFirstResponder(search) }
    @objc func formatNote(_ s: Any?) { shape(all: true); if suggests { suggest(all: true) } }
    @objc func toggleTyping(_ s: Any?) { types.toggle(); showTyping() }
    @objc func toggleIdeas(_ s: Any?) { suggests.toggle(); if !suggests { asking?.cancel(); ideas = []; offer() } }
    private func showTyping() { auto.lit = types; auto.icon = types ? .heart : .cross; auto.setAccessibilityValue(types ? "on" : "off"); middle.needsLayout = true }
    @objc func useIdea(_ s: Any?) { strip.onUse?() }
    @objc func larger(_ s: Any?) { paper.zoom *= 1.15 }
    @objc func smaller(_ s: Any?) { paper.zoom /= 1.15 }
    @objc func fits(_ s: Any?) { paper.zoom = 1 }
    @objc func toggleSide(_ s: Any?) { side.isHidden.toggle(); split.adjustSubviews() }
    @objc func togglePaper(_ s: Any?) { right.isHidden.toggle(); split.adjustSubviews() }

    private func target(_ s: Any?) -> UInt32? { if let i = s as? NSMenuItem, i.tag > 0 { return UInt32(i.tag) }; return now }
    @objc func finder(_ s: Any?) { if let id = target(s), let u = store.url(id) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    @objc func folder(_ s: Any?) { NSWorkspace.shared.open(store.folder) }

    @objc func trash(_ s: Any?) {
        guard let id = target(s) else { return }
        let title = store.notes[id].map(label) ?? "The note"
        if id == now {
            save()
            now = nil
            editor.open("")
        }
        store.trash(id) { [weak self] t in
            guard let self, let t else { return }
            strip.say("\(title) is in the Trash.", ("put it back", { [weak self] in self?.store.putBack(t) {} }))
        }
    }

    private func ask(_ ext: String, _ then: @escaping (URL) -> Void) {
        guard now != nil else { return }
        let p = NSSavePanel()
        p.nameFieldStringValue = (Store.clean(title()).isEmpty ? "Untitled" : Store.clean(title())) + "." + ext
        p.beginSheetModal(for: window) { r in if r == .OK, let u = p.url { then(u) } }
    }

    private func wrote(_ u: URL) { strip.say("\(u.lastPathComponent) is saved.", ("show in finder", { NSWorkspace.shared.activateFileViewerSelecting([u]) })) }

    @objc func savePDF(_ s: Any?) {
        ask("pdf") { [self] u in
            do { try pdf(desk, pages: desk.set(now ?? 0, editor.string), title: title()) { self.pictures[$0] }.write(to: u); wrote(u) } catch { strip.say("The PDF could not be saved: \(error.localizedDescription)") }
        }
    }

    @objc func saveTeX(_ s: Any?) {
        ask("tex") { [self] u in
            do { try tex(to: u); wrote(u) } catch { strip.say("The LaTeX file could not be saved: \(error.localizedDescription)") }
        }
    }

    /// Writes the LaTeX file, and the pictures it needs in a folder beside it. No other file there is written over.
    private func tex(to u: URL) throws {
        var t = desk.latex
        for name in Set(facts.images) where pictures[name] != nil {
            let from = store.folder.appendingPathComponent(name.removingPercentEncoding ?? name), dir = u.deletingLastPathComponent().appendingPathComponent("images", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var to = dir.appendingPathComponent(from.lastPathComponent)
            if FileManager.default.fileExists(atPath: to.path) {
                if FileManager.default.contentsEqual(atPath: to.path, andPath: from.path) { continue }
                to = Store.unused(dir, Store.stem(from), from.pathExtension)
                t = t.replacingOccurrences(of: "{\(name)}", with: "{images/\(to.lastPathComponent)}")
            }
            try FileManager.default.copyItem(at: from, to: to)
        }
        try t.write(to: u, atomically: true, encoding: .utf8)
    }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch i.action {
        case #selector(toggleTyping(_:)): i.state = types ? .on : .off
        case #selector(toggleIdeas(_:)): i.state = suggests && Writer.off == nil ? .on : .off; return Writer.off == nil
        case #selector(useIdea(_:)): return !ideas.isEmpty
        case #selector(savePDF(_:)), #selector(saveTeX(_:)), #selector(formatNote(_:)), #selector(finder(_:)), #selector(trash(_:)): return i.tag > 0 || now != nil
        case #selector(toggleSide(_:)): i.title = side.isHidden ? "Show Notes" : "Hide Notes"
        case #selector(togglePaper(_:)): i.title = right.isHidden ? "Show Preview" : "Hide Preview"
        default: break
        }
        return true
    }

    private func menus() -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String, _ items: [(String, Selector?, String)]) {
            let m = NSMenu(title: title), top = NSMenuItem()
            for (t, s, k) in items {
                if t.isEmpty { m.addItem(.separator()); continue }
                // Keys are written like "sc e": s for Shift, o for Option, t for Control, c for Command.
                let p = k.split(separator: " "), i = m.addItem(withTitle: t, action: s, keyEquivalent: p.count == 2 ? String(p[1]) : "")
                if p.count == 2 { i.keyEquivalentModifierMask = NSEvent.ModifierFlags(p[0].map { $0 == "s" ? .shift : $0 == "o" ? .option : $0 == "t" ? .control : .command }) }
                if let s, responds(to: s) { i.target = self }
            }
            top.submenu = m
            bar.addItem(top)
        }
        menu("Galley", [("About Galley", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), ("", nil, ""), ("Hide Galley", #selector(NSApplication.hide(_:)), "c h"), ("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "co h"), ("", nil, ""), ("Quit Galley", #selector(NSApplication.terminate(_:)), "c q")])
        menu("File", [("New Note", #selector(newNote(_:)), "c n"), ("", nil, ""), ("Save PDF", #selector(savePDF(_:)), "c e"), ("Save LaTeX File", #selector(saveTeX(_:)), "cs e"), ("", nil, ""), ("Show Note in Finder", #selector(finder(_:)), ""), ("Show Notes Folder", #selector(folder(_:)), ""), ("", nil, ""), ("Move Note to Trash", #selector(trash(_:)), "")])
        menu("Edit", [("Undo", Selector(("undo:")), "c z"), ("Redo", Selector(("redo:")), "cs z"), ("", nil, ""), ("Cut", #selector(NSText.cut(_:)), "c x"), ("Copy", #selector(NSText.copy(_:)), "c c"), ("Paste", #selector(NSText.paste(_:)), "c v"), ("Select All", #selector(NSText.selectAll(_:)), "c a"), ("", nil, ""), ("Search All Notes", #selector(findNotes(_:)), "cs o"), ("Find in This Note", #selector(NSTextView.performFindPanelAction(_:)), "c f")])
        bar.items.last?.submenu?.items.last?.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        menu("Format", [("Format Note", #selector(formatNote(_:)), "cs f"), ("Format as I Type", #selector(toggleTyping(_:)), ""), ("", nil, ""), ("Suggest Formulas", #selector(toggleIdeas(_:)), ""), ("Use Suggested Formula", #selector(useIdea(_:)), "c \r")])
        menu("View", [("Hide Notes", #selector(toggleSide(_:)), "tc s"), ("Hide Preview", #selector(togglePaper(_:)), "tc p"), ("", nil, ""), ("Larger Page", #selector(larger(_:)), "c +"), ("Smaller Page", #selector(smaller(_:)), "c -"), ("Page Fits Pane", #selector(fits(_:)), "c 0")])
        menu("Window", [("Minimize", #selector(NSWindow.performMiniaturize(_:)), "c m"), ("Zoom", #selector(NSWindow.performZoom(_:)), ""), ("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "tc f")])
        for t in ["Window"] { NSApp.windowsMenu = bar.items.first { $0.submenu?.title == t }?.submenu }
        return bar
    }

    // MARK: The end

    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        saver?.invalidate()
        guard let id = now else { store.settle(); return .terminateNow }
        let name = fileName()
        if dirty || name != nil, !editor.string.allSatisfy(\.isWhitespace) || seen != nil {
            if case .failed(let why) = store.saveNow(id, editor.string, seen: seen, name: name) {
                let q = NSAlert()
                q.messageText = "This note could not be saved"
                q.informativeText = why
                q.addButton(withTitle: "Go Back"); q.addButton(withTitle: "Quit Without Saving")
                if q.runModal() == .alertFirstButtonReturn { return .terminateCancel }
            }
        }
        store.settle()
        if let n = store.notes[id]?.name { UserDefaults.standard.set(name.map(Store.clean) ?? n, forKey: "open") }
        return .terminateNow
    }
}

/// The three panes, parted by a thin line.
final class Split: NSSplitView { override var dividerColor: NSColor { Ink.line } }

/// The strip below the text: what happened, or a formula to take or leave.
final class Strip: NSView {
    var onSize: (() -> Void)?
    var onUse: (() -> Void)?, onLeave: (() -> Void)?
    private var note: (words: String, act: (String, () -> Void)?)?
    private var idea: (words: String, at: Int, of: Int, sheet: Sheet)?
    private var timer: Timer?
    private var act: Press?
    private lazy var use = Press("use it", .heart, .boxed, tip: "Put this formula in place of the words (Command Return)") { [weak self] in self?.onUse?() }
    private lazy var leave = Press("leave it", nil, .quiet, tip: "Keep the words as they are") { [weak self] in self?.onLeave?() }
    private lazy var shut = Press("", .cross, .quiet, tip: "Close") { [weak self] in self?.quiet() }

    override var isFlipped: Bool { true }
    var wanted: CGFloat {
        if note != nil { return max(52, words(note!.words).boundingRect(with: CGSize(width: room, height: 400), options: .usesLineFragmentOrigin).height + 30) }
        return idea == nil ? 0 : max(64, paper.height + 24)
    }
    private var room: CGFloat { max(120, (superview?.bounds.width ?? 400) - 72 - 40 - (act?.intrinsicContentSize.width ?? 0)) }
    private func words(_ s: String) -> NSAttributedString { s.ink(Ink.body, Face.plain(12)) }

    func say(_ s: String, _ a: (String, () -> Void)? = nil) {
        note = (s, a)
        act?.removeFromSuperview()
        act = a.map { a in Press(a.0, nil, .boxed) { [weak self] in self?.quiet(); a.1() } }
        timer?.invalidate()
        timer = .scheduledTimer(withTimeInterval: a == nil ? 7 : 14, repeats: false) { [weak self] _ in self?.quiet() }
        NSAccessibility.post(element: NSApp.mainWindow ?? self, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        changed()
    }

    private func quiet() { timer?.invalidate(); note = nil; changed() }

    func offer(_ w: String?, _ at: Int, _ of: Int, _ s: Sheet?) {
        if let w, let s { idea = (w, at, of, s) } else { idea = nil }
        changed()
    }

    private func changed() {
        subviews.forEach { $0.removeFromSuperview() }
        if note != nil { if let act { addSubview(act) }; addSubview(shut) } else if idea != nil { addSubview(use); addSubview(leave) }
        needsLayout = true; needsDisplay = true
        onSize?()
    }

    /// Where the formula stands on its sheet, and the paper it is shown on.
    private var ink: CGRect {
        guard let s = idea?.sheet else { return .zero }
        var r = CGRect.null
        for n in s.runs { for p in n.places { r = r.union(CGRect(x: p.x, y: -p.y - CGFloat(n.size), width: CGFloat(n.size) * 0.62, height: CGFloat(n.size) * 1.35)) } }
        for b in s.bars { r = r.union(b.box) }
        // The number of the page stands far below.
        if let m = s.marks.first { r = r.intersection(CGRect(x: 0, y: m.top - 6, width: Sheet.size.width, height: m.bottom - m.top + 12)) }
        return r
    }
    private var paper: CGSize { let r = ink; let k = min(1.45, max(0.4, (bounds.width - 48) * 0.5 / max(r.width, 1))); return CGSize(width: r.width * k + 20, height: r.height * k + 10) }

    override func layout() {
        super.layout()
        let h = bounds.height, w = bounds.width
        if note != nil {
            shut.frame = CGRect(x: w - 40, y: (h - 24) / 2, width: 20, height: 24)
            if let act { let s = act.intrinsicContentSize; act.frame = CGRect(x: w - 56 - s.width, y: (h - 28) / 2, width: s.width, height: 28) }
        } else {
            let u = use.intrinsicContentSize, l = leave.intrinsicContentSize
            leave.frame = CGRect(x: w - 24 - l.width, y: (h - 24) / 2, width: l.width, height: 24)
            use.frame = CGRect(x: leave.frame.minX - 16 - u.width, y: (h - 28) / 2, width: u.width, height: 28)
        }
    }

    override func draw(_ dirty: NSRect) {
        Ink.field.setFill(); bounds.fill()
        Ink.line.setFill(); CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        let h = bounds.height
        if let note {
            Icon.voice.draw(in: CGRect(x: 28, y: (h - 13) / 2, width: 13, height: 13), .wet)
            let t = words(note.words), size = t.boundingRect(with: CGSize(width: room, height: 400), options: .usesLineFragmentOrigin)
            t.draw(with: CGRect(x: 52, y: (h - size.height) / 2, width: room, height: size.height + 2), options: .usesLineFragmentOrigin)
            return
        }
        guard let idea, let c = NSGraphicsContext.current?.cgContext else { return }
        let r = ink, p = paper, k = (p.width - 20) / max(r.width, 1)
        let sheet = CGRect(x: 28, y: ((h - p.height) / 2).rounded(), width: p.width, height: p.height)
        c.setFillColor(gray: 1, alpha: 1); c.fill(sheet)
        c.saveGState()
        c.clip(to: sheet)
        c.translateBy(x: sheet.minX + 10 - r.minX * k, y: sheet.minY + 5 - r.minY * k)
        c.scaleBy(x: k, y: -k)
        idea.sheet.draw(c, .paper) { _ in nil }
        c.restoreGState()
        let x = sheet.maxX + 14, wide = use.frame.minX - x - 12
        guard wide > 60 else { return }
        "for \"\(idea.words)\"".ink(Ink.dim, Face.plain(12)).draw(with: CGRect(x: x, y: h / 2 - (idea.of > 1 ? 18 : 9), width: wide, height: 17), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        if idea.of > 1 { "\(idea.of - 1) more".ink(Ink.faint, Face.plain(11)).draw(at: CGPoint(x: x, y: h / 2 + 2)) }
    }
}
