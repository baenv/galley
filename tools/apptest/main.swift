// Checks the whole app without showing it: types into the page, asks in the box, writes the files. Run it with tools/apptest.sh.
import AppKit
import PDFKit

setvbuf(stdout, nil, _IOLBF, 0)
let root = FileManager.default.temporaryDirectory.appendingPathComponent("galley-apptest-\(getpid())", isDirectory: true).resolvingSymlinksInPath()
let notes = root.appendingPathComponent("notes", isDirectory: true), here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
func file(_ n: String) -> String? { try? String(contentsOf: notes.appendingPathComponent(n + ".md"), encoding: .utf8) }
func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: notes.path)) ?? []).filter { $0.hasSuffix(".md") }.map { String($0.dropLast(3)) }.sorted() }
func write(_ n: String, _ t: String) throws { try t.write(to: notes.appendingPathComponent(n + ".md"), atomically: true, encoding: .utf8) }

let samples = try FileManager.default.contentsOfDirectory(at: here.appendingPathComponent("app/first"), includingPropertiesForKeys: nil)
for u in samples { try FileManager.default.copyItem(at: u, to: notes.appendingPathComponent(u.lastPathComponent)) }
let heat = file("The Heat Equation")!
try write("Heat copy", heat)
let ideas = "Heat ideas\n\n- ask about insulation\n- measure the bar again\n\nThe rod loses heat at both ends, which the first model leaves out completely.\n"
try write("Heat ideas", ideas)
let twice = "# Meeting\n\nAnna and Bo were there, and we talked about the rod.\n\nWe meet again in March.\n\nAnna and Bo were there, and we talked about the rod.\n"
try write("Meeting", twice)

setenv("GALLEY_FOLDER", notes.path, 1)
setenv("GALLEY_HISTORY", root.appendingPathComponent("history.git").path, 1)
setenv("GALLEY_CLAUDE", here.appendingPathComponent("tools/apptest/claude.py").path, 1)
for k in ["claude", "types", "suggests", "open", "notSecret", "hidden"] { UserDefaults.standard.removeObject(forKey: k) }
UserDefaults.standard.set(false, forKey: "suggests")
Type.folder = here.appendingPathComponent("fonts")
Face.load(Type.folder)
NSApplication.shared.setActivationPolicy(.prohibited)
let app = App(fonts: Type.folder, first: here.appendingPathComponent("app/first"))!
NSApp.delegate = app
app.shown = false

var bad = 0, good = 0
func check(_ ok: Bool, _ what: String, _ more: @autoclosure () -> Any = "") { if ok { good += 1 } else { bad += 1; print("NOT OK: \(what)  \(more())") } }
func wait(_ secs: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: secs)) }
@discardableResult func until(_ secs: Double = 6, _ ok: () -> Bool) -> Bool { let end = Date(timeIntervalSinceNow: secs); while !ok() { if Date() > end { return false }; wait(0.01) }; return true }
func picture(_ name: String) {
    guard let v = app.window.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
    v.cacheDisplay(in: v.bounds, to: r)
    try? r.representation(using: .png, properties: [:])?.write(to: here.appendingPathComponent("out/app-\(name).png"))
}

app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
check(until { app.titles.count == 6 }, "all notes are read", app.titles.count)
let page = app.editor
func id(_ title: String) -> UInt32 { app.store.notes.values.first { $0.name == title }?.id ?? 0 }
func open(_ title: String) { app.open(id(title)); until { app.now == id(title) && page.isEditable && !page.string.isEmpty } ; app.window.makeFirstResponder(page) }
/// Types as a person does, key by key.
func type(_ s: String) { for c in s { if c == "\n" { page.insertNewline(nil) } else { page.insertText(String(c), replacementRange: page.selectedRange()) }; wait(0.002) } }
/// Where the caret stands on the page.
func caret() -> CGPoint { let r = app.desk.caret(page.byte(page.selectedRange().location)).map(app.paper.box(of:)) ?? .zero; return CGPoint(x: r.minX, y: r.minY) }
func fresh() { app.newNote(nil); until { page.string.isEmpty } }
/// Letters and digits only, which formatting may never change.
func letters(_ s: String) -> String { String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }) }
@discardableResult func ask(_ w: String, _ secs: Double = 8) -> Talk { app.ask(w); let t = app.chat.talks.last!; until(secs) { t.stage != .working }; return t }
func pick(_ t: Talk, _ c: Int, _ o: [Int]) { t.choices[c].picked = Set(o); t.choices[c].sent = true; t.choices[c].then(o) }
@discardableResult func undo(_ t: Talk) -> String { var said: String?; let u = t.undo; t.undo = nil; u?({ said = $0 }); until { said != nil }; return said ?? "nothing to undo" }

// Typing

fresh()
type("Hello this is plan for today")
let a = caret()
type("\n")
let b = caret()
type("\n")
let c = caret()
check(b.x < a.x && b.y > a.y && c.x == b.x && c.y - b.y > 5 && abs((c.y - b.y) - (b.y - a.y)) < 1.5, "Return goes down one line to the left edge", (a, b, c))
type("1")
let one = caret()
check(one.y == c.y, "a letter goes where the caret stood", (c, one))
type(".")
check(caret().y == c.y, "a dot moves nothing down", caret())
type(" ")
check(caret().y == c.y && caret().x > c.x, "the number of an empty item is there once, with the caret after it", caret())
picture("item")
type("buy milk\ncall Anna\n\n")
check(page.string == "Hello this is plan for today\n\n1. buy milk\n2. call Anna\n\n", "Return goes on with a list, and ends it", page.string.debugDescription)
type("so far")
check(caret().y > c.y, "and the text goes on below")

fresh()
// Return writes the second bullet, so it is not typed.
let rough = "Lecture 3\nheat in a rod\n\nthings to remember\n- the rod is thin\n- the ends are cold\n\n"
type(rough.replacingOccurrences(of: "thin\n- ", with: "thin\n"))
check(page.string == rough, "nothing changes while it is typed", page.string.debugDescription)
type("and one more line")
until(4) { page.string != rough + "and one more line" }
let shaped = page.string
check(shaped.contains("#"), "what was left behind gets its marks", shaped.debugDescription)
check(letters(shaped) == letters(rough + "and one more line"), "with every word")
picture("typed")
page.undoManager?.undo()
check(page.string == rough + "and one more line", "undo takes the marks off", page.string.debugDescription)
let back = page.selectedRange()
check(back.length == 0 && back.location == page.text.length, "and the caret is where it was, with nothing chosen", back)
page.undoManager?.redo()
check(page.string == shaped && page.selectedRange().length == 0, "redo", page.selectedRange())
page.undoManager?.undo()
type(" here")
wait(1.8)
check(page.string == rough + "and one more line here", "and they stay off", page.string.debugDescription)

