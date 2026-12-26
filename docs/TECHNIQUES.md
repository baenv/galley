# Techniques

What each one solves for the writer, whether Galley uses it, and why.

## Setting the page

| Technique | What the writer gets | Kept | Why |
|:--|:--|:-:|:--|
| Knuth and Plass line breaking [1] | Even lines without rivers; the same breaks as LaTeX | yes | `engine/break.blood`. It weighs all ways to cut a paragraph, and a paragraph is short enough to do so at each key |
| Greedy line breaking | Simpler code | no | Its lines differ from the exported .tex, so the page would lie |
| Liang's hyphenation patterns [2][3] | Words cut where TeX cuts them | yes | `engine/hyphen.blood`, with the hyph-utf8 patterns for American English |
| OpenType MATH table | Formulas with TeX's spacing | yes | `math.tex`, with Latin Modern Math |
| Numbers worked out when the note is read | Equations numbered as LaTeX does, and `\eqref` that follows them | yes | `engine/equation.blood`. The number is part of what a set line is known by, so an equation put in above sets only the lines whose numbers change |
| Boxes hidden in a run of text | Accents, braces, long arrows and frames that `math.tex` lacks | yes | `engine/construct.blood`. The box's size is written in the text, and the package stays as it came |
| Tables set with amsmath's own measures | `align`, `gather`, `multline`, arrays and matrices whose rows stand where LaTeX puts them | yes | `engine/grid.blood`. `tools/eqtest.sh` compares the places with real LaTeX and allows 1 pt |
| Definitions collected before the formulas are set | `\newcommand` holds in the whole note, wherever it stands | yes | `engine/macro.blood`. Replaced on the page, written into the preamble of the .tex. A command that calls itself stops at 60,000 characters |
| A cache of set lines | A key shows at once in a long note | yes | `engine/page.blood` sets again only the block that changed. In the whole app a key takes 1.1 ms in 31 pages, 4.4 in 134, 15 in 434 (median, `tools/speed.sh`) |
| Running LaTeX in the background | True LaTeX | no | It takes seconds, needs an installation, and cannot follow the caret |

## Reading rough lines

| Technique | What the writer gets | Kept | Why |
|:--|:--|:-:|:--|
| Linear chain with forward and backward sums [4] | "uses" is a heading because short lines follow it | yes | `engine/guess.blood`. Each line is scored by itself and with the one above, and the sums over all readings say how sure it is. The weights are set by hand and held by tests, since there is no set of marked notes to learn them from |
| Rules line by line | Quick to write | no | One line does not say whether it is a heading or an item |
| A language model for the structure | More cases | no | Slow, not the same twice, and it rewrites words. The chain needs no check that it kept them, and gets one anyway |
| Comparing the words before and after | Trust | yes | `Desk.shape` answers nothing when a word would change |
| Apple's model on this Mac [5] | "one half m v squared" as a formula | yes | Only for formulas in words, only offered, and checked by `Formulae.fit`: same numbers, same letters, no sign that was not named |

## Finding and linking

| Technique | What the writer gets | Kept | Why |
|:--|:--|:-:|:--|
| Inverted index with BM25 [6] | The right note first | yes | `engine/quest.blood`. A rare word counts more, and a long note does not win by its length. Words in a row, a title that starts so, and unfinished words are weighed on top |
| Block-Max WAND [12] | An answer while typing, with 100,000 notes | yes | Each block of a list says what a note in it can be worth at most, so blocks that cannot reach the best 40 are stepped over. The best 40 stay the same to the order, which `tools/bigtest.sh` checks. With 100,000 made-up notes half of the searches take 8.5 ms or less, 19 of 20 take 36, the longest 77 |
| Finite state transducer [13] | Unfinished words at once | yes | `engine/fst.blood`. All words of a segment as one small graph, read where it lies in the file |
| Segments that never change, merged by size (LSM) [14] | A start that reads only what changed | yes | `engine/segment.blood`, `app/Shelf.swift`. A save writes a few kilobytes. The files stay the notes: the index is checked by its prints and thrown away when anything is wrong with it |
| Hashes of the beginnings of titles | Titles become links by themselves | yes | `engine/names.blood`. A title starts and ends with a word, so one look into a table at the end of a word is enough. Titles that a third of the notes use as a word are left out |
| Aho-Corasick [7] | The same | no | It was used first. Its table has a row for each letter of each title, so it had to stop at about 10,000 titles |
| TF-IDF with cosine [8] | "Related" notes without a link, and the word they share | yes | `Index.related`, for the 24 notes that share the most of its heaviest words |
| PageRank [9] | Notes that others lead to come first | no | It has to walk all links again after each save, and only decided between near equals |
| Word vectors from a model | Related notes without a common word | no | A download of many megabytes, and it cannot say why two notes are related |

