#!/bin/zsh
# Checks the whole app without showing it. Pictures of what it looked like are left in out/app-*.png.
# With --ideas it also asks Apple's model on this Mac for a formula.
set -e
cd ${0:A:h}/..
mkdir -p out
swiftc -Onone -swift-version 5 -import-objc-header .build/galley.h ${(@)$(print app/*.swift):#app/main.swift} tools/apptest/main.swift -o .build/apptest .build/libgalley.a -module-name galley
.build/apptest $@
