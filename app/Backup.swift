import CryptoKit
import Foundation

/// The notes in a git repository of the writer's own. The repository lies outside the notes' folder, so that
/// nothing gets into it but through here: a note that seems to hold a secret is not committed at all, because
/// what was committed once goes out with every later push. What other Macs pushed is merged without writing over
/// any words: when both changed the same lines, the other version becomes a note of its own.
final class Backup {
    struct Status: Equatable {
        /// Whether there is a repository to push to.
        var linked = false
        /// When all that is committed was last known to be there.
        var sent: Date?
        /// Files that are held back, and why.
        var held: [String: String] = [:]
        var problem: String?
    }
    struct Failed: LocalizedError { let why: String; var errorDescription: String? { why } }

    /// Told on the main thread.
    var onStatus: ((Status) -> Void)?
    private(set) var status = Status()

    private let folder: URL, home: URL
    /// Where the notes were before they moved: one that still lies there was not thrown away.
    private let before: URL?
    /// Puts what came from elsewhere into the notes' folder; false when something could not be written.
    private let take: ([Store.Change]) -> Bool
    private let work = DispatchQueue(label: "galley.backup", qos: .utility)
    private var soon: Timer?, hourly: Timer?
    /// Only on the queue: how things stand, and when the repository was last seen to be private.
    private var here = Status()
    private var checked: Date?

    /// The first backup can be stopped from the main thread while git is at work on the queue.
    private let latch = NSLock()
    /// `linking` from the press on, `mine` while what git does may be stopped for it.
    private var linking = false, halted = false, mine = false, live: Process?
    /// Only on the queue: whether notes from the repository were put in the folder, and whether any may have gone there.
    private var came = false, went = false

    static let most = 95 << 20

    init(folder: URL, home: URL, before: URL? = nil, take: @escaping ([Store.Change]) -> Bool) {
        (self.folder, self.home, self.before, self.take) = (folder, home, before, take)
        work.async { [self] in here.linked = address() != nil; tell() }
    }

    static var place: URL? {
        if let p = ProcessInfo.processInfo.environment["GALLEY_HISTORY"] { return URL(fileURLWithPath: p, isDirectory: true) }
        // A test folder is never backed up to the real place.
        if ProcessInfo.processInfo.environment["GALLEY_FOLDER"] != nil { return nil }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Galley/history.git", isDirectory: true)
    }

    // MARK: Asked from the main thread

