// Drives the store in a folder of its own: saving, changes from outside, conflicts, names, the Trash.
import Foundation

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("galley-filetest-\(getpid())", isDirectory: true).resolvingSymlinksInPath()
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
var failed = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok    " : "FAILED", what); if !ok { failed += 1 } }
func wait(_ most: Double = 4, _ done: () -> Bool) { let end = Date() + most; while !done() && Date() < end { RunLoop.main.run(until: Date() + 0.01) } }
func names() -> [String] { try! FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() }
func text(_ n: String) -> String { (try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8)) ?? "none" }
func put(_ n: String, _ t: String) { try! t.write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8) }

put("One.md", "first")
let s = Store(folder: dir)
var told: [(id: UInt32, file: String, text: Store.Text)] = [], gone: [UInt32] = [], said: [String] = []
s.onTexts = { told += $0; gone += $1 }
s.onSay = { said.append($0) }
var looked = false
s.look { looked = true }
wait { looked }
check(s.notes.count == 1 && told.count == 1 && told[0].text.text == "first", "finds the notes of a folder")
let one = told[0].id, seen = told[0].text.print

func save(_ id: UInt32, _ t: String, _ seen: Data?, _ name: String? = nil) -> Store.Saved { var r: Store.Saved?; s.save(id, t, seen: seen, name: name) { r = $0 }; wait { r != nil }; return r! }

told = []
var now: Data?
if case .done(let p) = save(one, "first, and more", seen) { now = p }
check(text("One.md") == "first, and more" && names() == ["One.md"], "saves in place")
wait(1.2) { false }
check(told.isEmpty, "does not take its own writing for news")

put("One.md", "changed by somebody")
wait { !told.isEmpty }
check(told.first?.id == one && told.first?.text.text == "changed by somebody", "hears of a change from outside")

// Typed on from the old text while the file changed: both must survive.
_ = save(one, "my own words", now)
check(text("One.md") == "my own words" && names().count == 2 && names().contains { $0.hasPrefix("One (other version") && text($0) == "changed by somebody" }, "keeps both when two wrote: \(names())")
check(said.count == 1, "says so")

// The same, but saved before the folder was looked at.
put("Race.md", "a"); told = []
wait { told.contains { $0.file == "Race" } }
let raced = told.first { $0.file == "Race" }!, race = raced.id, was = raced.text.print
put("Race.md", "b from outside")
_ = save(race, "a, typed on", was)
check(text("Race.md") == "a, typed on" && names().contains { $0.hasPrefix("Race (other") && text($0) == "b from outside" }, "keeps both when nothing was noticed yet")
// Quick saves in a row go on from each other.
let before = names().count
s.save(race, "a, typed on 1", seen: was) { _ in }; s.save(race, "a, typed on 12", seen: was) { _ in }
_ = save(race, "a, typed on 123", was)
check(names().count == before && text("Race.md") == "a, typed on 123", "quick saves make no copies")

// A file that is not UTF-8 throughout, as one that came over only in part: it is kept as it was.
let torn = Data("Xin ch\u{e0}o c\u{e1}c b\u{1ea1}n".utf8) + [0xE1, 0xBA], torns = { names().filter { $0.hasPrefix("Torn (") } }
told = []
try torn.write(to: dir.appendingPathComponent("Torn.md"))
wait { told.contains { $0.file == "Torn" } }
let tear = told.first { $0.file == "Torn" }!
_ = save(tear.id, tear.text.text + " and more", tear.text.seen)
check(torns().count == 1 && (try? Data(contentsOf: dir.appendingPathComponent(torns()[0]))) == torn, "keeps a file it cannot read exactly: \(names())")
_ = save(tear.id, tear.text.text + " and more and more", tear.text.seen)
check(torns().count == 1, "once")

// A change from outside that is met by a read before the folder is looked at is told all the same.
wait(1) { false }
told = []
put("Race.md", "from outside, again")
var met: Store.Text?
s.read(race) { met = $0 }
wait { met != nil }
check(met?.text == "from outside, again" && told.contains { $0.id == race && $0.text.text == "from outside, again" }, "tells what a read met first")
wait(1) { false }
check(told.filter { $0.id == race }.count == 1, "and only once")

let new = s.add()
let sofar = names().count
if case .empty = save(new, "  \n", nil) { check(names().count == sofar, "a note without a word gets no file") } else { check(false, "empty note") }
_ = save(new, "# Heat: a/b", nil)
check(names().contains("Untitled.md"), "a new note gets a file")
_ = save(new, "# Heat: a/b.", nil, "Heat: a/b")
wait { s.notes[new]?.name == "Heat- a-b" }
check(names().contains("Heat- a-b.md") && !names().contains("Untitled.md") && s.notes[new]?.name == "Heat- a-b", "takes the name of its title")
put("Taken.md", "x")
_ = save(new, "# Taken", nil, "Taken")
check(names().contains("Taken 2.md") && text("Taken.md") == "x", "never takes another note's name")

wait(1) { false }
told = []; gone = []
try FileManager.default.moveItem(at: dir.appendingPathComponent("One.md"), to: dir.appendingPathComponent("Uno.md"))
wait { s.notes[one]?.name == "Uno" }
check(s.notes[one]?.name == "Uno" && gone.isEmpty, "a file renamed in the Finder stays the same note")

var lies: Store.Gone?, asked = false
s.trash(one) { lies = $0; asked = true }
wait { asked }
check(!names().contains("Uno.md") && s.notes[one] == nil && lies != nil && FileManager.default.fileExists(atPath: lies!.to.path), "moves to the Trash")
asked = false
if let lies { s.putBack(lies) { asked = true } }
wait { asked }
check(text("Uno.md") == "my own words" && s.notes[one] != nil, "and back, as the note it was")

let id = s.notes.values.first { $0.name == "Race" }!.id
gone = []
try FileManager.default.removeItem(at: dir.appendingPathComponent("Race.md"))
wait { !gone.isEmpty }
check(gone == [id] && s.notes[id] == nil, "hears that a file went")

chmod(dir.appendingPathComponent("Uno.md").path, 0o444); chmod(dir.path, 0o555)
let uno = s.notes.values.first { $0.name == "Uno" }!.id
var r: Store.Text?; s.read(uno) { r = $0 }; wait { r != nil }
if case .failed(let why) = save(uno, "cannot", r!.seen) { check(text("Uno.md") == "my own words", "says when it cannot save: \(why)") } else { check(false, "says when it cannot save") }
chmod(dir.path, 0o755)

let far = dir.appendingPathComponent("far", isDirectory: true)
s.close()
try FileManager.default.createDirectory(at: far.appendingPathComponent("images"), withIntermediateDirectories: true)
let near = dir.appendingPathComponent("near", isDirectory: true)
try FileManager.default.createDirectory(at: near.appendingPathComponent("images"), withIntermediateDirectories: true)
try "near".write(to: near.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
try "pic".write(to: near.appendingPathComponent("images/p.png"), atomically: true, encoding: .utf8)
try "far".write(to: far.appendingPathComponent("A.md"), atomically: true, encoding: .utf8)
try Place.move(from: near, to: far)
check(text("far/A.md") == "far" && text("far/A 2.md") == "near" && text("far/images/p.png") == "pic", "moves a folder of notes without writing over any")

try FileManager.default.removeItem(at: dir)
print(failed == 0 ? "all fine" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
