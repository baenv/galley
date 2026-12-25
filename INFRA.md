# Where things live

| What | Where |
|:--|:--|
| Notes | `iCloud Drive/Galley` when iCloud Drive is on, else `~/Galley`; one Markdown file to a note |
| Pictures in notes | beside the notes |
| History of the notes | `~/Library/Application Support/Galley/history.git`, a git directory outside the notes' folder (`app/Backup.swift`) |
| Secrets | login Keychain, service `local.galley.secrets`; the note holds `{{secret:name}}` |
| Index | `~/Library/Caches/local.galley/index`, one directory to a folder of notes, readable by the writer only; never in iCloud nor in the backup |
| Settings | defaults of `local.galley`; the test copy uses `local.galley.dev` |
| App | `~/Applications/Galley.app`, signed for this Mac only |

## Files

- The folder is watched. A change from another Mac or another editor shows in the open note, and the caret stays by its words.
- Before a write, the file's SHA-256 is compared with the text Galley last read or wrote. If it differs, the other text is kept first as a note of its own.
- iCloud's conflict versions become notes of their own as well.
- A note that is still in iCloud is listed as "coming" and cannot be typed into until it is here.

## Index

- It has the words, titles and places of all notes, so it says as much as the notes do. It can be deleted at any time: Galley makes it again from the files.
- `list` names the segments that count, with their SHA-256; `facts` has name, size, date and print of each file. Both are replaced in one step. When anything does not fit, all of it is made again.
- A word put in the Keychain leaves the index files at once, not at the next merge: when a note that names a secret is taken in, every segment that still holds an old version of it is written again. That goes for secrets put away on another Mac too.
- A second Galley on the same folder does without the files. A start that brings the app down throws them away.

## Backup

- A note in which `Secrets.find` sees something is left out of the commit, and the side shows it. The finder knows common keys and words after "password:" and the like. It cannot know a password that stands alone.
- What another Mac pushed is merged. When both changed the same lines, the other version becomes a note of its own, "(other Mac, date)".
- To have the notes back on another Mac: `git clone` the repository, or set up the same address in Galley there. Secrets are not in it.
- After a new build macOS may ask again for permission to the Keychain, since the app is signed ad hoc.

## What may leave this Mac

- **Git:** the notes and their pictures, to the repository given in File, Back Up to Git. Committed three minutes after a change, pushed every hour, at the start and when quitting. Nothing is sent while anybody can read the repository on GitHub, or while that cannot be found out. The app keeps no login: it uses the SSH key of this Mac. GitHub itself could read a private repository.
- **iCloud:** the notes, when the writer moves them there.
- **Claude Code:** only for a request Galley cannot do itself, and only after "yes, this once" or "yes, from now on" (menu Galley, Claude May Read My Notes). It gets copies of the notes in a folder of its own. What it changed comes back only if the real note has not changed since. It uses the writer's own Claude account and its quota.
- **Apple's model:** runs on this Mac. Nothing is sent.

There is no server, no telemetry and no update check.

## Build

`install.sh` fetches the Blood compiler if it is missing, builds the engine as a static library, compiles the app with `swiftc`, and signs it ad hoc. No secrets are needed.

## Not checked on a real account

Sync between two Macs, conflict versions and files that iCloud has removed from the disk are written after Apple's documentation. iCloud Drive was off on the Mac where Galley was made, so they were tested only as far as a plain folder can show them.
