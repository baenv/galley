import CryptoKit
import Foundation

/// The notes as files in one folder. All reading and writing happens on one queue, in order; the main thread
/// keeps a list to show. A file is never written over unless its present text is one we read or wrote
/// ourselves: anything else is first kept as a note of its own.
final class Store {
    struct Note { let id: UInt32; var name: String, changed: Date, pending: Bool }
    /// A note's text, with the print of the file it came from. A file that is not UTF-8 throughout is read as
    /// well as it goes, and `seen` is nil then: the first save keeps that file as it was.
    struct Text { let text: String, print: Data; var exact = true; var seen: Data? { exact ? print : nil } }
    enum Saved { case done(Data), empty, failed(String) }

    /// A note in the Trash: where it was, and where it lies.
    struct Gone { let id: UInt32, from: URL, to: URL }

    let folder: URL
    private(set) var notes: [UInt32: Note] = [:]
    /// The notes with the last changed first, but for those in `moved`.
    private var ranked: [UInt32] = [], moved: Set<UInt32> = []
    /// A note's file was given another name here: its number, the name and its text.
    var onNamed: ((UInt32, String, String) -> Void)?
    /// Notes whose text came or changed, and notes that went. Texts that only we changed are not told.
    var onTexts: (([(id: UInt32, file: String, text: Text)], [UInt32]) -> Void)?
    var onList: (() -> Void)?
    var onSay: ((String) -> Void)?

    static let kinds: Set<String> = ["md", "markdown", "txt"]
    private let work = DispatchQueue(label: "galley.files", qos: .userInitiated)
    private var watch: FSEventStreamRef?
    private var soon: DispatchWorkItem?

    // Only touched on the queue.
    private struct File { var url: URL?, size = -1, changed = Date.distantPast, inode: UInt64 = 0, print: Data?, wrote: Data?, pending = false; var shown: Note? }
    /// The files by note and by name.
    private final class Files {
        private(set) var all: [UInt32: File] = [:], named: [String: UInt32] = [:]
        private let lock = NSLock()
        subscript(id: UInt32) -> File? {
            get { all[id] }
            set {
                lock.lock(); defer { lock.unlock() }
                if let was = all[id]?.url?.lastPathComponent, was != newValue?.url?.lastPathComponent, named[was] == id { named[was] = nil }
                if let name = newValue?.url?.lastPathComponent { named[name] = id }
                all[id] = newValue
            }
        }
        /// For other threads than the queue's.
        func url(_ id: UInt32) -> URL? { lock.lock(); defer { lock.unlock() }; return all[id]?.url }
    }
    private let files = Files()
    private var last: UInt32 = 0
    /// Names in the folder that something happened to, and whether all of it has to be looked at.
    private var stirred: Set<String> = [], whole = false, begun = false

    /// The folder as the system names it when it tells of changes.
    private let real: String

