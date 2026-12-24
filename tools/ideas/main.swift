// Checks what is let through as a formula; with --live it asks the Mac's own model too.
import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1 }; print(ok ? "ok    " : "FAILED", what) }

check(Formulae.spans("kinetic energy is one half m v squared, and momentum is m times v") == ["one half m v squared", "m times v"], "finds two formulas in a sentence")
check(Formulae.spans("a^2 + b^2 = c^2 holds for right triangles") == ["a^2 + b^2 = c^2"], "leaves out the words after one")
check(Formulae.spans("the limit as x goes to 0 of sin x over x is 1.") == ["limit as x goes to 0 of sin x over x is 1"], "reads a long one")
check(Formulae.spans("the roots are at x = 2 and x = 5") == ["x = 2", "x = 5"], "parts two at the word and")
for t in ["we agreed on 3 rooms for 20 people", "we met on friday and talked", "already $x^2$ over 2", "we went over the budget 3 times", "the power went out for half the night", "yes and/or no", "it costs 20 or 30", "about 34 per glucose", "turn it over to him", "the sum of all parts"] { check(Formulae.spans(t).isEmpty, "no formula in: \(t) \(Formulae.spans(t))") }
check(Formulae.fit("limit as x goes to 0 of sin x over x is 1", "\\lim_{x \to 0} \\frac{sin x}{x} = 1") == "\\lim_{x \\to 0} \\frac{\\sin x}{x} = 1", "mends a swallowed backslash")
check(Formulae.fit("x squared over 2 is the integral of x", "x^2/2 = \\frac{x^2}{2}") == nil, "refuses one without the integral it names")
check(Formulae.fit("integral of x squared", "\\int_{0}^{1} x^2 \\, dx") == nil, "refuses one with numbers of its own")
check(Formulae.fit("m times v", "m v") == "m v", "takes a plain product")
check(Formulae.fit("x squared over 7", "\\frac{x^2}{2}") == nil, "refuses one that lost a number")
check(Formulae.fit("m times v", "\\pi r^2") == nil, "refuses one about other letters")
check(Formulae.fit("m times v", "p = m v") == nil, "refuses one that says more")
check(Formulae.fit("m times v", "\\text{mass times velocity}") == nil, "refuses words")

if CommandLine.arguments.contains("--live") {
    for t in CommandLine.arguments.count > 2 ? Array(CommandLine.arguments[2...]) : ["the characteristic polynomial is det(A - lambda I) = 0 and its roots are the eigenvalues", "kinetic energy is one half m v squared, and momentum is m times v", "x squared over 2 is the integral of x", "the sum from n = 1 to infinity of 1/n^2 equals pi squared over 6", "a^2 + b^2 = c^2 holds for right triangles", "the derivative of sin x is cos x", "limit as x goes to 0 of sin x over x is 1", "we went over the budget times and dates", "the power went out for half the night"] {
        let t0 = Date()
        let got = await Writer.ideas(in: t)
        print(String(format: "%.1fs ", Date().timeIntervalSince(t0)) + t)
        for i in got { print("        \(i.words)  =>  \(i.latex)") }
    }
}
print(failed == 0 ? "all fine" : "\(failed) failed")
exit(failed == 0 ? 0 : 1)
