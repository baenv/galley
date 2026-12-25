import CryptoKit
import Foundation

/// A thread of its own with jobs in order. The engine's handles stay with the thread that made them.
private final class Hand {
    private var jobs: [() -> Void] = []
    private let lock = NSCondition()

    init(_ quality: QualityOfService) {
        let t = Thread { [weak self] in
            blood_thread_enter()
            while let job = self?.next() { autoreleasepool { job() } }
            blood_thread_leave()
        }
        t.stackSize = 8 << 20
        t.qualityOfService = quality
        t.start()
    }

    private func next() -> (() -> Void)? {
        lock.lock(); defer { lock.unlock() }
        while jobs.isEmpty { lock.wait() }
        return jobs.removeFirst()
    }

    func run(_ job: @escaping () -> Void) { lock.lock(); jobs.append(job); lock.signal(); lock.unlock() }
    func wait(_ job: @escaping () -> Void) { let s = DispatchSemaphore(value: 0); run { job(); s.signal() }; s.wait() }
}

/// One stretch of addresses in which every segment lies, so that the engine can be handed all of them at once.
/// What is not used takes no memory.
private final class Ground {
    static let size = 1 << 36
    private static let page = Int(getpagesize())
    let base: UnsafeMutableRawPointer
    private var used: [(at: Int, end: Int)] = []
    private let lock = NSLock()

    init?() {
        guard let b = mmap(nil, Ground.size, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0), b != MAP_FAILED else { return nil }
        base = b
    }

    private func room(_ n: Int) -> Int? {
        lock.lock(); defer { lock.unlock() }
        let n = max(1, (n + Ground.page - 1) / Ground.page) * Ground.page
        var at = 0, i = 0
        while i < used.count, used[i].at - at < n { at = used[i].end; i += 1 }
        guard at + n <= Ground.size else { return nil }
        used.insert((at, at + n), at: i)
        return at
    }

    /// Memory to write in, all zero.
    func hold(_ n: Int) -> Int? {
        guard let at = room(n) else { return nil }
        guard mmap(base + at, max(1, n), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) != MAP_FAILED else { free(at); return nil }
        return at
    }

    /// A file, read as it is needed.
    func map(_ u: URL, _ n: Int) -> Int? {
        let f = Darwin.open(u.path, O_RDONLY)
        guard f >= 0 else { return nil }
        defer { close(f) }
        var s = stat()
        guard fstat(f, &s) == 0, s.st_size == n, n > 0, let at = room(n) else { return nil }
        guard mmap(base + at, n, PROT_READ, MAP_PRIVATE | MAP_FIXED, f, 0) != MAP_FAILED else { free(at); return nil }
        return at
    }

    func free(_ at: Int) {
        lock.lock(); defer { lock.unlock() }
        guard let i = used.firstIndex(where: { $0.at == at }) else { return }
        mmap(base + at, used[i].end - at, PROT_NONE, MAP_PRIVATE | MAP_ANON | MAP_FIXED | MAP_NORESERVE, -1, 0)
        used.remove(at: i)
    }

    func bytes(_ at: Int, _ n: Int) -> UnsafeRawBufferPointer { UnsafeRawBufferPointer(start: base + at, count: n) }
}

/// Knows all notes: search, links and what is related. It works on a thread of its own, so a big folder never
/// holds up typing; answers come back on the main thread.
///
/// The index is a log-structured merge tree. A note that is saved becomes a small segment in memory, and its old
/// version is struck out. Small segments are joined into bigger ones, those on disk behind everything else. A
/// segment never changes; the file `list` says which count, and is replaced in one step. Nothing in it is needed:
/// what is missing or damaged is made again from the notes.
final class Shelf {
    struct Title: Equatable { let id: UInt32, title: String, spoken: Bool }
    struct Hit: Decodable { let id: UInt32; var title: String, snippet = "", marks: [Int] = []; private enum CodingKeys: CodingKey { case id, title } }
    struct Near: Decodable, Equatable { let id: UInt32, title: String, why: String }
    /// What a request asks for, and the notes it is about.
    struct Wish: Decodable { struct Note: Decodable { let id: UInt32, title: String }; var kind = "other", about = "", notes: [Note] = [] }
    /// Two notes that say the same: `less` stands in `more`, as a whole or by so many hundredths.
    struct Twin: Decodable { let more: UInt32, less: UInt32, kind: String, share: Int }
    struct Whole: Decodable { var text = "", left = 0 }
    struct Kin: Equatable { var back: [Near] = [], related: [Near] = [] }
    /// What is called otherwise than before, and all titles as the desk takes them, when any is.
    struct News { var titles: [Title] = [], gone: [UInt32] = [], names: UInt64? }

    private struct Segment {
        /// The name of its file, or nil while it is only in memory.
        var file: Int?
        let at: Int, size: Int, docs: Int, deadAt: Int, sum: Data
        var out = 0, busy = false
        var deadSize: Int { (docs + 7) / 8 }
    }

