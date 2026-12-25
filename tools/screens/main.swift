// Takes a picture of every screen, for judging by eye. Run it with tools/screens.sh.
import AppKit
import PDFKit

setvbuf(stdout, nil, _IOLBF, 0)
let disk = FileManager.default, here = URL(fileURLWithPath: disk.currentDirectoryPath), out = here.appendingPathComponent("out/screens")
let root = disk.temporaryDirectory.appendingPathComponent("galley-screens-\(getpid())", isDirectory: true).resolvingSymlinksInPath()
let notes = root.appendingPathComponent("notes", isDirectory: true)
try disk.createDirectory(at: notes, withIntermediateDirectories: true)
func write(_ n: String, _ t: String, _ hours: Double) throws {
    let u = notes.appendingPathComponent(n + ".md")
    try t.write(to: u, atomically: true, encoding: .utf8)
    try disk.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -hours * 3600)], ofItemAtPath: u.path)
}
for u in try disk.contentsOfDirectory(at: here.appendingPathComponent("app/first"), includingPropertiesForKeys: nil) { try write(u.deletingPathExtension().lastPathComponent, String(contentsOf: u, encoding: .utf8), 0.1) }
setenv("GALLEY_FOLDER", notes.path, 1)
setenv("GALLEY_HISTORY", root.appendingPathComponent("history.git").path, 1)
setenv("GALLEY_CLAUDE", here.appendingPathComponent("tools/apptest/claude.py").path, 1)
setenv("GALLEY_SAW", root.appendingPathComponent("saw").path, 1)
for k in ["claude", "types", "suggests", "open", "notSecret", "hidden"] { UserDefaults.standard.removeObject(forKey: k) }
UserDefaults.standard.set(false, forKey: "suggests")
Type.folder = here.appendingPathComponent("fonts")
Face.load(Type.folder)
NSApplication.shared.setActivationPolicy(.prohibited)
let app = App(fonts: Type.folder, first: here.appendingPathComponent("app/first"))!
NSApp.delegate = app
app.shown = false

func wait(_ secs: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: secs)) }
func until(_ what: String, _ secs: Double = 20, _ ok: () -> Bool) { let end = Date(timeIntervalSinceNow: secs); while !ok() { if Date() > end { print("gave up: \(what)"); return }; wait(0.01) } }
var number = 0
func shot(_ name: String, _ view: NSView? = nil) {
    number += 1
    // With the frame around it, so that the window's own buttons are in the picture.
    guard let v = view ?? app.window.contentView?.superview ?? app.window.contentView else { return }
    v.layoutSubtreeIfNeeded()
    guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
    v.cacheDisplay(in: v.bounds, to: r)
    let f = String(format: "%02d-%@.png", number, name)
    try! r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(f))
    print(f)
}
app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
let page = app.editor
func id(_ t: String) -> UInt32 { app.store.notes.values.first { $0.name == t }?.id ?? 0 }
func open(_ t: String) { app.open(id(t)); until("open \(t)") { app.now == id(t) && page.isEditable && !page.string.isEmpty }; app.window.makeFirstResponder(page); wait(0.2) }
func fresh() { app.newNote(nil); until("a new note") { page.string.isEmpty }; app.window.makeFirstResponder(page) }
func type(_ s: String) { for c in s { if c == "\n" { page.insertNewline(nil) } else { page.insertText(String(c), replacementRange: page.selectedRange()) }; wait(0.002) } }
func ask(_ w: String) -> Talk { app.ask(w); let t = app.chat.talks.last!; until("an answer to \(w)") { t.stage != .working }; wait(0.3); return t }
func top() { app.paper.contentView.scroll(to: .zero); app.paper.reflectScrolledClipView(app.paper.contentView); wait(0.1) }
func quiet() { app.chat.open = false; app.strip.quiet(); wait(0.2) }

until("the first notes") { app.titles.count == 3 && app.now != nil && page.isEditable }
wait(0.4); shot("first-start")

let texts: [(String, String, Double)] = [
    ("Lecture 6 Conduction", "# Lecture 6 Conduction\n\nHeat moves down the gradient, $q = -k \\nabla u$. The heat equation follows from conservation of energy.\n\n## Boundary conditions\n\n- fixed temperature\n- insulated end, $u_x = 0$\n", 26),
    ("Lab 2 Copper bar", "# Lab 2 Copper bar\n\nWe measured the temperature of a copper bar at five points, once a minute for an hour.\n\n| Point | Start | End |\n|---|---|---|\n| 1 | 80 | 41 |\n| 2 | 62 | 40 |\n| 3 | 45 | 38 |\n\nThe heat equation fits to within two degrees.\n", 30),
    ("Lab 2 Copper bar copy", "# Lab 2 Copper bar\n\nWe measured the temperature of a copper bar at five points, once a minute for an hour.\n\nThe heat equation fits to within two degrees.\n", 29),
    ("Reading list", "# Reading list\n\n1. Strauss, Partial Differential Equations\n2. Evans, chapter 2\n3. Körner on Fourier Series\n", 70),
    ("Questions for office hours", "# Questions for office hours\n\n- Why does the series converge at a jump to the middle?\n- Is the heat equation reversible in time?\n", 75),
    ("Project ideas", "# Project ideas\n\nCooling of a coffee cup. A guitar string with friction. Heat loss through a window.\n", 100),
    ("Exam dates", "# Exam dates\n\n- Analysis, 14 February\n- Physics, 21 February\n", 200),
    ("Bài giảng 3", "# Bài giảng 3\n\nPhương trình truyền nhiệt mô tả nhiệt độ thay đổi theo thời gian.\n", 220),
    ("Eigenvalues", "# Eigenvalues\n\nA symmetric matrix has real eigenvalues, and its eigenvectors are orthogonal.\n", 400),
    ("Groceries", "# Groceries\n\nRice, eggs, coffee, limes.\n", 500)]
