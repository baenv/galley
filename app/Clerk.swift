import AppKit

/// Carries out what is asked in the box below the page. What the engine understands is done here, on this Mac;
/// anything else goes to Claude, once the user has said that it may.
extension App {
    /// What a request did, kept so that it can be taken back.
    struct Deed {
        struct Edit { let id: UInt32, was: String, to: String }
        var edits: [Edit] = [], trashed: [Store.Gone] = [], made: [(id: UInt32, text: String)] = []
        /// The note that was open before.
        var back: UInt32?
        var isEmpty: Bool { edits.isEmpty && trashed.isEmpty && made.isEmpty }
    }

    static let able = """
    format all notes, or format my notes about heat
    find duplicates, or remove what stands twice in this note
    combine my notes about heat, or combine all notes
    find the notes about heat, open The Heat Equation, undo
    """

    /// What a note is called. Two with one title are told apart by their files.
    func name(_ id: UInt32) -> String {
        let file = store.notes[id]?.name ?? "Untitled"
        guard let title = id == now ? pageTitle ?? titles[id]?.title : titles[id]?.title, !Store.isUntitled(title) else { return file }
        return title != file && called[title, default: 0] > (titles[id]?.title == title ? 1 : 0) ? both(title, file) : title
    }
    /// The same for the list, which shows the title that was last saved.
    func entry(_ n: Store.Note) -> String {
        guard let t = titles[n.id]?.title, !Store.isUntitled(t) else { return n.id == now ? firstWords ?? n.name : n.name }
        return t != n.name && called[t, default: 0] > 1 ? both(t, n.name) : t
    }
    /// The file alone says enough when the title is the beginning of it, as in a copy, and no other note has
    /// it for a title.
    func both(_ title: String, _ file: String) -> String { file.hasPrefix(title) && called[file] == nil ? file : "\(title) (\(file))" }
    private func count(_ n: Int, _ one: String = "note", _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }

    // MARK: Changing notes

    /// Gives notes a new text, one after the other. A note whose text is no longer `was` stays as it is; those
    /// are told by title.
    func write(_ edits: [Deed.Edit], _ why: String, then: @escaping (_ done: [Deed.Edit], _ left: [String]) -> Void) {
        var rest = edits[...], done: [Deed.Edit] = [], left: [String] = []
        func next() {
            guard let e = rest.popFirst() else { then(done, left); return }
            if e.id == now {
                guard editor.string == e.was else { left.append(name(e.id)); next(); return }
                editor.steady { editor.turn(into: e.to, name: why) }
                save()
                done.append(e)
                DispatchQueue.main.async(execute: next)
                return
            }
            store.read(e.id) { [weak self] t in
                guard let self else { return }
                // It may have been opened in the meantime, and then it is the page that has to change.
                if e.id == now { rest = [e] + rest; next(); return }
                guard let t, t.text == e.was else { left.append(name(e.id)); next(); return }
                store.save(e.id, e.to, seen: t.seen) { [weak self] r in
                    guard let self else { return }
                    if case .done = r { done.append(e); shelf.change(put: [(e.id, store.notes[e.id]?.name ?? "Untitled", e.to)]) { self.learn($0) } } else { left.append(name(e.id)) }
                    next()
                }
            }
        }
        next()
    }

    /// Moves notes to the Trash. When the open one goes, the last one changed opens in its place.
    func discard(_ ids: [UInt32], then: @escaping ([Store.Gone]) -> Void) {
        var rest = ids[...], gone: [Store.Gone] = [], left = false
        func next() {
            guard let id = rest.popFirst() else {
                if left, now == nil, let n = store.notes.values.max(by: { $0.changed < $1.changed }) { open(n.id) }
                then(gone)
                return
            }
            // Words that are on no disk yet do not go with it.
            guard ready(id) else { next(); return }
            if id == now { shut(); left = true }
            thrown.insert(id)
            store.trash(id) { t in if let t { gone.append(t) }; next() }
        }
        next()
    }

    /// Adds a note with a text.
    func create(_ text: String, _ title: String, then: @escaping (UInt32) -> Void) {
        let id = store.add()
        put(id, text, nil, title) { [weak self] in
            guard let self else { return }
            shelf.change(put: [(id, Store.clean(title), text)]) { self.learn($0); then(id) }
        }
    }