## Duplicates and combining

| Technique | What the writer gets | Kept | Why |
|:--|:--|:-:|:--|
| Shingles, runs of five words [10] | "Says the same" and "all of it stands in" | yes | `Pile.twins`. Resemblance and containment answer two different questions a writer has. The runs only find the pair: whether nothing would be lost is asked of every paragraph, to the letter, because `a + b` and `a - b` are the same words |
| MinHash [10] | The same for millions of texts | no | It estimates. One person's notes are few enough to count every shared run |
| Dropping repeated paragraphs by their words | A combined note without repeats | yes | `engine/pile.blood`. The first of each stays, and the answer says how many were left out |

## Files

| Technique | What the writer gets | Kept | Why |
|:--|:--|:-:|:--|
| SHA-256 of the text last read | No note is written over by accident | yes | `app/Store.swift`. If the file is not what Galley knew, both texts stay |
| iCloud Drive as plain files [11] | Notes on every Mac, readable without Galley | yes | It needs no server and no account of its own; since 25 Dec the backup is git, and this is a choice in the menu |
| Three-way merge by git's `merge-tree` | Notes changed on two Macs | yes | Works without touching the files; the same lines changed twice become two notes |
| Patterns for known keys, and labels before passwords | Keep secrets out of the backup | yes | Quick, and each hit can be explained; it misses a password without a label |
| Merging two versions word by word (CRDT) | No second note after a conflict | no | It needs a history beside the files, and working together is not in this version |

## Sources

1. D. E. Knuth, M. F. Plass, [Breaking Paragraphs into Lines](https://www.gwern.net/doc/design/typography/tex/1981-knuth.pdf), 1981
2. F. M. Liang, [Word Hy-phen-a-tion by Com-put-er](https://tug.org/docs/liang/), 1983
3. [hyph-utf8](https://ctan.org/pkg/hyph-utf8)
4. C. Sutton, A. McCallum, [An Introduction to Conditional Random Fields](https://arxiv.org/pdf/1011.4088), 2010, on forward and backward sums over a linear chain
5. Apple, [SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel)
6. S. Robertson, H. Zaragoza, [The Probabilistic Relevance Framework: BM25 and Beyond](https://staff.city.ac.uk/~sbrp622/papers/foundations_bm25_review.pdf), 2009
7. A. V. Aho, M. J. Corasick, [Efficient String Matching: An Aid to Bibliographic Search](https://doi.org/10.1145/360825.360855), 1975
8. C. D. Manning, P. Raghavan, H. Schütze, [Introduction to Information Retrieval](https://nlp.stanford.edu/IR-book/pdf/irbookonlinereading.pdf), chapter 6, 2009
9. S. Brin, L. Page, [The Anatomy of a Large-Scale Hypertextual Web Search Engine](https://www.ics.uci.edu/~djp3/classes/2008_01_01_INF141/Materials/brin1998.pdf), 1998
10. A. Z. Broder, [On the Resemblance and Containment of Documents](https://www.cs.princeton.edu/courses/archive/spring13/cos598C/broder97resemblance.pdf), 1997
11. Apple, [iCloud File Management](https://developer.apple.com/library/archive/documentation/FileManagement/Conceptual/FileSystemProgrammingGuide/iCloud/iCloud.html)
12. S. Ding, T. Suel, [Faster Top-k Document Retrieval Using Block-Max Indexes](https://doi.org/10.1145/2009916.2010048), 2011
13. S. Mihov, D. Maurel, [Direct Construction of Minimal Acyclic Subsequential Transducers](https://doi.org/10.1007/3-540-44674-5_18), 2001
14. P. O'Neil and others, [The Log-Structured Merge-Tree](https://doi.org/10.1007/s002360050048), 1996
