import Foundation

/// Knows all notes: search, links and what is related. It works on a thread of its own, so a big folder never
/// holds up typing; answers come back on the main thread.
final class Shelf {
    struct Title: Decodable { let id: UInt32, title: String, spoken: Bool }
    struct Hit: Decodable { let id: UInt32, title: String, snippet: String, marks: [Int] }
    struct Near: Decodable, Equatable { let id: UInt32, title: String, why: String }
    /// What a request asks for, and the notes it is about.
    struct Wish: Decodable { struct Note: Decodable { let id: UInt32, title: String }; var kind = "other", about = "", notes: [Note] = [] }
    /// Two notes that say the same: `less` stands in `more`, as a whole or by so many hundredths.
    struct Twin: Decodable { let more: UInt32, less: UInt32, kind: String, share: Int }
    struct Whole: Decodable { var text = "", left = 0 }
    struct Kin: Decodable, Equatable { var links: [Near] = [], back: [Near] = [], related: [Near] = [] }

    private var jobs: [() -> Void] = []
    private let lock = NSCondition()
    private var shelf: UInt64 = 0

    init() {
        let t = Thread { [weak self] in
            blood_thread_enter()
            self?.shelf = galley_shelf()
            while let job = self?.next() { autoreleasepool { job() } }
            blood_thread_leave()
        }
        t.stackSize = 8 << 20
        t.qualityOfService = .userInitiated
        t.start()
    }

    private func next() -> (() -> Void)? {
        lock.lock(); defer { lock.unlock() }
        while jobs.isEmpty { lock.wait() }
        return jobs.removeFirst()
    }

    private func run(_ job: @escaping () -> Void) { lock.lock(); jobs.append(job); lock.signal(); lock.unlock() }

    /// Puts notes on the shelf, takes others off, then tells the titles of all.
    func change(put: [(UInt32, String, String)], drop: [UInt32] = [], then: @escaping ([Title]) -> Void) {
        run { [self] in
            for id in drop { galley_shelf_drop(shelf, id) }
            for (id, file, text) in put { Data(file.utf8).bytes { f, fn in Data(text.utf8).bytes { t, tn in galley_shelf_put(shelf, id, f, fn, t, tn) } } }
            answer(galley_shelf_titles(shelf), [Title](), then)
        }
    }

    func search(_ words: String, then: @escaping ([Hit]) -> Void) {
        run { [self] in answer(Data(words.utf8).bytes { galley_shelf_search(shelf, $0, $1, 40) }, [Hit](), then) }
    }

    func kin(_ id: UInt32, then: @escaping (Kin) -> Void) { run { [self] in answer(galley_shelf_kin(shelf, id), Kin(), then) } }

    func wish(_ ask: String, now: UInt32, then: @escaping (Wish) -> Void) { run { [self] in answer(Data(ask.utf8).bytes { galley_shelf_wish(shelf, $0, $1, now) }, Wish(), then) } }
    func twins(then: @escaping ([Twin]) -> Void) { run { [self] in answer(galley_shelf_twins(shelf), [Twin](), then) } }

    /// One text made of several notes, under a title or none.
    func merge(_ title: String, _ ids: [UInt32], then: @escaping (Whole) -> Void) {
        run { [self] in
            let list = ids.withUnsafeBufferPointer { Data(buffer: $0) }
            answer(Data(title.utf8).bytes { t, tn in list.bytes { galley_shelf_merge(shelf, t, tn, $0, $1) } }, Whole(), then)
        }
    }

    private func answer<T: Decodable>(_ n: UInt64, _ none: T, _ then: @escaping (T) -> Void) {
        var d = Data(count: Int(n))
        if n > 0 { d.withUnsafeMutableBytes { _ = galley_shelf_take(shelf, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) } }
        let v = (try? JSONDecoder().decode(T.self, from: d)) ?? none
        DispatchQueue.main.async { then(v) }
    }
}
