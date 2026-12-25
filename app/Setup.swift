import AppKit

/// The sheet that sets up the backup: what to do, in order, and what will be sent where. It stays until the first
/// backup went through, so that what is wrong is said next to the address.
final class Setup: Pane, NSTextFieldDelegate {
    /// Tries an address, and answers why it does not work.
    var onLink: ((String, @escaping (String?) -> Void) -> Void)?
    var onEnd: ((_ done: Bool) -> Void)?
    /// Stops the first backup while it is under way.
    var onStop: (() -> Void)?
    static let size = NSSize(width: 560, height: 464)

    private let box = NSTextField()
    private let says = Label("", Ink.dim, Face.plain(12))
    private lazy var site = Press("open github", nil, .boxed, tip: "Opens the page for a new repository in your browser") { NSWorkspace.shared.open(URL(string: "https://github.com/new")!) }
    /// The public half of this Mac's key, when it has one. It is made to be given away.
    private let key: URL?
    private lazy var how = key == nil
        ? Press("how to make a key", nil, .boxed, tip: "GitHub's own page on how this Mac gets a key") { NSWorkspace.shared.open(URL(string: "https://docs.github.com/en/authentication/connecting-to-github-with-ssh")!) }
        : Press("copy the key, open github", nil, .boxed, tip: "Copies the public key and opens the page to paste it into") { [weak self] in self?.give() }
    private lazy var go = Press("back up", nil, .main) { [weak self] in self?.send() }
    private lazy var no = Press("cancel", nil, .boxed) { [weak self] in self?.cancel() }
    private var busy = false