// Vietnamese, as the input methods send it

func marked(_ s: String) { page.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)) }
func done(_ s: String) { page.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
fresh()
for (steps, word) in [(["t", "ti", "tie", "ti\u{ea}", "ti\u{ea}n", "ti\u{ea}ng", "ti\u{1ebf}ng"], "ti\u{1ebf}ng"), (["v", "vi", "vie", "vi\u{ea}", "vi\u{ea}t", "vi\u{1ec7}t"], "vi\u{1ec7}t")] {
    for m in steps { marked(m) }
    check(page.hasMarkedText() && page.string.hasSuffix(word), "letters being put together are on the page", page.string)
    done(word); type(" ")
}
check(page.string == "ti\u{1ebf}ng vi\u{1ec7}t " && !page.hasMarkedText(), "and stand there once when they are done", page.string)
let end = caret()
marked("\u{111}")
check(caret().x > end.x, "the caret goes on after them", (end, caret()))
let spot = page.firstRect(forCharacterRange: page.markedRange(), actualRange: nil)
check(spot.height > 4 && app.window.frame.insetBy(dx: -2, dy: -2).contains(spot), "the input method's window stands by the letters", (spot, app.window.frame))
picture("marked")
done("\u{111}"); page.undoManager?.undo()
check(!page.string.contains("\u{111}"), "undo takes them", page.string)
// Others take a letter back and type another in its place.
fresh()
func again(_ s: String) { page.deleteBackward(nil); type(s) }
type("- d"); again("\u{111}"); type("o"); again("\u{1ecd}"); type("c\nto"); again("\u{f4}"); again("\u{1ed1}"); type("t\n\ne"); again("\u{ea}")
check(page.string == "- \u{111}\u{1ecd}c\n- t\u{1ed1}t\n\n\u{ea}", "a letter taken back and typed anew, in a list and below it", page.string.debugDescription)
// A long word that is not done holds the marks back, and loses nothing.
fresh()
type("B\u{e0}i gi\u{1ea3}ng 3\nnhi\u{1ec7}t trong thanh\n\nnh\u{1eef}ng \u{111}i\u{1ec1}u c\u{1ea7}n nh\u{1edb}\n- thanh m\u{1ecf}ng\nhai \u{111}\u{1ea7}u l\u{1ea1}nh\n\nv\u{e0} ")
marked("m\u{1ed9}")
let typed = page.string
wait(1.8)
check(page.string == typed && page.hasMarkedText(), "nothing is formatted under an input method", page.string)
marked("m\u{1ed9}t"); done("m\u{1ed9}t")
until(4) { page.string.contains("#") }
check(page.string.contains("#") && letters(page.string) == letters(typed.dropLast(2) + "m\u{1ed9}t"), "and then with every word", page.string)
marked("x")
app.formatNote(nil)
check(!page.hasMarkedText() && letters(page.string) == letters(typed.dropLast(2) + "m\u{1ed9}tx"), "the button takes them as they stand", page.string)
check(app.strip.says?.contains("ormatted") ?? false, "it says so")

// Pictures

let board = NSPasteboard(name: .init("galley-apptest-\(getpid())"))
let dots = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 40, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
for x in 0..<60 { for y in 0..<40 { dots.setColor(NSColor(deviceRed: 0.7, green: 0.1, blue: CGFloat(y) / 40, alpha: 1), atX: x, y: y) } }
fresh()
check(app.strip.says == nil, "and that is gone with the note, with its undo", app.strip.says ?? "")
type("One line\n\nAnother line")
board.clearContents(); board.setData(dots.representation(using: .png, properties: [:]), forType: .png)
check(page.takePictures(board, NSRange(location: 2, length: 0)), "a picture is taken")
check(page.string == "One line\n\n![](images/picture.png)\n\nAnother line", "and stands below the line it was dropped on", page.string.debugDescription)
check(FileManager.default.fileExists(atPath: notes.appendingPathComponent("images/picture.png").path) && app.facts.troubles.isEmpty, "it is kept beside the notes", app.facts.troubles)
let tiff = root.appendingPathComponent("My photo [1].tiff")
try dots.tiffRepresentation!.write(to: tiff)
board.clearContents(); board.writeObjects([tiff as NSURL])
check(page.takePictures(board, NSRange(location: page.text.length, length: 0)), "a file too")
check(page.string.hasSuffix("Another line\n\n![](images/My-photo--1-.png)\n\n") && NSImage(contentsOf: notes.appendingPathComponent("images/My-photo--1-.png")) != nil, "as PNG, under a name LaTeX can read", page.string.debugDescription)
/// How many pictures stand on the first page.
func shown() -> Int { app.desk.page(0).pictures.count }
let soon = root.appendingPathComponent("soon", isDirectory: true)
try FileManager.default.createDirectory(at: soon, withIntermediateDirectories: true)
try app.tex(to: soon.appendingPathComponent("soon.tex"))
check(FileManager.default.fileExists(atPath: soon.appendingPathComponent("images/My-photo--1-.png").path), "a note exported at once has the picture that was just dropped")
check(until(2) { shown() == 2 }, "both are seen", shown())
picture("pictures")
let pic = notes.appendingPathComponent("images/late.png")
type("![](images/late.png)\n\n")
wait(0.3)
check(shown() == 2, "one that is not there yet is not")
try FileManager.default.copyItem(at: notes.appendingPathComponent("images/picture.png"), to: pic)
app.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
check(until(2) { shown() == 3 }, "and is once it has come", shown())
page.undoManager?.undo()
page.undoManager?.undo(); page.undoManager?.undo()
check(!page.string.contains("!["), "undo of pictures", page.string.debugDescription)
board.clearContents(); board.setString("words", forType: .string)
check(!page.takePictures(board, NSRange(location: 0, length: 0)), "words are no picture")
board.releaseGlobally()

// Asking

let t0 = ask("format all notes")
check(t0.answer.contains("every word is as"), "format all notes", t0.answer)
wait(0.2)
for u in samples { let n = Store.stem(u); check(file(n) == (try? String(contentsOf: u, encoding: .utf8)), "a note with its marks is left alone: \(n)") }
check(file("Heat ideas")?.hasPrefix("# Heat ideas\n") ?? false, "a rough one gets them", file("Heat ideas") ?? "")
check(undo(t0) == "" && file("Heat ideas") == ideas, "undo of format", file("Heat ideas") ?? "")
ask("format all notes")

open("Meeting")
let t1 = ask("remove what stands twice in this note")
check(page.string.components(separatedBy: "Anna and Bo").count == 2 && page.string.contains("March"), "repeats go", page.string)
check(undo(t1) == "" && page.string == twice, "undo of repeats", page.string)

let before = files()
let t2 = ask("combine my notes about heat")
check(files() == before && t2.waits && t2.choices[0].many && t2.choices[0].picked.count > 1, "nothing is combined before the notes are ticked", t2.choices.map(\.options))
check(t2.choices[0].options.allSatisfy { !$0.words.isEmpty }, "and each is named")
pick(t2, 0, t2.choices[0].picked.sorted())
check(until { page.string.hasPrefix("# Notes about heat") }, "combine opens the new note", page.string.prefix(60))
let whole = page.string
check(whole.contains("insulation") && whole.contains("Separating the variables") && !whole.contains("Welcome to Galley"), "it has the notes about heat, and only those")
check(whole.components(separatedBy: "## The Heat Equation").count == 2, "a copy is in it once")
picture("combine")
check(until { t2.stage == .done && !t2.asks } && t2.choices[0].options[0].words == "keep them" && t2.choices[0].options[1].words.contains("trash"), "keeping the old notes comes first", t2.choices.map(\.options))
check(t2.left == 1 && !t2.waits, "a question that is left is not called done")
pick(t2, 0, [1])
check(until { t2.answer.contains("Trash") } && !files().contains("Heat ideas") && files().contains("Notes about heat"), "the old ones go to the Trash", files())
check(undo(t2) == "", "undo of combine")
check(t2.left == 0, "and nothing is asked about it any more")
check(until { files() == before } && app.now == id("Meeting"), "all of them are back, and the note that was open is open", (files(), app.now ?? 0))

let t12 = ask("combine my notes about heat")
pick(t12, 0, t12.choices[0].picked.sorted())
until { t12.stage == .done && !t12.asks }
until { page.string.hasPrefix("# Notes about heat") }
page.setSelectedRange(NSRange(location: 0, length: page.text.length)); type("Gone. ")
pick(t12, 0, [1])
until { t12.answer.contains("stay") }
check(files().contains("Heat ideas") && files().contains("The Heat Equation"), "a combined note that was written over takes nothing to the Trash", (t12.answer, files()))
app.trash(nil)
check(app.now == nil && !page.isEditable, "with no note open nothing can be typed")
check(until { files() == before }, "it can be thrown away by hand", files()); t12.undo = nil
open("Meeting")

let t3 = ask("find duplicates")
check(t3.left > 0 && t3.choices[0].picked.isEmpty && t3.choices[0].go(1) == "move 1 note to the trash", "no duplicate is ticked beforehand, and the button says how much goes", t3.choices[0].picked)
t3.choices[0].options[0].see?()
check(app.compare != nil, "two notes can be seen side by side before one goes")
app.compare?.onClose?()
check(app.compare == nil, "and the page is back")
check(t3.choices.first?.options.count == 1 && (t3.choices[0].options[0].words + (t3.choices[0].options[0].why ?? "")).contains("(Heat copy)"), "two notes that say the same", t3.choices.map(\.options))
pick(t3, 0, [0])
check(until { files().count == before.count - 1 }, "one goes", files())
let t4 = ask("undo")
check(until { files() == before }, "undo by asking", (t4.answer, files()))
let t5 = ask("undo")
check(until { file("Heat ideas") == ideas }, "and once more, for the one before", (t5.answer, file("Heat ideas") ?? ""))

let t9 = ask("find duplicates")
try write("Heat copy", heat + "\nWritten on.\n")
pick(t9, 0, [0])
until { t9.answer.contains("stays") }
check(files() == before && t9.answer.contains("stays"), "a copy that was written on since is not thrown away", (t9.answer, files()))
try write("Heat copy", heat)
wait(0.8)

check(ask("find the notes about insulation").rows.map(\.title).first?.contains("Heat ideas") ?? false, "find")
ask("open the fourier series"); check(until { page.string.hasPrefix("# The Fourier Series") }, "open", page.string.prefix(40))
check(ask("help").answer.contains("format all notes"), "help")
check(ask("find the notes about zebras").answer.hasPrefix("No note"), "find nothing")

// Claude, played by a script

let saw = root.appendingPathComponent("saw")
setenv("GALLEY_SAW", saw.path, 1)
until { app.hasClaude }
let t6 = ask("write a summary of heat")
let all6 = app.store.notes.count, c6 = t6.choices[0], near6 = c6.group?.from ?? 0
check(t6.waits && c6.many && near6 > 0 && c6.picked == Set(0..<near6) && c6.group?.words == "the other \(all6 - near6) notes" && c6.options.count == all6 && c6.options.contains { $0.words.hasPrefix("The Heat Equation") }, "the notes it is about are ticked, and the rest are there to be ticked", c6.options)
check(c6.go(near6) == "send \(near6) note\(near6 == 1 ? "" : "s"), this once" && c6.also.map(\.words) == ["don't send", "always send all"], "it says how many go, and the widest yes stands last", (c6.go(near6), c6.also.map(\.words)))
check(!FileManager.default.fileExists(atPath: saw.path), "nothing leaves before it is allowed", t6.answer)
let said6 = t6.answer, less6 = Set(0..<near6).subtracting([0]).union([near6])
t6.choices[0].picked = less6
t6.choices[0].sent = true; t6.choices[0].also[1].does()
check(!app.mayClaude && t6.waits && t6.choices[0].question.contains("all \(all6) notes") && !FileManager.default.fileExists(atPath: saw.path), "always is asked about once more, with how many go", t6.choices.map(\.question))
pick(t6, 0, [0])
check(t6.waits && t6.answer == said6 && t6.choices[0].many && t6.choices[0].picked == less6 && !app.mayClaude, "and going back brings the first question back with the ticks as they were", (t6.answer, t6.choices[0].picked))
t6.choices[0].sent = true; c6.also[0].does()
check(t6.answer == "Nothing was sent." && !FileManager.default.fileExists(atPath: saw.path), "no means no", t6.answer)
let t7 = ask("write a summary of heat")
pick(t7, 0, t7.choices[0].picked.sorted())
check(until(10) { t7.stage == .done && t7.answer.hasPrefix("I wrote") }, "Claude answers", (t7.stage, t7.answer))
check(!app.mayClaude, "once is once")
check(until { files().contains("Summary of Heat") } && file("The Heat Equation")!.contains("[[Summary of Heat]]"), "its changes are in the notes", files())
check(until { page.string.hasPrefix("# Summary of Heat") } && t7.choices.count == 1, "it opens what it made, and asks", t7.choices.map(\.question))
picture("claude")
check(!((try? String(contentsOf: saw, encoding: .utf8)) ?? "").contains("goes to Anthropic"), "what was asked before it is not told")
check(t7.diffs.contains { $0.title.hasPrefix("The Heat Equation") && $0.was != $0.to } && t7.diffs.contains { $0.title == "Summary of Heat" && $0.was.isEmpty }, "it shows what changed in which note, under their titles", t7.diffs.map(\.title))
if let d = t7.diffs.first(where: { !$0.was.isEmpty }) { app.see(d); wait(0.2); picture("compare"); check(Compare.rows(d.was, d.to).contains { $0.from != $0.to }, "side by side"); app.endCompare() }
check(undo(t7) == "" && until { !files().contains("Summary of Heat") } && file("The Heat Equation") == heat, "undo of Claude", files())
let args = (try? String(contentsOf: saw, encoding: .utf8)) ?? ""
check(!args.contains(notes.path), "it never hears of the real folder")
app.mayClaude = true
app.ask("slow")
let t8 = app.chat.talks.last!
check(until { t8.stop != nil && t8.step != "copying the notes" }, "it can be stopped")
t8.stop?()
check(t8.stage == .stopped && t8.answer.hasPrefix("Stopped"), "stop", t8.answer)
app.mayClaude = false

// The rest of the notes, one by one

app.ask("slow summary of heat")
until { app.chat.talks.last!.waits }
let each = app.chat.talks.last!, ways = each.choices[0].options, near = each.choices[0].group!.from
func rows(_ v: NSView) -> [String] { ((v as? NSControl)?.accessibilityLabel().map { [$0] } ?? []) + v.subviews.flatMap(rows) }
let last = ways.last!.words, folded = rows(app.chat).count
func inside(_ v: NSView) -> [NSView] { v.subviews + v.subviews.flatMap(inside) }
_ = inside(app.chat).compactMap { $0 as? Press }.first { $0.words == "show each" }?.accessibilityPerformPress()
let lines = rows(app.chat)
check(each.choices[0].wide && lines.count >= folded + ways.count - near && lines.contains(last), "the rest of the notes can be seen one by one", (folded, lines.count, ways.count, near))
each.choices[0].picked = [0, ways.count - 1]
app.chat.show(each)
// The box keeps its place at the foot of the window, whatever opens over it.
let framed = app.window.frame
for wide in [CGSize(width: 1160, height: 860), CGSize(width: 720, height: 452)] {
    app.window.setContentSize(wide)
    for open in [false, true] {
        app.chat.open = open; wait(0.1)
        let at = app.chat.box.convert(app.chat.box.bounds, to: nil), roll = inside(app.chat).compactMap { $0 as? NSScrollView }.first!
        check(abs(at.minY - 10) < 0.6 && at.height == 32, "the ask box stays at the foot of the window", (wide, open, at))
        check(roll.isHidden != open && (!open || roll.convert(roll.bounds, to: nil).minY >= at.maxY), "the answers open over the ask box", (wide, open))
    }
}
app.window.setFrame(framed, display: true); wait(0.1)
let only: Set<String> = [ways[0].words, last]
_ = inside(app.chat).compactMap { $0 as? Press }.first { $0.words == "send 2 notes, this once" }?.accessibilityPerformPress()
until(20) { !app.running.isEmpty }
let copied = app.running.keys.first.flatMap { FileManager.default.enumerator(atPath: $0.path)?.allObjects as? [String] } ?? []
let given: Set<String> = Set((each.used ?? []).map { app.name($0) })
check(given == only && copied.filter { $0.hasSuffix(".md") }.count == 2, "Claude is given the notes that were ticked one by one, and no other", (given, only, copied))
each.stop?()

// Files

open("Welcome to Galley")
let out = here.appendingPathComponent("out")
try app.pdf(to: out.appendingPathComponent("app-welcome.pdf"))
try app.tex(to: out.appendingPathComponent("app-welcome.tex"))
let paper = CGPDFDocument(out.appendingPathComponent("app-welcome.pdf") as CFURL)
check((paper?.numberOfPages ?? 0) > 0, "a PDF")
check(((try? String(contentsOf: out.appendingPathComponent("app-welcome.tex"), encoding: .utf8)) ?? "").contains("\\end{document}"), "a LaTeX file")
picture("welcome")

// Links

fresh()
// The list still shows what fits "[[" when the letters and Return come in one breath.
type("See [["); until { page.picking }
for c in "Four" { page.insertText(String(c), replacementRange: page.selectedRange()) }
page.insertNewline(nil)
check(page.string == "See [[The Fourier Series]]", "Return takes what was typed, not what was shown", page.string)
page.insertText("", replacementRange: NSRange(location: 0, length: page.text.length))
type("See [[Four")
check(until { page.picking }, "[[ asks which note")
page.insertNewline(nil)
check(page.string == "See [[The Fourier Series]]", "Return takes it", page.string)
wait(0.1)
app.followLink(1)
check(until { app.now == id("The Fourier Series") && page.string.hasPrefix("# The Fourier") }, "the link opens it")

// Other programs, and a disk that does not take a file

func others(_ n: String) -> [String] { files().filter { $0.hasPrefix(n + " (other") } }
open("Heat ideas")
try write("Heat ideas", "Somebody else was here.\n")
check(until { page.string == "Somebody else was here.\n" }, "a change from outside comes to the page", page.string)
type("Mine. ")
try write("Heat ideas", "Somebody else again.\n")
check(until { others("Heat ideas").count == 1 } && until { file("Heat ideas") == "Mine. Somebody else was here.\n" } && file(others("Heat ideas")[0]) == "Somebody else again.\n", "when both wrote, both are kept", (files(), file("Heat ideas") ?? ""))

wait(0.8)
let meeting = file("Meeting")
page.setSelectedRange(NSRange(location: page.text.length, length: 0)); type("More")
app.open(id("Meeting"))
app.store.onTexts?([(id("Meeting"), "Meeting", Store.Text(text: "news", print: Data()))], [])
wait(0.8)
check(file("Meeting") == meeting && file("Heat ideas")!.hasSuffix("More") && page.string == meeting, "news of a note that is just being opened puts nothing of the last one into it", (file("Meeting") ?? "", page.string))

let disk = FileManager.default
try disk.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.path)
page.setSelectedRange(NSRange(location: page.text.length, length: 0)); type("Last words.")
app.open(id("Bread")); wait(0.5)
app.stays = { _ in true }
check(app.applicationShouldTerminate(NSApp) == .terminateCancel, "it does not quit over words that are on no disk")
let trashed = app.name(id("Meeting"))
let i = NSMenuItem(); i.tag = Int(id("Meeting")); app.trash(i); wait(0.3)
check(files().contains("Meeting"), "nor throw their note away", trashed)
app.open(id("Meeting")); wait(0.5)
check(page.string == meeting! + "Last words.", "they are there when the note is opened again", page.string)
try disk.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path)
app.open(id("Heat ideas")); wait(0.5)
app.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
check(until { file("Meeting") == meeting! + "Last words." }, "and in the file once the disk takes it", file("Meeting") ?? "")
check(until { app.strip.says == nil }, "and nothing says otherwise", app.strip.says ?? "")

