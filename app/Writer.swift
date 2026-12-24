import FoundationModels
import Foundation

/// A formula somebody wrote in words, and the same in LaTeX. It goes in only when they say so.
struct Idea: Equatable { let words: String, latex: String }

/// The model that comes with the Mac. It never touches the text: it is asked where a formula stands and how
/// it is written in LaTeX, and what it says is checked before anybody sees it.
enum Writer {
    /// Why it cannot help on this Mac, or nil when it can.
    static var off: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return "This Mac cannot run Apple Intelligence, so formulas stay as you type them."
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to have formulas suggested."
        case .unavailable: return "Apple Intelligence is still getting ready on this Mac."
        }
    }

    private static let rules = """
    You write formulas in LaTeX. You get one formula in words or keyboard characters. Answer with the same formula in LaTeX on one line, with nothing added, solved or left out.
    pi r squared
    \\pi r^2
    one half g t squared
    \\frac{1}{2} g t^2
    derivative of y
    \\frac{d}{dx} y
    F equals m times a
    F = m a
    limit as n goes to infinity of 1 over n is 0
    \\lim_{n \\to \\infty} \\frac{1}{n} = 0
    integral from 0 to 1 of x cubed
    \\int_{0}^{1} x^3 \\, dx
    """

    static func ideas(in line: String) async -> [Idea] {
        guard off == nil else { return [] }
        var out: [Idea] = []
        for words in Formulae.spans(line).prefix(4) {
            for way in [GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 160), GenerationOptions(samplingMode: .random(top: 8, seed: 3), maximumResponseTokens: 160)] {
                guard let r = try? await LanguageModelSession(instructions: rules).respond(to: words, options: way) else { continue }
                // One line is the answer; anything after it is talk.
                let said = r.content.split(separator: "\n").first { !$0.hasPrefix("```") }.map(String.init) ?? ""
                if ProcessInfo.processInfo.environment["GALLEY_SAY"] != nil { print("        said", said.debugDescription) }
                if let latex = Formulae.fit(words, said) { out.append(Idea(words: words, latex: latex)); break }
            }
        }
        return out
    }
}

/// What tells a formula from ordinary words. Nothing here asks a model.
enum Formulae {
    /// Words that say mathematics on their own, and words that only join it.
    private static let strong: Set<String> = ["squared", "cubed", "over", "times", "plus", "minus", "equals", "sqrt", "root", "integral", "derivative", "limit", "lim", "sum", "product", "sin", "cos", "tan", "log", "ln", "exp", "det", "infinity", "half", "power", "divided", "pi", "theta", "lambda", "alpha", "beta", "gamma", "delta", "epsilon", "sigma", "omega", "mu", "phi", "psi", "rho", "tau", "partial", "gradient"]
    private static let joins: Set<String> = ["the", "is", "of", "to", "from", "as", "goes", "by", "one", "two", "three", "four", "third", "quarter", "square", "cube", "and", "in", "with", "respect", "at", "approaches", "sub", "bar", "hat", "prime", "dot", "than", "less", "greater", "equal", "or", "not", "all", "for", "a", "nabla", "zeta", "eta", "kappa", "nu", "xi", "chi"]
    private static let greek: Set<String> = ["pi", "theta", "lambda", "alpha", "beta", "gamma", "delta", "epsilon", "sigma", "omega", "mu", "phi", "psi", "rho", "tau"]
    /// Words a formula neither opens nor closes with.
    private static let loose: Set<String> = ["the", "is", "of", "to", "from", "as", "by", "and", "in", "with", "at", "or", "for", "than", "equals", "all", "not"]

    private static func words(_ s: String) -> [Substring] { s.lowercased().split { !$0.isLetter && !$0.isNumber } }

    /// Whether a word may stand inside a formula: a letter, a number, letters and digits run together like "2ab", or a word of mathematics.
    private static func belongs(_ word: Substring) -> Bool {
        let w = String(word)
        return w.count <= 1 || w.allSatisfy(\.isNumber) || w.filter(\.isLetter).count <= 1 || strong.contains(w) || joins.contains(w) || w.count == 2 && !["we", "it", "he", "so", "my", "me", "us", "no", "do", "go", "if", "an", "am", "on", "up", "be", "ok"].contains(w)
    }

    /// The parts of a line that read as formulas: the longest runs of such words, without the ordinary words
    /// at their ends. Lines that already hold math or code are left alone.
    static func spans(_ line: String) -> [String] {
        if line.count > 600 || line.contains("$") || line.contains("`") || line.hasPrefix("    ") || line.contains("](") { return [] }
        var runs: [[Substring]] = [[]]
        for p in line.split(separator: " ", omittingEmptySubsequences: false) {
            let ends = p.last.map { ",.;:".contains($0) } ?? false
            // "and" parts two formulas, and so does a comma.
            if p.isEmpty || p.lowercased() == "and" || words(String(p)).contains(where: { !belongs($0) }) { runs.append([]); continue }
            runs[runs.count - 1].append(ends ? p.dropLast() : p)
            if ends { runs.append([]) }
        }
        return runs.compactMap { run in
            var r = run[...]
            func idle(_ p: Substring) -> Bool { loose.contains(p.lowercased()) }
            while let f = r.first, idle(f) { r.removeFirst() }
            while let l = r.last, idle(l) { r.removeLast() }
            let s = r.joined(separator: " "), w = words(s)
            let says = w.contains { strong.contains(String($0)) }, signs = s.contains { "^=/+<>".contains($0) }
            // One word is a formula only when it carries a sign: "pi" and "n/a" are words.
            guard says || signs, w.count > 1, r.count > 1 || s.contains("^") || s.contains("=") else { return nil }
            // Something must stand for a quantity: "half the power" names none.
            guard signs || w.contains(where: { $0.count == 1 && $0 != "a" && $0 != "i" && !$0.allSatisfy(\.isNumber) || greek.contains(String($0)) }) else { return nil }
            return s
        }
    }