for t in texts { try write(t.0, t.1, t.2) }
until("all notes") { app.titles.count == 3 + texts.count }
wait(0.5)

fresh(); wait(0.3); shot("new-note")
let rush = try String(contentsOf: here.appendingPathComponent("samples/lecture.md"), encoding: .utf8)
page.insertText(rush, replacementRange: page.selectedRange()); top(); wait(0.3); shot("rough-lines")
_ = ask("format this note"); quiet(); top(); shot("formatted")
app.chat.open = true; wait(0.3); shot("after-asking-to-format")
quiet()
open("The Fourier Series"); top(); shot("formulas")
let mid = page.text.range(of: "$$"); if mid.location != NSNotFound { page.setSelectedRange(NSRange(location: mid.location + 6, length: 0)); wait(0.4); shot("caret-in-a-formula") }
open("Lab 2 Copper bar"); top(); shot("table")
open("Questions for office hours"); page.setSelectedRange(NSRange(location: page.text.length, length: 0)); type("\nSee [[le"); wait(0.4); shot("choosing-a-link")
page.cancelOperation(nil); for _ in 0..<9 { page.deleteBackward(nil) }; wait(0.8)
open("Lecture 6 Conduction")
app.search.stringValue = "heat eq"; app.find("heat eq"); wait(0.6); shot("search")
app.search.stringValue = "entropy"; app.find("entropy"); wait(0.6); shot("search-finds-nothing")
app.search.stringValue = ""; app.find(""); wait(0.3)
_ = ask("find duplicates"); shot("duplicates")
let mix = ask("combine my notes about heat"); shot("which-to-combine")
let ticked = mix.choices[0].picked.sorted(); mix.choices[0].sent = true; mix.choices[0].then(ticked); until("one note of many") { mix.stage == .done && !mix.asks }; wait(0.5); shot("combined")
until("the stand-in for Claude") { app.hasClaude }
open("The Heat Equation")
let t = ask("write a summary of heat"); shot("may-claude-read-this")
t.choices[0].picked = [0]; t.choices[0].sent = true; t.choices[0].then([0]); wait(0.5); shot("claude-at-work")
until("Claude's answer") { t.stage == .done }; wait(0.6); shot("claude-is-done")
if let d = t.diffs.first(where: { !$0.was.isEmpty }) { app.see(d); wait(0.3); shot("what-claude-changed"); app.endCompare() }
quiet()
let dots = NSImage(contentsOf: here.appendingPathComponent("out/app-welcome.png")).flatMap { $0.tiffRepresentation }.flatMap(NSBitmapImageRep.init(data:))
if let png = dots?.representation(using: .png, properties: [:]) {
    try disk.createDirectory(at: notes.appendingPathComponent("images"), withIntermediateDirectories: true)
    try png.write(to: notes.appendingPathComponent("images/setup.png"))
    try write("Lab 3 Setup", "# Lab 3 Setup\n\nThe page as it looked before the change.\n\n![The setup](images/setup.png)\n\nWe start on Monday.\n", 1)
    until("the note with a picture") { app.titles.values.contains { $0.title == "Lab 3 Setup" } }
    open("Lab 3 Setup"); wait(0.6); top(); shot("picture")
}
final class Pocket: Safe {
    var all: [String: String] = [:]
    func keep(_ n: String, _ s: String) -> String? { all[n] = s; return nil }
    func read(_ n: String) -> String? { all[n] }
}
app.safe = Pocket()
fresh()
type("# Lab server\n\nThe machine is in room 214.\n\nThe password: meo-pin-4821\n\n")
app.save(); app.store.settle()
app.lookForSecrets(again: true)
until("a secret is noticed") { app.strip.says?.contains("looks like a secret") ?? false }
shot("secret-found")
app.putAway(page.text.range(of: "meo-pin-4821"), "password"); wait(0.5); shot("secret-put-away")
quiet()

/// A sheet over the window is a window of its own.
app.setUpBackup(nil); wait(0.6)
if let q = app.window.attachedSheet { q.contentView.map { shot("backup-dialog", $0) }; (q.contentView as? Setup)?.onEnd?(false); wait(0.3) } else { print("no dialog") }

open("Lecture 6 Conduction"); top()
app.toggleSide(nil); wait(0.3); shot("notes-hidden"); app.toggleSide(nil); wait(0.2)
app.window.setContentSize(NSSize(width: 720, height: 480)); wait(0.4); top(); shot("smallest-window")
app.toggleSide(nil); wait(0.4); shot("smallest-window-with-notes")
app.window.setContentSize(NSSize(width: 1160, height: 860)); wait(0.3)

open("Lecture 7 Diffusion")
let pdf = root.appendingPathComponent("a.pdf"); try app.pdf(to: pdf)
let whole = PDFDocument(url: pdf)
if let p = whole?.page(at: 0) {
    number += 1
    let b = p.bounds(for: .mediaBox), i = p.thumbnail(of: CGSize(width: b.width * 2, height: b.height * 2), for: .mediaBox)
    try NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(String(format: "%02d-exported-pdf.png", number)))
}
app.window.setContentSize(NSSize(width: 1160, height: 860))
for u in try disk.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil) { try disk.removeItem(at: u) }
until("an empty folder") { app.store.notes.isEmpty && app.now == nil }; wait(0.5); shot("folder-was-emptied")
try? disk.removeItem(at: root)
exit(0)