// A save that fails, and one after it that does not.
open("Meeting"); wait(0.2)
page.setSelectedRange(NSRange(location: page.text.length, length: 0))
try disk.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.path)
page.insertText(" Older", replacementRange: page.selectedRange()); app.save(); app.store.settle()
try disk.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path)
page.insertText(" newer", replacementRange: page.selectedRange())
app.open(id("Heat ideas")); wait(0.4)
app.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification)); wait(0.4)
check(file("Meeting")!.hasSuffix(" Older newer"), "what failed before never comes over what was written after", file("Meeting") ?? "")

// A lecture, written down in a hurry

let rush = try String(contentsOf: here.appendingPathComponent("samples/lecture.md"), encoding: .utf8)
fresh()
page.insertText(rush, replacementRange: page.selectedRange())
/// The top of the page in a tall window, with the answers put away.
func top(_ name: String) { app.chat.open = false; app.window.setContentSize(NSSize(width: 1000, height: 1240)); wait(0.3); app.paper.contentView.scroll(to: .zero); app.paper.reflectScrolledClipView(app.paper.contentView); wait(0.1); picture(name) }
top("lecture-1-typed")
let made = ask("format this note")
check(made.diffs.map(\.title) == ["Lecture 7 Diffusion"], "what was changed goes by its new title", made.diffs.map(\.title))
top("lecture-2-set")
check(letters(page.string) == letters(rush) && page.string != rush, "every word of the lecture is there", page.string)
let lecture = page.string
try lecture.write(to: out.appendingPathComponent("app-lecture.md"), atomically: true, encoding: .utf8)
try app.pdf(to: out.appendingPathComponent("app-lecture.pdf"))
try app.tex(to: out.appendingPathComponent("app-lecture.tex"))
// The words as they stand on the pages, a word parted at a line's end put together again. Formulas are drawn, so they are left out.
let read = PDFDocument(url: out.appendingPathComponent("app-lecture.pdf"))?.string ?? ""
func words(_ s: String) -> [String] { s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty } }
let inPDF = letters(read.precomposedStringWithCompatibilityMapping).lowercased()
var from = inPDF.startIndex, lost: [String] = []
for w in words(rush.replacingOccurrences(of: #"\$\$[^$]*\$\$"#, with: "", options: .regularExpression).replacingOccurrences(of: #"(?m)^\d\. "#, with: "", options: .regularExpression)) {
    if let r = inPDF.range(of: w, range: from..<inPDF.endIndex), inPDF.distance(from: from, to: r.lowerBound) < 60 { from = r.upperBound } else { lost.append(w) }
}
check(!read.isEmpty && lost.isEmpty, "every word stands in the PDF, in its order", (lost, read.prefix(300)))

app.window.setContentSize(NSSize(width: 720, height: 560))
app.paper.contentView.scroll(to: .zero)
wait(0.2); picture("narrow")
check(app.side.isHidden && app.paper.column.width >= 360 * 1.3, "a narrow window folds the list, and the type keeps 13 points", app.paper.column)
app.window.setContentSize(NSSize(width: 1000, height: 480)); wait(0.2); picture("low")
check(!app.side.isHidden && app.side.frame.width >= 210, "with room again it is back", app.side.frame.width)

// Secrets, and the backup

final class Pocket: Safe {
    var all: [String: String] = [:], shut = false
    func named(_ kind: String) -> String { all.keys.first { $0.hasPrefix("server-" + kind + "-") } ?? "none" }
    func read(_ n: String) -> String? { all[n] }
    func keep(_ n: String, _ s: String) -> String? { if shut { return "it is locked" }; all[n] = s; return nil }
}
let vault = Pocket()
app.safe = vault
let far = root.appendingPathComponent("far.git").path, key = "ghp_" + String(repeating: "aB3", count: 12)
func git(_ a: String...) -> String {
    let p = Process(), o = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = ["git"] + a; p.standardOutput = o; p.standardError = FileHandle.nullDevice
    try! p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self)
}
app.window.setContentSize(NSSize(width: 1160, height: 860))
_ = git("init", "-q", "--bare", "-b", "main", far)
fresh()
type("# Server\n\nThe token is \(key) for now.\n\nThe password: meo123\n\n")
app.save(); app.store.settle()
var linked: String?? = nil
app.backup!.link(far) { linked = .some($0) }
check(until(20) { linked != nil } && linked! == nil, "a backup is set up", linked as Any)
let itsFile = (try? FileManager.default.contentsOfDirectory(at: app.store.folder, includingPropertiesForKeys: nil))!.first { (try? String(contentsOf: $0, encoding: .utf8))?.contains(key) == true }!.lastPathComponent
let sent = git("--git-dir=\(far)", "ls-tree", "--name-only", "main")
check(sent.contains("Welcome to Galley.md") && !sent.contains(itsFile) && app.backup!.status.held.keys.sorted() == [itsFile], "a note with a secret in it is not sent")
wait(0.05); picture("held")
check(until(6) { app.strip.says?.contains("looks like a secret") ?? false }, "a secret is noticed", app.strip.says ?? "")
check(app.strip.says?.contains(key) == false, "and not shown whole")
app.strip.say("Something else."); app.strip.quiet()
check(app.strip.says?.contains("looks like a secret") ?? false, "and stays asked after another message", app.strip.says ?? "")
picture("secret-found")
vault.shut = true
app.putAway(page.text.range(of: key), "github-token")
check(page.string.contains(key) && app.strip.says?.contains("locked") == true, "what the Keychain does not take stays in the note")
vault.shut = false
wait(0.05)
app.putAway(page.text.range(of: key), "github-token")
wait(0.05)
app.putAway(page.text.range(of: "meo123"), "password")
let gt = vault.named("github-token"), pw = vault.named("password")
check(page.string.contains("is {{secret:\(gt)}} for") && page.string.contains("password: {{secret:\(pw)}}") && vault.all == [gt: key, pw: "meo123"], "it goes to the Keychain and leaves its name", page.string)
page.undoManager?.undo(); page.undoManager?.undo()
check(page.string.contains(key) && page.string.contains("meo123"), "undo brings it back", page.string)
page.undoManager?.redo(); page.undoManager?.redo()
check(!page.string.contains(key) && !page.string.contains("meo123"), "and redo puts it away", page.string)
page.setSelectedRange(NSRange(location: page.text.length, length: 0))
type("\nOne more line to look at.")
wait(0.4); picture("secret")
let nth = app.facts.links.firstIndex { $0.kind == "secret" }!
app.followLink(nth + 1)
check(app.strip.says?.contains("\(gt) is in the Keychain") == true && app.strip.says?.contains(key) == false, "pressing the name asks what to do", app.strip.says ?? "")
let clip = NSPasteboard(name: .init("galley-test-secret")); Secrets.copy("meo123", to: clip)
check(clip.string(forType: .string) == "meo123" && clip.types?.contains(.init("org.nspasteboard.ConcealedType")) == true, "a copied secret is marked as one")
clip.releaseGlobally()
for (ext, u) in [("pdf", root.appendingPathComponent("s.pdf")), ("tex", root.appendingPathComponent("s.tex"))] {
    if ext == "pdf" { try app.pdf(to: u) } else { try app.tex(to: u) }
    let t = ext == "pdf" ? PDFDocument(url: u)?.string ?? "" : (try? String(contentsOf: u, encoding: .utf8)) ?? ""
    check(t.contains("github-") && !t.contains("aB3") && !t.contains("meo123"), "the \(ext) has the name only", t)
}
app.save(); app.store.settle()
var gone = false
app.backup!.sync { gone = true }
until(20) { gone }
check(git("--git-dir=\(far)", "show", "main:Server.md").contains("{{secret:\(gt)}}") && app.backup!.status.held.isEmpty, "then the note is sent, under its title", app.backup!.status)
check(!git("--git-dir=\(far)", "log", "-p", "--all").contains("aB3aB3") && !git("--git-dir=\(far)", "log", "-p", "--all").contains("meo123"), "and no version of it has the secret")
wait(0.1); picture("backed-up")
page.setSelectedRange(page.text.range(of: "secret:")); app.putAway(page.text.range(of: "token"), "secret")
check(page.string.hasPrefix("# Server") && page.string.contains("{{secret:\(pw)}}"), "a word that stands in the marks themselves does no harm", page.string)
wait(0.05)
let old = page.string
app.putAway(page.text.range(of: "One more line"), "secret")
check(!page.string.contains("One more line") && app.strip.says?.contains("Press the name") ?? false, "it says how to get at it")
page.undoManager?.undo()
check(page.string == old, "and it can be taken back", page.string)
check(!Secrets.name("password", in: "wifi hunter2 M\u{e9}o").contains("hunter") && Secrets.name("password", in: "Lab server").hasPrefix("lab-server-password-"), "a name says where it is from, and no secret")
fresh()
type("# password: hunter22\n\nPIN: 4821, order 48215, again 4821.\n")
app.save(); app.store.settle()
app.open(app.store.notes.values.first { $0.name == "Welcome to Galley" }!.id); wait(0.4)
let secretly = app.store.notes.values.first { $0.name.contains("hunter22") }
check(secretly != nil && Secrets.named(secretly!.name), "a secret in a title is seen in the file's name", app.store.notes.values.map(\.name))
app.open(secretly!.id); wait(0.4)
app.putAway(page.text.range(of: "4821"), "password")
check(page.string.contains("order 48215") && !page.string.contains("4821,") && !page.string.contains("4821."), "only whole words are put away", page.string)
wait(0.05)
app.putAway(page.text.range(of: "hunter22"), "password")
app.store.settle(); wait(0.1)
let newName = app.store.url(secretly!.id)!.lastPathComponent
check(!newName.contains("hunter22") && !Secrets.named((newName as NSString).deletingPathExtension), "and the file loses the secret from its name at once", newName)

