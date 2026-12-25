import AppKit
import CryptoKit
import Security

/// Where secrets are kept: the Keychain, or a stand-in for tests.
protocol Safe {
    func read(_ name: String) -> String?
    /// Answers why it could not be kept, if it could not. Nothing is ever put in the place of another.
    func keep(_ name: String, _ secret: String) -> String?
}

/// The login Keychain of this Mac. Nothing in it is synced by Galley.
struct Keychain: Safe {
    var service = "local.galley.secrets"
    private func item(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name] }
    func read(_ name: String) -> String? {
        var out: CFTypeRef?
        guard SecItemCopyMatching(item(name).merging([kSecReturnData: true]) { a, _ in a } as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    func keep(_ name: String, _ secret: String) -> String? {
        let new: [CFString: Any] = [kSecValueData: Data(secret.utf8), kSecAttrLabel: "Galley: \(name)"]
        let s = SecItemAdd(item(name).merging(new) { a, _ in a } as CFDictionary, nil)
        if s == errSecDuplicateItem { return "there is a \(name) already. Look for it in Keychain Access" }
        return s == errSecSuccess ? nil : SecCopyErrorMessageString(s, nil) as String? ?? "error \(s)"
    }
    func drop(_ name: String) { SecItemDelete(item(name) as CFDictionary) }
}

/// Finds what looks like a password or a key in a text. A note only ever names a secret, as {{secret:name}}.
enum Secrets {
    struct Found: Equatable { let range: NSRange, name: String }

    static func mark(_ name: String) -> String { "{{secret:\(name)}}" }

    /// The part that is the secret is the first group, or all of it.
    private static let shapes: [(String, NSRegularExpression)] = [
        ("private-key", #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\z)"#),
        ("github-token", #"\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})"#),
        ("gitlab-token", #"\bglpat-[A-Za-z0-9_-]{16,}"#),
        ("api-key", #"\bsk-[A-Za-z0-9_-]{16,}"#),
        ("stripe-key", #"\b[rs]k_(?:live|test)_[A-Za-z0-9]{16,}"#),
        ("aws-key", #"\b(?:AKIA|ASIA)[A-Z0-9]{16}\b"#),
        ("google-key", #"\bAIza[A-Za-z0-9_-]{30,}"#),
        ("slack-token", #"\bxox[abeoprs]-[A-Za-z0-9-]{10,}"#),
        ("npm-token", #"\bnpm_[A-Za-z0-9]{30,}"#),
        ("web-token", #"(?<![A-Za-z0-9_-])eyJ[A-Za-z0-9_-]{10,}+\.eyJ[A-Za-z0-9_-]{10,}+\.[A-Za-z0-9_-]*"#),
        ("password", #"\b[a-z][a-z0-9+.-]{0,20}://[^\s:/@]{1,200}:([^\s/@{]{1,200})@"#),
        ("password", #"(?i)(?<![\p{L}\p{N}])(?:password|passwd|passphrase|passcode|pwd|pass|pin|mật khẩu|\#("mật khẩu".decomposedStringWithCanonicalMapping)|mat khau|mk)[*_`"']{0,3}\s*(?:[:=]|\bis\b|\blà\b|\bla\u0300)[*_`"']{0,3}[ \t]*["'`]?([^\s"'`]{4,})"#),
        ("key", #"(?i)(?<![\p{L}\p{N}])(?:[\w-]{0,40}(?:secret|token|api[ _-]?key|access[ _-]?key|private[ _-]?key))[*_`"']{0,3}\s*[:=][*_`"']{0,3}[ \t]*["'`]?([^\s"'`]{8,})"#),
        ("key", #"(?<![A-Za-z0-9+/_=.-])[A-Za-z0-9+_-]{32,}={0,2}(?![A-Za-z0-9+/_.-])"#),
    ].map { ($0.0, try! NSRegularExpression(pattern: $0.1)) }

    static func find(_ s: String) -> [Found] {
        let t = s as NSString, all = NSRange(location: 0, length: t.length)
        var out: [Found] = []
        let allowed = Set(UserDefaults.standard.stringArray(forKey: "notSecret") ?? [])
        for (i, (name, shape)) in shapes.enumerated() {
            shape.enumerateMatches(in: s, range: all) { m, _, _ in
                guard let m else { return }
                var r = m.numberOfRanges > 1 && m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range
                // What ends the sentence is not part of the word.
                while r.length > 1, m.numberOfRanges > 1, ".,;)]>*".unicodeScalars.contains(where: { $0.value == UInt32(t.character(at: NSMaxRange(r) - 1)) }) { r.length -= 1 }
                let w = t.substring(with: r)
                let digit = w.contains(where: \.isNumber), letter = w.contains(where: \.isLetter), sign = w.contains { !$0.isLetter && !$0.isNumber }
                if name == "password", i > 0, m.numberOfRanges > 1 {
                    // "password: later" is a word, "password: 1234" and "password: meo123" are not.
                    if w.hasPrefix("{{secret:") || stands(w) || r.length < 4 || !(digit || sign && w.contains { "!@#%^&+=?".contains($0) }) { return }
                }
                if name == "key" {
                    if w.hasPrefix("{{secret:") || stands(w) || w.contains("://") || !(digit && letter) { return }
                    // Words joined by hyphens and hashes in hex are no keys.
                    if i == shapes.count - 1, !(w.contains(where: \.isUppercase) && w.contains(where: \.isLowercase)) || w.split(whereSeparator: { "-_".contains($0) }).count > 4 { return }
                }
                if out.contains(where: { NSIntersectionRange($0.range, r).length > 0 }) || allowed.contains(print(w)) { return }
                out.append(Found(range: r, name: name))
            }
        }
        return out.sorted { $0.range.location < $1.range.location }
    }

    /// $NAME and ${NAME} stand for a secret, as formulas stand for no secret.
    private static func stands(_ w: String) -> Bool { w.range(of: #"^\$(?:[A-Z_][A-Z0-9_]*$|[{(\\])"#, options: .regularExpression) != nil }

    /// Whether the name of a file seems to hold a secret. A title loses its colon when it becomes a name.
    static func named(_ name: String) -> Bool { !find(name).isEmpty || !find(name.replacingOccurrences(of: "- ", with: ": ")).isEmpty }

    /// A new name for a secret, from the note it is in and what it is: "lab-server-password-kxwq". Another Mac may
    /// have the same already, so that alone will not do. Letters only, as a name with digits after "password" would
    /// look like a password.
    static func name(_ kind: String, in title: String = "") -> String {
        let plain = plain(title)
        let words = plain.split(whereSeparator: \.isWhitespace).filter { !$0.contains(where: \.isNumber) }.map { $0.filter { $0.isASCII && $0.isLetter }.lowercased() }.filter { $0.count > 1 && $0.count < 16 && $0 != kind }
        return (words.prefix(2) + [kind, String((0..<4).map { _ in "bcdfghjkmnpqrstvwxz".randomElement()! })]).joined(separator: "-")
    }

    private static func plain(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "\u{111}", with: "d") }

    /// Whether a title may lend its words to the name of a secret: not when the letters of the secret are in it,
    /// however they are written, nor when it holds another one.
    static func lends(_ title: String, to secret: String) -> Bool {
        func letters(_ s: String) -> String { String(plain(s).filter { $0.isASCII && $0.isLetter }) }
        let w = letters(secret)
        return (w.isEmpty || !letters(title).contains(w)) && !named(title)
    }

    private static func print(_ w: String) -> String { SHA256.hash(data: Data(w.utf8)).map { String(format: "%02x", $0) }.joined() }
    /// Remembers that these letters are no secret, by their hash.
    static func allow(_ w: String) { UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: "notSecret") ?? []) + [print(w)], forKey: "notSecret") }

    static func deny(_ w: String) { UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: "notSecret") ?? []).filter { $0 != print(w) }, forKey: "notSecret") }

    /// Where a secret stands: where it was chosen, and wherever else it is a word of its own. A short word of
    /// letters only is left alone elsewhere, and so are names of secrets.
    static func places(of w: String, chosen: NSRange, in s: String) -> [NSRange] {
        guard w.count >= 8 || w.contains(where: { !$0.isLetter }) else { return [chosen] }
        let all = NSRange(location: 0, length: (s as NSString).length)
        let marks = try! NSRegularExpression(pattern: #"\{\{secret:[a-z0-9-]*\}\}"#).matches(in: s, range: all).map(\.range)
        let word = try! NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: w) + "(?![\\p{L}\\p{N}])")
        let more = word.matches(in: s, range: all).map(\.range).filter { r in !(marks + [chosen]).contains { NSIntersectionRange($0, r).length > 0 } }
        return (more + [chosen]).sorted { $0.location < $1.location }
    }

    /// The secrets a text names.
    static func names(in s: String) -> Set<String> {
        Set(try! NSRegularExpression(pattern: #"\{\{secret:([a-z0-9-]+)\}\}"#).matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).map { (s as NSString).substring(with: $0.range(at: 1)) })
    }

    /// The first place where the letters are a word of their own, and not a part of a longer one.
    static func place(of w: String, in t: NSString) -> NSRange {
        func inside(_ i: Int) -> Bool { i >= 0 && i < t.length && UnicodeScalar(t.character(at: i)).map(CharacterSet.alphanumerics.contains) ?? false }
        var from = 0
        while true {
            let r = t.range(of: w, options: .literal, range: NSRange(location: from, length: t.length - from))
            if r.location == NSNotFound || !inside(r.location - 1) && !inside(NSMaxRange(r)) { return r }
            from = r.location + 1
        }
    }

    /// How a secret is told apart on the screen without being shown.
    static func hint(_ w: String) -> String { w.count > 11 ? "\(w.prefix(4))...\(w.suffix(2))" : "\(w.prefix(1))..." }

    /// Puts a secret on the clipboard for a minute, and asks clipboard managers not to keep it.
    static func copy(_ w: String, to b: NSPasteboard = .general) {
        b.clearContents()
        b.setString(w, forType: .string)
        b.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let n = b.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { if b.changeCount == n { b.clearContents() } }
    }
}
