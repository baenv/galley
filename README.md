# Galley

A Mac app for notes that look like LaTeX while you type them. Write plain lines; Galley sets them as a page, finds the title, headings, lists and code by itself, and never changes a word.

- **One surface.** The page you type on is the page that is printed. Marks such as `**` show only where the caret is.
- **format**, or *format when i pause*: rough lines get their marks. Every word is compared with what you typed, and a change that would touch one is refused. Undo takes the marks off, and they stay off.
- **Ask** (Command K): "combine my notes about heat", "find duplicates", "remove what stands twice in this note", "format all notes", "undo". These run on this Mac. Anything else can go to Claude Code, and Galley asks before it sends a note.
- **Links by themselves.** The title of another note is a link wherever it stands. `[[` writes one by hand.
- **Formulas from words.** "one half m v squared" is offered as a formula, by Apple's model on this Mac. It goes in when you take it.
- **PDF and .tex.** Black on white. The .tex compiles with a plain LaTeX.
- **Your own files.** Notes are Markdown files in a folder named Galley in your home folder, or in iCloud Drive.
- **Backup with git.** To a private repository of yours, every hour. Two Macs can share one.
- **Secrets stay out.** A password goes to the Keychain, and the note only names it.

## Install

Needs macOS 26 and Apple's command line tools.

```
./install.sh && open ~/Applications/Galley.app
```

## Check

```
zsh tools/verify.sh
```

## Fonts

Latin Modern (GUST Font License), OpenMono (OFL), and Marrow Torn and Marrow Wordmark, both drawn from Anton (OFL, `fonts/Marrow-Torn-OFL.txt`). The hyphenation patterns are those of hyph-utf8. Every licence lies beside its files in `fonts/`.