    /// Starts to look after the notes: now, and every hour.
    func start() {
        sync()
        hourly = .scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.sync() }
        hourly?.tolerance = 120
    }
    /// The folder is about to be another one. Goes on once nothing is under way any more.
    func stop(then: @escaping () -> Void) {
        soon?.invalidate(); hourly?.invalidate(); onStatus = nil
        work.async { DispatchQueue.main.async(execute: then) }
    }

    /// Something was written. It is committed a few minutes later, with what else changes until then.
    func touch() {
        guard status.linked, soon == nil else { return }
        soon = .scheduledTimer(withTimeInterval: 180, repeats: false) { [weak self] _ in self?.soon = nil; self?.commit() }
    }

    func commit() { work.async { self.attempt { try self.record() } } }
    func sync(then: (() -> Void)? = nil) {
        work.async {
            if self.here.linked { self.attempt { try self.exchange() } }
            if let then { DispatchQueue.main.async(execute: then) }
        }
    }

    /// Takes a repository to push to, and pushes. Answers why not, if not.
    func link(_ address: String, then: @escaping (String?) -> Void) {
        latch.lock(); linking = true; halted = false; latch.unlock()
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        work.async {
            var was: String?, head: String?, changed = false, why: String?
            (self.came, self.went) = (false, false)
            do {
                // Another round may have been under way until now. Only from here on it is this one that is stopped.
                was = try self.origin()
                try self.stoppable(true)
                guard !a.isEmpty, !a.hasPrefix("-") else { throw Failed(why: "That is no address of a repository.") }
                if a.range(of: #"://[^/@]*:[^/@]*@"#, options: .regularExpression) != nil { throw Failed(why: "The address holds a password. Use the SSH address of the repository.") }
                try self.found()
                head = try self.git(["rev-parse", "HEAD"]).line
                changed = true
                _ = try? self.git(["remote", "remove", "origin"])
                try self.git(["remote", "add", "origin", a])
                self.checked = nil
                try self.exchange()
                self.here.linked = true
                self.here.problem = nil
            } catch {
                why = error.localizedDescription
                self.latch.lock()
                if self.halted { why = "Stopped. This repository is not used." }
                // What was there before is put back, and that is not to be stopped.
                (self.linking, self.mine) = (false, false)
                self.latch.unlock()
                if changed {
                    _ = try? self.git(["remote", "remove", "origin"])
                    if let was { _ = try? self.git(["remote", "add", "origin", was]) }
                    // The next repository does not get the history of this one.
                    if let head { _ = try? self.git(["update-ref", "HEAD", head]) }
                }
                if self.came { why! += " The notes that were in it are in your folder now, and stay there." }
                if self.went { why! += " Some of your notes may have reached it already." }
            }
            self.latch.lock(); (self.linking, self.mine) = (false, false); self.latch.unlock()
            self.tell()
            DispatchQueue.main.async { then(why) }
        }
    }

    /// Stops the first backup. What `link` answers tells whether that was in time.
    func halt() {
        latch.lock(); defer { latch.unlock() }
        guard linking else { return }
        halted = true
        if mine { live?.terminate() }
    }

    /// Whether git may be stopped for the first backup from now on. Throws when that was asked for already.
    private func stoppable(_ yes: Bool) throws {
        latch.lock(); defer { latch.unlock() }
        guard linking else { return }
        if halted { throw Failed(why: "Stopped.") }
        mine = yes
    }

    /// As the app quits: commits, and leaves the push to go on by itself.
    func leave() {
        soon?.invalidate(); hourly?.invalidate()
        guard status.linked else { return }
        let done = DispatchSemaphore(value: 0)
        work.async { [self] in
            defer { done.signal() }
            guard (try? record()) != nil, let checked, Date().timeIntervalSince(checked) < 7200, (try? ahead()) == true else { return }
            let p = process(["push", "-q", "origin", "HEAD:refs/heads/main"])
            p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try? p.run()
        }
        _ = done.wait(timeout: .now() + 4)
    }

    /// Whether an earlier version of a file, among the last two hundred, had these letters in it.
    func knew(_ words: String, in path: String, then: @escaping (Bool) -> Void) {
        work.async { [self] in
            let list = (try? git(["rev-list", "-n", "200", "HEAD", "--", path])).map { String(decoding: $0, as: UTF8.self).split(separator: "\n") } ?? []
            let yes = list.contains { c in (try? git(["cat-file", "blob", "\(c):\(path)"]))?.range(of: Data(words.utf8)) != nil }
            DispatchQueue.main.async { then(yes) }
        }
    }

    // MARK: On the queue

    private func tell() { let s = here; DispatchQueue.main.async { self.status = s; self.onStatus?(s) } }

    private func attempt(_ what: () throws -> Void) {
        do { try what(); here.problem = nil } catch { here.problem = error.localizedDescription }
        tell()
    }

    /// Which files are backed up: notes in the folder, and the pictures beside them.
    static func fits(_ path: String) -> Bool {
        let p = path.split(separator: "/", omittingEmptySubsequences: false)
        guard p.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return false }
        return p.count == 1 ? isNote(path) : p.count == 2 && p[0] == "images" && pictures.contains((path as NSString).pathExtension.lowercased())
    }
    private static let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp", "svg", "pdf"]
    private static func isNote(_ path: String) -> Bool { !path.contains("/") && Store.kinds.contains((path as NSString).pathExtension.lowercased()) }

    /// The same, but says so when git could not tell.
    private func origin() throws -> String? {
        guard FileManager.default.fileExists(atPath: home.path) else { return nil }
        let (code, out, err) = try run(["config", "--get", "remote.origin.url"])
        guard code < 2 else { throw Failed(why: Backup.plain(err, "config")) }
        return code == 0 ? out.line : nil
    }

    private func address() -> String? { (try? git(["config", "--get", "remote.origin.url"])).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .newlines) } }

    /// Makes the repository when there is none.
    private func found() throws {
        if (try? git(["rev-parse", "--verify", "-q", "HEAD"])) != nil { return }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try git(["init", "-q", "-b", "main"])
        try git(["commit", "-q", "--allow-empty", "-m", "Start"])
    }

    /// What a program that was stopped halfway leaves behind, and what keeps settings in the folder of notes
    /// from changing what is committed.
    private func clear() throws {
        for n in ["index.lock", "HEAD.lock", "refs/heads/main.lock"] {
            let u = home.appendingPathComponent(n)
            if let d = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date, Date().timeIntervalSince(d) > 600 { try FileManager.default.removeItem(at: u) }
        }
        let u = home.appendingPathComponent("info/attributes"), plain = "* -text -filter -ident -working-tree-encoding\n"
        if (try? String(contentsOf: u, encoding: .utf8)) != plain {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try plain.write(to: u, atomically: true, encoding: .utf8)
        }
    }

    /// Commits what changed, but for notes that seem to hold a secret.
    private func record() throws {
        guard (try? git(["rev-parse", "--verify", "-q", "HEAD"])) != nil else { return }
        // What an interrupted round left behind is forgotten, so only what is looked at below gets in.
        try clear()
        try git(["reset", "-q"])
        var held: [String: String] = [:], add: [String] = [], prints: [String: String] = [:]
        let there = try git(["ls-tree", "-r", "-z", "--name-only", "HEAD"]).words.filter(Backup.isNote)
        var gone = 0
        for line in try git(["status", "--porcelain", "-z", "--no-renames", "--untracked-files=all", "--ignored=traditional"]).words {
            let path = String(line.dropFirst(3))
            guard Backup.fits(path) else { continue }
            let u = folder.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: u.path) else {
                if let before, FileManager.default.fileExists(atPath: before.appendingPathComponent(path).path) { throw Failed(why: "Some notes are still in \(before.path). The backup waits until all of them have moved.") }
                add.append(path)
                if Backup.isNote(path) { gone += 1 }
                continue
            }
            let v = try u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v.isRegularFile == true else { continue }
            if v.fileSize ?? 0 > Backup.most { held[path] = "it is larger than 95 MB"; continue }
            if Backup.isNote(path) {
                let d = try Data(contentsOf: u)
                guard !d.contains(0), let words = String(data: d, encoding: .utf8) else { held[path] = "it is not written in UTF-8, so it cannot be looked through for secrets"; continue }
                if !Secrets.find(words).isEmpty { held[path] = "it seems to hold a secret"; continue }
                if Secrets.named((path as NSString).deletingPathExtension) { held[path] = "its name seems to hold a secret"; continue }
                prints[path] = Backup.print(d)
            }
            add.append(path)
        }
        here.held = held
        if gone > 0, gone == there.count { throw Failed(why: "All notes are gone from the folder, so the backup was left as it was.") }
        guard !add.isEmpty else { return }
        try git(["add", "-A", "-f", "--pathspec-from-file=-", "--pathspec-file-nul"], input: Data(add.joined(separator: "\0").utf8))
        // What was staged has to be, to the byte, what was looked at.
        for line in try git(["ls-files", "-s", "-z"]).words {
            guard let tab = line.firstIndex(of: "\t"), let want = prints[String(line[line.index(after: tab)...])] else { continue }
            if line.split(separator: " ")[1] != want { try git(["reset", "-q"]); throw Failed(why: "A note changed while it was being backed up. It is tried again.") }
        }
        if (try? git(["diff", "--cached", "--quiet"])) != nil { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"
        try git(["commit", "-q", "-m", "Notes, \(f.string(from: Date()))"])
    }

    static func print(_ d: Data) -> String { Insecure.SHA1.hash(data: Data("blob \(d.count)\0".utf8) + d).map { String(format: "%02x", $0) }.joined() }

    /// Commits, takes in what others pushed, and pushes.
    private func exchange() throws {
        try record()
        guard let a = try origin() else {
            if here.linked { throw Failed(why: "The address of the repository is lost, so nothing is backed up. Set up the backup again.") }
            return
        }
        if try Backup.isOpen(a) { throw Failed(why: "The repository can be read by anybody, so nothing is sent. Make it private on GitHub.") }
        checked = Date()
        for turn in 0..<3 {
            if !(try git(["ls-remote", "--heads", "origin", "main"], limit: 60)).isEmpty {
                try git(["fetch", "-q", "origin", "+refs/heads/main:refs/remotes/origin/main"], limit: 600)
                if (try? git(["merge-base", "--is-ancestor", "origin/main", "HEAD"])) == nil { try merge() }
            }
            else { _ = try? git(["update-ref", "-d", "refs/remotes/origin/main"]) }
            guard try ahead() else { break }
            went = true
            do { try git(["push", "-q", "origin", "HEAD:refs/heads/main"], limit: 600); try git(["update-ref", "refs/remotes/origin/main", "HEAD"]); break }
            catch { if turn == 2 { throw error } }
        }
        here.sent = Date()
    }

    private func ahead() throws -> Bool {
        guard (try? git(["rev-parse", "--verify", "-q", "refs/remotes/origin/main"])) != nil else { return true }
        return try git(["rev-list", "--count", "origin/main..HEAD"]).line != "0"
    }

    /// Whether anybody on the net can read a repository. Only GitHub can be asked; when it cannot be found out,
    /// nothing is sent.
    static func isOpen(_ address: String) throws -> Bool {
        guard let (host, path) = try site(address) else { return false }
        guard host == "github.com" else { throw Failed(why: "Galley can only make sure on GitHub that a repository is private, so it does not send notes to \(host).") }
        var name = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if name.hasSuffix(".git") { name.removeLast(4) }
        guard name.range(of: #"^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil, let u = URL(string: "https://github.com/\(name)") else { throw Failed(why: "That is no address of a repository on GitHub.") }
        var q = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        q.httpMethod = "HEAD"
        let done = DispatchSemaphore(value: 0), net = URLSession(configuration: .ephemeral)
        var code = 0
        net.dataTask(with: q) { _, r, _ in code = (r as? HTTPURLResponse)?.statusCode ?? 0; done.signal() }.resume()
        done.wait()
        net.finishTasksAndInvalidate()
        if code == 200 { return true }
        if code == 404 { return false }
        throw Failed(why: "GitHub could not be reached. It is tried again within the hour.")
    }

    /// The host an address really leads to, and the path there; nil for a folder on this Mac.
    static func site(_ address: String) throws -> (String, String)? {
        if address.hasPrefix("/") { return nil }
        var host = "", path = "", ssh = true
        if address.contains("://") {
            guard let u = URLComponents(string: address), let h = u.host, let s = u.scheme?.lowercased(), ["ssh", "https"].contains(s) else { throw Failed(why: "That address cannot be used. Give the SSH address of the repository.") }
            (host, path, ssh) = (h, u.path, s == "ssh")
        } else {
            guard let colon = address.firstIndex(of: ":"), !address[..<colon].contains("/") else { throw Failed(why: "That is no address of a repository.") }
            host = String(address[..<colon].split(separator: "@").last ?? "")
            path = String(address[address.index(after: colon)...])
        }
        guard host.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil else { throw Failed(why: "That is no address of a repository.") }
        if ssh {
            // A name in ~/.ssh/config may stand for another host.
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh"); p.arguments = ["-G", host]
            p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = FileHandle.nullDevice
            try p.run()
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            guard let l = said.split(separator: "\n").first(where: { $0.hasPrefix("hostname ") }) else { throw Failed(why: "It could not be found out where that address leads.") }
            host = String(l.dropFirst(9))
        }
        host = host.lowercased()
        if host == "ssh.github.com" || host == "www.github.com" { host = "github.com" }
        return (host, path)
    }

    // MARK: Merging

    private struct Entry { let mode: String, oid: String, stage: String, path: String }

    /// Brings together what is here and what was pushed from elsewhere. The files are written first and the
    /// history goes on after, so that a stop in between loses nothing.
    private func merge() throws {
        let theirs = try git(["ls-tree", "-r", "-z", "--name-only", "origin/main"]).words
        if let odd = theirs.first(where: { !Backup.fits($0) }) { throw Failed(why: "The repository holds other things than notes, such as \(odd). Use one that is only for notes.") }
        var to: String
        if (try? git(["merge-base", "--is-ancestor", "HEAD", "origin/main"])) != nil { to = "origin/main" }
        else {
            let (code, out, err) = try run(["-c", "merge.renames=false", "merge-tree", "--write-tree", "--allow-unrelated-histories", "--no-messages", "-z", "HEAD", "origin/main"])
            guard code < 2, let tree = out.words.first else { throw Failed(why: err.isEmpty ? "The two versions could not be merged." : err) }
            var both: [String: [String: Entry]] = [:]
            for w in out.words.dropFirst() {
                guard let tab = w.firstIndex(of: "\t") else { continue }
                let p = w[..<tab].split(separator: " ").map(String.init), path = String(w[w.index(after: tab)...])
                if p.count == 3 { both[path, default: [:]][p[2]] = Entry(mode: p[0], oid: p[1], stage: p[2], path: path) }
            }
            var made = tree
            if !both.isEmpty {
                let index = ["GIT_INDEX_FILE": home.appendingPathComponent("merge.index").path]
                defer { try? FileManager.default.removeItem(atPath: index["GIT_INDEX_FILE"]!) }
                try git(["read-tree", tree], env: index)
                var taken = Set(try git(["ls-files", "-z"], env: index).words.map(Store.fold)), lines = ""
                for (path, e) in both.sorted(by: { $0.key < $1.key }) {
                    guard let mine = e["2"] ?? e["3"] else { continue }
                    lines += "\(mine.mode) \(mine.oid)\t\(path)\0"
                    guard e["2"] != nil, let other = e["3"], other.oid != mine.oid else { continue }
                    lines += "\(other.mode) \(other.oid)\t\(beside(path, &taken))\0"
                }
                try git(["update-index", "-z", "--index-info"], input: Data(lines.utf8), env: index)
                made = try git(["write-tree"], env: index).line
            }
            to = try git(["commit-tree", made, "-p", "HEAD", "-p", "origin/main", "-m", "Notes from two Macs"]).line
        }
        if let made = try apart(to) { to = try git(["commit-tree", made] + (to == "origin/main" ? ["-p", to] : ["-p", "HEAD", "-p", "origin/main"]) + ["-m", "Notes from two Macs"]).line }
        if try git(["ls-tree", "-r", "-z", "--name-only", to]).words.filter(Backup.isNote).isEmpty, try !git(["ls-tree", "-r", "-z", "--name-only", "HEAD"]).words.filter(Backup.isNote).isEmpty {
            throw Failed(why: "The other side has no notes left, so the notes here were kept as they are.")
        }
        var changes: [Store.Change] = []
        let raw = try git(["diff-tree", "-r", "-z", "--no-renames", "--no-commit-id", "HEAD", to]).words
        for i in stride(from: 0, to: raw.count - 1, by: 2) {
            let p = raw[i].dropFirst().split(separator: " ").map(String.init), path = raw[i + 1]
            guard p.count == 5, Backup.fits(path), p[1].hasPrefix("100") || p[1] == "000000" else { continue }
            func blob(_ oid: String) throws -> Data? { oid.allSatisfy { $0 == "0" } ? nil : try git(["cat-file", "blob", oid]) }
            changes.append(Store.Change(path: path, old: try blob(p[2]), new: try blob(p[3])))
        }
        // The files and the history go together, so nothing stops this halfway.
        try stoppable(false)
        came = !changes.isEmpty
        guard take(changes) else { throw Failed(why: "Notes from another Mac could not be written to the folder.") }
        try git(["update-ref", "HEAD", to])
        try stoppable(true)
    }

    /// A free name for the other version of a file.
    private func beside(_ path: String, _ taken: inout Set<String>) -> String {
        let name = path as NSString, f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d MMM HH.mm"
        var n = 1, new = ""
        repeat { new = "\(name.deletingPathExtension) (other Mac, \(f.string(from: Date())))\(n > 1 ? " \(n)" : "").\(name.pathExtension)"; n += 1 }
        while !taken.insert(Store.fold(new)).inserted || FileManager.default.fileExists(atPath: folder.appendingPathComponent(new).path)
        return new
    }

    /// Two notes whose names differ only in case are one file on most Macs. All but one get another name; the
    /// tree with these names, or nil when there are none.
    private func apart(_ to: String) throws -> String? {
        var all: [String: [(path: String, oid: String, mode: String)]] = [:], taken: Set<String> = []
        for w in try git(["ls-tree", "-r", "-z", to]).words {
            guard let tab = w.firstIndex(of: "\t") else { continue }
            let p = w[..<tab].split(separator: " ").map(String.init), path = String(w[w.index(after: tab)...])
            all[Store.fold(path), default: []].append((path, p[2], p[0]))
            taken.insert(Store.fold(path))
        }
        guard all.values.contains(where: { $0.count > 1 }) else { return nil }
        let mine = Set(try git(["ls-tree", "-r", "-z", "--name-only", "HEAD"]).words)
        var lines = ""
        for same in all.values where same.count > 1 {
            let stays = same.first { mine.contains($0.path) } ?? same[0]
            for o in same where o.path != stays.path {
                lines += "0 \(String(repeating: "0", count: 40))\t\(o.path)\0"
                if o.oid != stays.oid { lines += "\(o.mode) \(o.oid)\t\(beside(o.path, &taken))\0" }
            }
        }
        let index = ["GIT_INDEX_FILE": home.appendingPathComponent("merge.index").path]
        defer { try? FileManager.default.removeItem(atPath: index["GIT_INDEX_FILE"]!) }
        try git(["-c", "core.ignorecase=false", "read-tree", to], env: index)
        try git(["-c", "core.ignorecase=false", "update-index", "-z", "--index-info"], input: Data(lines.utf8), env: index)
        return try git(["write-tree"], env: index).line
    }

    // MARK: Running git

    private func process(_ args: [String], env: [String: String] = [:]) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "--git-dir=\(home.path)", "--work-tree=\(folder.path)", "--literal-pathspecs", "-c", "core.excludesFile=/dev/null", "-c", "core.autocrlf=false", "-c", "core.attributesFile=/dev/null", "-c", "gc.auto=2000", "-c", "maintenance.autoDetach=true"] + args
        p.currentDirectoryURL = folder
        var e = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        e["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        // The writer's own git settings, such as hooks and signing, are for their code.
        e["GIT_CONFIG_GLOBAL"] = "/dev/null"; e["GIT_CONFIG_NOSYSTEM"] = "1"; e["GIT_TERMINAL_PROMPT"] = "0"
        e["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes -o ConnectTimeout=15"
        for who in ["AUTHOR", "COMMITTER"] { e["GIT_\(who)_NAME"] = "Galley"; e["GIT_\(who)_EMAIL"] = "galley@localhost" }
        e["LC_ALL"] = "C"
        p.environment = e.merging(env) { _, b in b }
        return p
    }

    private func run(_ args: [String], input: Data? = nil, env: [String: String] = [:], limit: Double = 120) throws -> (Int32, Data, String) {
        let p = process(args, env: env), out = Pipe(), err = Pipe(), into = Pipe()
        p.standardOutput = out; p.standardError = err
        p.standardInput = input == nil ? FileHandle.nullDevice : into
        do {
            latch.lock(); defer { latch.unlock() }
            if mine && halted { throw Failed(why: "Stopped.") }
            do { try p.run() } catch { throw Failed(why: "git could not be started: \(error.localizedDescription)") }
            live = p
        }
        defer { latch.lock(); live = nil; latch.unlock() }
        let end = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: end)
        let both = DispatchGroup()
        var said = Data()
        DispatchQueue.global().async(group: both) { said = err.fileHandleForReading.readDataToEndOfFile() }
        if let input { DispatchQueue.global().async(group: both) { try? into.fileHandleForWriting.write(contentsOf: input); try? into.fileHandleForWriting.close() } }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        both.wait()
        p.waitUntilExit()
        end.cancel()
        return (p.terminationStatus, d, String(decoding: said, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @discardableResult private func git(_ args: [String], input: Data? = nil, env: [String: String] = [:], limit: Double = 120) throws -> Data {
        let (code, out, err) = try run(args, input: input, env: env, limit: limit)
        guard code == 0 else { throw Failed(why: Backup.plain(err, args[0])) }
        return out
    }

    /// What git said, in words for somebody who did not call it.
    private static func plain(_ e: String, _ what: String) -> String {
        if e.contains("Permission denied") || e.contains("could not read Username") || e.contains("Host key") { return "The repository does not let this Mac in. Check its address and your SSH key." }
        if e.contains("Could not resolve") || e.contains("timed out") || e.contains("unreachable") { return "The repository could not be reached. It is tried again within the hour." }
        if e.contains("not found") || e.contains("does not appear to be a git repository") { return "There is no such repository, or this Mac may not see it." }
        return e.isEmpty ? "git \(what) did not work." : String(e.split(separator: "\n").last ?? "").replacingOccurrences(of: "fatal: ", with: "")
    }
}

private extension Data {
    /// Parts that end in a zero byte.
    var words: [String] { split(separator: 0).map { String(decoding: $0, as: UTF8.self) } }
    var line: String { String(decoding: self, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
}