    /// Takes a deed back, as far as nobody wrote on since.
    func takeBack(_ d: Deed, _ said: @escaping (String) -> Void) {
        let mine = d.made.contains { $0.id == now }
        write(d.edits.map { Deed.Edit(id: $0.id, was: $0.to, to: $0.was) }, "Undo") { [weak self] _, left in
            guard let self else { return }
            var left = left, rest = d.trashed[...], made = d.made[...]
            func back() {
                if let t = rest.popFirst() { store.putBack(t, then: back); return }
                guard let m = made.popFirst() else {
                    if mine, let b = d.back, store.notes[b] != nil { open(b) }
                    said(left.isEmpty ? "" : "Undone, but \(left.joined(separator: " and ")) changed since and stays as it is now.")
                    return
                }
                store.read(m.id) { [weak self] t in
                    guard let self else { return }
                    let same = m.id == now ? editor.string == m.text : t?.text == m.text
                    if t == nil { back() } else if same { discard([m.id]) { _ in back() } } else { left.append(name(m.id)); back() }
                }
            }
            back()
        }
    }

    // MARK: Asking

    func ask(_ words: String) {
        let t = Talk(words)
        chat.add(t)
        save()
        shelf.wish(words, now: now ?? 0) { [weak self] w in self?.carry(out: w, t) }
    }

    /// `what` names what is taken back, for the button.
    private func finish(_ t: Talk, _ answer: String, _ d: Deed = Deed(), what: String = "") {
        t.answer = answer
        t.stage = .done
        t.stop = nil
        t.diffs = d.made.map { Talk.Diff(id: $0.id, title: name($0.id), was: "", to: $0.text) } + d.edits.enumerated().map { k, e in Talk.Diff(id: e.id, title: name(e.id), was: e.was, to: e.to, said: k > 5 || what == "format" ? "" : Compare.moved(e.was, e.to)) }
        t.used?.formUnion(d.made.map(\.id))
        // Formatting may have given it a title.
        if t.on != nil, let d = t.diffs.first(where: { !$0.was.isEmpty }) { t.on = d.title }
        t.undoes = what.isEmpty ? "undo" : "undo \(what)"
        if !d.isEmpty { t.undo = { [weak self] said in self?.takeBack(d, said) } }
        chat.show(t)
    }

    private func carry(out w: Shelf.Wish, _ t: Talk) {
        let ids = w.notes.map(\.id).filter { store.notes[$0]?.pending != true }
        let away = w.notes.count - ids.count
        if w.about == "this", let id = now { t.on = name(id) }
        func none() { finish(t, w.about == "this" ? "No note is open." : "No note has these words: \(w.about).") }
        switch w.kind {
        case "undo":
            guard let last = chat.talks.last(where: { $0 !== t && $0.undo != nil }), let undo = last.undo else { finish(t, "There is nothing here to undo. Command Z takes back what was typed."); return }
            last.undo = nil
            undo { [weak self] left in last.undone(); self?.chat.show(last); self?.finish(t, left.isEmpty ? "Undone: \(last.words)" : left) }
        case "help": finish(t, "You can write things like:\n\n\(App.able)\nThese are done on this Mac. Anything else goes to Claude, which asks before the first time.")
        case "find":
            guard w.about != "all" else { t.rows = ids.map { Talk.Row(id: $0, title: name($0), why: nil) }; finish(t, count(ids.count) + "."); return }
            shelf.search(w.about) { [weak self] h in
                guard let self else { return }
                t.rows = h.prefix(12).map { Talk.Row(id: $0.id, title: self.name($0.id), why: $0.snippet) }
                finish(t, h.isEmpty ? "No note has these words: \(w.about)." : count(h.count) + (h.count > 12 ? ", these first." : "."))
            }
        case "open":
            if ids.count == 1 { open(ids[0]); finish(t, "Here is \(name(ids[0])).") }
            else if ids.isEmpty { none() }
            else { t.rows = ids.prefix(12).map { Talk.Row(id: $0, title: name($0), why: nil) }; finish(t, "Which one?") }
        case "format": ids.isEmpty ? none() : form(ids, away, t)
        case "merge":
            if ids.isEmpty { none() } else if ids.count == 1 { t.rows = [Talk.Row(id: ids[0], title: name(ids[0]), why: nil)]; finish(t, "Only one note is about that, so there is nothing to combine.") } else { choose(ids, w.about, t) }
        case "twins": w.about == "this" ? thin(t) : twins(t)
        default: hand(t)
        }
    }

    // MARK: Done on this Mac

