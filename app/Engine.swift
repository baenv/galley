import CoreText
import Foundation

/// The engine sets the open note. One per app, on the main thread.
final class Desk {
    private let desk: UInt64

    struct Facts: Decodable {
        struct Heading: Decodable { let text: String, level: Int, from: Int }
        struct Link: Decodable { let kind: String, to: String, id: UInt32 }
        struct Trouble: Decodable { let from: Int, to: Int, text: String }
        var title = "", pages = 0, words = 0, fresh = 0
        var outline: [Heading] = [], links: [Link] = [], troubles: [Trouble] = [], images: [String] = []
    }

    /// Reads the fonts from a folder; nil when one is missing or broken.
    init?(fonts: URL) {
        desk = galley_desk()
        var files = Type.files.enumerated().map { (UInt64($0.offset), $0.element + ".gm") }
        files += [(100, "latinmodern-math.otf"), (101, "hyph-en-us.pat.txt"), (102, "hyph-en-us.hyp.txt")]
        for (what, name) in files {
            guard let d = try? Data(contentsOf: fonts.appendingPathComponent(name)), d.bytes({ galley_desk_load(desk, what, $0, $1) }) == 1 else { return nil }
        }
        guard galley_desk_ready(desk) == 1 else { return nil }
    }

    /// Sets a note as it is printed, and answers how many pages it has.
    func set(_ id: UInt32, _ text: String) -> Int { Int(Data(text.utf8).bytes { galley_desk_set(desk, id, $0, $1) }) }
    /// Sets a note as it is worked on. Marks show only where the caret is.
    func show(_ id: UInt32, _ text: Data, caret: Int?) -> Int { Int(text.bytes { galley_desk_show(desk, id, $0, $1, UInt64(caret ?? 0xFFFF_FFFF)) }) }

    /// Where a byte of the note is on its pages, in TeX points.
    struct Spot: Equatable { let page: Int, x: CGFloat, top: CGFloat, bottom: CGFloat }
    func caret(_ at: Int) -> Spot? {
        let d = take(galley_desk_caret(desk, UInt64(at)))
        return d.count < 16 ? nil : d.withUnsafeBytes { p in Spot(page: Int(p.loadUnaligned(as: UInt32.self)), x: Desk.float(p, 4), top: Desk.float(p, 8), bottom: Desk.float(p, 12)) }
    }
    func patches(_ from: Int, _ to: Int) -> [(page: Int, box: CGRect)] {
        let d = take(galley_desk_patches(desk, UInt64(from), UInt64(to)))
        return d.withUnsafeBytes { p in stride(from: 0, to: d.count - 19, by: 20).map { (Int(p.loadUnaligned(fromByteOffset: $0, as: UInt32.self)), CGRect(x: Desk.float(p, $0 + 4), y: Desk.float(p, $0 + 8), width: Desk.float(p, $0 + 12), height: Desk.float(p, $0 + 16))) } }
    }
    private static func float(_ p: UnsafeRawBufferPointer, _ at: Int) -> CGFloat { CGFloat(p.loadUnaligned(fromByteOffset: at, as: Float.self)) }
    func hit(_ page: Int, _ at: CGPoint) -> Int { Int(galley_desk_hit(desk, UInt64(page), Float(at.x), Float(at.y))) }
    func step(_ at: Int, down: Bool, x: CGFloat) -> Int { Int(galley_desk_step(desk, UInt64(at), down ? 1 : 0, Float(x))) }
    func edge(_ at: Int, end: Bool) -> Int { Int(galley_desk_edge(desk, UInt64(at), end ? 1 : 0)) }
    func snap(_ at: Int) -> Int { Int(galley_desk_snap(desk, UInt64(at))) }
    func extent(_ page: Int) -> (top: CGFloat, bottom: CGFloat) { let e = galley_desk_extent(desk, UInt64(page)); return (CGFloat(Float(bitPattern: UInt32(truncatingIfNeeded: e))), CGFloat(Float(bitPattern: UInt32(e >> 32)))) }
    func image(_ name: String, _ size: CGSize) { Data(name.utf8).bytes { galley_desk_image(desk, $0, $1, Float(size.width), Float(size.height)) } }
    /// Takes the table of all titles that the shelf made. It can be taken once.
    func know(_ names: UInt64) { galley_desk_know(desk, names) }
    func stamp(_ page: Int) -> UInt64 { galley_desk_stamp(desk, UInt64(page)) }
    func page(_ page: Int) -> Sheet { Sheet(take(galley_desk_page(desk, UInt64(page)))) }
    var latex: String { String(decoding: take(galley_desk_latex(desk)), as: UTF8.self) }
    var facts: Facts { (try? JSONDecoder().decode(Facts.self, from: take(galley_desk_facts(desk)))) ?? Facts() }

    struct Guess { let kind: String, sure: Int }

    /// What each line that is not empty reads as, and how sure that is in hundredths.
    func guess(_ text: String) -> [Guess] {
        let n = Data(text.utf8).bytes { galley_desk_guess(desk, $0, $1) }
        return String(decoding: take(n), as: UTF8.self).split(separator: "\n").map { let p = $0.split(separator: " "); return Guess(kind: String(p[0]), sure: p.count > 1 ? Int(p[1]) ?? 0 : 0) }
    }

    /// Puts Markdown marks around lines, or answers nil when any word would come out changed.
    func shape(_ text: String, plan: String) -> String? {
        let n = Data(text.utf8).bytes { s, sn in Data(plan.utf8).bytes { p, pn in galley_desk_shape(desk, s, sn, p, pn) } }
        return n == 0 ? nil : String(decoding: take(n), as: UTF8.self)
    }

    private func take(_ n: UInt64) -> Data {
        var d = Data(count: Int(n))
        if n > 0 { d.withUnsafeMutableBytes { _ = galley_desk_take(desk, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) } }
        return d
    }
}

extension Data {
    /// Lends the bytes to a C call; an empty value still has an address.
    @discardableResult
    func bytes<T>(_ use: (UnsafePointer<UInt8>?, Int) -> T) -> T {
        if isEmpty { var none: UInt8 = 0; return use(&none, 0) }
        return withUnsafeBytes { use($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
    }
}
