#!/bin/zsh
# Checks the whole app without showing it. Pictures of what it looked like are left in out/app-*.png.
# With --ideas it also asks Apple's model on this Mac for a formula.
set -e
cd ${0:A:h}/..
mkdir -p out
zsh tools/compile.sh apptest
.build/apptest $@