fresh()
type("# Router hunter\n\nBooking 12345 to Oslo.\n\npin: 1234\n")
app.save(); app.store.settle()
app.lookForSecrets(again: true)
check(until { app.strip.says?.contains("looks like a secret") ?? false }, "a short number after pin is noticed", app.strip.says ?? "")
_ = app.strip.subviews.compactMap { $0 as? Press }.first { $0.words == "keep it in keychain" }?.accessibilityPerformPress()
check(page.string.contains("Booking 12345 to Oslo") && page.string.contains("pin: {{secret:"), "and put away there, and not inside another number", page.string)
wait(0.05)
app.putAway(page.text.range(of: "hunter"), "secret")
app.store.settle(); wait(0.1)
check(!page.string.lowercased().contains("hunter") && !files().contains { $0.lowercased().contains("hunter") && $0.hasPrefix("Router") }, "a word of the title that is put away is not in its own name", (page.string, files()))

// The yes was for the notes that were counted, and what is held back is not named either

fresh()
type("# Wifi password: meo98765\n\nAt home.\n")
app.save(); app.store.settle()
app.newNote(nil)
app.mayClaude = false
try? FileManager.default.removeItem(at: saw)
let t20 = ask("write a summary of heat")
check(t20.waits && t20.answer.contains("stay"), "it says what stays here", t20.answer)
let t21 = ask("write a summary of heat again")
t21.choices[0].picked = Set(t21.choices[0].options.indices)
let yes = Int(t21.choices[0].go(0 + t21.choices[0].picked.count).split(separator: " ")[1]) ?? 0
try write("Late", "# Late\n\nThis came after the question.\n")
until { id("Late") != 0 }
pick(t21, 0, t21.choices[0].picked.sorted())
check(until(10) { t21.stage != .working }, "Claude answers once more", t21.answer)
let told = (try? String(contentsOf: saw, encoding: .utf8)) ?? ""
check(yes > 0 && !told.isEmpty && !told.contains("meo98765"), "no secret in what Claude is told", told.count)
check(!told.contains("Late.md"), "and no note that came after the yes")
_ = undo(t21)

