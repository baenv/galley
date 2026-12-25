// Two Macs that back up to one repository, all of it in a folder of its own: what goes out, what is held back,
// and that no words are lost. Also what counts as a secret, and the Keychain, under a name only for tests.
import Foundation

let root = FileManager.default.temporaryDirectory.appendingPathComponent("galley-backuptest-\(getpid())", isDirectory: true).resolvingSymlinksInPath()
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
var failed = 0
func check(_ ok: Bool, _ what: String, _ more: @autoclosure () -> Any = "") { print(ok ? "ok    " : "FAILED", what, ok ? "" : more()); if !ok { failed += 1 } }
func wait(_ most: Double = 20, _ done: () -> Bool) { let end = Date() + most; while !done() && Date() < end { RunLoop.main.run(until: Date() + 0.005) } }
@discardableResult func git(_ a: String...) -> String {
    let p = Process(), o = Pipe()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = ["git"] + a; p.standardOutput = o; p.standardError = FileHandle.nullDevice
    try! p.run(); let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
    return String(decoding: d, as: UTF8.self)
}

final class Mac {
    let dir: URL, store: Store, backup: Backup
    init(_ n: String) {
        dir = root.appendingPathComponent(n, isDirectory: true)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = Store(folder: dir); store = s
        backup = Backup(folder: dir, home: root.appendingPathComponent(n + ".git")) { s.take($0) }
    }
    func put(_ n: String, _ t: String) { let u = dir.appendingPathComponent(n); try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! t.write(to: u, atomically: true, encoding: .utf8) }
    func text(_ n: String) -> String? { try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8) }
    var files: [String] { try! FileManager.default.contentsOfDirectory(atPath: dir.path).filter { !$0.hasPrefix(".") }.sorted() }
    func drop(_ n: String) { try! FileManager.default.removeItem(at: dir.appendingPathComponent(n)) }
    func link(_ a: String) -> String? { var r: String??; backup.link(a) { r = .some($0) }; wait { r != nil }; return r! }
    func sync() { var d = false; backup.sync { d = true }; wait { d } }
}

// What counts as a secret

func names(_ s: String) -> [String] { Secrets.find(s).map { "\($0.name)=\((s as NSString).substring(with: $0.range))" } }
let gh = "ghp_" + String(repeating: "aB3", count: 12)
check(names("Token \(gh).") == ["github-token=\(gh)"], "a GitHub token", names("Token \(gh)."))
check(names("mật khẩu: meo123, wifi") == ["password=meo123"], "a password in Vietnamese", names("mật khẩu: meo123, wifi"))
check(names("**Password:** `hunter22`") == ["password=hunter22"], "a password in bold", names("**Password:** `hunter22`"))
let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.abc_DEF-123"
check(names("use \(jwt)") == ["web-token=\(jwt)"], "a web token", names(jwt))
check(names("PIN: 4821") == ["password=4821"], "a PIN", names("PIN: 4821"))
check(names("postgres://me:s3cret@db/x") == ["password=s3cret"], "a password in an address", names("postgres://me:s3cret@db/x"))
check(names("API_KEY=abc123def456") == ["key=abc123def456"], "a key by its label", names("API_KEY=abc123def456"))
check(names("-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----").count == 1, "a private key")
for s in ["password: {{secret:password}}", "The password is later sent by mail.", "Token: a word that stands for one", "commit 200166b0c1d2e3f4a5b6c7d8e9f00112233445566", "https://docs.example.com/d/1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789", "![](images/My-photo-of-the-Lab-2024-12-25-Morning.png)", "The pin is in the drawer.", "$\\alpha_{1} + \\beta_{2}$", "Pass 2 of 3: done", "password: $DB_PASS1", "password: ${PASS1}"] { check(names(s).isEmpty, "no secret: \(s.prefix(40))", names(s)) }
check(names("mật khẩu: meo123".decomposedStringWithCanonicalMapping).count == 1, "letters and accents apart are the same words")
check(names("password: $ecr3t!x") == ["password=$ecr3t!x"], "a password that starts with a dollar", names("password: $ecr3t!x"))
check(Secrets.named("password- hunter22") && !Secrets.named("password- \(Secrets.name("password"))") && !Secrets.named("Lecture 7 - Diffusion"), "a secret in the name of a file")
check(Secrets.places(of: "4821", chosen: NSRange(location: 5, length: 4), in: "PIN: 4821 {{secret:a-4821}} 48215 4821") .map(\.location) == [5, 34], "only whole words outside marks", Secrets.places(of: "4821", chosen: NSRange(location: 5, length: 4), in: "PIN: 4821 {{secret:a-4821}} 48215 4821"))
let clock = Darwin.clock(); for s in ["-", "_", "a-", "eyJ-", "a.b"] { _ = Secrets.find(String(repeating: s, count: 20000)) }
// The time of this program alone, however busy the Mac is.
let spent = Double(Darwin.clock() - clock) / Double(CLOCKS_PER_SEC)
check(spent < 2, "long rows of signs are looked through quickly", spent)
for f in try FileManager.default.contentsOfDirectory(atPath: "app/first") + ["../../samples/lecture.md"] { check(Secrets.find(try String(contentsOfFile: "app/first/\(f)", encoding: .utf8)).isEmpty, "no secret in \(f)") }

