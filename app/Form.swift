import Foundation

/// Gives plain lines their marks. What each line is comes from the engine, and so does the check that no word
/// changed; this decides which lines are up for it.
enum Form {
    /// Lines that carry marks of their own, or stand inside code, math or a list item, are never touched.
    private static let marked = try! NSRegularExpression(pattern: #"^\s*(#{1,6}\s|>|[-*+•]\s|\d{1,4}[.)]\s|\||\$\$|```|~~~|-{3,}|\[\^|\\\[|\\\]|!\[)|^\s{2,}"#)
    static func isMarked(_ line: String) -> Bool { marked.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) != nil }

    /// `edits` go from the last to the first, so that places before a change stay right. `seen` are the parts
    /// that are settled now, changed or not.
    struct Outcome { var edits: [(range: NSRange, new: String)] = [], seen: [NSRange] = [], refused = false }

    /// With a caret, somebody is typing: a line stays open while what follows could still tell what it is.
    static func edits(_ text: NSString, _ lines: [Editor.Line], _ desk: Desk, caret: Int?, open: (Editor.Line) -> Bool) -> Outcome {
        var out = Outcome()
        let read = desk.guess(text as String)
        guard !lines.isEmpty, lines.count == read.count else { return out }
        var parts: [Range<Int>] = []
        var i = 0
        while i < lines.count {
            guard !isMarked(lines[i].text), open(lines[i]) else { i += 1; continue }
            var k = i + 1
            while k < lines.count, !isMarked(lines[k].text), open(lines[k]) { k += 1 }
            parts.append(i..<k)
            i = k
        }
        for part in parts.reversed() {
            var end = part.upperBound
            if let caret {
                while end > part.lowerBound {
                    let r = read[end - 1], after = lines.count - end, plain = r.kind == "paragraph" || r.kind == "more"
                    let going = r.kind == "code" && caret == NSMaxRange(lines[end - 1].range) + 1
                    if plain && after < 2 || r.sure < 60 && after < 3 || going { end -= 1 } else { break }
                }
            }
            guard end > part.lowerBound else { continue }
            let first = lines[part.lowerBound].range, r = NSRange(location: first.location, length: NSMaxRange(lines[end - 1].range) - first.location)
            var plan = (part.lowerBound..<end).map { read[$0].kind }
            // The first line may go on from the line above it.
            var before = ""
            if part.lowerBound > 0, NSMaxRange(lines[part.lowerBound - 1].range) + 1 == first.location {
                let up = read[part.lowerBound - 1].kind, k = plan[0]
                if k == "number", up == "number", let n = Int(lines[part.lowerBound - 1].text.trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) { plan[0] = "number \(n + 1)" }
                if k != up && k != "more" || k == "paragraph" { before = "\n" }
            }
            guard let new = desk.shape(text.substring(with: r), plan: plan.joined(separator: "\n")) else { out.refused = true; continue }
            out.seen.append(r)
            guard new != text.substring(with: r) else { continue }
            let next = end < lines.count && NSMaxRange(r) + 1 == lines[end].range.location && read[end].kind != read[end - 1].kind && read[end].kind != "more"
            out.edits.append((r, before + new + (next ? "\n" : "")))
        }
        return out
    }

    /// A whole text with its marks.
    static func whole(_ s: String, _ desk: Desk) -> (text: String, refused: Bool) {
        let t = NSMutableString(string: s)
        var inside: [Int: Int] = [:], state = 0
        let lines = Editor.lines(of: t) { line, _ in
            let was = state
            state = Editor.after(t.substring(with: line), was)
            inside[line.location] = max(was, state)
        }
        let done = edits(t, lines, desk, caret: nil) { inside[$0.range.location] == 0 }
        for e in done.edits { t.replaceCharacters(in: e.range, with: e.new) }
        return (t as String, done.refused)
    }
}
