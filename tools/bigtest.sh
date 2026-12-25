#!/bin/zsh
# The app on a big folder of made-up notes: what a first and a second start read, whether a search finds the same as
# weighing every note, whether an index survives being stopped halfway, and how long it all takes.
# tools/bigtest.sh [NOTES]   1000 when not said. Build the engine first with tools/build.sh.
set -e
cd ${0:A:h}/..
n=${1:-1000}
b=.build/bigtest-$n
swiftc -O -swift-version 5 -import-objc-header .build/galley.h ${(@)$(print app/*.swift):#app/main.swift} tools/bigtest/main.swift -o $b .build/libgalley.a -module-name galley
dir=$(mktemp -d)
trap 'rm -r $dir' EXIT
bad=0
$b make $dir $n
mkdir $dir/turns
print "== harm"
$b harm $dir || bad=1
print "== first start"
$b first $dir || bad=1
# Two changed, two new, one under another name: that is five to read. One is gone.
print "More words." >>"$dir/notes/Note 1.md"
print "More words." >>"$dir/notes/Note 2.md"
rm "$dir/notes/Note 3.md"
print "# Quite new\n\nNew." >"$dir/notes/New.md"
mv "$dir/notes/Note 4.md" "$dir/notes/Renamed.md"
print "Door zqhunter77\n\nThe code is there." >"$dir/notes/Door zqhunter77.md"
print -n 5 >$dir/changed
print "== second start"
$b again $dir || bad=1
rm $dir/changed
print "== a note at once"
$b early $dir || bad=1
print "== stopped dead, over and over"
[[ $n -gt 20000 ]] && exit $bad
for s in 0.7 1.1 1.6 2.1 2.7 3.2 3.8; do $b stop $dir $s || true; done
$b again $dir || bad=1
exit $bad
