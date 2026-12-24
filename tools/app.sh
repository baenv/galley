#!/bin/zsh
# Builds the app's program into .build/galley. Use install.sh for the app itself.
set -e
cd ${0:A:h}/..
swiftc -O -swift-version 5 -import-objc-header .build/galley.h app/*.swift -o .build/galley .build/libgalley.a -module-name galley