// An answer goes along later only when the notes it came from do

func claude(_ words: String, _ picks: (Talk.Choice) -> [Int]) -> String {
    try? FileManager.default.removeItem(at: saw)
    let t = ask(words); let k = picks(t.choices[0]); pick(t, 0, k)
    check(until(15) { t.stage == .done && t.answer.hasPrefix("You asked") }, "Claude answers: \(words)", t.answer)
    return (try? String(contentsOf: saw, encoding: .utf8)) ?? ""
}
ask("find the notes about insulation")
_ = claude("explain the notes about heat") { _ in [0] }
let other = claude("tell me more about heat") { [$0.options.count - 1] }
check(!other.contains("They asked: explain") && !other.contains("They asked: find"), "what came from a note that is not ticked stays", other.prefix(600))
let both = claude("and again about heat") { Array($0.options.indices) }
check(both.contains("They asked: tell me more") && both.contains("They asked: explain") && !both.contains("They asked: find"), "and goes along when they all are", both.prefix(900))
open("The Fourier Series")
let t22 = ask("explain what I wrote this week about insulation")
check(t22.choices.first.map { $0.picked.contains(0) && $0.options[0].words != "The Fourier Series" } ?? false, "this week is not this note", t22.choices.first?.options.map(\.words) ?? [])

