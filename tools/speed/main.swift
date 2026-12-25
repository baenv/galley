// How long the whole app takes, built as it is installed and never shown: opening it, opening notes, one key in
// short and long ones, a thousand notes. Run it with tools/speed.sh.
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
let root = FileManager.default.temporaryDirectory.appendingPathComponent("galley-speed-\(getpid())", isDirectory: true).resolvingSymlinksInPath()
let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
func write(_ n: String, _ t: String) throws { try t.write(to: root.appendingPathComponent(n + ".md"), atomically: true, encoding: .utf8) }
func wait(_ secs: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: secs)) }
func until(_ secs: Double = 30, _ ok: () -> Bool) { let end = Date(timeIntervalSinceNow: secs); while !ok(), Date() < end { wait(0.002) }; if !ok() { print("NOT OK: gave up waiting"); exit(1) } }
func ms(_ from: UInt64) -> Double { Double(DispatchTime.now().uptimeNanoseconds - from) / 1e6 }
func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }

let lecture = try String(contentsOf: here.appendingPathComponent("samples/lecture.md"), encoding: .utf8)
let viet = "## Phương trình nhiệt\n\nThanh kim loại mất nhiệt ở hai đầu, và chúng ta đo nhiệt độ tại từng điểm dọc theo thanh.\nNếu $u(x, t)$ là nhiệt độ thì tốc độ thay đổi của nó tỉ lệ với độ cong của đường biểu diễn.\n\n$$ u_t = k u_{xx} $$\n\n- đo lại thanh thép vào buổi sáng\n- hỏi thầy về lớp cách nhiệt\n\nKhi hai đầu được giữ ở nhiệt độ không đổi, nghiệm tiến dần về một đường thẳng, dù lúc đầu nó thế nào.\n\n"
var long: [(name: String, text: String)] = [("Lecture", lecture)]
for n in [30, 150, 500] { long.append(("English \(n)", String(repeating: lecture + "\n\n", count: n))) }
for n in [1, 80, 400, 1300] { long.append(("Vietnamese \(n)", String(repeating: viet, count: n))) }
for l in long { try write(l.name, l.text) }
// With the names of notes only those are typed into, and over and over, for a profiler to look at.
let only = Array(CommandLine.arguments.dropFirst()), others = only.isEmpty ? 1000 : 0
let topics = ["heat", "bread", "rivers", "music", "stars", "gardens", "trains"]
for n in 0..<others { try write("Paper \(n)", "# Paper \(n)\n\nThis one is about \(topics[n % 7]) and what \(topics[(n / 7) % 7]) has to do with number \(n).\n\n" + String(repeating: "It goes on for a while with words that any note could have. ", count: 20) + "\n") }

setenv("GALLEY_FOLDER", root.path, 1)
setenv("GALLEY_CLAUDE", here.appendingPathComponent("tools/apptest/claude.py").path, 1)
for k in ["claude", "types", "suggests", "open"] { UserDefaults.standard.removeObject(forKey: k) }
UserDefaults.standard.set(false, forKey: "suggests")
let t0 = now()
Type.folder = here.appendingPathComponent("fonts")
Face.load(Type.folder)
NSApplication.shared.setActivationPolicy(.prohibited)
let app = App(fonts: Type.folder, first: here.appendingPathComponent("app/first"))!
NSApp.delegate = app
app.shown = false
app.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
print(String(format: "the window is made in %.0f ms", ms(t0)))
until { app.titles.count == others + long.count }
print(String(format: "%d notes are read %.0f ms after the start", app.titles.count, ms(t0)))

let page = app.editor
func id(_ title: String) -> UInt32 { app.store.notes.values.first { $0.name == title }!.id }
print("one key, typed at the end of the note, with everything it sets off and the page drawn")
for l in long where only.isEmpty || only.contains(l.name) {
    let t = now()
    app.open(id(l.name))
    until { app.now == id(l.name) && page.isEditable && page.string.utf16.count == l.text.utf16.count }
    let opened = ms(t)
    app.window.makeFirstResponder(page)
    page.setSelectedRange(NSRange(location: (page.string as NSString).length, length: 0))
    page.insertText("\n\n", replacementRange: page.selectedRange())
    app.window.displayIfNeeded()
    wait(0.1)
    var took: [Double] = []
    for c in String(repeating: "Dòng chữ mới này được gõ từng phím một, như người ta vẫn gõ hằng ngày. ", count: only.isEmpty ? 1 : 4) {
        let t = now()
        page.insertText(String(c), replacementRange: page.selectedRange())
        app.window.displayIfNeeded()
        took.append(ms(t))
        wait(0.002)
    }
    took.sort()
    print("  " + l.name.padding(toLength: 16, withPad: " ", startingAt: 0) + String(format: "%4d pages %4d KB   median %6.2f ms   worst %6.2f ms   opened in %4.0f ms", app.facts.pages, l.text.utf8.count / 1024, took[took.count / 2], took.last!, opened))
    wait(0.8)
}
func ask(_ w: String) -> Double { let t = now(); app.ask(w); let k = app.chat.talks.last!; until { k.stage != .working }; return ms(t) }
if only.isEmpty { print(String(format: "among all of them: found in %.0f ms, compared in %.0f ms", ask("find the notes about number 777"), ask("find duplicates"))) }
try? FileManager.default.removeItem(at: root)
