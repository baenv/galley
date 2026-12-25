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
    private func settled(on id: UInt32, _ tries: Int = 100, _ then: @escaping () -> Void) {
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
        guard let backup else { return }
        let q = NSAlert()
        q.messageText = "Back up to a git repository of yours"
        q.informativeText = "Make an empty, private repository, on GitHub for example, and give its SSH address. All notes and their pictures are sent there every hour and when Galley quits. Whoever can read the repository can read your notes. A note that seems to hold a password or a key is not sent."
        let box = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        box.placeholderString = "git@github.com:you/notes.git"
        q.accessoryView = box
        q.addButton(withTitle: "Back Up"); q.addButton(withTitle: "Cancel")
        q.window.initialFirstResponder = box
        q.beginSheetModal(for: window) { [weak self] r in
            guard r == .alertFirstButtonReturn, let self else { return }
            strip.say("Backing up for the first time.")
            save()
            backup.link(box.stringValue) { [weak self] why in self?.strip.say(why.map { "Nothing was set up: \($0)" } ?? "Your notes are backed up. It goes on by itself from here.") }
        }
    }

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
        guard let f = found.first(where: { !left.contains(editor.text.substring(with: $0.range)) }) else { strip.over(.secret); return }
        let words = editor.text.substring(with: f.range)
        strip.say("\(Secrets.hint(words)) looks like a secret. Until it is put away, this note is not backed up.", ("keep it in keychain", { [weak self] in
            guard let self else { return }
            let r = editor.text.range(of: words)
            if r.location != NSNotFound { putAway(r, f.name) }
        }), or: ("not a secret", { [weak self] in
            Secrets.allow(words)
            self?.lookForSecrets()
            self?.backup?.touch()
        }), about: .secret)
        // It is offered once, and again from the side when the backup is held up.
        left.insert(words)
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
        let name = Secrets.name(kind)
        if let why = safe.keep(name, words) { strip.say("The Keychain did not take it, so the note is as it was: \(why)"); return }
        guard safe.read(name) == words else { strip.say("The Keychain did not give it back, so the note is as it was."); return }
        let places = Secrets.places(of: words, chosen: r, in: editor.string)
        editor.steady { for at in places.reversed() { editor.put(Secrets.mark(name), in: at, name: "Hide Secret") } }
        // The name of the file is made of the title, and the secret may have stood there.
        nameAfterTitle()
        // A name that does not come from the title is only rid of the secret.
        if let id = now, let was = store.notes[id]?.name, fileName() == nil {
            let holes = Secrets.places(of: Store.clean(words), chosen: NSRange(location: 0, length: 0), in: was).filter { $0.length > 0 }
            let new = holes.reversed().reduce(was) { ($0 as NSString).replacingCharacters(in: $1, with: name) }
            if new != was { dirty = true; save(name: new) }
        }
        // And when it did not, the note is still written now, and not only once the typing pauses.
        save()
        strip.say("It is in the Keychain of this Mac now, as \(name). The note only holds the name\(places.count > 1 ? ", in \(places.count) places" : "").")
        guard let id = now, let file = store.url(id)?.lastPathComponent else { return }
        backup?.knew(words, in: file) { [weak self] yes in
            if yes { self?.strip.say("An earlier version of this note, with the secret in it, is in the backup already and stays in its history. Change that password or key where it is used.") }
        }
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
