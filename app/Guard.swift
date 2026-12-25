import AppKit

/// Backing up, and what must not get into it.
extension App {
    /// Starts a backup for the folder the notes are in now.
    func lookAfter() {
        backup = Backup.place.map { [store] in Backup(folder: store.folder, home: $0, before: store.folder == Place.inCloud ? Place.onMac : nil) { store.take($0) } }
        backup?.onStatus = { [weak self] _ in self?.showPlace() }
    }

    func placePressed() {
        guard let backup else { folder(nil); return }
        let s = backup.status
        guard s.linked else { setUpBackup(nil); return }
        if let why = s.problem { strip.say("The backup is waiting: \(why)", ("try now", { [weak self] in self?.backUp(nil) })); return }
        guard let (file, why) = s.held.min(by: { $0.key < $1.key }) else { backUp(nil); return }
        let name = (file as NSString).deletingPathExtension
        guard let n = store.notes.values.first(where: { $0.name == name }), store.url(n.id)?.lastPathComponent == file else { strip.say("\(file) is not backed up: \(why)."); return }
        open(n.id)
        settled(on: n.id) { [weak self] in
            guard let self else { return }
            strip.say("\(name) is not backed up: \(why).")
            lookForSecrets(again: true)
        }
    }

    /// Goes on once a note's text is on the page.
    func settled(on id: UInt32, _ tries: Int = 100, _ then: @escaping () -> Void) {
        if now == id, editor.isEditable { then(); return }
        guard tries > 0, now == id else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in self?.settled(on: id, tries - 1, then) }
    }

    @objc func backUp(_ s: Any?) {
        save()
        store.settle()
        backup?.sync { [weak self] in
            guard let self, let b = backup?.status else { return }
            strip.say(b.problem.map { "The backup is waiting: \($0)" } ?? (b.held.isEmpty ? "All notes are backed up." : "Backed up, but for \(b.held.count) that may hold a secret or \(b.held.count == 1 ? "is" : "are") too large."))
        }
    }

    @objc func moveNotes(_ s: Any?) { moveToCloud() }

    @objc func setUpBackup(_ s: Any?) {
        guard let backup, window.attachedSheet == nil else { return }
        let pane = Setup(), sheet = Sheeted(contentRect: NSRect(origin: .zero, size: Setup.size), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.contentView = pane
        sheet.backgroundColor = Ink.ground
        sheet.isReleasedWhenClosed = false
        pane.onLink = { [weak self] address, then in
            self?.save()
            backup.link(address, then: then)
        }
        pane.onStop = { backup.halt() }
        pane.onEnd = { [weak self, weak sheet] done in
            guard let self, let sheet else { return }
            window.endSheet(sheet)
            if done { strip.say("Your notes are backed up. It goes on by itself from here.") }
        }
        window.beginSheet(sheet)
        pane.start()
    }

    /// A window without a title that can still be typed into.
    private final class Sheeted: NSWindow { override var canBecomeKey: Bool { true } }

    // MARK: Secrets

    /// Offers to put away what looks like a secret in the open note. The search runs beside the typing.
    func lookForSecrets(again: Bool = false) {
        guard let id = now else { return }
        let text = editor.string
        if again { left = [] }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = Secrets.find(text)
            DispatchQueue.main.async {
                guard let self, self.now == id, self.editor.string == text else { return }
                self.offer(found)
            }
        }
    }

    private func offer(_ found: [Secrets.Found]) {
        let open = found.filter { !left.contains(editor.text.substring(with: $0.range)) }
        editor.flag(open.map { editor.text.substring(with: $0.range) })
        guard let f = open.first else { strip.over(.secret); return }
        let words = editor.text.substring(with: f.range)
        strip.ask(.secret, "\(Secrets.hint(words)) looks like a secret\(open.count > 1 ? ", and \(open.count - 1) more" : ""). Keep it in the Keychain of this Mac, with only a name left in the note? Until you decide, the note goes to no git backup and not to Claude. \(open.count > 1 ? "What is not a secret does not hold it back." : "If it is not a secret, the note may go to both.")", [
            ("keep it in keychain", { [weak self] in
                guard let self else { return }
                // Where it was found, and not where the same letters are part of something else.
                if let r = Secrets.find(editor.string).map(\.range).first(where: { self.editor.text.substring(with: $0) == words }) { putAway(r, f.name) } else { lookForSecrets() }
            }),
            ("not a secret", { [weak self] in
                guard let self else { return }
                Secrets.allow(words)
                lookForSecrets()
                backup?.touch()
                strip.say("\(Secrets.hint(words)) counts as plain text from now on, for the backup and for Claude too.", ("undo", { [weak self] in Secrets.deny(words); self?.lookForSecrets(); self?.backup?.touch() }))
            }),
            // It is offered again when the app is opened the next time, and from the side when the backup is held up.
            ("decide later", { [weak self] in
                guard let self else { return }
                left.insert(words)
                lookForSecrets()
                if open.count == 1 { strip.say("Until you decide, this note goes to no git backup and not to Claude. Galley asks again when you open the note after a restart.") }
            })])
    }

    @objc func hideSelection(_ s: Any?) {
        let r = editor.selectedRange()
        guard now != nil, r.length > 0 else { return }
        putAway(r, "secret")
    }

    /// Keeps the letters in the Keychain, and leaves their name in the note wherever they stood.
    func putAway(_ r: NSRange, _ kind: String) {
        let words = editor.text.substring(with: r)
        guard !words.allSatisfy(\.isWhitespace), !words.contains("{{secret:") else { return }
        let name = Secrets.name(kind, in: Secrets.lends(facts.title, to: words) ? facts.title : "")
        if let why = safe.keep(name, words) { strip.say("The Keychain did not take it, so the note is as it was: \(why)"); return }
        guard safe.read(name) == words else { strip.say("The Keychain did not give it back, so the note is as it was."); return }
        let places = Secrets.places(of: words, chosen: r, in: editor.string)
        editor.steady { for at in places.reversed() { editor.put(Secrets.mark(name), in: at, name: "Hide Secret") } }
        // Another secret of this note may be named after the title, with these letters in it.
        for other in Secrets.names(in: editor.string) where other != name && !Secrets.lends(other, to: words) {
            guard let it = safe.read(other) else { continue }
            let new = Secrets.name("secret")
            guard safe.keep(new, it) == nil, safe.read(new) == it else { continue }
            editor.steady { while case let r = editor.text.range(of: Secrets.mark(other)), r.location != NSNotFound { editor.put(Secrets.mark(new), in: r, name: "Hide Secret") } }
        }
        // The name of the file is made of the title, and the secret may have stood there.
        nameAfterTitle()
        // A name that does not come from the title is only rid of the secret.
        var old: String?
        if let id = now, let was = store.notes[id]?.name, fileName() == nil {
            let holes = Secrets.places(of: Store.clean(words), chosen: NSRange(location: 0, length: 0), in: was).filter { $0.length > 0 }
            let new = holes.reversed().reduce(was) { ($0 as NSString).replacingCharacters(in: $1, with: name) }
            if new != was { old = was; dirty = true; save(name: new) }
        }
        // And when it did not, the note is still written now, and not only once the typing pauses.
        save()
        guard let id = now else { return }
        strip.say("It is in the Keychain of this Mac now. The note only holds its name\(places.count > 1 ? ", in \(places.count) places" : ""). Press the name to copy or see it.", ("undo", { [weak self, old] in self?.bringOut(name, words, id, old) }), about: .kept)
        guard let file = store.url(id)?.lastPathComponent else { return }
        backup?.knew(words, in: file) { [weak self] yes in
            if yes { self?.strip.say("An earlier version of this note, with the secret in it, is in the backup already and stays in its history. Change that password or key where it is used.") }
        }
        lookForSecrets()
    }

    /// Puts the letters back where their name stands. They stay in the Keychain as well, where nobody has to look for them.
    private func bringOut(_ name: String, _ words: String, _ id: UInt32, _ old: String?) {
        guard now == id, editor.isEditable else { return }
        left.insert(words)
        editor.steady {
            while true {
                let r = editor.text.range(of: Secrets.mark(name))
                guard r.location != NSNotFound else { break }
                editor.put(words, in: r, name: "Show Secret")
            }
        }
        if let old, store.notes[id]?.name.contains(name) ?? false { dirty = true; save(name: old) } else { save() }
        lookForSecrets()
    }

    /// What can be done with a secret whose name was pressed.
    func showSecret(_ name: String) {
        guard let words = safe.read(name) else {
            let b = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            strip.say("\(name) is not in the Keychain of this Mac. Copy its letters from where you have them, then keep them here.", b.isEmpty ? nil : ("keep the clipboard", { [weak self] in
                guard let self else { return }
                strip.say(safe.keep(name, b).map { "The Keychain did not take it: \($0)" } ?? "\(name) is in the Keychain of this Mac now.")
            }))
            return
        }
        strip.say("\(name) is in the Keychain. A copy leaves the clipboard after a minute.", ("copy it", { [weak self] in Secrets.copy(words); self?.strip.say("Copied for a minute.") }), or: ("show it", { [weak self] in self?.strip.say(words) }))
    }
}