    private func form(_ ids: [UInt32], _ away: Int, _ t: Talk) {
        var rest = ids[...], edits: [Deed.Edit] = [], refused: [String] = []
        t.step = "reading the lines"
        t.stop = { [weak self] in rest = []; t.stage = .stopped; t.stop = nil; self?.chat.show(t) }
        func end() {
            guard t.stage == .working else { return }
            t.stop = nil
            write(edits, "Format") { [weak self] done, left in
                guard let self else { return }
                var words = done.isEmpty ? (ids.count == 1 ? "This note has its marks. Nothing to add." : "All \(ids.count) notes have their marks. Nothing to add.") : ids.count == 1 ? "\(App.added(done)). Only marks and line breaks changed, and every word is as you typed it." : "\(count(done.count, "note", "notes")) of \(ids.count) got marks: \(App.added(done).lowercased()). Only marks and line breaks changed, and every word is as it was."
                if !refused.isEmpty { words += " Some lines of \(refused.joined(separator: " and ")) stay plain, because marks would have changed a word." }
                if !left.isEmpty { words += " \(left.joined(separator: " and ")) could not be written." }
                if away > 0 { words += " \(count(away)) still coming from iCloud \(away == 1 ? "was" : "were") left out." }
                finish(t, words, Deed(edits: done), what: "format")
            }
        }
        func next() {
            guard t.stage == .working, let id = rest.popFirst() else { end(); return }
            t.full = CGFloat(ids.count - rest.count) / CGFloat(ids.count)
            t.step = "reading \(name(id))"
            if ids.count < 40 || rest.count % 10 == 0 { chat.show(t) }
            func take(_ text: String?) {
                if let text {
                    let new = Form.whole(text, desk)
                    if new.refused { refused.append(name(id)) }
                    if new.text != text { edits.append(.init(id: id, was: text, to: new.text)) }
                }
                DispatchQueue.main.async(execute: next)
            }
            if id == now { take(editor.string) } else { store.read(id) { take($0?.text) } }
        }
        next()
    }

