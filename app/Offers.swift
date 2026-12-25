import Foundation

/// The titles to choose from while the name of a link is being written. They are looked through on a thread of their
/// own, as one stretch of letters without case and accents, so that a hundred thousand of them do not hold up a key.
final class Offers {
    private let work = DispatchQueue(label: "galley.offers", qos: .userInteractive)
    // Only touched on the queue.
    private var built = -1, letters: [UInt8] = [], starts: [Int] = [], sorted: [Shelf.Title] = []

    private static func plain(_ t: String) -> String { t.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// The best eight for `part`: those that begin with it, then those that have it, each by the alphabet. `turn` says
    /// which titles these are, so that they are put in order once.
    func like(_ part: String, _ titles: [UInt32: Shelf.Title], turn: Int, but: UInt32?, then: @escaping ([String]) -> Void) {
        work.async { [self] in
            let best = best(part, titles, turn, but)
            DispatchQueue.main.async { then(best) }
        }
    }

    /// The same at once, for a caller that waits.
    func like(_ part: String, _ titles: [UInt32: Shelf.Title], turn: Int, but: UInt32?) -> [String] { work.sync { best(part, titles, turn, but) } }

    private func best(_ part: String, _ titles: [UInt32: Shelf.Title], _ turn: Int, _ but: UInt32?) -> [String] {
        if turn != built { build(titles); built = turn }
        return search(Array(Offers.plain(part).utf8), but)
    }

    private func build(_ titles: [UInt32: Shelf.Title]) {
        let all = titles.values.map { (Offers.plain($0.title), $0) }.sorted { ($0.0, $0.1.id) < ($1.0, $1.1.id) }
        letters = []; starts = []
        sorted = all.map(\.1)
        for a in all { starts.append(letters.count); letters += a.0.utf8; letters.append(10) }
        starts.append(letters.count)
    }

    private func search(_ part: [UInt8], _ but: UInt32?) -> [String] {
        if part.isEmpty { return sorted.lazy.filter { $0.id != but }.prefix(8).map(\.title) }
        var first: [String] = [], other: [String] = []
        letters.withUnsafeBytes { all in
            var at = 0
            while first.count < 8, at < all.count, let p = memmem(all.baseAddress! + at, all.count - at, part, part.count) {
                let hit = p - UnsafeMutableRawPointer(mutating: all.baseAddress!)
                // Which title that is: the last one that starts there or before.
                var low = 0, high = sorted.count
                while high - low > 1 { let mid = (low + high) / 2; if starts[mid] <= hit { low = mid } else { high = mid } }
                if sorted[low].id != but { if hit == starts[low] { first.append(sorted[low].title) } else if other.count < 8 { other.append(sorted[low].title) } }
                at = starts[low + 1]
            }
        }
        return Array((first + other).prefix(8))
    }
}