    init(folder: URL) {
        self.folder = folder
        real = realpath(folder.path, nil).map { p in defer { Darwin.free(p) }; return String(cString: p) } ?? folder.path
        var me = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let told: FSEventStreamCallback = { _, info, n, paths, flags, _ in
            guard let info else { return }
            let names = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            // When too much happened at once, or to the folder itself, what is told is not all of it.
            let lost = names.count != n || (0..<n).contains { flags[$0] & UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped) != 0 }
            Unmanaged<Store>.fromOpaque(info).takeUnretainedValue().stir(names, lost)
        }
        watch = FSEventStreamCreate(nil, told, &me, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot))
        if let watch { FSEventStreamSetDispatchQueue(watch, work); FSEventStreamStart(watch) }
    }

    func close() {
        if let watch { FSEventStreamStop(watch); FSEventStreamInvalidate(watch); FSEventStreamRelease(watch) }
        watch = nil
        work.sync { soon?.cancel() }
    }

    // MARK: Asked from the main thread

    private func put(_ id: UInt32, _ n: Note?) { notes[id] = n; moved.insert(id) }

    /// All notes, the last changed first. Only those that moved since it was last asked are put in place anew.
    func order() -> [UInt32] {
        guard !moved.isEmpty else { return ranked }
        defer { moved = [] }
        func before(_ a: UInt32, _ b: UInt32) -> Bool { (notes[a]!.changed, a) > (notes[b]!.changed, b) }
        if moved.count > 8 + ranked.count / 100 {
            ranked = notes.values.map { ($0.changed.timeIntervalSinceReferenceDate, $0.id) }.sorted { $0 > $1 }.map(\.1)
            return ranked
        }
        ranked.removeAll { moved.contains($0) }
        for id in moved where notes[id] != nil {
            var low = 0, high = ranked.count
            while low < high { let mid = (low + high) / 2; if before(ranked[mid], id) { low = mid + 1 } else { high = mid } }
            ranked.insert(id, at: low)
        }
        return ranked
    }

    /// Starts from what was known of the files the last time, so that only those that changed are read.
    func start(from f: Facts) {
        // Only names that end in one of `kinds` get here, so what is after the last dot goes. A URL for each would take seconds.
        for (id, n) in f.notes { put(id, Note(id: id, name: n.name.lastIndex(of: ".").map { String(n.name[..<$0]) } ?? n.name, changed: n.changed, pending: false)) }
        let shown = notes
        work.async {
            self.last = max(self.last, f.last)
            for (id, n) in f.notes { self.files[id] = File(url: self.folder.appendingPathComponent(n.name), size: n.size, changed: n.changed, inode: n.inode, print: n.print, shown: shown[id]) }
        }
    }

    /// What is known of the files now.
    func facts() -> Facts {
        work.sync {
            var f = Facts(folder: folder.path, last: last)
            for (id, n) in files.all { if let u = n.url, let p = n.print, !n.pending { f.notes[id] = Facts.Note(name: u.lastPathComponent, size: n.size, changed: n.changed, inode: n.inode, print: p) } }
            return f
        }
    }

    /// The text of a note as it is on disk, for any thread. It does not wait for what is being written.
    func peek(_ id: UInt32) -> String? { files.url(id).flatMap(peek) }
    private func peek(_ u: URL) -> String? { (try? Data(contentsOf: u)).map { String(decoding: $0, as: UTF8.self) } }

    /// Looks at the folder now, and from now on whenever something in it changes. Not before the notes that are known
    /// have their numbers back, or others would be given the same ones.
    func look(then: (() -> Void)? = nil) { work.async { self.begun = true; self.scan(); if let then { DispatchQueue.main.async(execute: then) } } }

    func read(_ id: UInt32, then: @escaping (Text?) -> Void) {
        work.async {
            guard let u = self.files[id]?.url else { DispatchQueue.main.async { then(nil) }; return }
            let t = self.load(u)
            if let t {
                // A change from outside that was met here first is told as the scan would tell it.
                if let f = self.files[id], t.print != f.print {
                    let file = Store.stem(u)
                    DispatchQueue.main.async { self.onTexts?([(id, file, t)], []) }
                    self.files[id]?.wrote = nil
                }
                self.files[id]?.print = t.print
            }
            DispatchQueue.main.async { then(t) }
        }
    }

    struct Copy { let file: String, text: String }
    /// Copies every note that is here into a new folder, as Markdown, and tells what each copy is called.
    /// Notes that `keeps` says yes to stay out of it.
    func copies(to dir: URL, only: Set<UInt32>? = nil, keeps: @escaping (_ name: String, _ text: String) -> Bool = { _, _ in false }, then: @escaping ([UInt32: Copy]?) -> Void) {
        work.async {
            let all = self.files.all.compactMap { id, f in f.pending || !(only?.contains(id) ?? true) ? nil : f.url.flatMap { u in self.load(u).map { (id, Store.stem(u), $0.text) } } }
            // Looking through the texts holds up no save.
            DispatchQueue.global(qos: .userInitiated).async {
            var out: [UInt32: Copy] = [:], taken: Set<String> = []
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for (id, stem, text) in all where !keeps(stem, text) {
                    var name = stem + ".md", n = 1
                    while !taken.insert(name.lowercased()).inserted { n += 1; name = "\(stem) \(n).md" }
                    try text.write(to: dir.appendingPathComponent(name), atomically: false, encoding: .utf8)
                    out[id] = Copy(file: name, text: text)
                }
            } catch { out = [:]; DispatchQueue.main.async { then(nil) }; return }
            DispatchQueue.main.async { then(out) }
            }
        }
    }

    /// Which notes `copies` would copy, and which it would keep back.
    func count(keeps: @escaping (_ name: String, _ text: String) -> Bool, then: @escaping (_ sent: Set<UInt32>, _ held: [UInt32]) -> Void) {
        work.async {
            let all = self.files.all.compactMap { id, f in f.pending ? nil : f.url.flatMap { u in self.load(u).map { (id, Store.stem(u), $0.text) } } }
            DispatchQueue.global(qos: .userInitiated).async {
                let held = all.filter { keeps($0.1, $0.2) }.map(\.0).sorted()
                let sent = Set(all.map(\.0)).subtracting(held)
                DispatchQueue.main.async { then(sent, held) }
            }
        }
    }

    /// A new note. It gets a file once it has a word in it.
    @discardableResult func add(_ known: (UInt32) -> Void = { _ in }) -> UInt32 {
        let id = work.sync { () -> UInt32 in last += 1; files[last] = File(); return last }
        put(id, Note(id: id, name: "Untitled", changed: Date(), pending: false))
        known(id)
        onList?()
        return id
    }

    /// Writes a note's text. `seen` is the print of the file the text goes on from.
    func save(_ id: UInt32, _ text: String, seen: Data?, name: String? = nil, then: @escaping (Saved) -> Void) {
        if var n = notes[id] { n.changed = Date(); put(id, n) }
        work.async { let s = self.write(id, text, seen, name); DispatchQueue.main.async { then(s) } }
    }

    /// The same, but waits until it is on disk: for when the app quits.
    func saveNow(_ id: UInt32, _ text: String, seen: Data?, name: String?) -> Saved { work.sync { write(id, text, seen, name) } }

    /// Renames a note's file.
    func rename(_ id: UInt32, _ name: String) { work.async { self.move(id, name) } }

    /// Forgets a new note that never got a word.
    func forget(_ id: UInt32) {
        put(id, nil)
        work.async { if self.files[id]?.url == nil { self.files[id] = nil } }
        onList?()
    }

    /// Moves a note to the Trash. Answers where it lies there and where it was, so that it can be put back.
    func trash(_ id: UInt32, then: @escaping (Gone?) -> Void) {
        work.async {
            var lies: NSURL?
            var was: URL?
            do {
                if let u = self.files[id]?.url { was = u; try FileManager.default.trashItem(at: u, resultingItemURL: &lies) }
                self.files[id] = nil
            } catch { self.say("This note could not be moved to the Trash: \(error.localizedDescription)"); DispatchQueue.main.async { then(nil) }; return }
            DispatchQueue.main.async {
                self.put(id, nil)
                self.onTexts?([], [id])
                self.onList?()
                then(was.flatMap { w in (lies as URL?).map { Gone(id: id, from: w, to: $0) } })
            }
        }
    }

    /// Puts a note back as the same note, so that what was done to it before can still be undone.
    func putBack(_ t: Gone, then: @escaping () -> Void) {
        work.async {
            do {
                let u = self.free(t.from.deletingPathExtension().lastPathComponent, t.from.pathExtension)
                try FileManager.default.moveItem(at: t.to, to: u)
                if self.files[t.id] == nil { self.files[t.id] = File(url: u) }
            }
            catch { self.say("The note could not be put back: \(error.localizedDescription)") }
            self.scan()
            DispatchQueue.main.async(execute: then)
        }
    }

    /// A file that is to go from `old` to `new`; nil is no file.
    struct Change { let path: String, old: Data?, new: Data? }

    /// Takes in what came from another Mac, and waits until it is on disk. Where the file is no longer as `old`,
    /// both are kept. False when something could not be written. Not to be called on the main thread.
    func take(_ changes: [Change]) -> Bool {
        work.sync {
            var good = true
            // A name that only changed its case is one file here, and not one that went and one that came.
            var gone: [String: Change] = [:]
            for c in changes where c.new == nil { gone[Store.fold(c.path)] = c }
            var came: Set<String> = []
            for c in changes where c.new != nil { came.insert(Store.fold(c.path)) }
            for c in changes {
                if c.new == nil, came.contains(Store.fold(c.path)) { continue }
                var c = c
                if c.old == nil, let was = gone[Store.fold(c.path)] { c = Change(path: c.path, old: was.old, new: c.new); recase(was.path, c.path) }
                let u = folder.appendingPathComponent(c.path)
                let barred = coordinate(writing: u) { u in
                    do {
                        let there = FileManager.default.fileExists(atPath: u.path) ? try Data(contentsOf: u) : nil
                        if there == c.new { return }
                        guard let new = c.new else {
                            // Somebody threw it away elsewhere. What was changed here since stays.
                            if there == c.old { try FileManager.default.trashItem(at: u, resultingItemURL: nil) }
                            return
                        }
                        if there == nil || there == c.old {
                            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try new.write(to: u, options: .atomic)
                            return
                        }
                        // The same version may have been kept the last time already.
                        let dir = u.deletingLastPathComponent(), stem = Store.stem(u) + " ("
                        for f in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where Store.stem(f).hasPrefix(stem) { if try Data(contentsOf: f) == new { return } }
                        try new.write(to: Store.unused(dir, Store.stem(u) + " (other Mac)", u.pathExtension), options: .withoutOverwriting)
                        say("\(Store.stem(u)) was changed on two Macs. The other version is kept beside it.")
                    } catch { good = false }
                }
                if barred != nil { good = false }
            }
            scan()
            return good
        }
    }

    private func recase(_ was: String, _ name: String) {
        let from = folder.appendingPathComponent(was), to = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: from.path) else { return }
        try? FileManager.default.moveItem(at: from, to: to)
    }

    /// Waits until everything asked for so far is done.
    func settle() { work.sync {} }

    func url(_ id: UInt32) -> URL? { work.sync { files[id]?.url } }

    /// Copies a picture into the folder of pictures and answers the name a note calls it by.
    func picture(_ data: Data, _ name: String, _ ext: String) throws -> String {
        let to = folder.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        // Spaces and brackets would end the name inside a note.
        let clean = String(name.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" }.prefix(60))
        let u = Store.unused(to, clean.isEmpty ? "picture" : clean, ext)
        try data.write(to: u, options: .withoutOverwriting)
        return "images/" + u.lastPathComponent
    }

    // MARK: On the queue

    /// Something in the folder changed: look once things are quiet.
    private func stir(_ paths: [String], _ lost: Bool) {
        if lost { whole = true }
        for p in paths {
            guard p.hasPrefix(real) else { whole = true; continue }
            let name = p.dropFirst(real.count + 1)
            // Pictures and the like are no notes.
            if !name.contains("/"), Store.isNote(name) { stirred.insert(String(name)) }
        }
        guard whole || !stirred.isEmpty else { return }
        soon?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            scan(whole ? nil : stirred)
        }
        soon = w
        work.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    /// Looks at the whole folder, or at some names in it.
    private func scan(_ only: Set<String>? = nil) {
        guard begun else { return }
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey]
        // Asking iCloud about a file takes far longer than looking at it, so it is asked only in its own folder.
        let cloud = (try? folder.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true || folder == Place.inCloud
        var all: [String]
        if let only {
            // A name whose case has changed still finds the file, which goes by the name it has now.
            all = only.map { n in var u = folder.appendingPathComponent(n); u.removeAllCachedResourceValues(); return (try? u.resourceValues(forKeys: [.nameKey]))?.name ?? n }
        } else {
            // A folder that cannot be read says nothing about its notes, so none are dropped.
            guard let l = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { say("The folder of notes cannot be read: \(folder.path)"); return }
            all = l
            whole = false
        }
        stirred = []
        var gone = Set(only.map { ($0.union(all)).compactMap { files.named[$0] } } ?? Array(files.named.values))
        if only != nil { all = Array(Set(all)) }
        all = all.filter { Store.isNote($0) }
        var looks = [Look?](repeating: nil, count: all.count)
        looks.withUnsafeMutableBufferPointer { l in
            nonisolated(unsafe) let l = l
            let part = 512
            DispatchQueue.concurrentPerform(iterations: (all.count + part - 1) / part) { k in for i in k * part..<min(all.count, (k + 1) * part) { l[i] = Look(folder.path + "/" + all[i]) } }
        }
        var found: [(name: String, look: Look)] = []
        for (n, l) in zip(all, looks) { if let l { found.append((n, l)); if let id = files.named[n] { gone.remove(id) } } }
        var moved: [UInt64: UInt32] = [:]
        for id in gone { if let i = files[id]?.inode, i != 0 { moved[i] = id } }
        var read: [(id: UInt32, url: URL, size: Int, changed: Date, inode: UInt64, named: Bool, plain: Bool)] = [], looked: [UInt32] = []
        for (name, look) in found {
            var id = files.named[name] ?? 0
            let inode = look.inode
            // The same file under another name is the same note.
            if id == 0, let was = moved.removeValue(forKey: inode) { id = was; gone.remove(was) }
            if id == 0 { last += 1; id = last }
            looked.append(id)
            var f = files[id] ?? File()
            let named = f.url?.lastPathComponent == name
            let same = f.size == look.size && f.changed == look.changed && f.inode == inode && f.print != nil && named
            // Nothing happened to nearly all of them.
            if same, !cloud, !f.pending, f.shown != nil { continue }
            var u = folder.appendingPathComponent(name)
            u.removeAllCachedResourceValues()
            f.url = u
            let v = cloud ? (try? u.resourceValues(forKeys: keys)) ?? URLResourceValues() : URLResourceValues()
            f.pending = v.isUbiquitousItem == true && v.ubiquitousItemDownloadingStatus == .notDownloaded
            if f.pending { try? FileManager.default.startDownloadingUbiquitousItem(at: u) }
            else {
                if v.ubiquitousItemHasUnresolvedConflicts == true { part(u) }
                if !same { read.append((id, u, look.size, look.changed, inode, named, v.isUbiquitousItem != true)) }
            }
            files[id] = f
        }
        for id in gone { files[id] = nil }
        // Many at once, and told in parts: a big folder is not held in memory as a whole.
        while !read.isEmpty {
            let now = Array(read.prefix(1024))
            read.removeFirst(now.count)
            var texts = [Text?](repeating: nil, count: now.count)
            texts.withUnsafeMutableBufferPointer { t in
                nonisolated(unsafe) let t = t
                DispatchQueue.concurrentPerform(iterations: now.count) { i in t[i] = now[i].plain ? (try? Data(contentsOf: now[i].url)).flatMap(Store.text) : self.load(now[i].url) }
            }
            var told: [(id: UInt32, file: String, text: Text)] = []
            for (r, t) in zip(now, texts) {
                guard let t, var f = files[r.id] else { continue }
                if t.print != f.print { f.wrote = nil }
                if t.print != f.print || !r.named { told.append((r.id, Store.stem(r.url), t)) }
                (f.size, f.changed, f.inode, f.print) = (r.size, r.changed, r.inode, t.print)
                files[r.id] = f
            }
            if !told.isEmpty { let told = told; DispatchQueue.main.async { self.onTexts?(told, []) } }
        }
        var list: [Note] = []
        for id in looked {
            guard var f = files[id], let u = f.url else { continue }
            let n = Note(id: id, name: Store.stem(u), changed: f.changed, pending: f.pending)
            if let w = f.shown, w.name == n.name, w.changed == n.changed, w.pending == n.pending { continue }
            f.shown = n
            files[id] = f
            list.append(n)
        }
        let away = Array(gone), new = list
        DispatchQueue.main.async { [self] in
            for id in away { put(id, nil) }
            for n in new { put(n.id, n) }
            if !away.isEmpty { onTexts?([], away) }
            if only == nil || !away.isEmpty || !new.isEmpty { onList?() }
        }
    }

    private func load(_ u: URL) -> Text? {
        var out: Text?
        coordinate(reading: u) { u in
            guard let d = try? Data(contentsOf: u) else { return }
            out = Store.text(d)
        }
        return out
    }

    private static func text(_ d: Data) -> Text? {
        if let s = String(data: d, encoding: .utf8) { return Text(text: s, print: print(d)) }
        var s: NSString?
        guard NSString.stringEncoding(for: d, encodingOptions: nil, convertedString: &s, usedLossyConversion: nil) != 0, let s else { return nil }
        return Text(text: s as String, print: print(d), exact: false)
    }

    private func write(_ id: UInt32, _ text: String, _ seen: Data?, _ name: String?) -> Saved {
        var f = files[id] ?? File()
        let new = Data(text.utf8), print = Store.print(new)
        if f.url == nil {
            if text.allSatisfy(\.isWhitespace) { return .empty }
            f.url = free("Untitled", "md")
        }
        let u = f.url!
        var failed: String?
        let barred = coordinate(writing: u) { u in
            do {
                if FileManager.default.fileExists(atPath: u.path) {
                    let there = try Data(contentsOf: u), was = Store.print(there)
                    if was == print { return }
                    if was != seen && was != f.wrote {
                        // Somebody else wrote here since we read it. Their text is kept before ours goes in.
                        let kept = try self.keep(there, u, "other version")
                        self.say("\(Store.stem(u)) was also changed outside Galley. That version is kept as \(Store.stem(kept)).")
                    }
                    let dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: u, create: true)
                    let tmp = dir.appendingPathComponent(u.lastPathComponent)
                    try new.write(to: tmp)
                    _ = try FileManager.default.replaceItemAt(u, withItemAt: tmp)
                    try? FileManager.default.removeItem(at: dir)
                } else { try new.write(to: u, options: .atomic) }
            } catch { failed = error.localizedDescription }
        }
        if let failed = failed ?? barred { return .failed(failed) }
        f.wrote = print
        f.print = print
        mark(&f)
        files[id] = f
        if let name { move(id, name) } else { tell(id) }
        return .done(print)
    }

    /// Notes how the file looks now, so that a scan does not take our own writing for news.
    private func mark(_ f: inout File) {
        guard let u = f.url, let l = Look(u.path) else { return }
        (f.size, f.changed, f.inode) = (l.size, l.changed, l.inode)
    }

    /// How a file looks from outside. Nil when there is none, or when it is a folder or the like.
    private struct Look {
        let size: Int, changed: Date, inode: UInt64
        init?(_ path: String) {
            var s = stat()
            guard lstat(path, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { return nil }
            (size, inode) = (Int(s.st_size), UInt64(s.st_ino))
            changed = Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec) + Double(s.st_mtimespec.tv_nsec) / 1e9)
        }
    }
    private static func isNote(_ name: some StringProtocol) -> Bool { !name.hasPrefix(".") && name.lastIndex(of: ".").map { kinds.contains(name[$0...].dropFirst().lowercased()) } ?? false }

    private func move(_ id: UInt32, _ name: String) {
        guard var f = files[id], let from = f.url else { return }
        let clean = Store.clean(name)
        guard !clean.isEmpty, clean != Store.stem(from) else { tell(id); return }
        // A change of case alone is the same file on most disks.
        let to = clean.lowercased() == Store.stem(from).lowercased() ? folder.appendingPathComponent(clean).appendingPathExtension(from.pathExtension) : free(clean, from.pathExtension)
        var problem: NSError?
        NSFileCoordinator().coordinate(writingItemAt: from, options: .forMoving, writingItemAt: to, options: .forReplacing, error: &problem) { a, b in
            do { try FileManager.default.moveItem(at: a, to: b); f.url = to; if let t = peek(to) { DispatchQueue.main.async { self.onNamed?(id, Store.stem(to), t) } } } catch { say("\(Store.stem(from)) could not be renamed: \(error.localizedDescription)") }
        }
        files[id] = f
        tell(id)
    }

    private func tell(_ id: UInt32) {
        guard let f = files[id], let u = f.url else { return }
        files[id]?.shown = nil
        DispatchQueue.main.async { self.put(id, Note(id: id, name: Store.stem(u), changed: f.changed, pending: false)); self.onList?() }
    }

    /// Turns each version iCloud could not merge into a note of its own.
    private func part(_ u: URL) {
        for v in NSFileVersion.unresolvedConflictVersionsOfItem(at: u) ?? [] {
            guard let d = try? Data(contentsOf: v.url) else { continue }
            do {
                if (try? Data(contentsOf: u)) != d {
                    let kept = try keep(d, u, v.localizedNameOfSavingComputer.map { "from \($0)" } ?? "other version", v.modificationDate)
                    say("\(Store.stem(u)) was changed in two places. The other version is kept as \(Store.stem(kept)).")
                }
                // Only what is safely in the folder is taken off iCloud's list.
                v.isResolved = true
                try? v.remove()
            } catch { say("A second version of \(Store.stem(u)) could not be kept: \(error.localizedDescription)") }
        }
    }

    private func keep(_ d: Data, _ u: URL, _ why: String, _ when: Date? = nil) throws -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM HH.mm"
        let to = free("\(Store.stem(u)) (\(Store.clean(why)), \(f.string(from: when ?? Date())))", u.pathExtension)
        try d.write(to: to, options: .withoutOverwriting)
        return to
    }

    private func free(_ name: String, _ ext: String) -> URL { Store.unused(folder, name, ext) }

    private func coordinate(reading u: URL, _ use: (URL) -> Void) {
        var problem: NSError?
        NSFileCoordinator().coordinate(readingItemAt: u, options: .withoutChanges, error: &problem, byAccessor: use)
    }

    /// Answers why the file could not be had, when it could not.
    private func coordinate(writing u: URL, _ use: (URL) -> Void) -> String? {
        var problem: NSError?
        NSFileCoordinator().coordinate(writingItemAt: u, options: .forReplacing, error: &problem, byAccessor: use)
        return problem?.localizedDescription
    }

    private func say(_ words: String) { DispatchQueue.main.async { self.onSay?(words) } }

    // MARK: Names

    static func print(_ d: Data) -> Data { Data(SHA256.hash(data: d)) }
    /// The same for two names that are one file on most Macs.
    static func fold(_ path: String) -> String { path.precomposedStringWithCanonicalMapping.lowercased() }
    static func stem(_ u: URL) -> String { u.deletingPathExtension().lastPathComponent }

    /// A title as the name of a file.
    static func clean(_ title: String) -> String {
        let s = title.map { "/:\\\n\r\t".contains($0) ? "-" : $0 }
        return String(String(s).trimmingCharacters(in: CharacterSet(charactersIn: " .")).prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    static func isUntitled(_ name: String) -> Bool { name == "Untitled" || name.hasPrefix("Untitled ") && name.dropFirst(9).allSatisfy(\.isNumber) }

    static func unused(_ folder: URL, _ name: String, _ ext: String) -> URL {
        var n = 1
        while true {
            let u = folder.appendingPathComponent(n == 1 ? name : "\(name) \(n)").appendingPathExtension(ext)
            if !FileManager.default.fileExists(atPath: u.path) { return u }
            n += 1
        }
    }
}

/// What was known of the files when their texts were taken in.
struct Facts {
    struct Note { var name: String, size: Int, changed: Date, inode: UInt64, print: Data }
    var folder = "", last: UInt32 = 0, notes: [UInt32: Note] = [:]
}

/// Where notes live: in iCloud Drive when this Mac has it, or in the home folder until it does.
enum Place {
    case cloud, here, given
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let drive = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
    static let inCloud = drive.appendingPathComponent("Galley", isDirectory: true)
    static let onMac = home.appendingPathComponent("Galley", isDirectory: true)

    static var hasCloud: Bool { FileManager.default.fileExists(atPath: drive.path) }

    static func find() -> (Place, URL) {
        if let p = ProcessInfo.processInfo.environment["GALLEY_FOLDER"] { return (.given, URL(fileURLWithPath: p, isDirectory: true)) }
        // Notes that are still on this Mac stay the ones shown until they are moved.
        if hasCloud, holds(inCloud) || !holds(onMac) { return (.cloud, inCloud) }
        return (.here, onMac)
    }

    static func holds(_ folder: URL) -> Bool { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).contains { Store.kinds.contains(($0 as NSString).pathExtension.lowercased()) } }

    /// Moves everything from one folder to another. Nothing is written over; what cannot move stays.
    static func move(from: URL, to: URL) throws {
        let f = FileManager.default
        try f.createDirectory(at: to, withIntermediateDirectories: true)
        for u in try f.contentsOfDirectory(at: from, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            let there = to.appendingPathComponent(u.lastPathComponent)
            if try u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true, f.fileExists(atPath: there.path) { try move(from: u, to: there); continue }
            try f.moveItem(at: u, to: Store.unused(to, u.deletingPathExtension().lastPathComponent, u.pathExtension))
        }
    }
}