let box = Keychain(service: "local.galley.test-\(getpid())")
check(box.read("a") == nil && box.keep("a", "mật khẩu 1") == nil && box.read("a") == "mật khẩu 1", "the Keychain keeps a secret")
check(box.keep("a", "2") != nil && box.read("a") == "mật khẩu 1", "and never puts another in its place")
box.drop("a"); check(box.read("a") == nil, "and nothing of the test stays in it")

// Backing up

let far = root.appendingPathComponent("far.git").path
git("init", "-q", "--bare", "-b", "main", far)
func pushed(_ n: String) -> String { git("--git-dir=\(far)", "show", "main:\(n)") }
func list() -> [String] { git("--git-dir=\(far)", "ls-tree", "-r", "--name-only", "-z", "main").split(separator: "\0").map(String.init).sorted() }

let a = Mac("a"), b = Mac("b")
a.put("Plan.md", "one\n\ntwo\n\nthree\n"); a.put("Ghi chú.md", "Tiếng Việt\n"); a.put("Keys.md", "token \(gh)\n"); a.put("images/p.png", "x"); a.put("other.pdf", "no")
check(a.link("/nowhere/at-all.git") != nil && !a.backup.status.linked, "a repository that is not there is refused")
check(a.link("https://me:pw@github.com/me/x.git")?.contains("password") == true, "an address with a password in it is refused")
var ended: String??
a.backup.link(far) { ended = .some($0) }
a.backup.halt()
wait { ended != nil }
check(ended! != nil && !a.backup.status.linked && git("--git-dir=\(far)", "for-each-ref").isEmpty, "the first backup can be stopped, and nothing went", ended!)
check(a.link(far) == nil, "the first backup")
check(list() == ["Ghi chú.md", "Plan.md", "images/p.png"], "notes and pictures go, a note with a secret and other files stay", list())
check(a.backup.status.held.keys.sorted() == ["Keys.md"], "and it is told which", a.backup.status)
a.put("Keys.md", "token {{secret:github-token}}\n"); a.sync()
check(pushed("Keys.md") == "token {{secret:github-token}}\n" && a.backup.status.held.isEmpty, "with the name in its place it goes")
check(!git("--git-dir=\(far)", "log", "-p", "--all").contains("ghp_") && !git("--git-dir=\(root.path)/a.git", "log", "-p", "--all").contains("ghp_"), "no version anywhere has the secret")
a.put("Plan.md", "one\n\ntwo\n\nthree\n\npassword: meo123\n"); a.sync()
check(pushed("Plan.md") == "one\n\ntwo\n\nthree\n" && a.backup.status.held["Plan.md"] != nil, "a note that got a secret stays as it was")
a.put("Plan.md", "one\n\ntwo\n\nthree\n"); a.sync()

// The second Mac, with a note of its own

b.put("Mine.md", "only here\n"); b.put("Plan.md", "written by itself\n")
check(b.link(far) == nil, "a second Mac joins", b.backup.status)
check(b.text("Ghi chú.md") == "Tiếng Việt\n" && b.text("images/p.png") == "x" && b.text("Mine.md") == "only here\n", "it has the notes of both", b.files)
let plans = b.files.filter { $0.hasPrefix("Plan") }.compactMap(b.text)
check(Set(plans) == ["written by itself\n", "one\n\ntwo\n\nthree\n"], "two notes of one name are both kept", b.files)
a.sync()
check(a.files.filter { $0 != "other.pdf" } == b.files && a.text("Mine.md") == "only here\n", "both Macs are the same", (a.files, b.files))