    /// Reads a note's text. Called on the index's thread.
    var text: (UInt32) -> String? = { _ in nil }
    /// Called on the main thread when what is on disk is new, and the facts about the files should follow.
    var onKept: (() -> Void)?

    private let hand = Hand(.userInitiated), joiner = Hand(.utility)
    private let ground: Ground

    // Only touched on the index's thread.
    private var index: UInt64 = 0, pile: UInt64 = 0
    private var segments: [Segment] = []
    private var folder: URL?, lock: Int32 = -1, next = 1
    /// Texts of the notes that are only in memory: their files may still be on the way to the disk.
    private var fresh: [UInt32: String] = [:]
    private var owed = News()
    /// The highest id there is, and whether a file was written that is in no list yet.
    private var top: UInt32 = 0, unlisted = false
    /// Only touched on the joiner's thread.
    private var join: UInt64 = 0

    private let count = NSLock()
    private var changes = 0

    init() {
        guard let g = Ground() else { fatalError("no room for the index") }
        ground = g
        hand.run { [self] in index = galley_index(); pile = galley_pile() }
        joiner.run { [self] in join = galley_index() }
    }

    // MARK: Asked from the main thread

    /// Where the index of a folder of notes is kept, or nil when a test has not said where.
    static func place(_ notes: URL) -> URL? {
        let env = ProcessInfo.processInfo.environment
        let base: URL
        if let p = env["GALLEY_INDEX"] { base = URL(fileURLWithPath: p, isDirectory: true) }
        else if env["GALLEY_FOLDER"] != nil { return nil }
        else { base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("local.galley/index", isDirectory: true) }
        return base.appendingPathComponent(SHA256.hash(data: Data(notes.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined(), isDirectory: true)
    }

    /// Opens the index of a folder, in place of the one that was open. Hands over the facts about the files as they
    /// were when their texts were taken in: only files that look otherwise now have to be read.
    func open(_ place: URL?, _ notes: URL, then: @escaping (Facts, News) -> Void) {
        begin()
        hand.run { [self] in
            shut()
            end()
            let facts = place.flatMap { recall($0, notes) } ?? Facts()
            let news = tell(learn(0), all: true)
            DispatchQueue.main.async { then(facts, news) }
            // An index that brings the app down is not opened a second time.
            if let p = place { DispatchQueue.global().asyncAfter(deadline: .now() + Shelf.trial) { [weak self] in self?.hand.run { if self?.folder == p { try? FileManager.default.removeItem(at: p.appendingPathComponent("trying")) } } } }
        }
    }

    /// Takes notes in, takes others out, then tells what is called otherwise. A note that names a secret had its
    /// letters in it once, so the old versions of such a note leave the disk at once.
    func change(put: [(UInt32, String, String)], drop: [UInt32] = [], then: @escaping (News) -> Void) {
        begin()
        hand.run { [self] in
            end()
            var clean: [UInt32] = []
            for id in drop { strike(id); galley_index_forget(index, id); fresh[id] = nil }
            var news = News(gone: drop)
            var rest = Dictionary(put.map { ($0.0, $0) }, uniquingKeysWith: { $1 }).values.sorted { $0.0 < $1.0 }[...]
            while !rest.isEmpty {
                var size = 0
                while size < 8 << 20, let (id, file, text) = rest.popFirst() {
                    strike(id)
                    let d = Data(text.utf8)
                    size += d.count
                    if d.range(of: Shelf.secret) != nil { clean.append(id) }
                    fresh[id] = put.count < 64 ? text : nil
                    Data(file.utf8).bytes { f, fn in Data(SHA256.hash(data: d)).bytes { p, _ in d.bytes { t, tn in galley_index_add(index, id, f, fn, p, 16, t, tn) } } }
                }
                guard let s = made(galley_index_finish(index), index, to: size > 1 << 20 ? folder : nil) else { continue }
                segments.append(s)
                if s.file != nil { unlisted = true }
                news.titles += learn(segments.count - 1).titles
            }
            scrub(clean)
            tidy()
            let n = tell(news, all: false)
            DispatchQueue.main.async { then(n) }
        }
    }

    private static let signs = ["alpha": "\u{3b1}", "beta": "\u{3b2}", "gamma": "\u{3b3}", "delta": "\u{3b4}", "epsilon": "\u{3b5}", "varepsilon": "\u{3b5}", "theta": "\u{3b8}", "lambda": "\u{3bb}", "mu": "\u{3bc}", "pi": "\u{3c0}", "rho": "\u{3c1}", "sigma": "\u{3c3}", "tau": "\u{3c4}", "phi": "\u{3c6}", "varphi": "\u{3c6}", "psi": "\u{3c8}", "omega": "\u{3c9}", "Gamma": "\u{393}", "Delta": "\u{394}", "Sigma": "\u{3a3}", "Phi": "\u{3a6}", "Omega": "\u{3a9}", "nabla": "\u{2207}", "partial": "\u{2202}", "infty": "\u{221e}", "sum": "\u{2211}", "int": "\u{222b}", "cdot": "\u{b7}", "times": "\u{d7}", "le": "\u{2264}", "leq": "\u{2264}", "ge": "\u{2265}", "geq": "\u{2265}", "neq": "\u{2260}", "approx": "\u{2248}", "to": "\u{2192}", "in": "\u{2208}"]

    /// An excerpt to be read at a glance: common signs of formulas as signs, and long rows of numbers, which are a
    /// table without its lines, left out. One that was `cut` ends with a whole word. The marks move along; what holds
    /// one stays.
    static func tidy(_ s: String, _ marks: [Int], cut: Bool = false) -> (String, [Int]) {
        var c = Array(s)
        if cut, let end = c.lastIndex(where: \.isWhitespace), end > 0, !marks.contains(where: { $0 > end }) { c.removeSubrange(end...) }
        var out: [Character] = [], at = [Int](repeating: 0, count: c.count + 1), i = 0
        func number(_ from: Int) -> Int? {
            var k = from
            while k < c.count, !c[k].isWhitespace { guard c[k].isNumber || ".,-%".contains(c[k]) else { return nil }; k += 1 }
            return k > from && c[from..<k].contains(where: \.isNumber) ? k : nil
        }
        // What stands for the braces of fractions: nothing, or brackets where one line would say something else.
        var braces: [Int: String] = [:]
        func close(_ open: Int) -> Int? {
            guard open < c.count, c[open] == "{" else { return nil }
            var deep = 0
            for k in open..<c.count { if c[k] == "{" { deep += 1 } else if c[k] == "}" { deep -= 1; if deep == 0 { return k } } }
            return nil
        }
        func fraction(_ open: Int) -> Bool {
            guard let mid = close(open), let end = close(mid + 1) else { return false }
            let over = String(c[(open + 1)..<mid]), under = String(c[(mid + 2)..<end])
            let sum = over.contains { "+-=/".contains($0) } || over.contains("frac")
            let one = under.range(of: #"^(\\partial\s*|d)?([\d.]+|[A-Za-z]|\\[A-Za-z]+\s*)([_^](\{[^{}]*\}|\w))*$"#, options: .regularExpression) != nil
            braces[open] = sum ? "(" : ""; braces[mid] = sum ? ")/" : "/"
            braces[mid + 1] = one ? "" : "("; braces[end] = one ? "" : ")"
            return true
        }
        func put(_ words: String, _ to: Int) { for k in i..<to { at[k] = out.count }; out += words; i = to }
        while i < c.count {
            if c[i] == "\\" {
                var k = i + 1
                while k < c.count, c[k].isASCII, c[k].isLetter { k += 1 }
                let command = String(c[(i + 1)..<k])
                if ["frac", "dfrac", "tfrac"].contains(command), k < c.count {
                    if fraction(k) { put("", k); continue }
                    // Half a fraction says nothing.
                    if cut, !marks.contains(where: { $0 > i }) { put("", c.count); break }
                }
                if let sign = signs[command] { put(sign, k); if k < c.count - 1, c[k] == " " { put("", k + 1) }; continue }
            }
            if let brace = braces[i] { put(brace, i + 1); continue }
            if i == 0 || c[i - 1].isWhitespace {
                var n = 0, k = i, end = i
                while let e = number(k) { n += 1; end = e; k = e; while k < c.count, c[k].isWhitespace { k += 1 } }
                if n > 5, !marks.contains(where: { $0 >= i && $0 < end }) { put("...", end); continue }
            }
            at[i] = out.count
            out.append(c[i]); i += 1
        }
        at[c.count] = out.count
        if cut { while out.last?.isWhitespace == true { out.removeLast() }; out += " ..." }
        return (String(out), marks.map { at[min($0, c.count)] })
    }

    /// The best 40. `every` finds them by weighing every note, for the checks, and leaves their texts alone.
    func search(_ words: String, every: Bool = false, then: @escaping ([Hit]) -> Void) {
        hand.run { [self] in
            let q = Data(words.utf8)
            var hits = read(with { a, n, t, tn in q.bytes { galley_index_search(index, a, n, t, tn, $0, $1, 40, every ? 1 : 0) } }, [Hit]())
            struct Cutting: Decodable { var snippet = "", marks: [Int] = [], cut = false }
            for i in hits.indices where !every {
                guard var t = says(hits[i].id) else { continue }
                // The title stands above it already.
                if t.starts(with: Data("# ".utf8)), let end = t.firstIndex(of: 10), t.count - (end - t.startIndex) > 3 { t = Data(t[(end + 1)...]) }
                let c = read(q.bytes { p, n in t.bytes { galley_index_snippet(index, p, n, $0, $1) } }, Cutting())
                // It begins with a word, and the marks move along.
                let blank = c.snippet.prefix(while: \.isWhitespace).count
                (hits[i].snippet, hits[i].marks) = Shelf.tidy(String(c.snippet.dropFirst(blank)), c.marks.map { max(0, $0 - blank) }, cut: c.cut)
            }
            DispatchQueue.main.async { then(hits) }
        }
    }

    /// What leads to a note, and what is close to it and has no link. `linked` are the notes it leads to itself.
    func kin(_ id: UInt32, linked: [UInt32], then: @escaping (Kin) -> Void) {
        hand.run { [self] in
            var k = Kin()
            let may: [UInt32] = numbers(with { galley_index_leading(index, $0, $1, $2, $3, id, 200) })
            for m in may {
                guard let t = says(m) else { continue }
                let how = t.bytes { galley_index_leads(index, $0, $1) }
                if how > 0 { k.back.append(Near(id: m, title: "", why: how == 2 ? "written" : "found")) }
            }
            let out = (linked + k.back.map(\.id)).withUnsafeBufferPointer { Data(buffer: $0) }
            k.related = read(with { a, n, t, tn in out.bytes { galley_index_related(index, a, n, t, tn, id, $0, $1) } }, [])
            DispatchQueue.main.async { then(k) }
        }
    }

    func wish(_ ask: String, now: UInt32, then: @escaping (Wish) -> Void) {
        hand.run { [self] in
            let w = read(with { a, n, t, tn in Data(ask.utf8).bytes { galley_index_wish(index, a, n, t, tn, $0, $1, now) } }, Wish())
            DispatchQueue.main.async { then(w) }
        }
    }

    /// Which of these notes say the same.
    func twins(_ notes: [(UInt32, String, String)], then: @escaping ([Twin]) -> Void) { over(notes, [Twin](), then) { galley_pile_twins($0) } }

    /// One text made of several notes, under a title or none.
    func merge(_ title: String, _ notes: [(UInt32, String, String)], then: @escaping (Whole) -> Void) {
        let ids = notes.map(\.0).withUnsafeBufferPointer { Data(buffer: $0) }
        over(notes, Whole(), then) { pile in Data(title.utf8).bytes { t, tn in ids.bytes { galley_pile_merge(pile, t, tn, $0, $1) } } }
    }

    private func over<T: Decodable>(_ notes: [(UInt32, String, String)], _ none: T, _ then: @escaping (T) -> Void, _ ask: @escaping (UInt64) -> UInt64) {
        hand.run { [self] in
            for (id, file, text) in notes { Data(file.utf8).bytes { f, fn in Data(text.utf8).bytes { galley_pile_put(pile, id, f, fn, $0, $1) } } }
            var d = Data(count: Int(ask(pile)))
            d.fill { _ = galley_pile_take(pile, $0, $1) }
            galley_pile_clear(pile)
            let v = (try? JSONDecoder().decode(T.self, from: d)) ?? none
            DispatchQueue.main.async { then(v) }
        }
    }

    /// Writes down the facts that belong to what is on disk.
    func keep(_ f: Facts) { hand.run { [self] in if let folder { try? Shelf.write(f.data, folder.appendingPathComponent("facts")) } } }

    /// Puts everything on disk and waits for it: for when the app quits.
    /// Without facts the old ones stay: what they do not fit is read again.
    func close(_ f: Facts?) {
        hand.wait { [self] in
            guard folder != nil else { return }
            flush()
            if let folder, let f { try? Shelf.write(f.data, folder.appendingPathComponent("facts")) }
            shut(waiting: false)
        }
    }

    /// Throws the index of a folder away, as when its notes have moved.
    func forget(_ place: URL?) { hand.run { [self] in if let place { if folder == place { shut() }; try? FileManager.default.removeItem(at: place) } } }

    /// How many segments there are, how many of them on disk, and how many bytes all have.
    var shape: (segments: Int, onDisk: Int, bytes: Int) { var s = (0, 0, 0); hand.wait { [self] in s = (segments.count, segments.filter { $0.file != nil }.count, segments.reduce(0) { $0 + $1.size }) }; return s }
    /// Waits until nothing is being joined any more.
    func settle() { while true { var busy = false; hand.wait { [self] in busy = segments.contains(where: \.busy) }; if !busy { return }; joiner.wait {} } }

    // MARK: On the index's thread

    private func begin() { count.lock(); changes += 1; count.unlock() }
    private func end() { count.lock(); changes -= 1; count.unlock() }
    private var waiting: Int { count.lock(); defer { count.unlock() }; return changes }

    /// While more changes wait, what is new is kept for the last of them, because every title counts then again.
    private func tell(_ n: News, all: Bool) -> News {
        let more = waiting > 0
        let gone = Set(n.gone)
        owed.titles.removeAll { gone.contains($0.id) }
        owed.titles += n.titles; owed.gone += n.gone
        if more && !all { return News() }
        var out = owed
        owed = News()
        if all || !out.titles.isEmpty || !out.gone.isEmpty { out.names = galley_index_names(index) }
        return out
    }

    private func says(_ id: UInt32) -> Data? { (fresh[id] ?? text(id)).map { Data($0.utf8) } }

    /// Hands the engine all segments, or some.
    private func with<T>(_ some: [Segment]? = nil, _ use: (UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?, Int) -> T) -> T {
        table(some ?? segments).bytes { use(ground.base.assumingMemoryBound(to: UInt8.self), Ground.size, $0, $1) }
    }
    private func table(_ s: [Segment], dead: [Int]? = nil) -> Data {
        s.enumerated().flatMap { [UInt64($1.at), UInt64($1.size), UInt64(dead?[$0] ?? $1.deadAt), UInt64($1.deadSize)] }.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private func took(_ n: UInt64) -> Data { var d = Data(count: Int(n)); d.fill { _ = galley_index_take(index, $0, $1) }; return d }
    private func read<T: Decodable>(_ n: UInt64, _ none: T) -> T { (try? JSONDecoder().decode(T.self, from: took(n))) ?? none }
    private func numbers(_ n: UInt64) -> [UInt32] { let d = took(n); return d.withUnsafeBytes { p in stride(from: 0, to: p.count - 3, by: 4).map { p.loadUnaligned(fromByteOffset: $0, as: UInt32.self) } } }

    private func learn(_ first: Int) -> News {
        var n = News()
        took(with { galley_index_learn(index, $0, $1, $2, $3, UInt64(first)) }).withUnsafeBytes { p in
            var at = 0
            while at + 9 <= p.count {
                let size = Int(p.loadUnaligned(fromByteOffset: at + 5, as: UInt32.self))
                n.titles.append(Title(id: p.loadUnaligned(fromByteOffset: at, as: UInt32.self), title: String(decoding: p[at + 9..<at + 9 + size], as: UTF8.self), spoken: p[at + 4] == 1))
                at += 9 + size
            }
        }
        return n
    }

    /// Strikes the present version of a note out.
    private func strike(_ id: UInt32) {
        guard id <= top else { top = id; return }
        let w = with { galley_index_where($0, $1, $2, $3, id) }
        guard w != .max else { return }
        mark(&segments[Int(w >> 32)], Int(w & 0xFFFF_FFFF))
    }
    private func mark(_ s: inout Segment, _ d: Int) {
        ground.base.storeBytes(of: ground.base.load(fromByteOffset: s.deadAt + d / 8, as: UInt8.self) | 1 << (d % 8), toByteOffset: s.deadAt + d / 8, as: UInt8.self)
        s.out += 1
    }

    /// Takes a made segment from the engine, into memory or a file. Works on both threads.
    private func made(_ n: UInt64, _ from: UInt64, to folder: URL?, number: Int? = nil) -> Segment? {
        guard n > 0, let at = ground.hold(Int(n)) else { return nil }
        galley_index_made(from, (ground.base + at).assumingMemoryBound(to: UInt8.self), Int(n))
        let b = ground.bytes(at, Int(n)), docs = Int(galley_segment_docs(b.bindMemory(to: UInt8.self).baseAddress, b.count))
        guard docs > 0, docs != 0xFFFF_FFFF, let deadAt = ground.hold((docs + 7) / 8) else { ground.free(at); return nil }
        var s = Segment(file: nil, at: at, size: Int(n), docs: docs, deadAt: deadAt, sum: Shelf.sum(b))
        guard let folder else { return s }
        let name = number ?? next
        if number == nil { next += 1 }
        let u = folder.appendingPathComponent("\(name).seg")
        guard Shelf.store(b, u), let there = ground.map(u, s.size) else { return s }
        ground.free(at)
        s = Segment(file: name, at: there, size: s.size, docs: docs, deadAt: deadAt, sum: s.sum)
        return s
    }

    private func let_go(_ s: Segment) { ground.free(s.at); ground.free(s.deadAt) }

    /// Joins segments here and now.
    private func joinNow(_ which: [Int], onDisk: Bool) {
        guard !which.isEmpty else { return }
        let old = which.map { segments[$0] }
        let new = made(with(old) { galley_index_join(index, $0, $1, $2, $3) }, index, to: onDisk ? folder : nil)
        // With no note left there is no segment; without room for a new one the old ones stay.
        guard new != nil || old.allSatisfy({ $0.out == $0.docs }) else { return }
        for i in which.sorted(by: >) { segments.remove(at: i) }
        if let new { segments.append(new) }
        old.forEach(let_go)
    }

    private var inMemory: [Int] { segments.indices.filter { segments[$0].file == nil && !segments[$0].busy } }

    /// Puts what is only in memory on disk, and the list.
    private func flush() {
        guard folder != nil else { return }
        let old = inMemory
        if !old.isEmpty { joinNow(old, onDisk: true) }
        if inMemory.isEmpty { fresh = [:] }
        note()
    }

    private static let secret = Data("{{secret:".utf8)

    /// Rewrites every segment on disk that still holds an old version of one of these notes, however long ago it was
    /// struck out.
    private func scrub(_ ids: [UInt32]) {
        guard folder != nil, !ids.isEmpty else { return }
        let worn = segments.filter { $0.file != nil && $0.out > 0 }
        guard !worn.isEmpty, let none = ground.hold(worn.map(\.deadSize).max()!) else { return }
        func holds(_ s: Segment, _ id: UInt32, _ dead: Int) -> Bool { table([s], dead: [dead]).bytes { galley_index_where(ground.base.assumingMemoryBound(to: UInt8.self), Ground.size, $0, $1, id) } != .max }
        let files = worn.filter { s in ids.contains { holds(s, $0, none) && !holds(s, $0, s.deadAt) } }.map { $0.file! }
        ground.free(none)
        guard !files.isEmpty else { return }
        // The other thread may be reading the very segments that go.
        joiner.wait {}
        for f in files { if let i = segments.firstIndex(where: { $0.file == f }) { segments[i].busy = false; joinNow([i], onDisk: true) } }
        note()
        DispatchQueue.main.async { self.onKept?() }
        // Also when something else is being joined, which keeps the others from being swept.
        for f in files where !segments.contains(where: { $0.file == f }) { if let folder { try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(f).seg")) } }
    }

    private static let biggest = 256 << 20
    /// So many bytes stay in memory before they go to disk, and so many seconds an index is on trial. The checks make both small.
    static var light = 4 << 20, trial = 8.0

    private func tidy() {
        // Where every note is out there is nothing to join.
        for i in segments.indices.reversed() where !segments[i].busy && segments[i].out == segments[i].docs {
            let s = segments.remove(at: i)
            if s.file != nil { unlisted = true }
            let_go(s)
        }
        let light = inMemory
        if folder != nil, light.reduce(0, { $0 + segments[$1].size }) > Shelf.light { flush(); DispatchQueue.main.async { self.onKept?() } }
        else if light.count > 8 {
            // The small ones only: a big one is not written again for every eight saves.
            let most = light.map { segments[$0].size }.max()!
            let small = light.filter { segments[$0].size * 4 < most }
            joinNow(small.count > 4 ? small : light, onDisk: false)
        }
        if unlisted, waiting == 0 { note(); DispatchQueue.main.async { self.onKept?() } }
        guard folder != nil, !segments.contains(where: \.busy) else { return }
        let files = segments.indices.filter { segments[$0].file != nil }
        var pick: [Int] = []
        if let worn = files.first(where: { segments[$0].out * 2 > segments[$0].docs }) { pick = [worn] }
        else {
            // Four of about the same size become one, four times as big: so each note is written again only a few times.
            func tier(_ i: Int) -> Int { max(0, Int(log2(Double(segments[i].size) / 65536) / 2)) }
            for (_, same) in Dictionary(grouping: files, by: tier).sorted(by: { $0.key < $1.key }) where same.count >= 4 {
                var size = 0
                pick = same.sorted { segments[$0].size < segments[$1].size }.prefix(8).filter { size += segments[$0].size; return size <= Shelf.biggest }
                if pick.count >= 4 { break }
                pick = []
            }
        }
        if !pick.isEmpty { joinBehind(pick) }
    }

    /// Joins segments on the other thread, while these still answer.
    private func joinBehind(_ which: [Int]) {
        for i in which { segments[i].busy = true }
        let old = which.map { segments[$0] }, number = next, home = folder
        next += 1
        // What is struck out from now on is not seen by the other thread, and struck out again at the end.
        let then: [Data] = old.map { Data(ground.bytes($0.deadAt, $0.deadSize)) }
        joiner.run { [self] in
            let copies = then.map { d -> Int in guard let at = ground.hold(max(1, d.count)) else { return -1 }; d.withUnsafeBytes { ground.base.advanced(by: at).copyMemory(from: $0.baseAddress!, byteCount: d.count) }; return at }
            var new: Segment?
            if !copies.contains(-1) {
                let n = table(old, dead: copies).bytes { galley_index_join(join, ground.base.assumingMemoryBound(to: UInt8.self), Ground.size, $0, $1) }
                new = made(n, join, to: home, number: number)
            }
            for c in copies where c >= 0 { ground.free(c) }
            hand.run { [self] in
                // It may have been scrubbed or closed meanwhile.
                let here = old.compactMap { o in segments.firstIndex { $0.file == o.file && $0.busy } }
                guard folder == home, here.count == old.count, var s = new, s.file != nil else {
                    for i in here where folder == home { segments[i].busy = false }
                    if let s = new { let_go(s); if let f = s.file, let home { try? FileManager.default.removeItem(at: home.appendingPathComponent("\(f).seg")) } }
                    return
                }
                for (k, o) in old.enumerated() {
                    let now = ground.bytes(o.deadAt, o.deadSize)
                    for b in 0..<now.count where now[b] != then[k][b] {
                        for bit in 0..<8 where (now[b] ^ then[k][b]) >> bit & 1 == 1 {
                            let p = ground.bytes(o.at, o.size).bindMemory(to: UInt8.self)
                            let id = galley_segment_id(p.baseAddress, p.count, UInt32(b * 8 + bit))
                            let w = with([s]) { galley_index_where($0, $1, $2, $3, id) }
                            if w != .max { mark(&s, Int(w & 0xFFFF_FFFF)) }
                        }
                    }
                }
                for i in here.sorted(by: >) { segments.remove(at: i) }
                segments.insert(s, at: 0)
                old.forEach(let_go)
                note()
                tidy()
            }
        }
    }

    // MARK: The files

    private static func sum(_ b: UnsafeRawBufferPointer) -> Data { var h = SHA256(); h.update(bufferPointer: b); return Data(h.finalize()) }
    private static let magic: UInt64 = 0x3154_5349_4C4C_4147

    /// Writes which segments count and which notes in them do not, then removes the files that no longer do.
    private func note() {
        guard let folder else { return }
        var d = Data()
        let files = segments.filter { $0.file != nil }
        d.add(Shelf.magic); d.add(UInt64(next)); d.add(UInt64(files.count))
        for s in files {
            d.add(UInt64(s.file!)); d.add(UInt64(s.size)); d.add(UInt64(s.docs))
            d.append(s.sum)
            d.append(contentsOf: ground.bytes(s.deadAt, s.deadSize))
        }
        do { try Shelf.write(d, folder.appendingPathComponent("list")) } catch { return }
        unlisted = false
        sweep(folder, Set(files.map { "\($0.file!).seg" }))
    }

    private func sweep(_ folder: URL, _ keep: Set<String>) {
        // One that is being made now has a number, and is not in the list yet.
        guard !segments.contains(where: \.busy) else { return }
        for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where (f.hasSuffix(".seg") || f.hasSuffix(".new")) && !keep.contains(f) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) }
    }

    private func recall(_ place: URL, _ notes: URL) -> Facts? {
        let fm = FileManager.default
        do { try fm.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { return nil }
        // Two of the app on one index would delete each other's files. The second one does without.
        let l = Darwin.open(place.appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o600)
        guard l >= 0, flock(l, LOCK_EX | LOCK_NB) == 0 else { if l >= 0 { Darwin.close(l) }; return nil }
        lock = l
        folder = place
        next = 1
        let trying = place.appendingPathComponent("trying")
        func fail() -> Facts? {
            for s in segments { let_go(s) }
            segments = []
            for n in ["list", "facts"] { try? fm.removeItem(at: place.appendingPathComponent(n)) }
            sweep(place, [])
            return nil
        }
        if fm.fileExists(atPath: trying.path) { try? fm.removeItem(at: trying); return fail() }
        guard let d = Data.checked(place.appendingPathComponent("list")), let facts = Data.checked(place.appendingPathComponent("facts")).flatMap(Facts.init), facts.folder == notes.path else { return fail() }
        var r = Reader(d)
        guard r.number() == Shelf.magic, let next = r.number(), let n = r.number(), n < 10_000 else { return fail() }
        fm.createFile(atPath: trying.path, contents: nil)
        self.next = Int(next)
        for _ in 0..<n {
            guard let file = r.number(), let size = r.number(), let docs = r.number(), let sum = r.take(32), let dead = r.take((Int(docs) + 7) / 8), docs > 0,
                  let at = ground.map(place.appendingPathComponent("\(file).seg"), Int(size)) else { return fail() }
            guard let deadAt = ground.hold(dead.count) else { ground.free(at); return fail() }
            dead.withUnsafeBytes { ground.base.advanced(by: deadAt).copyMemory(from: $0.baseAddress!, byteCount: dead.count) }
            segments.append(Segment(file: Int(file), at: at, size: Int(size), docs: Int(docs), deadAt: deadAt, sum: sum, out: dead.reduce(0) { $0 + $1.nonzeroBitCount }))
            let b = ground.bytes(at, Int(size))
            guard Shelf.sum(b) == sum, Int(galley_segment_docs(b.bindMemory(to: UInt8.self).baseAddress, b.count)) == Int(docs) else { return fail() }
        }
        // A fact counts when it is about the very text that was taken in, and a note when there is a fact about it.
        var left = facts.notes, here: [UInt32] = []
        took(with { galley_index_prints(index, $0, $1, $2, $3) }).withUnsafeBytes { p in
            for at in stride(from: 0, to: p.count - 19, by: 20) {
                let id = p.loadUnaligned(fromByteOffset: at, as: UInt32.self)
                if let f = left.removeValue(forKey: id), f.print.prefix(16).elementsEqual(p[at + 4..<at + 20]) { continue }
                here.append(id)
            }
        }
        // A join that was under way when the app stopped may have left its file.
        sweep(place, Set(segments.map { "\($0.file!).seg" }))
        top = .max
        for id in here { strike(id) }
        top = facts.last
        var f = facts
        for id in left.keys { f.notes[id] = nil }
        for id in here { f.notes[id] = nil }
        return f
    }

    /// What the other thread reads is not taken from under it: it is waited for or, when the app quits, left alone.
    private func shut(waiting: Bool = true) {
        if waiting { joiner.wait {} }
        for s in segments where waiting || !s.busy { let_go(s) }
        segments = []; fresh = [:]; owed = News(); top = 0; unlisted = false
        galley_index_clear(index)
        if let folder { try? FileManager.default.removeItem(at: folder.appendingPathComponent("trying")) }
        folder = nil
        if lock >= 0 { Darwin.close(lock); lock = -1 }
    }

    private static func store(_ b: UnsafeRawBufferPointer, _ u: URL) -> Bool {
        let f = Darwin.open(u.path, O_CREAT | O_TRUNC | O_WRONLY, 0o600)
        guard f >= 0 else { return false }
        defer { Darwin.close(f) }
        var at = 0
        while at < b.count {
            let n = Darwin.write(f, b.baseAddress! + at, min(b.count - at, 1 << 26))
            if n < 0 { if errno == EINTR { continue }; return false }
            at += n
        }
        return fsync(f) == 0
    }

    /// Writes a file with its checksum behind it, in one step.
    private static func write(_ d: Data, _ u: URL) throws {
        let whole = d + Data(SHA256.hash(data: d)), new = u.appendingPathExtension("new")
        guard whole.withUnsafeBytes({ store($0, new) }), rename(new.path, u.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}

extension Facts {
    var data: Data {
        var d = Data(capacity: 64 + notes.count * 100)
        let f = Data(folder.utf8)
        d.add(UInt64(f.count)); d.append(f); d.add(UInt64(last)); d.add(UInt64(notes.count))
        for (id, n) in notes {
            let name = Data(n.name.utf8)
            d.add(UInt64(id)); d.add(UInt64(bitPattern: Int64(n.size))); d.add(n.changed.timeIntervalSinceReferenceDate.bitPattern); d.add(n.inode); d.append(n.print); d.add(UInt64(name.count)); d.append(name)
        }
        return d
    }

    init?(_ d: Data) {
        var r = Reader(d)
        guard let n = r.number(), let f = r.take(Int(n)), let last = r.number(), let count = r.number() else { return nil }
        folder = String(decoding: f, as: UTF8.self)
        self.last = UInt32(truncatingIfNeeded: last)
        notes.reserveCapacity(Int(min(count, 10_000_000)))
        for _ in 0..<count {
            guard let id = r.number(), let size = r.number(), let when = r.number(), let inode = r.number(), let print = r.take(32), let k = r.number(), let name = r.take(Int(k)) else { return nil }
            notes[UInt32(truncatingIfNeeded: id)] = Note(name: String(decoding: name, as: UTF8.self), size: Int(Int64(bitPattern: size)), changed: Date(timeIntervalSinceReferenceDate: Double(bitPattern: when)), inode: inode, print: print)
        }
    }
}

private struct Reader {
    let d: Data
    var at = 0
    init(_ d: Data) { self.d = d }
    mutating func number() -> UInt64? {
        guard at + 8 <= d.count else { return nil }
        defer { at += 8 }
        return d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt64.self) }
    }
    mutating func take(_ n: Int) -> Data? {
        guard n >= 0, n <= d.count - at else { return nil }
        defer { at += n }
        return d.withUnsafeBytes { Data($0[at..<at + n]) }
    }
}

private extension Data {
    mutating func add(_ n: UInt64) { Swift.withUnsafeBytes(of: n) { append(contentsOf: $0) } }
    mutating func fill(_ use: (UnsafeMutablePointer<UInt8>?, Int) -> Void) { if !isEmpty { withUnsafeMutableBytes { use($0.bindMemory(to: UInt8.self).baseAddress, $0.count) } } }
    /// A file whose checksum is right, without it.
    static func checked(_ u: URL) -> Data? {
        guard let d = try? Data(contentsOf: u), d.count >= 32, Data(SHA256.hash(data: d.dropLast(32))) == d.suffix(32) else { return nil }
        return Data(d.dropLast(32))
    }
}
