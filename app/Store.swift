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
    /// Notes whose text came or changed, and notes that went. Texts that only we changed are not told.
    var onTexts: (([(id: UInt32, file: String, text: Text)], [UInt32]) -> Void)?
    var onList: (() -> Void)?
    var onSay: ((String) -> Void)?

    static let kinds: Set<String> = ["md", "markdown", "txt"]
    private let work = DispatchQueue(label: "galley.files", qos: .userInitiated)
    private var watch: FSEventStreamRef?
    private var soon: DispatchWorkItem?

    // Only touched on the queue.
    private struct File { var url: URL?, size = -1, changed = Date.distantPast, inode: UInt64 = 0, print: Data?, wrote: Data?, pending = false }
    private var files: [UInt32: File] = [:]
    private var last: UInt32 = 0

    init(folder: URL) {
        self.folder = folder
        var me = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let told: FSEventStreamCallback = { _, info, _, _, _, _ in if let info { Unmanaged<Store>.fromOpaque(info).takeUnretainedValue().stir() } }
        watch = FSEventStreamCreate(nil, told, &me, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
        if let watch { FSEventStreamSetDispatchQueue(watch, work); FSEventStreamStart(watch) }
    }

    func close() {
        if let watch { FSEventStreamStop(watch); FSEventStreamInvalidate(watch); FSEventStreamRelease(watch) }
        watch = nil
        work.sync { soon?.cancel() }
    }

    // MARK: Asked from the main thread

    /// Looks at the folder now.
    func look(then: (() -> Void)? = nil) { work.async { self.scan(); if let then { DispatchQueue.main.async(execute: then) } } }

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
    func copies(to dir: URL, keeps: @escaping (_ name: String, _ text: String) -> Bool = { _, _ in false }, then: @escaping ([UInt32: Copy]?) -> Void) {
        work.async {
            let all = self.files.compactMap { id, f in f.pending ? nil : f.url.flatMap { u in self.load(u).map { (id, Store.stem(u), $0.text) } } }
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

    /// A new note. It gets a file once it has a word in it.
    @discardableResult func add(_ known: (UInt32) -> Void = { _ in }) -> UInt32 {
        let id = work.sync { () -> UInt32 in last += 1; files[last] = File(); return last }
        notes[id] = Note(id: id, name: "Untitled", changed: Date(), pending: false)
        known(id)
        onList?()
        return id
    }

    /// Writes a note's text. `seen` is the print of the file the text goes on from.
    func save(_ id: UInt32, _ text: String, seen: Data?, name: String? = nil, then: @escaping (Saved) -> Void) {
        notes[id]?.changed = Date()
        work.async { let s = self.write(id, text, seen, name); DispatchQueue.main.async { then(s) } }
    }

    /// The same, but waits until it is on disk: for when the app quits.
    func saveNow(_ id: UInt32, _ text: String, seen: Data?, name: String?) -> Saved { work.sync { write(id, text, seen, name) } }

    /// Renames a note's file.
    func rename(_ id: UInt32, _ name: String) { work.async { self.move(id, name) } }

    /// Forgets a new note that never got a word.
    func forget(_ id: UInt32) {
        notes[id] = nil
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
                self.notes[id] = nil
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
    private func stir() {
        soon?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.scan() }
        soon = w
        work.asyncAfter(deadline: .now() + 0.25, execute: w)
    }

    private func scan() {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey]
        // A folder that cannot be read says nothing about its notes, so none are dropped.
        guard let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { say("The folder of notes cannot be read: \(folder.path)"); return }
        var ids: [String: UInt32] = [:]
        for (id, f) in files { if let u = f.url { ids[u.lastPathComponent] = id } }
        var gone = Set(ids.values)
        var found: [(URL, URLResourceValues, UInt64)] = []
        for var u in all where Store.kinds.contains(u.pathExtension.lowercased()) {
            u.removeAllCachedResourceValues()
            guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
            var s = stat()
            found.append((u, v, lstat(u.path, &s) == 0 ? UInt64(s.st_ino) : 0))
            if let id = ids[u.lastPathComponent] { gone.remove(id) }
        }
        var told: [(id: UInt32, file: String, text: Text)] = []
        for (u, v, inode) in found {
            var id = ids[u.lastPathComponent] ?? 0
            // The same file under another name is the same note.
            if id == 0, inode != 0, let was = gone.first(where: { files[$0]?.inode == inode }) { id = was; gone.remove(was) }
            if id == 0 { last += 1; id = last }
            var f = files[id] ?? File()
            let named = f.url?.lastPathComponent == u.lastPathComponent
            f.url = folder.appendingPathComponent(u.lastPathComponent)
            f.pending = v.isUbiquitousItem == true && v.ubiquitousItemDownloadingStatus == .notDownloaded
            if f.pending { try? FileManager.default.startDownloadingUbiquitousItem(at: u) }
            else {
                if v.ubiquitousItemHasUnresolvedConflicts == true { part(u) }
                let size = v.fileSize ?? 0, changed = v.contentModificationDate ?? .distantPast
                if f.size != size || f.changed != changed || f.inode != inode || f.print == nil || !named {
                    if let t = load(u) {
                        if t.print != f.print || !named { if t.print != f.print { f.wrote = nil }; told.append((id, Store.stem(u), t)) }
                        (f.size, f.changed, f.inode, f.print) = (size, changed, inode, t.print)
                    }
                }
            }
            files[id] = f
        }
        for id in gone { files[id] = nil }
        let list = files.compactMap { id, f in f.url.map { Note(id: id, name: Store.stem($0), changed: f.changed, pending: f.pending) } }
        DispatchQueue.main.async { [self] in
            for id in gone { notes[id] = nil }
            for n in list { notes[n.id] = n }
            if !told.isEmpty || !gone.isEmpty { onTexts?(told, Array(gone)) }
            onList?()
        }
    }

    private func load(_ u: URL) -> Text? {
        var out: Text?
        coordinate(reading: u) { u in
            guard let d = try? Data(contentsOf: u) else { return }
            if let s = String(data: d, encoding: .utf8) { out = Text(text: s, print: Store.print(d)); return }
            var s: NSString?
            if NSString.stringEncoding(for: d, encodingOptions: nil, convertedString: &s, usedLossyConversion: nil) != 0, let s { out = Text(text: s as String, print: Store.print(d), exact: false) }
        }
        return out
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
        guard var u = f.url else { return }
        u.removeAllCachedResourceValues()
        guard let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var s = stat()
        (f.size, f.changed, f.inode) = (v.fileSize ?? 0, v.contentModificationDate ?? .distantPast, lstat(u.path, &s) == 0 ? UInt64(s.st_ino) : 0)
    }

    private func move(_ id: UInt32, _ name: String) {
        guard var f = files[id], let from = f.url else { return }
        let clean = Store.clean(name)
        guard !clean.isEmpty, clean != Store.stem(from) else { tell(id); return }
        // A change of case alone is the same file on most disks.
        let to = clean.lowercased() == Store.stem(from).lowercased() ? folder.appendingPathComponent(clean).appendingPathExtension(from.pathExtension) : free(clean, from.pathExtension)
        var problem: NSError?
        NSFileCoordinator().coordinate(writingItemAt: from, options: .forMoving, writingItemAt: to, options: .forReplacing, error: &problem) { a, b in
            do { try FileManager.default.moveItem(at: a, to: b); f.url = to } catch { say("\(Store.stem(from)) could not be renamed: \(error.localizedDescription)") }
        }
        files[id] = f
        tell(id)
    }

    private func tell(_ id: UInt32) {
        guard let f = files[id], let u = f.url else { return }
        DispatchQueue.main.async { self.notes[id] = Note(id: id, name: Store.stem(u), changed: f.changed, pending: false); self.onList?() }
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
