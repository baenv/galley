#!/bin/sh
# Names the code as it stands in the folder, or in a commit: tools/stamp.sh [COMMIT]. The same code has the same name.
set -eu
cd "$(git rev-parse --show-toplevel)"
code="engine cabi app tools fonts samples package.lock workspace.blood"
if [ $# = 0 ]; then
  d=$(mktemp -d)
  trap 'rm -f "$d/index"; rmdir "$d"' EXIT
  export GIT_INDEX_FILE="$d/index"
  git read-tree HEAD
  git add -A -- $code
  set -- "$(git write-tree)"
fi
git ls-tree -r "$1" -- $code | git hash-object --stdin
