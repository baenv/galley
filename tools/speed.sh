#!/bin/zsh
# How fast the app is, built as it is installed and never shown. Build the engine first with tools/build.sh.
# tools/speed.sh "English 500"   types into that note only, for longer.
set -e
cd ${0:A:h}/..
swiftc -O -swift-version 5 -import-objc-header .build/galley.h ${(@)$(print app/*.swift):#app/main.swift} tools/speed/main.swift -o .build/speed .build/libgalley.a -module-name galley
.build/speed $@