    /// Words, and the signs one of which must stand in the formula for them.
    private static let signs: [(Set<String>, [String])] = [
        (["integral"], ["\\int"]), (["sum"], ["\\sum"]), (["product"], ["\\prod"]), (["limit", "lim"], ["\\lim"]), (["derivative"], ["\\frac{d", "'", "\\partial"]),
        (["squared", "square"], ["^2", "^{2}", "\\sqrt"]), (["cubed", "cube"], ["^3", "^{3}", "\\sqrt[3]"]), (["over", "half", "divided", "third", "quarter"], ["\\frac", "/", "\\int", "\\sum"]),
        (["root", "sqrt"], ["\\sqrt"]), (["plus"], ["+"]), (["minus"], ["-"]), (["infinity"], ["\\infty"]), (["sin"], ["\\sin"]), (["cos"], ["\\cos"]), (["tan"], ["\\tan"]),
        (["pi"], ["\\pi"]), (["lambda"], ["\\lambda"]), (["alpha"], ["\\alpha"]), (["beta"], ["\\beta"]), (["theta"], ["\\theta"]), (["sigma"], ["\\sigma"]), (["omega"], ["\\omega"]), (["mu"], ["\\mu"]), (["phi"], ["\\phi", "\\varphi"]), (["epsilon"], ["\\epsilon", "\\varepsilon"]),
    ]

    /// Mends what the model wrote and answers it when it holds up: a formula and no sentence, with every number of the words in it.
    static func fit(_ words: String, _ latex: String) -> String? {
        var l = latex
        // It writes "\t" and "\f" where it means "\to" and "\frac".
        for (c, s) in [("\t", "\\t"), ("\u{0C}", "\\f"), ("\u{08}", "\\b"), ("\r", "\\r"), ("\n", "\\n")] { l = l.replacingOccurrences(of: c, with: s) }
        l = l.trimmingCharacters(in: CharacterSet(charactersIn: "$ "))
        l = l.replacingOccurrences(of: "\\\\(text|mathrm|operatorname)\\{(sin|cos|tan|log|ln|exp|det)\\}", with: "\\\\$2 ", options: .regularExpression)
        l = l.replacingOccurrences(of: "(?<![\\\\A-Za-z])(sin|cos|tan|log|ln|exp|det|lim)(?![A-Za-z])", with: "\\\\$1", options: .regularExpression)
        l = l.replacingOccurrences(of: "(?<![\\\\A-Za-z])(sum|int|prod|sqrt|frac|infty|pi|lambda)(?![A-Za-z])", with: "\\\\$1", options: .regularExpression)
        guard !l.isEmpty, l.count < 300, !l.contains("\\text"), !l.contains("$") else { return nil }
        let bare = l.replacingOccurrences(of: "\\\\[A-Za-z]+", with: " ", options: .regularExpression)
        if bare.range(of: "[A-Za-z]{4,}", options: .regularExpression) != nil { return nil }
        guard l.contains(where: { "\\^_=+-/<>".contains($0) }) || !l.contains(" ") || words.contains(" times ") else { return nil }
        func has(_ s: String) -> (digits: Set<String>, letters: Set<Character>) { (Set(s.split { !$0.isNumber }.map(String.init)), Set(Self.words(s).filter { $0.count == 1 && $0.first!.isLetter && $0 != "a" }.compactMap(\.first))) }
        let was = has(words), now = has(l)
        guard was.digits.isSubset(of: now.digits), was.letters.isSubset(of: Set(bare.lowercased())) else { return nil }
        // Nor is there a number the words do not name.
        let numbers = ["0": ["zero"], "1": ["one", "half", "third", "quarter", "over"], "2": ["two", "squared", "square", "half"], "3": ["three", "cubed", "cube", "third"], "4": ["four", "quarter"]]
        for d in now.digits.subtracting(was.digits) where !Self.words(words).contains(where: { numbers[d]?.contains(String($0)) ?? false }) { return nil }
        // What the words name is in the formula, and the formula has nothing the words do not name.
        let named = Set(Self.words(words).map(String.init))
        for (says, signs) in signs where !signs.contains(where: { l.contains($0) }) && !named.isDisjoint(with: says) { return nil }
        for (says, sign) in [("integral", "\\int"), ("sum", "\\sum"), ("product", "\\prod"), ("limit", "\\lim")] where l.contains(sign + "_") || l.contains(sign + " ") {
            if !named.contains(says) && !named.contains(String(says.prefix(3))) { return nil }
        }
        // A sign of equality neither comes nor goes.
        let equal = words.contains("=") || Self.words(words).contains { $0 == "is" || $0 == "equals" || $0 == "equal" }
        guard equal == (l.contains("=") || l.contains("\\approx")) || words.contains("n =") || words.contains("<") || words.contains(">") else { return nil }
        return l
    }
}
