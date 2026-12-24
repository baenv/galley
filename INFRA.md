# Where things live

| What | Where |
|:--|:--|
| Notes | `iCloud Drive/Galley` when iCloud Drive is on, else `~/Galley`; one Markdown file to a note |
| Pictures in notes | beside the notes |
| Index, links, ranks | in memory, made again from the files at each start; never in iCloud |
| Settings | defaults of `local.galley`; the test copy uses `local.galley.dev` |
| App | `~/Applications/Galley.app`, signed for this Mac only |

## Files

- The folder is watched. A change from another Mac or another editor shows in the open note, and the caret stays by its words.
- Before a write, the file's SHA-256 is compared with the text Galley last read or wrote. If it differs, the other text is kept first as a note of its own.
- iCloud's conflict versions become notes of their own as well.
- A note that is still in iCloud is listed as "coming" and cannot be typed into until it is here.

## What may leave this Mac

- **iCloud:** the notes, when the writer moves them there.
- **Claude Code:** only for a request Galley cannot do itself, and only after "yes, this once" or "yes, from now on" (menu Galley, Claude May Read My Notes). It gets copies of the notes in a folder of its own. What it changed comes back only if the real note has not changed since. It uses the writer's own Claude account and its quota.
- **Apple's model:** runs on this Mac. Nothing is sent.

There is no server, no telemetry and no update check.

## Build

`install.sh` fetches the Blood compiler if it is missing, builds the engine as a static library, compiles the app with `swiftc`, and signs it ad hoc. No secrets are needed.

## Not checked on a real account

Sync between two Macs, conflict versions and files that iCloud has removed from the disk are written after Apple's documentation. iCloud Drive was off on the Mac where Galley was made, so they were tested only as far as a plain folder can show them.
