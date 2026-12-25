// The app on a big folder of made-up notes, never shown. Run it with tools/bigtest.sh.
//   make N DIR       writes the notes
//   first|again DIR  opens the app on them, checks and measures
//   stop DIR SECS    opens it, changes notes, and stops dead after so many seconds
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments, mode = args[1], root = URL(fileURLWithPath: args[2], isDirectory: true).resolvingSymlinksInPath()
let notes = root.appendingPathComponent("notes", isDirectory: true), here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let disk = FileManager.default
func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func ms(_ from: UInt64) -> Double { Double(now() - from) / 1e6 }
func wait(_ secs: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: secs)) }
var bad = 0
func check(_ ok: Bool, _ what: String, _ more: @autoclosure () -> Any = "") { if !ok { bad += 1 }; print("\(ok ? "ok     " : "NOT OK ") \(what)\(ok ? "" : "  \(more())")") }
@discardableResult func until(_ secs: Double = 300, _ ok: () -> Bool) -> Bool { let end = Date(timeIntervalSinceNow: secs); while !ok() { if Date() > end { return false }; wait(0.001) }; return true }

struct Dice { var x: UInt64; mutating func next(_ n: Int) -> Int { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return Int(x % UInt64(n)) } }
let sounds = ["ba", "ke", "li", "mo", "nu", "ra", "se", "ti", "vo", "du", "fa", "ge", "hi", "jo", "ly", "pa", "que", "ri", "so", "tha"]
/// The word with a rank: common ones are short.
func word(_ rank: Int) -> String { var n = rank + 20, s = ""; while n > 0 { s += sounds[n % 20]; n /= 20 }; return s }
/// Common words more often, as in any language: 30,000 of them.
func some(_ d: inout Dice) -> String { word(Int(pow(30_000, Double(d.next(1_000_000)) / 1e6)) - 1) }
func title(_ n: Int) -> String { var d = Dice(x: UInt64(n) &* 0x9E37_79B9_7F4A_7C15 | 1); for _ in 0..<4 { _ = d.next(2) }; return "\(word(200 + d.next(29_000)).capitalized) \(word(200 + d.next(29_000))) \(n)" }
func body(_ n: Int, _ turn: Int = 0) -> String {
    var d = Dice(x: UInt64(n * 31 + turn * 7919 + 1) &* 0xBF58_476D_1CE4_E5B9 | 1), s = "# \(title(n))\n\nMark\(turn)x\(n).\n\n"
    for _ in 0..<4 { _ = d.next(2) }
    for i in 1..<60 + d.next(240) { s += some(&d) + (i % 60 == 0 ? ".\n\n" : i % 11 == 0 ? ", " : " ") }
    if n % 5 == 0, n > 0 { s += "\n\nSee [[\(title(n / 2))]]." }
    return s + "\n"
}
func file(_ n: Int) -> URL { notes.appendingPathComponent("Note \(n).md") }
func write(_ n: Int, _ turn: Int) throws { try body(n, turn).write(to: file(n), atomically: true, encoding: .utf8) }

if mode == "make" {
    let n = Int(args[3])!
    try disk.createDirectory(at: notes, withIntermediateDirectories: true)
    DispatchQueue.concurrentPerform(iterations: n) { try! body($0).write(to: file($0), atomically: false, encoding: .utf8) }
    exit(0)
}

setenv("GALLEY_FOLDER", notes.path, 1)
setenv("GALLEY_INDEX", root.appendingPathComponent("index").path, 1)
setenv("GALLEY_CLAUDE", here.appendingPathComponent("tools/apptest/claude.py").path, 1)
UserDefaults.standard.set(false, forKey: "suggests")
let count = try disk.contentsOfDirectory(atPath: notes.path).filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.count
let t0 = now()
Type.folder = here.appendingPathComponent("fonts")
Face.load(Type.folder)
NSApplication.shared.setActivationPolicy(.prohibited)
let app = App(fonts: Type.folder, first: here.appendingPathComponent("app/first"))!
NSApp.delegate = app
app.shown = false

/// How long the main thread was held up at most since it was last asked.
var held = 0.0, beat = now()
let pulse = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, a in
    if a == .afterWaiting { beat = now() } else { held = max(held, ms(beat)) }
}
CFRunLoopAddObserver(CFRunLoopGetMain(), pulse, .commonModes)
func stall() -> Double { defer { held = 0 }; return held }
func memory() -> Int {
    var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
    return Int(i.phys_footprint) >> 20
}
func say(_ what: String, _ took: Double, _ unit: String = "ms") { print("        " + what.padding(toLength: 46, withPad: " ", startingAt: 0) + String(format: "%8.1f %@", took, unit)) }
func find(_ q: String, every: Bool = false) -> [Shelf.Hit] { var h: [Shelf.Hit]?; app.shelf.search(q, every: every) { h = $0 }; until { h != nil }; return h! }

if mode == "stop" { Shelf.light = 200 << 10; Shelf.trial = 0.2 }
app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
var told = 0
let hear = app.store.onTexts
app.store.onTexts = { t, g in told += t.count; hear?(t, g) }

