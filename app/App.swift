import AppKit

/// The one window: the notes on the left, and the open one on its page, where it is typed and read.
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation, NSSplitViewDelegate {
    let desk: Desk, proof: Desk, shelf = Shelf()
    var store: Store
    private var place: Place

    var window: NSWindow!
    private let split = Split()
    let side = Pane(), middle = Pane()
    let search = Box("search notes", hint: "⌘⇧O")
    private let head = Masthead()
    let list = List("Notes", keeps: true)
    private let kin = List("Links of this note", keeps: false)
    let paper: Paper, editor: Editor
    private let counts = Label()
    private var state = "" { didSet { if state != oldValue { showCounts() } } }
    let strip = Strip()
    /// Two texts over the page, while they are compared.
    private(set) var compare: Compare?
    private let foot = Fade(), sill = Fade()
    let chat = Chat()
    /// The checks run without a window on the screen.
    var shown = true
    /// Whether Claude Code is on this Mac.
    private(set) var hasClaude = false
    private(set) var make: Press!
    private var auto: Press!, move: Press!, fresh: Press!, format: Press!, pdfs: Press!, texs: Press!, notes: Press!
    private let place_ = Label("", Ink.faint, Face.plain(11))

    // The open note.
    var now: UInt32?
    private var seen: Data?
    private var named: String?
    var dirty = false
    /// Whether the open note is still on its way from iCloud.
    private var coming = false
    /// How many saves of each note are on their way to its file.
    private var saving: [UInt32: Int] = [:]
    /// Whether the page holds the open note's text, and not yet that of the one before.
    private var loaded = false
    /// Texts of notes that were left before they could be written. They are tried again, and shown when the note is opened.
    private var kept: [UInt32: (text: String, seen: Data?, name: String?)] = [:]
    /// The number of each note's latest save. What an older one could not write does not matter any more.
    private var turn: [UInt32: Int] = [:]
    /// Requests that are with Claude, by the folder of copies each works in.
    var running: [URL: Claude] = [:]
    /// Notes whose files went away while they were open, until somebody said what is to become of their words.
    private var lost: [(title: String, words: String)] = [], dropped: [(title: String, words: String)] = []
    /// Tells that a note could not be saved as the app quits, and answers whether to stay.
    var stays: (String) -> Bool = { why in
        let q = NSAlert()
        q.messageText = "Not every word is saved"
        q.informativeText = why
        q.addButton(withTitle: "Go Back"); q.addButton(withTitle: "Quit Without Saving")
        return q.runModal() == .alertFirstButtonReturn
    }
    /// What the engine tells about the note as it is set now. It is asked only when somebody wants to know.
    var facts: Desk.Facts {
        if let told { return told }
        let f = desk.facts
        told = f
        return f
    }
    private var told: Desk.Facts?, teller: Timer?, goesBy = ""
    private var pictures: [String: CGImage] = [:], missing: Set<String> = []

    var titles: [UInt32: Shelf.Title] = [:]
    /// How many notes have a title, and how often the titles changed.
    var called: [String: Int] = [:], titled = 0
    let offers = Offers()
    private var hits: [Shelf.Hit]?
    private var started = false
    /// Whether the notes that were known have their numbers back, and what waits for that.
    private var indexed = false, later: [() -> Void] = []
    private var saver: Timer?, pauser: Timer?
    /// Notes the app itself moves to the Trash, and how many went some other way.
    var thrown: Set<UInt32> = []
    private var vanished = 0, went = Date.distantPast
    /// Whether the window has no room for the notes beside the page, and whether they were folded for that.
    private(set) var tight = false
    /// What the open note is tied to, whether the window is low, and whether the ties are shown there all the same.
    private var ties: [List.Row] = [], low = false, untied = false
    private var folded = false, sideWide: CGFloat = 264
    private var asked: Set<String> = []
    var backup: Backup?
    var safe: Safe = Keychain()
    /// Secrets the writer saw and left for now, by their letters.
    var left: Set<String> = []
    private(set) var ideas: [(line: String, idea: Idea)] = []
    private var asking: Task<Void, Never>?

    private static let watch = ProcessInfo.processInfo.environment["GALLEY_TIME"] != nil
    private var took: [Double] = []

    private var types: Bool { get { UserDefaults.standard.object(forKey: "types") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "types") } }
    private var suggests: Bool { get { UserDefaults.standard.object(forKey: "suggests") as? Bool ?? true } set { UserDefaults.standard.set(newValue, forKey: "suggests") } }

    init?(fonts: URL, first: URL) {
        guard let d = Desk(fonts: fonts), let p = Desk(fonts: fonts) else { return nil }
        (desk, proof) = (d, p)
        paper = Paper(desk: d)
        editor = Editor.make(paper, d)
        let (where_, folder) = Place.find()
        place = where_
        // A new folder starts with a few notes that show what can be done.
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for u in (try? FileManager.default.contentsOfDirectory(at: first, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.copyItem(at: u, to: folder.appendingPathComponent(u.lastPathComponent)) }
        }
        store = Store(folder: folder)
        super.init()
        lookAfter()
    }

    // MARK: Building

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = menus()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1160, height: 860), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Galley"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Ink.ground
        window.minSize = NSSize(width: 720, height: 480)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("main")
        build()
        window.contentView = split
        if shown { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
        layOut()
        listen()
        index()
        backup?.start()
    }

    private func build() {
        split.isVertical = true
        split.dividerStyle = .thin
        split.delegate = self
        for p in [side, middle] { split.addArrangedSubview(p) }
        split.setHoldingPriority(.init(260), forSubviewAt: 0)
        split.setHoldingPriority(.init(250), forSubviewAt: 1)

        make = Press("new note", .plus, .boxed, tip: "Start a note (Command N)") { [weak self] in self?.newNote(nil) }
        fresh = Press("new note", .plus, .boxed, tip: "Start a note (Command N)") { [weak self] in self?.newNote(nil) }
        for b in [make!, fresh!] { b.brief = true }
        search.holders = ["search notes", "search"]
        search.toolTip = "Search the notes (Command Shift O)"
        move = Press("", nil, .quiet) { [weak self] in self?.placePressed() }
        side.paint = { s in
            Ink.line.setFill()
            CGRect(x: 20, y: s.height - 58, width: s.width - 40, height: 1).fill()
        }
        for v in [head, search, make!, list, kin, sill, place_, move!] { side.addSubview(v) }
        side.place = { [weak self] _, s in self?.placeSide(s) }

        format = Press("format", .needle, .main, tip: "Give the lines of this note their marks, words untouched (Shift Command F)") { [weak self] in self?.formatNote(nil) }
        auto = Press("format when i pause", nil, .quiet, tip: "Marks are added a moment after you stop typing. Undo takes them off.") { [weak self] in self?.toggleTyping(nil) }
        pdfs = Press("save pdf", .page, .boxed, tip: "This note as a PDF, black on white (Command E)") { [weak self] in self?.savePDF(nil) }
        texs = Press("save tex", .braces, .boxed, tip: "This note as a LaTeX file (Shift Command E)") { [weak self] in self?.saveTeX(nil) }
        notes = Press("notes", .rows, .boxed, tip: "Show the list of notes (Control Command S)") { [weak self] in self?.toggleSide(nil) }
        for v in [paper, foot, notes!, fresh!, format!, auto!, counts, pdfs!, texs!, strip, chat] { middle.addSubview(v) }
        counts.alignment = .right
        middle.place = { [weak self] _, s in self?.placeMiddle(s) }
        chat.onSize = { [weak self] in self?.middle.needsLayout = true }
        chat.onAsk = { [weak self] in self?.ask($0) }
        chat.onOpen = { [weak self] in self?.open($0) }
        chat.onSee = { [weak self] in self?.see($0) }
        list.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: list.contentView, queue: nil) { [weak self] _ in guard let self else { return }; sill.isHidden = !list.goesOn }
        chat.onLeave = { [weak self] in self.map { s in _ = s.window.makeFirstResponder(s.editor) } }
        Claude.look { [weak self] in self?.hasClaude = $0 }
        strip.onSize = { [weak self] in self?.middle.needsLayout = true }
        showPlace()
        showTyping()
    }

    private func layOut() {
        split.setPosition(264, ofDividerAt: 0)
        split.autosaveName = "side"
        // What the window folded away the last time is not what somebody hid.
        if side.isHidden != UserDefaults.standard.bool(forKey: "hidden") { side.isHidden.toggle(); split.adjustSubviews() }
        fold()
    }

    func windowDidResize(_ n: Notification) { fold() }

    /// Folds the notes away when the page beside them would have type under 13 points, and brings them back.
    private func fold() {
        if !side.isHidden { sideWide = side.frame.width }
        let need = split.bounds.width - sideWide < Paper.least
        guard need != tight else { return }
        tight = need
        if need, !side.isHidden { side.isHidden = true; folded = true } else if !need, folded { side.isHidden = false; folded = false }
        split.adjustSubviews()
        if !side.isHidden { split.setPosition(sideWide, ofDividerAt: 0) }
        middle.needsLayout = true
    }

    private func placeMiddle(_ s: CGSize) {
        // With the notes hidden, the window's own buttons stand here, and the one that brings the notes back.
        notes.isHidden = !side.isHidden
        func lay(_ short: Bool) -> CGFloat {
            for (b, long, brief) in [(auto!, "format when i pause", "auto-format"), (pdfs!, "save pdf", "pdf"), (texs!, "save tex", "tex")] { let w = short ? brief : long; if b.words != w { b.words = w } }
            var x: CGFloat = 28
            if side.isHidden { let w = notes.intrinsicContentSize.width; notes.frame = CGRect(x: 92, y: 14, width: w, height: 28); x = 92 + w + 10 }
            // With the list its button is away as well.
            fresh.isHidden = !side.isHidden
            if !fresh.isHidden { fresh.frame = CGRect(x: x, y: 14, width: 28, height: 28); x += 38 }
            let f = format.intrinsicContentSize, a = auto.intrinsicContentSize, p = pdfs.intrinsicContentSize, t = texs.intrinsicContentSize
            format.frame = CGRect(x: x, y: 14, width: f.width, height: 28)
            auto.frame = CGRect(x: format.frame.maxX + 18, y: 16, width: a.width, height: 24)
            texs.frame = CGRect(x: s.width - 24 - t.width, y: 14, width: t.width, height: 28)
            pdfs.frame = CGRect(x: texs.frame.minX - 10 - p.width, y: 14, width: p.width, height: 28)
            return pdfs.frame.minX - auto.frame.maxX - 30
        }
        if lay(false) < 110 { _ = lay(true) }
        auto.isHidden = auto.frame.maxX + 12 > pdfs.frame.minX
        let from = auto.frame.maxX + 12
        counts.frame = CGRect(x: from, y: 21, width: max(0, pdfs.frame.minX - 18 - from), height: 18)
        showCounts()
        let h = strip.wanted
        let c = chat.wanted(s.height)
        chat.frame = CGRect(x: 0, y: s.height - c, width: s.width, height: c)
        strip.frame = CGRect(x: 0, y: s.height - c - h, width: s.width, height: h)
        strip.isHidden = h == 0
        paper.frame = CGRect(x: 0, y: 56, width: s.width, height: max(0, s.height - 56 - h - c))
        chat.column = paper.column
        foot.frame = CGRect(x: 0, y: paper.frame.maxY - 20, width: s.width - 14, height: 20)
        compare?.frame = CGRect(x: 0, y: 0, width: s.width, height: s.height - c - h)
    }

    /// Shows two texts in the place of the page, until they are closed.
    func show(_ c: Compare) {
        compare?.removeFromSuperview()
        compare = c
        listed(); side.needsLayout = true
        c.onClose = { [weak self] in self?.endCompare() }
        middle.addSubview(c, positioned: .above, relativeTo: texs)
        middle.needsLayout = true
        window.makeFirstResponder(c)
    }

    func endCompare() {
        guard let c = compare else { return }
        compare = nil
        c.removeFromSuperview()
        listed(); side.needsLayout = true
        window.makeFirstResponder(editor)
    }

    private func placeSide(_ s: CGSize) {
        // In a low window the name is smaller, so that the notes have the room.
        if low != (s.height < 620) { low.toggle(); showTies() }
        head.small = low
        let line: CGFloat = low ? 72 : 114
        head.frame = CGRect(x: 0, y: 0, width: min(s.width, 260), height: low ? 130 : 230)
        search.frame = CGRect(x: 20, y: line, width: s.width - 80, height: 32)
        make.frame = CGRect(x: s.width - 52, y: line, width: 32, height: 32)
        let foot: CGFloat = 58, top: CGFloat = low ? 110 : 156, room = max(0, s.height - foot - top)
        for l in [list, kin] where l.frame.width != s.width { l.setFrameSize(CGSize(width: s.width, height: l.frame.height)) }
        let k = hits == nil && now != nil && compare == nil ? kin.whole(max(low ? 124 : 76, room * (low ? 0.4 : 0.45))) : 0
        kin.isHidden = k == 0
        kin.frame = CGRect(x: 0, y: s.height - foot - k - 6, width: s.width, height: k)
        let was = list.frame.height, h = min(list.height, list.whole(max(0, room - k - 8)))
        list.frame = CGRect(x: 0, y: top, width: s.width, height: h)
        if was != h, hits == nil { list.seeChosen() }
        sill.frame = CGRect(x: 0, y: list.frame.maxY - 26, width: s.width - 14, height: 26)
        sill.isHidden = !list.goesOn
        place_.frame = CGRect(x: 42, y: s.height - 46, width: s.width - 56, height: 16)
        move.frame = CGRect(x: 44, y: s.height - 30, width: min(move.intrinsicContentSize.width, s.width - 50), height: 22)
    }

    func splitView(_ v: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { 210 }
    func splitView(_ v: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat { 360 }
    func splitView(_ v: NSSplitView, shouldAdjustSizeOfSubview s: NSView) -> Bool { s !== side }

    private func listen() {
        editor.onEdit = { [weak self] in self?.edited() }
        editor.onCaret = { [weak self] in guard let self else { return }; editor.hold { self.set(soon: true) } }
        editor.likely = { [weak self] part, then in if let self { offers.like(part, titles, turn: titled, but: now, then: then) } }
        editor.likelyNow = { [weak self] part in self.map { $0.offers.like(part, $0.titles, turn: $0.titled, but: $0.now) } ?? [] }
        editor.takePicture = { [weak self] d, name, ext in
            guard let self else { return nil }
            do { return try store.picture(d, name, ext) } catch { strip.say("That picture could not be kept: \(error.localizedDescription)"); return nil }
        }
        editor.onLink = { [weak self] in self?.followLink($0) }
        editor.link = { [weak self] i in
            guard let self, facts.links.indices.contains(i - 1) else { return nil }
            let l = facts.links[i - 1], found = l.kind == "found"
            if l.kind == "secret" { return ("A secret. Its letters are in the Keychain and not in this note. Press to copy or see it.", false) }
            return (l.kind == "web" ? l.to : l.id == 0 ? "\(l.to) is not written yet. Press to start it." : found ? "The title of another note. Press with Command to open it." : "Open \(name(l.id))", found)
        }
        paper.picture = { [weak self] in self?.pictures[$0] }
        list.onPick = { [weak self] id in self?.pick(id) }
        kin.onPick = { [weak self] id in self?.open(id) }
        for l in [list, kin] { l.menuFor = { [weak self] id in self?.menu(for: id) } }
        search.onWords = { [weak self] in self?.find($0) }
        search.onDown = { [weak self] in
            guard let self else { return }
            if let h = hits, let first = h.first { pick(first.id); list.focus() } else { list.focus() }
        }
        hear()
    }

    /// Opens the index of the folder, shows the notes it knows, then looks for what changed since.
    private func index() {
        let store = store
        indexed = false
        editor.isEditable = false
        shelf.text = { store.peek($0) }
        shelf.onKept = { [weak self] in if let self { shelf.keep(self.store.facts()) } }
        shelf.open(Shelf.place(store.folder), store.folder) { [weak self] facts, news in
            guard let self, self.store === store else { return }
            store.start(from: facts)
            indexed = true
            learn(news)
            let l = later
            later = []
            l.forEach { $0() }
            if !facts.notes.isEmpty { listed() }
            store.look()
        }
    }

    private func hear() {
        store.onList = { [weak self] in self?.listed() }
        store.onSay = { [weak self] in self?.strip.say($0) }
        store.onNamed = { [weak self] id, name, text in
            guard let self else { return }
            // The open note may have gone on since.
            shelf.change(put: [(id, name, id == now && loaded ? editor.string : text)]) { self.learn($0) }
            // The facts hold the names of the files, and the old one may have held the secret.
            if text.contains("{{secret:") { shelf.keep(store.facts()) }
        }
        store.onTexts = { [weak self] texts, gone in
            guard let self else { return }
            shelf.change(put: texts.map { ($0.id, $0.file, $0.text.text) }, drop: gone) { self.learn($0) }
            backup?.touch()
            // Files that go together come in more than one lot, and one that went long before is no part of it.
            let others = gone.filter { self.thrown.remove($0) == nil }.count
            if others > 0 { if Date().timeIntervalSince(went) > 5 { vanished = 0 }; went = Date() }
            vanished = texts.isEmpty ? vanished + others : 0
            // The others may go after the open one, and its message says how many there were.
            defer { if !gone.isEmpty, !lost.isEmpty { askLost() } }
            for t in texts where t.id == now {
                // It is being read, or it has come from iCloud just now and can be.
                guard loaded else { if coming { bring(t.id) }; continue }
                if editor.string == t.text.text { seen = t.text.seen; named = t.file; continue }
                // With words of our own still on their way to the file, the store keeps both.
                if dirty || saving[t.id, default: 0] > 0 { dirty = true; save() } else { seen = t.text.seen; editor.adopt(t.text.text); set() }
            }
            if let id = now, gone.contains(id) {
                if dirty { now = store.add(); seen = nil; save(name: title()) }
                // A save is on its way and makes the file anew. It only has to have its name again.
                else if loaded, saving[id, default: 0] > 0 { dirty = true; save(name: title()) }
                else { lose(); listed() }
            }
        }
    }

    /// The open note's file is gone, and nobody asked for that here. Its words are offered back.
    private func lose() {
        // Until its text is there, the page still holds the note before it.
        let words = loaded ? editor.string : "", title = title().isEmpty ? "This note" : title()
        shut()
        guard !words.allSatisfy(\.isWhitespace) else { return }
        lost.append((title, words))
        askLost()
    }

    private func askLost() {
        guard let title = lost.last?.title else { return }
        let all = lost, one = all.count == 1, others = store.notes.isEmpty ? vanished - 1 : 0
        mourn()
        strip.ask(.lost, one ? others > 0 ? "\(title) and \(others) \(others == 1 ? "other note" : "other notes") were removed from the folder. Only the words of \(title) are still here." : "\(title) was removed from the folder. Its words are still here." : "\(all.count) notes were removed from the folder: \(all.suffix(3).map(\.title).joined(separator: ", ")). Their words are still here.", [(one ? others > 0 ? "save this one again" : "save it again" : "save all \(all.count) again", { [weak self] in
            guard let self else { return }
            lost = []
            for (k, n) in all.enumerated() { create(n.words, n.title) { [weak self] in if k == all.count - 1 { self?.open($0) } } }
        }), ("discard these words", { [weak self] in
            self?.lost = []
            self?.mourn()
            // They are nowhere else, so the way back stands until it is waved off.
            self?.dropped += all
            self?.askDropped()
        })])
    }

    /// With no other note to show, the page shows the words that are left of the lost one. They are only read there.
    private func mourn() {
        guard now == nil else { return }
        let words = store.notes.isEmpty ? lost.last?.words ?? "" : ""
        guard editor.string != words else { return }
        editor.open(words)
        editor.isEditable = false
        set()
    }

    private func askDropped() {
        guard let title = dropped.last?.title else { return }
        let all = dropped
        strip.ask(.dropped, "The words of \(all.count == 1 ? title : "\(all.count) notes") are discarded.", [("undo", { [weak self] in guard let self else { return }; dropped = []; lost = all + lost; askLost() }), ("ok", { [weak self] in self?.dropped = [] })])
    }

    // MARK: The list

    /// The note the list marks: the one on the page, or the one that is compared.
    private var marked: UInt32? { compare?.id ?? now }

    private func listed() {
        editor.nothing = store.notes.isEmpty && vanished > 0 ? (vanished == 1 ? "The one note was removed from the folder." : "All \(vanished) notes were removed from the folder.") : "No note is open."
        let order = store.order()
        if !started, !order.isEmpty {
            started = true
            let last = UserDefaults.standard.string(forKey: "open"), notes = store.notes
            open(order.first { notes[$0]?.name == last } ?? order.first { notes[$0]?.name.hasPrefix("Welcome") ?? false } ?? order[0])
        } else if now == nil, started, let first = order.first { open(first) }
        // It has come from iCloud, or can be read again.
        if coming, let id = now, store.notes[id]?.pending == false { bring(id) }
        if let hits { show(hits); return }
        if order.isEmpty { list.show([.head("notes", 0)] + none, chosen: now); side.needsLayout = true; return }
        // Rows are made when they are seen, so it does not matter how many there are.
        let rows = List.Rows(order.count + 1) { [weak self] i in
            guard i > 0 else { return .head("notes", order.count) }
            let id = order[i - 1]
            guard let self, let n = store.notes[id] else { return .note(id: id, title: "", when: "", far: false) }
            return .note(id: id, title: entry(n), when: n.pending ? "coming" : App.ago(n.changed), far: n.pending)
        }
        let many = list.rows.count
        list.show(rows, chosen: marked, at: marked.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 })
        if many != rows.count { side.needsLayout = true }
    }

    /// What the list says and offers when there are no notes.
    private var none: [List.Row] {
        let words = vanished == 0 ? "No notes yet. Markdown files put in the folder show here as well."
            : (vanished == 1 ? "The one note was" : "All \(vanished) notes were") + " removed from the folder" + (backup?.status.linked == true ? ". The backup still has \(vanished == 1 ? "it" : "them")." : ". \(vanished == 1 ? "It" : "They") may be in the Trash of this Mac.")
        let trash = List.Row.act("open the trash", .skull) { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")) }
        return [.say(words)] + (vanished > 0 ? [trash] : []) + [.act("new note", .plus) { [weak self] in self?.newNote(nil) }, .act("show the folder", .dish) { [weak self] in self?.folder(nil) }]
    }

    private static func ago(_ d: Date) -> String {
        let s = max(0, Date().timeIntervalSince(d))
        return s < 60 ? "now" : s < 3600 ? "\(Int(s / 60))m" : s < 86400 ? "\(Int(s / 3600))h" : s < 86400 * 60 ? "\(Int(s / 86400))d" : "\(Int(s / 86400 / 30.4))mo"
    }

    func find(_ words: String) {
        if words.trimmingCharacters(in: .whitespaces).isEmpty { hits = nil; listed(); side.needsLayout = true; return }
        shelf.search(words) { [weak self] h in
            guard let self, search.stringValue == words else { return }
            hits = h
            show(h)
            side.needsLayout = true
        }
    }

    private func show(_ h: [Shelf.Hit]) {
        let words = search.stringValue.trimmingCharacters(in: .whitespaces)
        // Two notes with one title are told apart here as in the list.
        let named = h.map { h in var h = h; h.title = name(h.id); return h }
        list.show([.head("found", h.count)] + (h.isEmpty ? [.say("No note mentions \"\(words)\"."),
            .act("create \"\(words)\"", .plus) { [weak self] in self?.start("# \(words)\n\n") },
            .act("ask about \"\(words)\"", .voice) { [weak self] in self?.search.clear(); self?.ask(words) }] : named.map { .hit($0) }), chosen: marked)
    }

    /// Opens a note from the list. One that was searched for opens at the words.
    private func pick(_ id: UInt32) {
        let words = hits == nil ? "" : search.stringValue
        open(id)
        if !words.isEmpty { settled(on: id) { [weak self] in self?.editor.seek(words) } }
    }

    /// Takes in the titles of all notes, which is what links go by.
    func learn(_ n: Shelf.News) {
        func count(_ t: String?, _ by: Int) { if let t { let c = called[t, default: 0] + by; called[t] = c > 0 ? c : nil } }
        for id in n.gone { count(titles.removeValue(forKey: id)?.title, -1) }
        for t in n.titles { count(titles.updateValue(t, forKey: t.id)?.title, -1); count(t.title, 1) }
        if !n.gone.isEmpty || !n.titles.isEmpty { titled += 1 }
        if let names = n.names { desk.know(names); if now != nil { set() }; listed() }
        relate()
        if let _ = hits { find(search.stringValue) }
    }

    private func relate() {
        guard let id = now, loaded else { return }
        var links: [Shelf.Near] = []
        for l in facts.links where l.id != 0 && l.id != id {
            if let i = links.firstIndex(where: { $0.id == l.id }) { if l.kind != "found" { links[i] = Shelf.Near(id: l.id, title: links[i].title, why: "written") } }
            else if let t = titles[l.id] { links.append(Shelf.Near(id: l.id, title: t.title, why: l.kind == "found" ? "found" : "written")) }
        }
        shelf.kin(id, linked: links.map(\.id)) { [weak self] k in
            guard let self, now == id else { return }
            // The ones last changed come first.
            func when(_ n: Shelf.Near) -> Date { store.notes[n.id]?.changed ?? .distantPast }
            func called(_ n: [Shelf.Near]) -> [Shelf.Near] { n.map { Shelf.Near(id: $0.id, title: self.name($0.id), why: $0.why) } }
            let back = called(k.back.filter { self.titles[$0.id] != nil }).sorted { (when($0), $0.id) > (when($1), $1.id) }
            // More than two would take the room of the notes themselves.
            let k = (back: back, links: called(links), related: called(Array(k.related.prefix(2))))
            var rows: [List.Row] = []
            if !k.back.isEmpty { rows.append(.head("linked here", k.back.count)); rows += k.back.map { .near($0, .chain, nil) } }
            if !k.links.isEmpty { rows.append(.head("leads to", k.links.count)); rows += k.links.map { .near($0, .chain, nil) } }
            if !k.related.isEmpty { rows.append(.head("related", k.related.count)); rows += k.related.map { .near($0, .spine, nil) } }
            if rows.isEmpty { rows = [.head("links", 0), .say("Type [[ to link another note. A title that stands in your text is linked by itself.")] }
            ties = rows
            showTies()
            side.needsLayout = true
        }
    }

    /// In a low window the links are one line until it is pressed, so that the notes have the room.
    private func showTies() {
        let n = ties.filter { if case .near(_, .chain, _) = $0 { return true }; return false }.count, more = ties.filter { $0.id != nil }.count - n
        guard low, !untied else { kin.show(ties, chosen: nil); return }
        let words = [n == 0 ? nil : n == 1 ? "1 link" : "\(n) links", more == 0 ? nil : "\(more) related"].compactMap { $0 }.joined(separator: ", ")
        kin.show(words.isEmpty ? [] : [.act("show \(words)", .chain) { [weak self] in
            guard let self else { return }
            untied = true
            showTies()
            side.needsLayout = true
        }], chosen: nil)
    }

    private func menu(for id: UInt32) -> NSMenu {
        let m = NSMenu()
        for (t, s) in [("Show in Finder", #selector(finder(_:))), ("Move to Trash", #selector(trash(_:)))] { let i = m.addItem(withTitle: t, action: s, keyEquivalent: ""); i.target = self; i.tag = Int(id) }
        return m
    }

    // MARK: Opening and keeping

    func open(_ id: UInt32) {
        endCompare()
        guard id != now else { return }
        leave()
        now = id
        untied = false
        // What is typed before the text is here would go into the note that was open.
        editor.isEditable = false
        listed()
        if hits == nil { list.seeChosen() }
        coming = store.notes[id]?.pending == true
        if coming { editor.open(""); state = "still coming from iCloud"; set() } else { bring(id) }
    }

    /// Puts the open note's text on the page.
    private func bring(_ id: UInt32) {
        coming = false
        store.read(id) { [weak self] t in
            guard let self, now == id, !loaded else { return }
            let mine = kept.removeValue(forKey: id)
            named = nil
            editor.open(mine?.text ?? t?.text ?? "")
            // A file that is there and cannot be read is not written to.
            guard mine != nil || t != nil || store.url(id) == nil else { state = "this file cannot be read"; coming = true; set(); return }
            loaded = true
            editor.isEditable = true
            seen = mine.map(\.seen) ?? t?.seen
            set()
            named = facts.title
            state = store.url(id) == nil ? "" : "saved"
            if mine != nil { dirty = true; save() }
            relate()
            lookForSecrets()
            UserDefaults.standard.set(store.notes[id]?.name, forKey: "open")
        }
    }

    /// Before another note is shown: this one is saved, and its file takes the name of its title.
    private func leave() {
        endCompare()
        saver?.invalidate(); pauser?.invalidate(); asking?.cancel()
        ideas = []; asked = []
        strip.offer(nil, 0, 0, nil)
        strip.over(.page); strip.over(.secret); strip.over(.kept)
        editor.flag([])
        // A picture that was not there may be by now.
        missing = []
        guard let id = now else { return }
        defer { now = nil; loaded = false; dirty = false; coming = false }
        guard loaded else { return }
        let name = fileName()
        if dirty { save(name: name) } else if let name { store.rename(id, name) }
        if editor.string.allSatisfy(\.isWhitespace), seen == nil, store.url(id) == nil { store.forget(id) }
    }

    /// Takes the open note off the page.
    func shut() {
        endCompare()
        saver?.invalidate(); pauser?.invalidate(); asking?.cancel()
        ideas = []; strip.offer(nil, 0, 0, nil); strip.over(.page); strip.over(.secret); strip.over(.kept)
        now = nil; loaded = false; dirty = false; coming = false; named = nil; seen = nil; state = ""
        editor.flag([])
        editor.open("")
        editor.isEditable = false
        // Nothing of it stays to be read, pressed or saved as a file.
        ties = []
        showTies()
        set()
        side.needsLayout = true
    }

    /// Whether a note may go: what was typed into it is in its file. Says so when it is not.
    func ready(_ id: UInt32) -> Bool {
        guard id == now || kept[id] != nil, let why = flush() else { return true }
        strip.say("\(name(id)) could not be saved, so it stays where it is: \(why)")
        return false
    }

    /// Writes what is on no disk yet, and waits for it. Answers why that failed, if it did.
    private func flush(name: String? = nil) -> String? {
        saver?.invalidate()
        var failed: String?
        for (id, k) in kept { if case .failed(let why) = store.saveNow(id, k.text, seen: k.seen, name: k.name) { failed = failed ?? why } else { kept[id] = nil } }
        guard let id = now, loaded, dirty || saving[id, default: 0] > 0 || name != nil, !editor.string.allSatisfy(\.isWhitespace) || seen != nil || store.url(id) != nil else { return failed }
        turn[id, default: 0] += 1
        switch store.saveNow(id, editor.string, seen: seen, name: name) {
        case .done(let p):
            seen = p; dirty = false
            // The index closes right after this when the app quits.
            if indexed { shelf.change(put: [(id, store.url(id).map(Store.stem) ?? "Untitled", editor.string)]) { [weak self] in self?.learn($0) } }
        case .empty: break
        case .failed(let why): dirty = true; state = "not saved"; return failed ?? why
        }
        return failed
    }

    /// What the file should be called now, or nil when its name was given by hand.
    func fileName() -> String? {
        guard let id = now, loaded, let n = store.notes[id], !n.pending else { return nil }
        guard Store.isUntitled(n.name) || named.map({ !$0.isEmpty && Store.clean($0) == n.name }) ?? false else { return nil }
        let t = title()
        return t.isEmpty || Store.clean(t) == n.name ? nil : t
    }

    /// Lets the file take the name of the title now, and not only when the note is left.
    func nameAfterTitle() {
        set()
        guard let name = fileName() else { return }
        dirty = true
        save(name: name)
        named = name
    }

    /// The title, or the first words of a note without one.
    private func title() -> String {
        if !facts.title.isEmpty { return facts.title }
        let line = editor.string.replacingOccurrences(of: "[[", with: "").replacingOccurrences(of: "]]", with: "").split(separator: "\n").first { !$0.allSatisfy(\.isWhitespace) } ?? ""
        return line.split(separator: " ").filter { $0.contains { $0.isLetter || $0.isNumber } }.prefix(6).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "#*>-$. "))
    }

    /// The title on the page, once the page is that of the open note.
    var pageTitle: String? { loaded && !facts.title.isEmpty ? facts.title : nil }
    /// What the open note is about while it has no title yet.
    var firstWords: String? { guard loaded else { return nil }; let t = title(); return t.isEmpty ? nil : t }

    private func edited() {
        guard now != nil, loaded else { return }
        dirty = true
        set(soon: true)
        state = "saving"
        saver?.invalidate()
        saver = .scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.save() }
        pauser?.invalidate()
        pauser = .scheduledTimer(withTimeInterval: 1.4, repeats: false) { [weak self] _ in self?.paused() }
    }

    func save(name: String? = nil) {
        guard let id = now, loaded, dirty else { return }
        saver?.invalidate()
        dirty = false
        state = "saving"
        let text = editor.string
        put(id, text, seen, name)
        shelf.change(put: [(id, name.map(Store.clean) ?? store.notes[id]?.name ?? "Untitled", text)]) { [weak self] in self?.learn($0) }
    }

    func put(_ id: UInt32, _ text: String, _ from: Data?, _ name: String?, then: (() -> Void)? = nil) {
        saving[id, default: 0] += 1
        turn[id, default: 0] += 1
        kept[id] = nil
        let mine = turn[id]
        store.save(id, text, seen: from, name: name) { [weak self] r in
            guard let self else { return }
            defer { then?() }
            saving[id, default: 1] -= 1
            switch r {
            case .done(let p):
                if now == id, loaded { seen = p; if !dirty, saving[id, default: 0] == 0 { state = "saved" } }
                backup?.touch()
                if kept.isEmpty, !loaded || state != "not saved" { strip.over(.saving) }
            case .empty: if now == id, !dirty { state = "" }
            case .failed(let why):
                guard turn[id] == mine else { return }
                if now == id, loaded { dirty = true; state = "not saved" } else { kept[id] = (text, from, name) }
                strip.say("\(titles[id]?.title ?? "This note") could not be saved: \(why)", ("try again", { [weak self] in self?.again() }), about: .saving)
            }
        }
    }

    /// Tries once more to write what could not be written.
    private func again() {
        for (id, k) in kept { put(id, k.text, k.seen, k.name) }
        save()
    }

    /// Sets the note and shows its pages, with the marks around the caret.
    private func set(soon: Bool = false) {
        let t0 = DispatchTime.now().uptimeNanoseconds
        var n = desk.show(now ?? 0, editor.bytes, caret: editor.focus)
        told = nil
        if !soon, fetch() { n = desk.show(now ?? 0, editor.bytes, caret: editor.focus); told = nil }
        paper.show(n)
        editor.point()
        if soon { tell() } else { teller?.invalidate(); teller = nil; count() }
        guard App.watch else { return }
        paper.displayIfNeeded()
        took.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        if took.count % 50 == 0 { let s = took.suffix(50).sorted(); FileHandle.standardError.write(Data(String(format: "50 keys: median %.2f ms, worst %.2f ms\n", s[25], s[49]).utf8)) }
    }

    /// Counts the words and looks for new pictures a little later: in a long note that takes as long as setting it,
    /// and keys may come faster.
    private func tell() {
        guard teller == nil else { return }
        teller = .scheduledTimer(withTimeInterval: 0.2, repeats: false) { [weak self] _ in
            guard let self else { return }
            teller = nil
            if fetch() { set() } else { count() }
            // A note without a title goes by its first words, and those may be new.
            if let id = now, let n = store.notes[id], hits == nil, titles[id]?.title == nil || Store.isUntitled(titles[id]!.title), "\(id) \(entry(n))" != goesBy { goesBy = "\(id) \(entry(n))"; listed() }
        }
    }

    /// How many words there are, or what is wrong with the first formula that is.
    private var tally: (words: String, wrong: Bool) = ("", false)
    private func count() {
        let f = facts, empty = now == nil || !loaded || editor.text.rangeOfCharacter(from: .whitespacesAndNewlines.inverted).location == NSNotFound
        tally = f.troubles.first.map { ("check the math: \($0.text)", true) } ?? (now == nil ? "" : "\(f.words) \(f.words == 1 ? "word" : "words")", false)
        // An empty page has nothing to format and nothing to save.
        for b in [format, pdfs, texs] { if b?.isEnabled == empty { b?.isEnabled = !empty } }
        showCounts()
    }

    /// All of it when there is room, and what matters most when there is not.
    private func showCounts() {
        let all = tally.words + (state.isEmpty || tally.wrong ? "" : tally.words.isEmpty ? state : ", \(state)"), room = counts.frame.width - 4
        func fits(_ s: String) -> Bool { s.ink(Ink.dim, Face.plain(12)).size().width <= room }
        let words = tally.wrong ? (room >= 110 ? all : "") : [all, state, tally.words].first { fits($0) } ?? ""
        if counts.stringValue != words { counts.stringValue = words; counts.toolTip = tally.wrong ? all : nil }
        counts.textColor = tally.wrong ? Ink.red : Ink.dim
    }

    /// Lends the note as it is printed: every mark away, and numbered pages.
    private func printed<T>(_ use: (Int) throws -> T) rethrows -> T {
        defer { set() }
        // A picture that came with the last key may not have been read yet.
        _ = fetch()
        let n = desk.set(now ?? 0, editor.string)
        told = nil
        return try use(n)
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

    func followLink(_ i: Int) {
        guard facts.links.indices.contains(i - 1) else { return }
        let l = facts.links[i - 1]
        if l.kind == "secret" { showSecret(l.to); return }
        if l.kind == "web" { if let u = URL(string: l.to), ["http", "https", "mailto"].contains(u.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(u) }; return }
        if l.id != 0 { open(l.id); return }
        start("# \(l.to)\n\n")
    }

    private func start(_ text: String) {
        // A number given out before the known notes have theirs could be the number of one of them.
        guard indexed else { later = [{ [weak self] in self?.start(text) }]; return }
        search.stringValue.isEmpty ? () : search.clear()
        leave()
        started = true
        // It is the open note before the list hears of it, or the list would open it over what is typed.
        store.add { now = $0; loaded = true }
        seen = nil
        named = ""
        editor.isEditable = true
        editor.open(text)
        editor.setSelectedRange(NSRange(location: editor.text.length, length: 0))
        window.makeFirstResponder(editor)
        if !text.isEmpty { dirty = true; set(); save() } else { set() }
        state = ""
        listed(); list.seeChosen(); relate()
    }

    // MARK: Formatting

    private func paused() {
        // Letters an input method is still putting together are left alone until they are done.
        if editor.hasMarkedText() { pauser = .scheduledTimer(withTimeInterval: 1.4, repeats: false) { [weak self] _ in self?.paused() }; return }
        if types { shape(all: false) }
        if suggests { suggest(all: false) }
        lookForSecrets()
    }

    /// Gives lines their marks. As somebody types, that is only what they wrote and left: the lines around the
    /// caret, up to the nearest empty ones, are theirs.
    private func shape(all: Bool) {
        let caret = editor.selectedRange().location, block = editor.block
        let done = Form.edits(editor.text, editor.lines(), desk, caret: all ? nil : caret) { l in
            if editor.inside(l.range) { return false }
            return all || l.rough && NSIntersectionRange(l.range, block).length == 0 && !editor.declined.contains(l.text.trimmingCharacters(in: .whitespaces))
        }
        for r in done.seen { editor.settle(r) }
        if !done.edits.isEmpty { editor.steady { for e in done.edits { editor.put(e.new, in: e.range, name: "Format") } } }
        guard all else { return }
        let words = done.refused ? "Some lines were left as they are: marks would have changed a word." : done.edits.isEmpty ? "Nothing to add: this note has its marks." : "Formatted. Every word is as you typed it."
        let undo: () -> Void = { [weak self] in self?.editor.undoManager?.undo() }
        if !done.edits.isEmpty { strip.say(words, ("undo", undo), about: .page) } else { strip.say(words, about: .page) }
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
        // The engine belongs to the main thread, and the model answers on another.
        asking = Task { @MainActor [weak self] in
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
        guard proof.show(1, Data("$\(i.latex)$".utf8), caret: nil) == 1, proof.facts.troubles.isEmpty else { return nil }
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

    func showPlace() {
        let s = backup?.status ?? .init()
        let time = DateFormatter(); time.dateFormat = "HH:mm"
        place_.stringValue = !s.linked ? (place == .cloud ? "in iCloud Drive" : place == .given ? "folder: \(store.folder.lastPathComponent)" : "on this Mac only")
            : s.problem != nil ? "backup is waiting" : !s.held.isEmpty ? "\(s.held.count) not backed up" : s.sent.map { "backed up \(time.string(from: $0))" } ?? "backing up"
        side.icon = s.linked ? (s.problem == nil && s.held.isEmpty ? (.vessel, .wet) : (.stitch, .wet)) : place == .cloud ? (.vessel, .wet) : (.dish, .near)
        move.words = s.linked ? (s.problem != nil || !s.held.isEmpty ? "show why" : "back up now") : backup != nil ? "back up notes" : "show the folder"
        side.needsLayout = true
        side.needsDisplay = true
    }

    func moveToCloud() {
        guard place == .here else { return }
        if !Place.hasCloud {
            strip.say("iCloud Drive is off on this Mac. Turn it on in System Settings, under your name, iCloud. Then your notes can move there.", ("open settings", { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings")!) }))
            return
        }
        // How saves on their way end is heard first: afterwards the notes have other numbers.
        store.settle()
        if saving.values.contains(where: { $0 > 0 }) { DispatchQueue.main.async { [weak self] in self?.moveToCloud() }; return }
        // The backup is out of the way first, or it would see half of the notes as gone.
        if let b = backup { backup = nil; b.stop { [weak self] in self?.moveToCloud() }; return }
        if let why = flush(name: fileName()) { lookAfter(); backup?.start(); strip.say("Your notes stay here for now, because one could not be saved: \(why)"); return }
        leave()
        editor.open("")
        store.close()
        let from = store.folder
        do { try Place.move(from: from, to: Place.inCloud); strip.say("Your notes are in iCloud Drive now, in the folder Galley.") }
        catch { strip.say("Not all notes could move: \(error.localizedDescription). The rest are still in \(from.path).") }
        shelf.forget(Shelf.place(store.folder))
        store = Store(folder: Place.inCloud)
        place = .cloud
        started = false
        titles = [:]; called = [:]; titled += 1
        lookAfter()
        hear()
        backup?.start()
        showPlace()
        index()
    }

    func applicationDidBecomeActive(_ n: Notification) { if window != nil { showPlace(); store.look(); again(); if !missing.isEmpty { missing = []; set() } } }
    func applicationDidResignActive(_ n: Notification) { save() }

    // MARK: Commands

    @objc func newNote(_ s: Any?) { start("") }
    @objc func askGalley(_ s: Any?) { chat.focus() }
    @objc func toggleClaude(_ s: Any?) { mayClaude.toggle() }
    @objc func findNotes(_ s: Any?) { window.makeFirstResponder(search) }
    @objc func formatNote(_ s: Any?) { shape(all: true); if suggests { suggest(all: true) } }
    @objc func toggleTyping(_ s: Any?) { types.toggle(); showTyping() }
    @objc func toggleIdeas(_ s: Any?) { suggests.toggle(); if !suggests { asking?.cancel(); ideas = []; offer() } }
    private func showTyping() { auto.on = types; middle.needsLayout = true }
    @objc func useIdea(_ s: Any?) { if strip.offers { strip.onUse?() } }
    @objc func larger(_ s: Any?) { paper.zoom *= 1.15 }
    @objc func smaller(_ s: Any?) { paper.zoom /= 1.15 }
    @objc func fits(_ s: Any?) { paper.zoom = 1 }
    @objc func toggleSide(_ s: Any?) {
        // The page keeps its type: where there is room on the screen, the window grows by the list.
        if tight, side.isHidden, let screen = (window.screen ?? .main)?.visibleFrame, screen.width >= Paper.least + sideWide {
            var f = window.frame
            f.size.width = Paper.least + sideWide + 2
            f.origin.x = max(screen.minX, min(f.minX, screen.maxX - f.width))
            window.setFrame(f, display: true)
            if !side.isHidden { return }
        }
        side.isHidden.toggle()
        folded = false
        // In a tight window it is only looked at for a moment, and says nothing about the next time.
        if tight { folded = side.isHidden } else { UserDefaults.standard.set(side.isHidden, forKey: "hidden") }
        split.adjustSubviews()
        middle.needsLayout = true
    }

    private func target(_ s: Any?) -> UInt32? { if let i = s as? NSMenuItem, i.tag > 0 { return UInt32(i.tag) }; return now }
    @objc func finder(_ s: Any?) { if let id = target(s), let u = store.url(id) { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    @objc func folder(_ s: Any?) { NSWorkspace.shared.open(store.folder) }

    @objc func trash(_ s: Any?) {
        guard let id = target(s) else { return }
        let title = store.notes[id] == nil ? "The note" : name(id)
        guard ready(id) else { return }
        if id == now { shut() }
        thrown.insert(id)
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
            do { try pdf(to: u); wrote(u) } catch { strip.say("The PDF could not be saved: \(error.localizedDescription)") }
        }
    }

    @objc func saveTeX(_ s: Any?) {
        ask("tex") { [self] u in
            do { try tex(to: u); wrote(u) } catch { strip.say("The LaTeX file could not be saved: \(error.localizedDescription)") }
        }
    }

    func pdf(to u: URL) throws { try printed { n in try galley.pdf(desk, pages: n, title: title()) { self.pictures[$0] }.write(to: u) } }

    func tex(to u: URL) throws { try printed { _ in try source(to: u) } }

    /// Writes the LaTeX file, and the pictures it needs in a folder beside it. No other file there is written over.
    private func source(to u: URL) throws {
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
        case #selector(toggleClaude(_:)): i.state = mayClaude ? .on : .off; return hasClaude
        case #selector(useIdea(_:)): return !ideas.isEmpty && strip.offers
        case #selector(savePDF(_:)), #selector(saveTeX(_:)), #selector(formatNote(_:)): return format.isEnabled
        case #selector(finder(_:)), #selector(trash(_:)): return i.tag > 0 || now != nil
        case #selector(backUp(_:)): return backup?.status.linked == true
        case #selector(setUpBackup(_:)): return backup != nil
        case #selector(moveNotes(_:)): return place == .here
        case #selector(hideSelection(_:)): return now != nil && editor.selectedRange().length > 0
        case #selector(toggleSide(_:)): i.title = side.isHidden ? "Show Notes" : "Hide Notes"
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
        menu("Galley", [("About Galley", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), ("", nil, ""), ("Claude May Read My Notes", #selector(toggleClaude(_:)), ""), ("", nil, ""), ("Hide Galley", #selector(NSApplication.hide(_:)), "c h"), ("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "co h"), ("", nil, ""), ("Quit Galley", #selector(NSApplication.terminate(_:)), "c q")])
        menu("File", [("New Note", #selector(newNote(_:)), "c n"), ("", nil, ""), ("Save PDF", #selector(savePDF(_:)), "c e"), ("Save LaTeX File", #selector(saveTeX(_:)), "cs e"), ("", nil, ""), ("Show Note in Finder", #selector(finder(_:)), ""), ("Show Notes Folder", #selector(folder(_:)), ""), ("", nil, ""), ("Back Up Now", #selector(backUp(_:)), ""), ("Set Up Backup", #selector(setUpBackup(_:)), ""), ("Move Notes to iCloud Drive", #selector(moveNotes(_:)), ""), ("", nil, ""), ("Move Note to Trash", #selector(trash(_:)), "")])
        menu("Edit", [("Undo", Selector(("undo:")), "c z"), ("Redo", Selector(("redo:")), "cs z"), ("", nil, ""), ("Cut", #selector(NSText.cut(_:)), "c x"), ("Copy", #selector(NSText.copy(_:)), "c c"), ("Paste", #selector(NSText.paste(_:)), "c v"), ("Select All", #selector(NSText.selectAll(_:)), "c a"), ("", nil, ""), ("Hide Selection in Keychain", #selector(hideSelection(_:)), "cs h"), ("", nil, ""), ("Ask Galley", #selector(askGalley(_:)), "c k"), ("Search All Notes", #selector(findNotes(_:)), "cs o"), ("Find in This Note", #selector(NSTextView.performFindPanelAction(_:)), "c f")])
        bar.items.last?.submenu?.items.last?.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        menu("Format", [("Format Note", #selector(formatNote(_:)), "cs f"), ("Format When I Pause", #selector(toggleTyping(_:)), ""), ("", nil, ""), ("Suggest Formulas", #selector(toggleIdeas(_:)), ""), ("Use Suggested Formula", #selector(useIdea(_:)), "c \r")])
        menu("View", [("Hide Notes", #selector(toggleSide(_:)), "tc s"), ("", nil, ""), ("Larger Text", #selector(larger(_:)), "c +"), ("Smaller Text", #selector(smaller(_:)), "c -"), ("Normal Size", #selector(fits(_:)), "c 0")])
        menu("Window", [("Minimize", #selector(NSWindow.performMiniaturize(_:)), "c m"), ("Zoom", #selector(NSWindow.performZoom(_:)), ""), ("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "tc f")])
        for t in ["Window"] { NSApp.windowsMenu = bar.items.first { $0.submenu?.title == t }?.submenu }
        return bar
    }

    // MARK: The end

    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        let name = fileName()
        let gone = lost.isEmpty ? nil : "\(lost.map(\.title).joined(separator: ", ")) \(lost.count == 1 ? "was" : "were") removed from the folder, and the words are only here."
        if let why = flush(name: name) ?? gone, stays(why) {
            // Closing the window is one way to quit, and there has to be one to go back to.
            if shown { window.makeKeyAndOrderFront(nil) }
            return .terminateCancel
        }
        store.settle()
        shelf.close(indexed ? store.facts() : nil)
        backup?.leave()
        for (folder, c) in running { c.stop(); try? FileManager.default.removeItem(at: folder) }
        guard let id = now else { return .terminateNow }
        if let n = store.notes[id]?.name { UserDefaults.standard.set(name.map(Store.clean) ?? n, forKey: "open") }
        return .terminateNow
    }
}

/// The panes, parted by a thin line.
final class Split: NSSplitView { override var dividerColor: NSColor { Ink.line } }