// A thousand notes

let topics = ["heat", "bread", "rivers", "music", "stars", "gardens", "trains"]
for n in 0..<1000 { try write("Paper \(n)", "# Paper \(n)\n\nThis one is about \(topics[n % 7]) and what \(topics[(n / 7) % 7]) has to do with number \(n).\n\n" + String(repeating: "It goes on for a while with words that any note could have. ", count: 20) + "\n") }
let t10 = Date()
check(until(20) { app.titles.count > 1000 }, "a thousand notes are read", app.titles.count)
let took = Date().timeIntervalSince(t10)
var slow = 0.0, all = 0.0
fresh()
for c in "A new line about heat, typed while there are a thousand others." { let s = Date(); page.insertText(String(c), replacementRange: page.selectedRange()); let d = Date().timeIntervalSince(s) * 1000; slow = max(slow, d); all += d; wait(0.004) }
let t11 = Date()
let h = ask("find the notes about number 777")
let found = Date().timeIntervalSince(t11) * 1000
check(h.rows.first?.title == "Paper 777", "the right one of a thousand is found", h.rows.map(\.title))
check(slow < 16, "a key takes no longer than a frame", slow)
let t13 = Date(); ask("find duplicates", 30)
print(String(format: "a thousand notes: read in %.1f s, a key %.1f ms on average and %.1f at most, found in %.0f ms, compared in %.0f ms", took, all / 63, slow, found, Date().timeIntervalSince(t13) * 1000))