a.put("Ghi chú.md", "Tiếng Việt\n\ngiữa\n\ncuối\n"); a.sync(); b.sync()
a.put("Ghi chú.md", "Tiếng Việt A\n\ngiữa\n\ncuối\n"); b.put("Ghi chú.md", "Tiếng Việt\n\ngiữa\n\ncuối B\n"); a.sync(); b.sync(); a.sync()
check(a.text("Ghi chú.md") == "Tiếng Việt A\n\ngiữa\n\ncuối B\n" && b.text("Ghi chú.md") == a.text("Ghi chú.md"), "changes in two places of a note come together", a.text("Ghi chú.md") ?? "")
a.put("Mine.md", "from a\n"); b.put("Mine.md", "from b\n"); a.sync(); b.sync(); a.sync()
let mine = a.files.filter { $0.hasPrefix("Mine") }.compactMap(a.text)
check(Set(mine) == ["from a\n", "from b\n"] && a.files.filter { $0 != "other.pdf" } == b.files, "changes in one place are both kept", a.files)
check(!git("--git-dir=\(far)", "grep", "-l", "<<<<<<<", "main").contains("md"), "and no note has marks of a merge in it")

// Names that differ only in case, and settings in the folder

a.put("zeta.md", "z\n"); a.sync(); b.sync()
a.drop("zeta.md"); a.put("zeta x.md", "z\n"); a.sync(); a.drop("zeta x.md"); a.put("Zeta.md", "z\n"); a.sync(); b.sync(); a.sync()
check(b.files.contains("Zeta.md") && a.files.contains("Zeta.md") && list().contains("Zeta.md") && !b.files.contains("zeta.md"), "a name whose case changed keeps its note", (a.files, b.files, list()))
a.put("todo.md", "from a\n"); b.put("Todo.md", "from b\n"); a.sync(); b.sync(); a.sync(); b.sync()
check(Set(a.files.filter { Store.fold($0).hasPrefix("todo") }.compactMap(a.text)) == ["from a\n", "from b\n"] && a.files.filter { $0 != "other.pdf" } == b.files, "two notes that differ only in case are both kept", (a.files, b.files))
check(a.backup.status.problem == nil && b.backup.status.problem == nil, "and the backup goes on", (a.backup.status, b.backup.status))
a.put(".gitignore", "Draft*\n"); a.put(".gitattributes", "* text=auto\n"); a.put("Draft one.md", "x\r\ny\r\n")
try "password: meo123".data(using: .utf16)!.write(to: a.dir.appendingPathComponent("Wide.txt")); a.put("images/key.txt", "x"); a.put("password- hunter22.md", "clean\n")
try "".write(to: root.appendingPathComponent("a.git/index.lock"), atomically: true, encoding: .utf8); try FileManager.default.setAttributes([.modificationDate: Date() - 3600], ofItemAtPath: root.appendingPathComponent("a.git/index.lock").path)
a.sync()
check(pushed("Draft one.md") == "x\r\ny\r\n" && a.backup.status.problem == nil, "an ignored note goes too, to the byte, after a stop halfway", a.backup.status)
check(a.backup.status.held.keys.sorted() == ["Wide.txt", "password- hunter22.md"] && !list().contains { $0.contains("Wide") || $0.contains("key") || $0.contains("hunter") }, "what cannot be looked through or has a secret in its name stays", (a.backup.status, list()))
for f in ["Wide.txt", "password- hunter22.md", "Draft one.md", "images/key.txt", ".gitignore", ".gitattributes"] { a.drop(f) }
a.sync(); b.sync()

// Deleted in one place, changed in the other; and typed on while the merge came.