    private static let usual = ["id_ed25519.pub", "id_ecdsa.pub", "id_rsa.pub", "id_ed25519_sk.pub", "id_ecdsa_sk.pub"]
    /// The public key a folder like ~/.ssh holds, under one of the names ssh offers by itself. Only names are looked at.
    static func key(in folder: URL) -> URL? {
        let all = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "pub" && !$0.lastPathComponent.hasSuffix("-cert.pub") }
        func rank(_ u: URL) -> Int { usual.firstIndex(of: u.lastPathComponent) ?? usual.count }
        return all.filter { rank($0) < usual.count }.min { rank($0) < rank($1) }
    }

    /// A public key is one line of its own kind. Anything else in such a file is not given away.
    static func shared(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.range(of: #"^(sk-)?(ssh|ecdsa)-[\w@.-]+ [A-Za-z0-9+/=]+( [^\r\n]*)?$"#, options: .regularExpression) == nil ? nil : t
    }

    private func give() {
        guard let key, let words = (try? String(contentsOf: key, encoding: .utf8)).flatMap(Setup.shared) else { say("The file of the key does not hold a public key.", bad: true); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(words, forType: .string)
        NSWorkspace.shared.open(URL(string: "https://github.com/settings/ssh/new")!)
    }

    init(keys: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")) {
        key = Setup.key(in: keys)
        super.init(frame: NSRect(origin: .zero, size: Setup.size))
        let has = key != nil
        box.isBezeled = false; box.isBordered = false; box.drawsBackground = false; box.focusRingType = .none
        box.font = Face.plain(13); box.textColor = Ink.white; box.cell?.isScrollable = true; box.cell?.usesSingleLineMode = true
        box.placeholderAttributedString = "git@github.com:you/notes.git".ink(Ink.faint, Face.plain(13))
        box.setAccessibilityLabel("Address of the repository")
        box.delegate = self
        says.lineBreakMode = .byWordWrapping; says.maximumNumberOfLines = 0
        for v in [site, how, box, says, go, no] { addSubview(v) }
        go.isEnabled = false
        say(Setup.first, bad: false)
        place = { [weak self] _, s in self?.lay(s) }
        paint = { s in
            func text(_ t: String, _ c: NSColor, _ y: CGFloat, _ x: CGFloat = 54, _ f: NSFont = Face.plain(13), h: CGFloat = 40) { t.ink(c, f).draw(with: CGRect(x: x, y: y, width: s.width - x - 28, height: h), options: .usesLineFragmentOrigin) }
            text("Back up notes", Ink.white, 24, 28, Face.bold(17))
            text("All notes and their pictures go to a git repository of yours, every hour and when Galley quits. Whoever can read the repository can read your notes.", Ink.body, 56, 28, h: 60)
            for (n, y) in [("1", CGFloat(116)), ("2", 176), ("3", 236), ("4", 328)] { text(n, Ink.red, y, 28, Face.bold(13)) }
            text("Make an empty, private repository.", Ink.body, 116)
            text(has ? "Let this Mac write there: paste its SSH key on GitHub." : "This Mac needs an SSH key to write there. None was found.", Ink.body, 176)
            text("Paste the address of the repository, web or SSH.", Ink.body, 236)
            text("Press back up. The first one goes right away.", Ink.body, 328)
            Ink.field.setFill(); CGRect(x: 54, y: 260, width: s.width - 82, height: 32).fill()
            Ink.edge.setStroke(); NSBezierPath(rect: CGRect(x: 54.5, y: 260.5, width: s.width - 83, height: 31)).stroke()
            Icon.lock.draw(in: CGRect(x: 28, y: 360, width: 13, height: 13), .near)
            text("A note that seems to hold a password or a key is held back until you decide.", Ink.dim, 358, 54)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func lay(_ s: CGSize) {
        site.frame = CGRect(x: 54, y: 136, width: site.intrinsicContentSize.width, height: 28)
        how.frame = CGRect(x: 54, y: 196, width: how.intrinsicContentSize.width, height: 28)
        box.frame = CGRect(x: 64, y: 267, width: s.width - 102, height: 19)
        says.frame = CGRect(x: 52, y: 298, width: s.width - 80, height: 20)
        let g = go.intrinsicContentSize, n = no.intrinsicContentSize
        go.frame = CGRect(x: s.width - 28 - g.width, y: s.height - 52, width: g.width, height: 28)
        no.frame = CGRect(x: go.frame.minX - 10 - n.width, y: s.height - 52, width: n.width, height: 28)
    }

    func start() { window?.makeFirstResponder(box) }

    /// What is wrong with an address, as far as its shape tells. An empty one is only not there yet.
    static func wrong(_ a: String) -> String? {
        if a.isEmpty { return "" }
        if a.range(of: #"^https?://"#, options: .regularExpression) != nil { return "Only GitHub can be asked whether a repository is private. Paste the address of one there." }
        if a.range(of: #"@(gitlab\.com|bitbucket\.org)[:/]"#, options: .regularExpression) != nil { return "Only GitHub can be asked whether a repository is private, so notes go to no other place." }
        if a.range(of: #"^([\w.-]+@[\w.-]+:|ssh://[\w.-]+@[\w.:-]+/|/|file:///)[\w./~-]+$"#, options: .regularExpression) == nil { return "An SSH address looks like git@github.com:you/notes.git" }
        return nil
    }

    /// The web address of a repository at a place that is known, as the SSH address of the same.
    static func ssh(_ a: String) -> String {
        a.replacingOccurrences(of: #"^https?://(?:www\.)?(github\.com)/([\w.-]+)/([\w.-]+?)(?:\.git)?/?$"#, with: "git@$1:$2/$3.git", options: .regularExpression)
    }

    private var address: String { Setup.ssh(box.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) }
    func controlTextDidChange(_ n: Notification) {
        let w = Setup.wrong(address)
        go.isEnabled = w == nil && !busy
        let typed = box.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        say(typed.isEmpty ? Setup.first : w ?? (address == typed ? "" : "Goes to \(address)"), bad: w != nil && !typed.isEmpty)
    }
    private static let first = "Paste an address first, then back up can be pressed."
    private func say(_ s: String, bad: Bool) { says.stringValue = s; says.toolTip = s; says.textColor = bad ? Ink.red : Ink.dim }

    /// While notes are on their way this stops them, and the sheet stays to say how that ended.
    private func cancel() {
        guard busy else { onEnd?(false); return }
        no.isEnabled = false
        say("Stopping.", bad: false)
        onStop?()
    }

    private func send() {
        guard Setup.wrong(address) == nil, !busy else { return }
        busy = true
        go.isEnabled = false; box.isEditable = false
        say("Backing up for the first time.", bad: false)
        onLink?(address) { [weak self] why in
            guard let self else { return }
            busy = false
            no.isEnabled = true
            box.isEditable = true
            guard let why else { onEnd?(true); return }
            go.isEnabled = true
            say(why, bad: true)
        }
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(cancelOperation(_:)) { cancel(); return true }
        if s == #selector(insertNewline(_:)) { send(); return true }
        return false
    }
}
