<img src="docs/logo.svg" width="112" alt="">

# Galley

<img src="docs/galley.gif" width="960" alt="A rough lecture note is typed line by line and set as a page. In the last step it is formatted: a title, numbered headings, a list and code appear, and the words stay as they were.">

[try it in your browser](https://galley.nineheavens.online)

you type plain lines. galley sets them as a LaTeX page, on the page you type on.

**it formats.** it finds the title, headings, lists and code by itself. no model, no network.<br>
**it changes no word.** every word is compared with what you typed. a change that would touch one is refused.<br>
**it links.** the title of another note is a link wherever it stands. your text stays as it is.<br>
**it exports.** PDF, black on white, or a .tex that compiles with a plain LaTeX.

**early.** a Mac app. its engine is written in [Blood](https://blood-lang.org) 0.0.21, which is pre-alpha. tried on one Mac.

## install

```sh
git clone https://github.com/baenv/galley && cd galley
./install.sh && open ~/Applications/Galley.app
```

needs macOS 26 and Apple's command line tools. it installs Blood in `~/.blood` if you don't have it.

## use it

**format.** press it, or turn on *format when i pause*. undo takes the marks off, and they stay off.<br>
**marks.** `**`, `#` and `$` show only where the caret is.<br>
**links.** `[[` writes one by hand.<br>
**formulas.** type "one half m v squared", and Apple's model on your Mac offers the formula. it goes in when you take it.

## ask

<img src="docs/ask.webp" width="960" alt="The app with made-up notes. The request is: combine my notes about heat. Three notes are ticked, and the buttons say combine 3 notes and cancel.">

Cmd+K, then say it your way:

- "combine my notes about heat" makes a new note and keeps the old ones.
- "find duplicates" shows both side by side.
- "remove what stands twice in this note", "format all notes", "undo".

these run on your Mac. anything else can go to Claude Code, if you have it. galley asks which notes it may read.

## what leaves your Mac

nothing until you say so. no server, no telemetry, no update check.

- **notes** are Markdown files in `~/Galley`, or in iCloud Drive if you choose it.
- **Claude** gets copies of the notes you tick, for one request, on your account.
- **backup** is a git repository of yours, sent every hour once you set it up. it isn't sent while GitHub shows the repository to everybody.
- **passwords** go to the Keychain, and the note keeps only a name. galley knows common kinds, not all.

## what it can't do

- all of LaTeX: no packages, no macros of your own, no bibliography. one look: article, A4, Latin Modern.
- other languages: it hyphenates English, and finds headings best in English.
- always be right: it takes a line for the wrong thing at times.
- share: no editing together, no phone, no folders inside folders.

not tried yet: iCloud between two Macs, and Claude on real notes. both are tested only with stand-ins.

## the numbers

median times on one Mac. a frame is 16 ms.

| what | time |
|:--|--:|
| a key, in a note of 31 pages | 1.1 ms |
| a key, in a note of 434 pages | 15 ms |
| a search in 100,000 made-up notes | 8.5 ms |
| the slowest search there | 77 ms |
| first start with 100,000 notes, until links work | 9 s |

next to a real LaTeX (tectonic), on four sample notes: 92% of the matched words stand within 3 pt of where galley puts them. the worst are 10 to 13 pt off. `zsh tools/check.sh NOTE.md` compares yours. how it works: [docs/TECHNIQUES.md](docs/TECHNIQUES.md).

## build

```sh
zsh tools/verify.sh   # every test, about a minute
sh page/build.sh      # the web page, one file in out/site
```

the page runs the same engine, as wasm. it also needs node, rustc, and python3 with fontTools. `npx wrangler deploy -c page/wrangler.jsonc` puts it online.

to commit here, install gitleaks and switch the hooks on once:

```sh
brew install gitleaks && git config core.hooksPath .githooks
```

a commit is refused if it holds a secret, a home folder path, your email, a task file or a file over 5 MB. main goes out only when every test has passed on that code. GitHub looks for secrets again.

## licence

[MIT](LICENSE), but for the fonts and hyphenation patterns below.

## fonts

Latin Modern (GUST Font License), OpenMono (OFL), and Marrow Torn and Marrow Wordmark, both drawn from Anton (OFL). hyphenation patterns from hyph-utf8. the licences are in `fonts/`.