if mode == "stop" {
    // Every version leaves a word that only it has. Where this stops is up to the clock.
    signal(SIGALRM) { _ in kill(getpid(), SIGKILL) }
    let secs = Double(args[3])!
    var t = itimerval(it_interval: timeval(), it_value: timeval(tv_sec: Int(secs), tv_usec: Int32((secs - floor(secs)) * 1e6)))
    setitimer(ITIMER_REAL, &t, nil)
    until { app.titles.count >= count }
    print("        went on with \(count - told) of \(count) from the index")
    var d = Dice(x: UInt64(secs * 1000) | 1), turn = Int(Date().timeIntervalSince1970 * 1000) % 1_000_000_000
    while true { turn += 1; for _ in 0..<200 { let n = d.next(count); try write(n, turn); try "\(turn)".write(to: root.appendingPathComponent("turns/\(n)"), atomically: false, encoding: .utf8) }; wait(0.1) }
}

check(until(120) { app.titles.count == count }, "all \(count) notes are known", app.titles.count)
say("every title is known after", ms(t0))
say("the main thread was held up for", stall())
for _ in 0..<3 { wait(0.2); app.store.settle(); wait(0.1); app.shelf.settle() }
wait(0.1)
say("and for, while the folder was looked at", stall())
say("all is quiet after", ms(t0))
print("        \(told) files were read")
let s = app.shelf.shape
say("segments, \(s.onDisk) of them on disk", Double(s.segments), "")
say("index", Double(s.bytes) / 1e6, "MB")
say("memory", Double(memory()), "MB")

if mode == "again" {
    // What tools/bigtest.sh changed before this start.
    let want = (try? String(contentsOf: root.appendingPathComponent("changed"), encoding: .utf8)).flatMap(Int.init)
    if let want { check(told == want, "only the \(want) files that changed were read", told) }
    var wrong: [Int] = []
    for f in (try? disk.contentsOfDirectory(atPath: root.appendingPathComponent("turns").path)) ?? [] {
        guard let n = Int(f), let s = try? String(contentsOf: file(n), encoding: .utf8), let r = s.range(of: #"Mark\d+x\d+"#, options: .regularExpression) else { continue }
        let h = find(String(s[r]) + " ")
        if h.count != 1 || app.store.notes[h[0].id]?.name != "Note \(n)" { wrong.append(n) }
    }
    check(wrong.isEmpty, "every note that was changed is found by what it says now", wrong.prefix(5))
}

var d = Dice(x: 4242), took: [Double] = [], same = true, asked = 0
for k in 0..<(mode == "first" ? 300 : 100) {
    let n = 1 + k % 5
    var q = (0..<n).map { _ in some(&d) }.joined(separator: " ")
    if k % 3 == 0 { q = String(q.dropLast(q.count > 3 ? 1 : 0)) } else if k % 3 == 1 { q += " " }
    if k % 7 == 0 { q = title(d.next(count)) }
    let t = now(), a = find(q)
    took.append(ms(t))
    let b = find(q, every: true)
    asked += 1
    if a.map(\.id) != b.map(\.id) { same = false; print("        differs: \(q)") }
}
took.sort()
check(same, "the best 40 of \(asked) questions are those of weighing every note")
say("a search, half of them within", took[took.count / 2])
say("19 of 20 within", took[took.count * 19 / 20])
say("the longest", took.last!)

// A key, a save, and what they set off.
_ = stall()
let page = app.editor
let n0 = app.store.notes.values.first { $0.name == "Note 7" }!
var t = now()
app.open(n0.id)
check(until(20) { app.now == n0.id && page.isEditable && !page.string.isEmpty }, "a note opens")
say("a note is open after", ms(t))
page.setSelectedRange(NSRange(location: (page.string as NSString).length, length: 0))
wait(0.3); _ = stall()
var keys: [Double] = []
for c in "A few words more, typed as anybody types them." { let t = now(); page.insertText(String(c), replacementRange: page.selectedRange()); app.window.displayIfNeeded(); keys.append(ms(t)); wait(0.005) }
keys.sort()
say("a key", keys[keys.count / 2]); say("the longest key", keys.last!)
_ = stall()
app.save(); wait(1.2)
say("a save holds the main thread for", stall())
page.setSelectedRange(NSRange(location: 2, length: 0)); page.insertText("Zz", replacementRange: page.selectedRange())
_ = stall()
app.save(); wait(1.2)
say("a save with another title", stall())
check(find("Zz" ).contains { $0.id == n0.id }, "the new title is found")
app.find("ba "); wait(0.3); app.find(""); wait(0.3)
say("searching and back to the list", stall())
t = now()
var kin: Shelf.Kin?
app.shelf.kin(n0.id, linked: []) { kin = $0 }; until { kin != nil }
say("what leads to a note and is close to it", ms(t))
let linked = app.store.notes.values.first { $0.name == "Note 10" }!
kin = nil; app.shelf.kin(linked.id, linked: []) { kin = $0 }; until { kin != nil }
check(kin!.back.contains { app.store.notes[$0.id]?.name == "Note 20" && $0.why == "written" }, "a link is seen from the other side", kin!.back)
say("memory at the end", Double(memory()), "MB")
t = now()
check(app.applicationShouldTerminate(NSApp) == .terminateNow, "it quits")
say("quitting takes", ms(t))
exit(bad == 0 ? 0 : 1)