if CommandLine.arguments.contains("--ideas"), Writer.off == nil {
    app.window.setContentSize(NSSize(width: 1160, height: 860))
    fresh()
    app.toggleIdeas(nil)
    type("The energy is one half m v squared.\n\nNext.")
    app.formatNote(nil)
    check(until(25) { !app.ideas.isEmpty }, "a formula said in words is offered")
    check(app.strip.wanted > 0 && app.strip.offers, "and seen")
    check(page.string.contains("one half m v squared"), "and nothing changes before it is taken")
    picture("idea")
    app.useIdea(nil)
    check(page.string.contains("$") && !page.string.contains("one half"), "it is there when it is taken", page.string)
    page.undoManager?.undo()
    check(page.string.contains("one half m v squared"), "undo of the formula", page.string)
}

// Opening is reading

open("The Fourier Series"); wait(0.2)
check(page.focus == nil, "a note that was only opened shows no marks")
page.setSelectedRange(NSRange(location: 1, length: 0))
check(page.focus != nil, "and does once it is clicked")
app.search.stringValue = "zebras"; app.find("zebras"); wait(0.5); picture("nothing-found")
app.search.stringValue = ""; app.find("")
check(Setup.wrong("https://example.com/a/b") != nil && Setup.ssh("https://github.com/me/my-notes") == "git@github.com:me/my-notes.git" && Setup.ssh("https://github.com/me/notes.git/") == "git@github.com:me/notes.git" && Setup.wrong("git@github.com:me/notes.git") == nil && Setup.wrong("hello") != nil, "an address is checked while it is typed")

// The open note's file goes away

try write("Going", "# Going\n\nThese words are only here.\n")
until { id("Going") != 0 }
open("Going")
let going = app.now
try disk.removeItem(at: notes.appendingPathComponent("Going.md"))
check(until { app.now != going } && until { app.strip.says?.contains("Going was removed") ?? false }, "a note whose file is gone leaves the page", (app.now ?? 0, app.strip.says ?? ""))
check(!page.string.contains("only here"), "with its words")
wait(0.2); picture("removed")
_ = app.strip.subviews.compactMap { $0 as? Press }.first { $0.words == "save it again" }?.accessibilityPerformPress()
check(app.strip.says == nil || !app.strip.says!.contains("Going was"), "the question is answered")
check(until { file("Going") == "# Going\n\nThese words are only here.\n" } && until { page.string.contains("only here") }, "and they can be saved again", files())

