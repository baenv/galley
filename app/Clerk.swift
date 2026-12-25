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
        guard let title = id == now && !facts.title.isEmpty ? facts.title : titles[id]?.title, !Store.isUntitled(title) else { return file }
        return title != file && titles.contains { $0.key != id && $0.value.title == title } ? "\(title) (\(file))" : title
    }
    /// The same for a whole list, looking at each title once.
    func names(_ all: [Store.Note]) -> [UInt32: String] {
        let shared = Dictionary(all.compactMap { titles[$0.id]?.title }.map { ($0, 1) }, uniquingKeysWith: +)
        return Dictionary(uniqueKeysWithValues: all.map { n in
            guard let t = titles[n.id]?.title, !Store.isUntitled(t) else { return (n.id, n.name) }
            return (n.id, t != n.name && shared[t, default: 0] > 1 ? "\(t) (\(n.name))" : t)
        })
    }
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

    private func finish(_ t: Talk, _ answer: String, _ d: Deed = Deed(), changed: [String] = []) {
        t.answer = answer
        t.stage = .done
        t.stop = nil
        t.changed = changed
        if !d.isEmpty { t.undo = { [weak self] said in self?.takeBack(d, said) } }
        chat.show(t)
    }

    private func carry(out w: Shelf.Wish, _ t: Talk) {
        let ids = w.notes.map(\.id).filter { store.notes[$0]?.pending != true }
        let away = w.notes.count - ids.count
        func none() { finish(t, w.about == "this" ? "No note is open." : "No note has these words: \(w.about).") }
        switch w.kind {
        case "undo":
            guard let last = chat.talks.last(where: { $0 !== t && $0.undo != nil }), let undo = last.undo else { finish(t, "There is nothing here to undo. Command Z takes back what was typed."); return }
            last.undo = nil
            undo { [weak self] left in last.changed = []; self?.chat.show(last); self?.finish(t, left.isEmpty ? "Undone: \(last.words)" : left) }
        case "help": finish(t, "You can write things like:\n\n\(App.able)\nThese are done on this Mac. Anything else goes to Claude, which asks before the first time.")
        case "find":
            guard w.about != "all" else { t.rows = ids.map { Talk.Row(id: $0, title: name($0), why: nil) }; finish(t, count(ids.count) + "."); return }
            shelf.search(w.about) { [weak self] h in
                guard let self else { return }
                t.rows = h.prefix(12).map { Talk.Row(id: $0.id, title: $0.title, why: $0.snippet) }
                finish(t, h.isEmpty ? "No note has these words: \(w.about)." : count(h.count) + (h.count > 12 ? ", these first." : "."))
            }
        case "open":
            if ids.count == 1 { open(ids[0]); finish(t, "Here is \(name(ids[0])).") }
            else if ids.isEmpty { none() }
            else { t.rows = ids.prefix(12).map { Talk.Row(id: $0, title: name($0), why: nil) }; finish(t, "Which one?") }
        case "format": ids.isEmpty ? none() : form(ids, away, t)
        case "merge":
            if ids.isEmpty { none() } else if ids.count == 1 { t.rows = [Talk.Row(id: ids[0], title: name(ids[0]), why: nil)]; finish(t, "Only one note is about that, so there is nothing to combine.") } else { combine(ids, w.about, t) }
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
                var words = done.isEmpty ? (ids.count == 1 ? "This note has its marks. Nothing to add." : "All \(ids.count) notes have their marks. Nothing to add.") : ids.count == 1 ? "Formatted. Every word is as you typed it." : "\(count(done.count, "note", "notes")) of \(ids.count) got marks. Every word is as it was."
                if !refused.isEmpty { words += " Some lines of \(refused.joined(separator: " and ")) stay plain, because marks would have changed a word." }
                if !left.isEmpty { words += " \(left.joined(separator: " and ")) could not be written." }
                if away > 0 { words += " \(count(away)) still coming from iCloud \(away == 1 ? "was" : "were") left out." }
                finish(t, words, Deed(edits: done), changed: done.map { self.name($0.id) })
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
                finish(t, "\(count(w.left, "paragraph")) that stood twice \(w.left == 1 ? "is" : "are") out. The first of each stays.", Deed(edits: done), changed: [name(id)])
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
                if w.kind == "close" { close.append(w) } else { out.append((go, stay, (w.kind == "same" ? "says the same as " : "all of it stands in ") + name(stay))) }
            }
            close.removeAll { c in out.contains { $0.id == c.more || $0.id == c.less } }
            guard !out.isEmpty || !close.isEmpty else { finish(t, "No two notes say the same."); return }
            if !out.isEmpty {
                t.choices.append(Talk.Choice(question: "Which of these may go to the Trash?", options: out.map { (self.name($0.id), $0.why) }, many: true, go: "move to the trash") { [weak self] picked in
                    guard let self else { return }
                    let ids = picked.map { out[$0].id }
                    throwAway(ids, texts, for: Dictionary(uniqueKeysWithValues: picked.map { (out[$0].id, out[$0].stay) })) { [weak self] gone, names, left in
                        self?.finish(t, "\(self?.count(gone.count) ?? "") \(gone.count == 1 ? "is" : "are") in the Trash.\(left)", Deed(trashed: gone), changed: names)
                    }
                })
            }
            for c in close.prefix(3) {
                t.choices.append(Talk.Choice(question: "\(name(c.less)) and \(name(c.more)) are close", options: [("combine them into a new note", "\(c.share)% of the words of \(name(c.less)) stand in the other"), ("leave them", nil)], many: false, go: "") { [weak self] picked in
                    guard let self, picked == [0] else { self?.chat.show(t); return }
                    let n = Talk("combine \(name(c.more)) and \(name(c.less))")
                    chat.add(n)
                    combine([c.more, c.less], "", n)
                })
            }
            finish(t, out.isEmpty ? "No two notes say the same, but some are close." : "\(count(out.count)) \(out.count == 1 ? "stands" : "stand") in another one as a whole.")
    }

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
                let names = ids.map(name)
                var deed = Deed(made: [(new, w.text)], back: back)
                t.choices = [Talk.Choice(question: "And the \(ids.count) notes it was made of?", options: [("keep them", nil), ("move them to the trash", names.prefix(6).joined(separator: ", ") + (names.count > 6 ? " and \(names.count - 6) more" : ""))], many: false, go: "") { [weak self] picked in
                    guard let self, picked == [1] else { self?.chat.show(t); return }
                    throwAway(ids, texts.merging([new: w.text]) { $1 }, for: Dictionary(uniqueKeysWithValues: ids.map { ($0, new) })) { [weak self] gone, _, left in
                        deed.trashed = gone
                        self?.finish(t, t.answer + " \(gone.count == ids.count ? "The \(gone.count) old ones are" : "\(gone.count) of the old ones \(gone.count == 1 ? "is" : "are")") in the Trash.\(left)", deed, changed: names)
                    }
                }]
                finish(t, "\(count(ids.count)) are one now, with everything they said" + (w.left > 0 ? ", less \(count(w.left, "paragraph")) that stood twice." : "."), deed)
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
    private func throwAway(_ ids: [UInt32], _ was: [UInt32: String], for stay: [UInt32: UInt32], then: @escaping ([Store.Gone], [String], String) -> Void) {
        let all = Set(ids).union(stay.values)
        check(all.compactMap { id in was[id].map { (id, $0) } }) { [weak self] same in
            guard let self else { return }
            let safe = Set(Set(stay.values).filter { same.contains($0) && self.ready($0) })
            let go = ids.filter { id in same.contains(id) && stay[id].map(safe.contains) ?? false }
            let left = ids.filter { !go.contains($0) }.map(name), names = go.map(name)
            discard(go) { then($0, names, left.isEmpty ? "" : " \(left.joined(separator: " and ")) \(left.count == 1 ? "stays" : "stay"), because something was changed since.") }
        }
    }

    // MARK: Claude

    var mayClaude: Bool { get { UserDefaults.standard.bool(forKey: "claude") } set { UserDefaults.standard.set(newValue, forKey: "claude") } }

    /// Whether anything may leave this Mac is asked before it does.
    private func hand(_ t: Talk) {
        guard hasClaude else { finish(t, "That takes Claude Code, which is not on this Mac. Without it you can write things like:\n\n\(App.able)"); return }
        if mayClaude { send(t); return }
        t.choices = [Talk.Choice(question: "May Claude read your notes for this?", options: [("yes, from now on", "You can take this back in the Galley menu"), ("yes, this once", nil), ("no", nil)], many: false, go: "") { [weak self] picked in
            guard let self else { return }
            if picked == [2] { finish(t, "Nothing was sent."); return }
            if picked == [0] { mayClaude = true }
            t.answer = ""
            t.stage = .working
            t.choices = []
            send(t)
        }]
        finish(t, "This one is for Claude. It works on copies of your notes, so their text goes to Anthropic through Claude Code, on your own Claude account. What it changes can be undone.")
    }

    private func send(_ t: Talk) {
        t.step = "copying the notes"
        chat.show(t)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("galley-\(UUID().uuidString)", isDirectory: true)
        store.copies(to: work, keeps: { Secrets.named($0) || !Secrets.find($1).isEmpty }) { [weak self] copies in
            guard let self else { return }
            let kept = store.notes.values.filter { !$0.pending }.count - (copies?.count ?? 0)
            if copies != nil, kept > 0 { strip.say("\(kept) \(kept == 1 ? "note was" : "notes were") kept from Claude, because of what looks like a secret in \(kept == 1 ? "it" : "them").") }
            guard let copies else { t.answer = "The notes could not be copied."; t.stage = .failed; chat.show(t); return }
            let before = chat.talks.filter { $0 !== t && !$0.answer.isEmpty }.suffix(4).map { "They asked: \($0.words)\nThe answer: \($0.said)" }.joined(separator: "\n\n")
            let all = copies.sorted { $0.value.file < $1.value.file }.prefix(1500).map { "\($0.value.file) | \(self.name($0.key))\($0.key == self.now ? " | open now" : "")" }.joined(separator: "\n")
            let prompt = (before.isEmpty ? "" : "Before this:\n\(before)\n\n") + "The notes, as file | title:\n\(all)\n\nThe request: \(t.words)"
            var commands: [(String, String)] = []
            do {
                let c = try Claude(prompt, in: work) { [weak self] said in
                    guard let self else { return }
                    if case .end = said { running[work] = nil }
                    switch said {
                    case .step(let s): t.step = s; t.full = min(0.85, t.full + 0.06); chat.show(t)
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
                t.step = "thinking"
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
                let names = done.map { self.name($0.id) } + same.map(name)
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
                        finish(t, (t.answer.isEmpty ? "Done." : t.answer) + (left.isEmpty ? "" : "\n\nYou wrote on in \(left.joined(separator: " and ")) meanwhile, so that stays as you have it."), deed, changed: names + new.map(\.file))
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
                t.choices.append(Talk.Choice(question: p[0], options: p.dropFirst().map { ($0, nil) }, many: c == "pick", go: "go on") { [weak self] picked in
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