    /// What marks a formatting added, in words.
    static func added(_ edits: [Deed.Edit]) -> String {
        func tally(_ s: String) -> [Int] {
            var n = [0, 0, 0, 0], list = false, code = false
            for l in s.split(separator: "\n", omittingEmptySubsequences: false) {
                let t = l.drop { $0 == " " }
                if t.hasPrefix("```") { if !code { n[2] += 1 }; code.toggle(); list = false; continue }
                if code { continue }
                let item = t.range(of: #"^([-*+]|\d{1,4}[.)])\s"#, options: .regularExpression) != nil
                if item, !list { n[1] += 1 }
                if item { list = true } else if !t.isEmpty, l.first != " " { list = false }
                if t.range(of: #"^#{1,6}\s"#, options: .regularExpression) != nil { n[0] += 1 }
                if t.hasPrefix("$$") { n[3] += 1 }
            }
            n[3] /= 2
            return n
        }
        let all = edits.reduce([0, 0, 0, 0]) { sum, e in zip(sum, zip(tally(e.was), tally(e.to))).map { $0 + max(0, $1.1 - $1.0) } }
        let said = zip(all, ["heading", "list", "piece of code", "formula"]).filter { $0.0 > 0 }.map { n, w in "\(n) \(n == 1 ? w : w == "piece of code" ? "pieces of code" : w + "s")" }
        return said.isEmpty ? "Marks added" : "Added \(said.joined(separator: ", "))"
    }

    /// Takes what stands twice out of the open note.
    private func thin(_ t: Talk) {
        guard let id = now else { finish(t, "No note is open."); return }
        let was = editor.string
        shelf.merge("", [(id, name(id), was)]) { [weak self] w in
            guard let self else { return }
            guard w.left > 0 else { finish(t, "No paragraph stands twice in this note."); return }
            write([.init(id: id, was: was, to: w.text)], "Remove Repeats") { [weak self] done, left in
                guard let self else { return }
                if !left.isEmpty { finish(t, "The note changed while I read it. Ask again."); return }
                finish(t, "\(count(w.left, "paragraph")) that stood twice \(w.left == 1 ? "is" : "are") out. The first of each stays.", Deed(edits: done), what: "this")
            }
        }
    }

    private func twins(_ t: Talk) {
        t.step = "comparing every note with every other"
        chat.show(t)
        texts(Array(store.notes.keys)) { [weak self] texts in self?.shelf.twins(texts.map { ($0.key, self?.store.notes[$0.key]?.name ?? "Untitled", $0.value) }) { [weak self] all in self?.twins(all, texts, t) } }
    }

    private func twins(_ all: [Shelf.Twin], _ texts: [UInt32: String], _ t: Talk) {
            func age(_ id: UInt32) -> Date { store.notes[id]?.changed ?? .distantPast }
            var out: [(id: UInt32, stay: UInt32, why: String)] = [], close: [Shelf.Twin] = []
            for w in all {
                // Of two that say the same, the one that was changed last stays.
                let (stay, go) = w.kind == "same" && age(w.less) > age(w.more) ? (w.less, w.more) : (w.more, w.less)
                if out.contains(where: { $0.id == go || $0.id == stay && w.kind != "close" }) { continue }
                if w.kind == "close" { close.append(w) } else { out.append((go, stay, (w.kind == "same" ? "Same words as " : "All of it is also in ") + "\(name(stay)), which stays")) }
            }
            close.removeAll { c in out.contains { $0.id == c.more || $0.id == c.less } }
            guard !out.isEmpty || !close.isEmpty else { finish(t, "No two notes say the same."); return }
            if !out.isEmpty {
                t.choices.append(Talk.Choice(question: out.count == 1 ? "Tick it if it may go to the Trash." : "Tick what may go to the Trash.", options: out.map { o in Talk.Option(words: name(o.id), why: o.why, see: { [weak self] in self?.compare(o.id, o.stay, texts) }) }, many: true, go: { $0 == 0 ? "move to the trash" : "move \($0 == 1 ? "1 note" : "\($0) notes") to the trash" }, also: [(out.count == 1 ? "keep it" : "keep them all", "Nothing is moved", { [weak self] in self?.finish(t, "Nothing was moved.") })]) { [weak self] picked in
                    guard let self else { return }
                    let ids = picked.map { out[$0].id }
                    throwAway(ids, texts, for: Dictionary(uniqueKeysWithValues: picked.map { (out[$0].id, out[$0].stay) })) { [weak self] gone, left in
                        self?.finish(t, "\(self?.count(gone.count) ?? "") \(gone.count == 1 ? "is" : "are") in the Trash.\(left)", Deed(trashed: gone), what: "move to the trash")
                    }
                })
            }
            for c in close.prefix(3) {
                t.choices.append(Talk.Choice(question: "\(name(c.less)) and \(name(c.more)) are close: \(c.share)% of the words of the first stand in the other", options: [.init(words: "combine them into a new note"), .init(words: "leave them"), .init(words: "compare", see: { [weak self] in self?.compare(c.less, c.more, texts) })]) { [weak self] picked in
                    guard let self, picked == [0] else { self?.chat.show(t); return }
                    let n = Talk("combine \(name(c.more)) and \(name(c.less))")
                    chat.add(n)
                    combine([c.more, c.less], "", n)
                })
            }
            finish(t, out.isEmpty ? "No two notes say the same, but some are close." : out.count == 1 ? "1 note is a duplicate." : "\(out.count) notes are duplicates.")
    }

    /// Two notes side by side: the one that may go, and the one that stays.
    private func compare(_ a: UInt32, _ b: UInt32, _ texts: [UInt32: String]) {
        func side(_ id: UInt32, _ what: String) -> Compare.Side {
            let n = store.notes[id]
            return .init(title: name(id), under: "\(what), changed \(n.map { DateFormatter.localizedString(from: $0.changed, dateStyle: .medium, timeStyle: .short) } ?? "at some time")", text: texts[id] ?? "")
        }
        show(Compare(side(a, "may go"), side(b, "stays"), of: a))
    }

    func see(_ d: Talk.Diff) { show(Compare(.init(title: d.title, under: "before", text: d.was), .init(title: d.title, under: "after", text: d.to), of: d.id)) }

    /// Which notes go into one is asked before it is made: the ones about it are ticked, and the ones that only mention
    /// it are there to be ticked. Notes that were named, and all notes, are clear as they are.
    private func choose(_ ids: [UInt32], _ about: String, _ t: Talk) {
        let words = about.trimmingCharacters(in: .whitespaces)
        let named = about.hasPrefix("this, ") || ids.contains { words.range(of: name($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        guard about != "all", !named else { combine(ids, about, t); return }
        shelf.search(words) { [weak self] hits in
            guard let self else { return }
            let more = hits.map(\.id).filter { !ids.contains($0) && self.store.notes[$0]?.pending == false }, all = Array((ids + more).prefix(max(ids.count, 24)))
            guard ids.count <= 24 else {
                t.asks = true
                t.choices = [Talk.Choice(question: "Combine all \(ids.count) notes about \(words)?", options: [.init(words: "combine \(ids.count) notes"), .init(words: "no")]) { [weak self] picked in
                    if picked == [0] { self?.begin(t); self?.combine(ids, about, t) } else { self?.finish(t, "Nothing was combined.") }
                }]
                finish(t, "The old notes stay as they are.")
                return
            }
            texts(ids) { [weak self] texts in self?.shelf.twins(texts.map { ($0.key, self?.store.notes[$0.key]?.name ?? "Untitled", $0.value) }) { [weak self] twins in
            guard let self, t.stage == .working else { return }
            var why = Dictionary(hits.map { ($0.id, $0.snippet) }) { a, _ in a }, twice: Set<UInt32> = []
            // Of two that say the same only one is ticked.
            for w in twins where w.kind != "close" && !twice.contains(w.more) { twice.insert(w.less); why[w.less] = "A duplicate of \(name(w.more))" }
            t.asks = true
            t.choices = [Talk.Choice(question: "Which of these go into one note?", options: all.map { .init(words: self.name($0), why: why[$0]) }, many: true, go: { $0 < 2 ? "combine" : "combine \($0) notes" }, picked: Set(ids.indices.filter { !twice.contains(ids[$0]) }), also: [("cancel", "Nothing is combined", { [weak self] in self?.finish(t, "Nothing was combined.") })],
                                     group: all.count - ids.count < 2 ? nil : (ids.count, "\(count(all.count - ids.count)) that only mention it", all[ids.count...].map(name).joined(separator: ", "))) { [weak self] picked in
                guard let self else { return }
                let mine = picked.map { all[$0] }
                guard mine.count > 1 else { finish(t, "It takes two notes to combine. Nothing was changed."); return }
                begin(t)
                combine(mine, about, t)
            }]
            finish(t, "\(count(ids.count)) \(ids.count == 1 ? "is" : "are") about \(words)." + (all.count > ids.count ? " \(all.count - ids.count) more only \(all.count - ids.count == 1 ? "mentions" : "mention") it, and \(all.count - ids.count == 1 ? "is" : "are") not ticked." : "") + (twice.isEmpty ? "" : " \(twice.count == 1 ? "A duplicate is" : "\(twice.count) duplicates are") not ticked either.") + " The old notes stay as they are.")
            } }
        }
    }

    /// A question was answered, and the work goes on.
    private func begin(_ t: Talk) { t.answer = ""; t.choices = []; t.asks = false; t.stage = .working }

    private func combine(_ ids: [UInt32], _ about: String, _ t: Talk) {
        let words = about.replacingOccurrences(of: "this, ", with: "").trimmingCharacters(in: .whitespaces)
        func age(_ id: UInt32) -> Date { store.notes[id]?.changed ?? .distantPast }
        let named = words.isEmpty || ids.contains { words.range(of: name($0), options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        let ids = about == "all" ? ids.sorted { (age($0), $0) < (age($1), $1) } : ids
        let title = about == "all" ? "All Notes" : named ? ids.count > 3 ? "\(name(ids[0])) and \(ids.count - 1) more" : ids.map(name).joined(separator: " and ") : "Notes about \(words)"
        t.step = "putting \(count(ids.count)) together"
        chat.show(t)
        texts(ids) { [weak self] texts in self?.shelf.merge(title, ids.compactMap { id in texts[id].map { (id, self?.store.notes[id]?.name ?? "Untitled", $0) } }) { [weak self] w in
            guard let self else { return }
            guard !w.text.isEmpty else { finish(t, "These notes could not be combined."); return }
            create(w.text, title) { [weak self] new in
                guard let self else { return }
                let back = now
                open(new)
                var deed = Deed(made: [(new, w.text)], back: back)
                t.choices = [Talk.Choice(question: "The \(ids.count) old notes are unchanged. Keep them?", options: [.init(words: "keep them"), .init(words: "move \(count(ids.count)) to the trash")], after: true) { [weak self] picked in
                    guard let self, picked == [1] else { self?.chat.show(t); return }
                    throwAway(ids, texts.merging([new: w.text]) { $1 }, for: Dictionary(uniqueKeysWithValues: ids.map { ($0, new) })) { [weak self] gone, left in
                        deed.trashed = gone
                        t.rows = []
                        self?.finish(t, t.answer + " \(gone.count == ids.count ? "The \(gone.count) old ones are" : "\(gone.count) of the old ones \(gone.count == 1 ? "is" : "are")") in the Trash.\(left)", deed, what: "combine")
                    }
                }]
                t.rows = ids.prefix(8).map { Talk.Row(id: $0, title: self.name($0), why: nil) }
                finish(t, "Made 1 new note from these \(ids.count), with everything they say" + (w.left > 0 ? ", but for \(count(w.left, "paragraph")) that stood twice." : "."), deed, what: "combine")
            }
        } }
    }

    /// The texts of notes as they are now.
    private func texts(_ ids: [UInt32], then: @escaping ([UInt32: String]) -> Void) {
        save()
        var rest = ids[...], out: [UInt32: String] = [:]
        func next() {
            guard let id = rest.popFirst() else { then(out); return }
            if id == now { out[id] = editor.string; next(); return }
            store.read(id) { if let t = $0 { out[id] = t.text }; next() }
        }
        next()
    }

    /// Moves notes to the Trash that another one, its `stay`, says all of. One that was written on since it was
    /// read stays, and so does one whose `stay` is gone, changed or on no disk yet.
    private func throwAway(_ ids: [UInt32], _ was: [UInt32: String], for stay: [UInt32: UInt32], then: @escaping ([Store.Gone], String) -> Void) {
        let all = Set(ids).union(stay.values)
        check(all.compactMap { id in was[id].map { (id, $0) } }) { [weak self] same in
            guard let self else { return }
            let safe = Set(Set(stay.values).filter { same.contains($0) && self.ready($0) })
            let go = ids.filter { id in same.contains(id) && stay[id].map(safe.contains) ?? false }
            let left = ids.filter { !go.contains($0) }.map(name)
            discard(go) { then($0, left.isEmpty ? "" : " \(left.joined(separator: " and ")) \(left.count == 1 ? "stays" : "stay"), because something was changed since.") }
        }
    }

    // MARK: Claude

    var mayClaude: Bool { get { UserDefaults.standard.bool(forKey: "claude") } set { UserDefaults.standard.set(newValue, forKey: "claude") } }

    /// Whether anything may leave this Mac is asked before it does.
    private func hand(_ t: Talk) {
        guard hasClaude else { finish(t, "That takes Claude Code, which is not on this Mac. Without it you can write things like:\n\n\(App.able)"); return }
        if mayClaude { send(t); return }
        t.step = "counting the notes"
        chat.show(t)
        save()
        store.count(keeps: App.hidden) { [weak self] sent, held in self?.topic(of: t) { [weak self] near in
            guard let self, t.stage == .working else { return }
            // The notes it is about are ticked, each by its name. The rest go only when that is ticked too.
            func when(_ id: UInt32) -> Date { store.notes[id]?.changed ?? .distantPast }
            let one = near.filter(sent.contains).prefix(8), rest = sent.subtracting(one).sorted { (when($0), $0) > (when($1), $1) }
            let each = one + rest, options = each.map { Talk.Option(words: self.name($0)) }
            let names = rest.prefix(5).map(name).joined(separator: ", ") + (rest.count > 5 ? " and \(rest.count - 5) more" : "")
            guard !options.isEmpty else { finish(t, "There is no note that could be sent: each seems to hold a secret."); return }
            t.asks = true
            t.choices = [Talk.Choice(question: "Which notes may Claude read for this?", options: options, many: true,
                                     go: { n in n == 0 ? "tick what to send" : "send \(n) \(n == 1 ? "note" : "notes"), this once" }, picked: near.isEmpty ? Set(each.indices) : Set(0..<one.count),
                                     also: [("don't send", "Nothing leaves this Mac", { [weak self] in self?.finish(t, "Nothing was sent.") }),
                                            ("always send all", "Asks once more before it does", { [weak self] in guard let self, let c = t.choices.first else { return }; always(sent.count, c, t) })],
                                     group: rest.isEmpty ? nil : (one.count, near.isEmpty ? "all \(count(rest.count))" : "the other \(count(rest.count))", names)) { [weak self] picked in
                self?.begin(t)
                self?.send(t, only: Set(picked.map { each[$0] }))
            }]
            finish(t, "Galley cannot do this one by itself. The text of the notes goes to Anthropic through Claude Code, on your own Claude account." + (held.isEmpty ? "" : " \(count(held.count)) that \(held.count == 1 ? "seems" : "seem") to hold a secret \(held.count == 1 ? "stays" : "stay") here: \(held.prefix(3).map(name).joined(separator: ", "))\(held.count > 3 ? " and \(held.count - 3) more" : "").") + (!near.isEmpty && one.isEmpty ? " What this is about is only in notes that stay here, so nothing is ticked." : "") + " What Claude changes can be undone. To always send all is asked about once more, and can be taken back in the Galley menu.")
        } }
    }

    /// A yes for good is worth a second question, which says how much it is and how it ends.
    private func always(_ n: Int, _ first: Talk.Choice, _ t: Talk) {
        var first = first
        (first.sent, first.out) = (false, false)
        let said = t.answer
        t.choices = [Talk.Choice(question: "Send \(n == 1 ? "the 1 note" : "all \(n) notes") now, and every note each time Claude is asked, without asking you?", options: [.init(words: "go back"), .init(words: "yes, always send all")]) { [weak self] picked in
            guard let self else { return }
            guard picked == [1] else { t.choices = [first]; t.answer = said; chat.show(t); return }
            mayClaude = true
            begin(t)
            send(t)
        }]
        t.answer = "A note that seems to hold a secret still stays here. To take this back, untick Claude May Read My Notes in the Galley menu."
        chat.show(t)
    }

    /// The notes a request for Claude is about: the open one when it says "this", or those about what stands after
    /// "about", "of" or "on". None when that cannot be told.
    private func topic(of t: Talk, then: @escaping ([UInt32]) -> Void) {
        let words = t.words.trimmingCharacters(in: CharacterSet(charactersIn: " .?!"))
        if let id = now, words.range(of: #"(?i)\bthis( note\b| page\b|$)"#, options: .regularExpression) != nil { then([id]); return }
        guard let r = words.range(of: #"(?i)\b(?:about|of|on|regarding)\s+(?:my |the |our )?(?:notes? (?:about|on) )?"#, options: .regularExpression), r.upperBound < words.endIndex else { then([]); return }
        let about = String(words[r.upperBound...])
        shelf.wish("find notes about \(about)", now: now ?? 0) { w in then(["all", "this"].contains(w.about) ? [] : w.notes.map(\.id)) }
    }

    /// Whether a note stays on this Mac, because of what looks like a secret in it.
    static func hidden(_ name: String, _ text: String) -> Bool { Secrets.named(name) || !Secrets.find(text).isEmpty }

    /// What Claude may hear of earlier requests: nothing that still waits for a yes, nothing that comes from or names a
    /// note that is not sent, and nothing that seems to hold a secret. When only some notes were said yes to, what
    /// Galley answered by itself stays here too, as it may tell of any note.
    private func earlier(_ t: Talk, _ copies: [UInt32: Store.Copy], some: Bool) -> String {
        func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let held = store.notes.values.filter { copies[$0.id] == nil && !$0.pending }.flatMap { [$0.name, name($0.id), titles[$0.id]?.title ?? ""] }.map(plain).filter { !$0.isEmpty }
        return chat.talks.filter { $0 !== t && !$0.answer.isEmpty && !$0.waits && ($0.used.map { $0.allSatisfy { copies[$0] != nil } } ?? !some) }.suffix(4).map { "They asked: \($0.words)\nThe answer: \($0.said)" }
            .filter { s in let p = plain(s); return !App.hidden(s, s) && !held.contains { p.contains($0) } }.joined(separator: "\n\n")
    }

    /// `only` are the notes that were said yes to, when that was not for all there are.
    private func send(_ t: Talk, only: Set<UInt32>? = nil) {
        t.step = "copying the notes"
        chat.show(t)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("galley-\(UUID().uuidString)", isDirectory: true)
        store.copies(to: work, only: only, keeps: App.hidden) { [weak self] copies in
            guard let self else { return }
            // It said so when it asked; with a yes for good nobody was asked.
            let kept = store.notes.values.filter { !$0.pending }.count - (copies?.count ?? 0)
            if copies != nil, only == nil, mayClaude, kept > 0 { strip.say("\(kept) \(kept == 1 ? "note was" : "notes were") kept from Claude, because of what looks like a secret in \(kept == 1 ? "it" : "them").") }
            guard let copies else { t.answer = "The notes could not be copied."; t.stage = .failed; chat.show(t); return }
            let before = earlier(t, copies, some: only != nil)
            t.used = Set(copies.keys)
            // The title on the page may be newer than the copy that was looked through.
            func title(_ id: UInt32) -> String { let n = self.name(id); return App.hidden(n, n) ? "" : n }
            let all = copies.sorted { $0.value.file < $1.value.file }.prefix(1500).map { "\($0.value.file) | \(title($0.key))\($0.key == self.now ? " | open now" : "")" }.joined(separator: "\n")
            let prompt = (before.isEmpty ? "" : "Before this:\n\(before)\n\n") + (copies.count < store.notes.count ? "The writer chose which notes you see; there are others.\n" : "") + "The notes, as file | title:\n\(all)\n\nThe request: \(t.words)"
            var commands: [(String, String)] = []
            do {
                let c = try Claude(prompt, in: work) { [weak self] said in
                    guard let self else { return }
                    if case .end = said { running[work] = nil }
                    switch said {
                    case .step(let s): t.step = "Claude is \(s), of \(count(copies.count)) it was given"; chat.show(t)
                    case .text(let w): t.answer = w; chat.show(t)
                    case .command(let c, let w): commands.append((c, w))
                    case .end(let ok, let words):
                        guard t.stage == .working else { try? FileManager.default.removeItem(at: work); return }
                        t.stop = nil
                        if !ok { t.stage = .failed; t.answer = words.isEmpty ? "Claude did not finish. Nothing was changed." : words; chat.show(t); try? FileManager.default.removeItem(at: work); return }
                        bring(back: copies, from: work, commands, t)
                    }
                }
                running[work] = c
                t.stop = { [weak self] in t.stage = .stopped; t.stop = nil; t.answer = "Stopped. Nothing was changed."; c.stop(); self?.chat.show(t) }
                t.step = "Claude is thinking, with \(count(copies.count))"
                chat.show(t)
            } catch { try? FileManager.default.removeItem(at: work); t.stage = .failed; t.answer = "Claude could not be started: \(error.localizedDescription)"; chat.show(t) }
        }
    }

    /// Puts what Claude changed in its copies into the notes.
    private func bring(back copies: [UInt32: Store.Copy], from work: URL, _ commands: [(String, String)], _ t: Talk) {
        var edits: [Deed.Edit] = [], drop: [UInt32] = [], new: [(file: String, text: String)] = []
        for (id, c) in copies {
            guard let text = try? String(contentsOf: work.appendingPathComponent(c.file), encoding: .utf8), text != c.text else { continue }
            if text.allSatisfy(\.isWhitespace) { drop.append(id) } else { edits.append(.init(id: id, was: c.text, to: text)) }
        }
        let known = Set(copies.values.map(\.file))
        for u in (try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "md" && !known.contains(u.lastPathComponent) {
            if let text = try? String(contentsOf: u, encoding: .utf8), !text.allSatisfy(\.isWhitespace) { new.append((Store.stem(u), text)) }
        }
        try? FileManager.default.removeItem(at: work)
        write(edits, "Claude") { [weak self] done, left in
            guard let self else { return }
            var deed = Deed(edits: done), left = left, files: [String: UInt32] = [:]
            for (id, c) in copies { files[(c.file as NSString).deletingPathExtension] = id }
            // A note that was written on since it was copied is not thrown away.
            check(drop.map { ($0, copies[$0]!.text) }) { [weak self] same in
                guard let self else { return }
                left += drop.filter { !same.contains($0) }.map(name)
                discard(same) { [weak self] gone in
                    deed.trashed = gone
                    var rest = new[...]
                    func next() {
                        guard let self else { return }
                        if let n = rest.popFirst() {
                            let title = n.text.split(separator: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? n.file
                            create(n.text, title) { deed.made.append(($0, n.text)); files[n.file] = $0; next() }
                            return
                        }
                        steer(commands, files, t)
                        finish(t, (t.answer.isEmpty ? "Done." : t.answer) + (left.isEmpty ? "" : "\n\nYou wrote on in \(left.joined(separator: " and ")) meanwhile, so that stays as you have it."), deed, what: "Claude's changes")
                    }
                    next()
                }
            }
        }
    }

    /// Which of the notes still have this text.
    private func check(_ notes: [(UInt32, String)], then: @escaping ([UInt32]) -> Void) {
        var rest = notes[...], same: [UInt32] = []
        func next() {
            guard let (id, was) = rest.popFirst() else { then(same); return }
            if id == now { if editor.string == was { same.append(id) }; next(); return }
            store.read(id) { if $0?.text == was { same.append(id) }; next() }
        }
        next()
    }

    private func steer(_ commands: [(String, String)], _ files: [String: UInt32], _ t: Talk) {
        for (c, w) in commands {
            switch c {
            case "open": if let id = files[w.hasSuffix(".md") ? String(w.dropLast(3)) : w] { open(id) }
            case "find": search.stringValue = w; find(w)
            default:
                let p = w.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard p.count > 1 else { continue }
                t.choices.append(Talk.Choice(question: p[0], options: p.dropFirst().map { Talk.Option(words: $0) }, many: c == "pick", go: { _ in "go on" }, after: true) { [weak self] picked in
                    guard let self else { return }
                    let n = Talk(picked.map { p[$0 + 1] }.joined(separator: ", "))
                    chat.add(n)
                    save()
                    hand(n)
                })
            }
        }
    }
}
