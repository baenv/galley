#!/bin/zsh
# Pictures of every screen of the app, with notes as a student would have them, in out/screens/. Nothing is shown and no real notes are used.
set -e
cd ${0:A:h}/..
mkdir -p out/screens
swiftc -Onone -swift-version 5 -import-objc-header .build/galley.h ${(@)$(print app/*.swift):#app/main.swift} tools/screens/main.swift -o .build/screens .build/libgalley.a -module-name galley
.build/screens