a.drop("Keys.md"); b.put("Keys.md", "still needed\n"); a.sync(); b.sync(); a.sync()
check(a.text("Keys.md") == "still needed\n", "a note changed elsewhere comes back", a.files)
a.put("Keys.md", "newer\n"); a.sync()
b.put("Keys.md", "password: meo123\n"); b.sync()
check(b.text("Keys.md") == "password: meo123\n" && b.files.contains { $0.hasPrefix("Keys (") && b.text($0) == "newer\n" }, "what is held back is not written over", b.files)
let n = b.files.count; b.sync(); check(b.files.count == n, "and not copied again and again", b.files)
b.put("Keys.md", "newer\n"); b.sync(); a.sync()
a.drop("Mine.md"); a.sync(); b.sync()
check(b.text("Mine.md") == nil && b.text("Keys.md") == "newer\n", "a deleted note goes on the other Mac too, to the Trash")
for f in b.files where f != "images" { b.drop(f) }
b.sync()
check(b.backup.status.problem?.contains("All notes are gone") == true && !list().isEmpty, "an empty folder does not empty the backup", b.backup.status)

// A second address that is given up again

a.backup.sync(); ended = nil
a.backup.link("/nowhere/else.git") { ended = .some($0) }
a.backup.halt()
wait { ended != nil }
let home = "--git-dir=\(root.path)/a.git"
check(ended! != nil && a.backup.status.linked && git(home, "config", "--get", "remote.origin.url") == far + "\n", "a repository in use stays when another is given up", (ended!, git(home, "remote", "-v")))
check(a.link("/nowhere/else.git") != nil && git(home, "config", "--get", "remote.origin.url") == far + "\n", "and when another cannot be used")
a.put("After.md", "after\n"); a.sync()
check(pushed("After.md") == "after\n" && a.backup.status.problem == nil, "and the backup goes on there", a.backup.status)
git(home, "remote", "remove", "origin"); a.sync()
check(a.backup.status.problem?.contains("address") == true, "a lost address is told", a.backup.status)
let shut = root.appendingPathComponent("shut.git"), d = Mac("d")
git("clone", "-q", "--bare", far, shut.path)
try "#!/bin/sh\nexit 1\n".write(to: shut.appendingPathComponent("hooks/pre-receive"), atomically: true, encoding: .utf8)
try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shut.appendingPathComponent("hooks/pre-receive").path)
d.put("Own.md", "own\n")
let no = d.link(shut.path)
check(no?.contains("are in your folder now") == true && d.text("Own.md") == "own\n" && d.text("After.md") == "after\n", "what came from a repository that is not used is told", (no as Any, d.files))
check(!git("--git-dir=\(root.path)/d.git", "ls-tree", "-r", "--name-only", "HEAD").contains("After"), "and its history is left")

// Repositories that will not do

let code = root.appendingPathComponent("code"), bare = root.appendingPathComponent("code.git").path
git("init", "-q", "-b", "main", code.path); try "x".write(to: code.appendingPathComponent("main.c"), atomically: true, encoding: .utf8)
git("-C", code.path, "add", "."); git("-C", code.path, "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "x"); git("clone", "-q", "--bare", code.path, bare)
let c = Mac("c"); c.put("N.md", "n\n")
check(c.link(bare)?.contains("other things") == true && c.files == ["N.md"] && !git("--git-dir=\(bare)", "ls-tree", "--name-only", "main").contains("N.md"), "a repository with code in it is refused and stays as it was")
for u in ["git@gitlab.com:me/notes.git", "https://gist.github.com/abc", "git@github.com:notes", "ftp://x/y", "ssh://-oProxyCommand=x/y", "me/notes"] { check((try? Backup.isOpen(u)) == nil, "not sent to \(u)") }
if CommandLine.arguments.contains("--net") {
    for u in ["git@GitHub.com:git/git.git", "ssh://git@ssh.github.com:443/git/git.git", "ssh://git@github.com:22/git/git", "https://github.com/git/git/"] { check((try? Backup.isOpen(u)) == true, "known as public: \(u)") }
    check((try? Backup.isOpen("git@github.com:git/git.git")) == true, "a public repository is known")
    check((try? Backup.isOpen("git@github.com:git/there-is-no-such-repository-\(getpid()).git")) == false, "one that nobody can see is not public")
}

try? FileManager.default.removeItem(at: root)
print(failed == 0 ? "all fine" : "\(failed) FAILED"); exit(failed == 0 ? 0 : 1)
