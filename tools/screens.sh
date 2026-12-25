#!/bin/zsh
# Pictures of every screen of the app, with notes as a student would have them, in out/screens/. Nothing is shown and no real notes are used.
set -e
cd ${0:A:h}/..
mkdir -p out/screens
zsh tools/compile.sh screens
.build/screens
