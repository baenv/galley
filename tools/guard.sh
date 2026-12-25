#!/bin/sh
# Refuses what must not get into the repository: guard.sh staged, or guard.sh history [what git log is given].
set -eu
cd "$(git rev-parse --show-toplevel)"
bad=0
say() { bad=1; echo "guard: $1" >&2; [ -z "${2:-}" ] || echo "$2" | sed 's/^/  /' >&2; }

command -v gitleaks >/dev/null || { echo "guard: gitleaks is missing. brew install gitleaks" >&2; exit 1; }
case "${1:-staged}" in
  staged) gitleaks git --staged --redact --no-banner --log-level warn --verbose . >&2 || say "gitleaks found a secret, or could not run" ;;
  history) gitleaks git --redact --no-banner --log-level warn --verbose --log-opts="${2:---all}" . >&2 || say "gitleaks found a secret, or could not run" ;;
  *) echo "guard: staged or history" >&2; exit 2 ;;
esac

# From here on: every file as it stands in the index, not only the changed ones.
f=$(git ls-files | sed -nE '/^(tasks|\.claude)\/|(^|\/)(CLAUDE(\.local)?|AGENTS|MEMORY|PROGRESS)\.md$/p')
[ -z "$f" ] || say "task and Claude files stay on this Mac" "$f"
f=$(git ls-files | sed -nE '/(^|\/)(\.env[^\/]*|credentials[^\/]*)$|\.(pem|key|p8|p12|mobileprovision)$/p')
[ -z "$f" ] || say "files that hold keys" "$f"
f=$(git grep --cached -lIE '/(Users|home)/[a-z]' || true)
[ -z "$f" ] || say "the path of a home folder" "$f"
# --get-all: the address of this repository and the one of the whole Mac.
mail=$(git config --get-all user.email || true)
f=$([ -z "$mail" ] || git grep --cached -lIF -e "$mail" || true)
[ -z "$f" ] || say "your email address" "$f"
f=$(git ls-files -s | sed -E 's/^[0-9]+ ([0-9a-f]+) [0-9]+/\1/' | git cat-file --batch-check='%(objectsize) %(rest)' | awk '$1 > 5000000')
[ -z "$f" ] || say "files over 5 MB" "$f"
exit $bad