fresh(); type("# Sum\n"); page.insertText("", replacementRange: page.selectedRange())
page.selectAll(nil); page.insertText("$$E = mc^2$$", replacementRange: page.selectedRange()); wait(0.4)
check(app.validateMenuItem(NSMenuItem(title: "", action: #selector(App.savePDF(_:)), keyEquivalent: "")), "a note of formulas only can be saved as a file")

try write("Lost one", "# Lost one\n\nFirst words.\n"); try write("Lost two", "# Lost two\n\nSecond words.\n")
until { id("Lost one") != 0 && id("Lost two") != 0 }
for n in ["Lost one", "Lost two"] {
    open(n); let it = app.now
    try disk.removeItem(at: notes.appendingPathComponent(n + ".md"))
    until { app.now != it }
}
check(until { app.strip.says?.contains("2 notes were removed") ?? false }, "two lost notes are both kept", app.strip.says ?? "")
let stay = app.stays
app.stays = { $0.contains("Lost one") }
check(app.applicationShouldTerminate(NSApp) == .terminateCancel, "it does not quit over their words unasked")
app.stays = stay
_ = app.strip.subviews.compactMap { $0 as? Press }.first { $0.words == "save all 2 again" }?.accessibilityPerformPress()
check(until { files().contains("Lost one") && files().contains("Lost two") }, "and both come back", files())

try write("Lost three", "# Lost three\n\nthree\n")
until { id("Lost three") != 0 }
func press(_ w: String) { _ = app.strip.subviews.compactMap { $0 as? Press }.first { $0.words == w }?.accessibilityPerformPress() }
open("Lost three"); let gone3 = app.now
try disk.removeItem(at: notes.appendingPathComponent("Lost three.md"))
until { app.now != gone3 }
press("discard these words"); app.strip.say("Something else."); app.strip.over(.page)
check(app.strip.says == "Something else.", "another message comes", app.strip.says ?? "")
check(until(10) { app.strip.says?.contains("discarded") ?? false }, "and the way back is still there after it", app.strip.says ?? "")
press("undo"); press("save it again")
check(until { files().contains("Lost three") }, "discarded words come back", files())

open("Lost one")
app.see(Talk.Diff(id: app.now!, title: "Lost one", was: "one", to: "two"))
app.newNote(nil)
check(app.compare == nil, "a new note is not typed under two others")

app.window.layoutIfNeeded()
check(app.make.frame.minY == app.search.frame.minY && app.make.frame.height == app.search.frame.height && app.make.frame.minX > app.search.frame.maxX, "the box to search and the button for a new note stand in one row", (app.search.frame, app.make.frame))
let sum = files().count
app.newNote(nil); _ = app.make.accessibilityPerformPress(); type("Begun at the plus")
check(until { files().count == sum + 1 }, "the plus starts a note", files())

check(Compare.moved("a\nb", "a\n\nb\nc") == "1 line added" && Compare.rows("a", "a\n\nc").filter(\.moved).count == 1, "an empty line is no change, in the count and side by side", Compare.moved("a\nb", "a\n\nb\nc"))
let keys = root.appendingPathComponent("keys")
try disk.createDirectory(at: keys, withIntermediateDirectories: true)
check(Setup.key(in: keys) == nil && Setup.key(in: root.appendingPathComponent("none")) == nil, "without a key it says none was found")
for n in ["id_rsa", "a.pub", "id_ed25519", "id_ed25519.pub", "id_ed25519-cert.pub"] { try "x".write(to: keys.appendingPathComponent(n), atomically: true, encoding: .utf8) }
check(Setup.key(in: keys)?.lastPathComponent == "id_ed25519.pub", "only a public key is taken, the usual one first")
check(Setup.shared("ssh-ed25519 AAAAC3Nz me@mac\n") == "ssh-ed25519 AAAAC3Nz me@mac" && Setup.shared("-----BEGIN OPENSSH PRIVATE KEY-----\nb3Bl\n") == nil && Setup.shared("ssh-rsa AAAA\nmore") == nil, "and nothing but a public key is copied")

app.endCompare()
let size = app.window.frame
app.window.setContentSize(NSSize(width: 1160, height: 480)); app.window.layoutIfNeeded(); wait(0.2)
for id in app.store.order() {
    app.open(id); until { page.isEditable }; app.window.layoutIfNeeded()
    let y = app.list.contentView.bounds.minY, h = app.list.contentView.bounds.height, at = 34 + 30 * CGFloat(app.store.order().firstIndex(of: id)!)
    if y.truncatingRemainder(dividingBy: 30) != 0 || at < y + 34 || at + 30 > y + h || (h - 34).truncatingRemainder(dividingBy: 30) != 0 { check(false, "in a low window the list shows whole rows, with the open note among them", (id, y, h, at)) }
}
app.window.setFrame(size, display: true)

// Every note goes at once

open("Lost one"); let was18 = app.store.notes.count
for u in try disk.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil) where u.pathExtension == "md" { try disk.removeItem(at: u) }
check(until { app.store.notes.isEmpty && app.strip.says?.contains("Only the words of Lost one") ?? false } && app.strip.says!.contains("\(was18 - 1) other"), "it says how many went, and whose words are left", app.strip.says ?? "")
check(page.string.contains("First words.") && !page.isEditable && app.now == nil, "and the words are on the page to be read", page.string)
press("discard these words")
check(page.string.isEmpty, "discarded, they leave the page", page.string)
press("undo")
check(page.string.contains("First words."), "and an undo brings them back")
press("save this one again")
check(until { files() == ["Lost one"] && app.now == id("Lost one") && page.isEditable && page.string.contains("First words.") }, "saved, it is a note again", files())

let (neat, marks) = Shelf.tidy("down the gradient, q = -k \\nabla u and heat 1 80 41 2 62 40 bar", [39, 43])
check(neat == "down the gradient, q = -k \u{2207}u and heat ... bar" && String(Array(neat)[marks[0]..<marks[1]]) == "heat", "an excerpt shows signs as signs, no rows of a table, and marks the same word", (neat, marks))
check(Shelf.tidy("in 2024 heat 5", [8, 12]).0 == "in 2024 heat 5" && Shelf.tidy("\\unknown x", []).0 == "\\unknown x", "and is otherwise as it was")
let half = "this says \\frac{\\partial u}{\\partial t} = \\frac{x_{1}}{2} k and \\par"
check(Shelf.tidy(half, [], cut: true).0 == "this says \u{2202}u/\u{2202}t = x_{1}/2 k and ...", "a fraction reads on one line, and a cut excerpt ends with a whole word", Shelf.tidy(half, [], cut: true).0)
let sums = "\\frac{a+b}{c} and \\frac{1}{2m} but \\frac{1}{2}"
check(Shelf.tidy(sums, []).0 == "(a+b)/c and 1/(2m) but 1/2", "a fraction on one line says the same", Shelf.tidy(sums, []).0)
check(Shelf.tidy("this says \\frac{\\partial u}{\\par", [], cut: true).0 == "this says ...", "and half a one is left out", Shelf.tidy("this says \\frac{\\partial u}{\\par", [], cut: true).0)
check(Shelf.tidy("\\nabla u", [1, 6]) == ("\u{2207}u", [0, 1]) && Shelf.tidy("call 090 123 45 67", []).0 == "call 090 123 45 67", "a found sign stays marked, and a telephone number stays")
check(Shelf.tidy("warm heat", [5, 9], cut: true) == ("warm heat ...", [5, 9]), "but never loses the word that was found")

// Quitting

app.mayClaude = true
app.ask("slow")
until(20) { !app.running.isEmpty }
let copies = app.running.keys.first
app.mayClaude = false
type("The end")
let bye = app.applicationShouldTerminate(NSApp); check(bye == .terminateNow && copies.map { !disk.fileExists(atPath: $0.path) } ?? false, "quitting takes the copies for Claude away", (bye.rawValue, copies as Any, app.chat.talks.last!.stage, app.chat.talks.last!.step, app.hasClaude, app.chat.talks.last!.answer))
check(files().contains { file($0)?.contains("The end") ?? false }, "and leaves what was typed last in its file")

print("\(good) fine, \(bad) not")
exit(bad == 0 ? 0 : 1)
