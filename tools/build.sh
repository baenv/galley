#!/bin/zsh
# Builds the engine as a static library, then the press tool. The app itself is built by install.sh.
set -e
cd ${0:A:h}/..
export PATH=$HOME/.blood/bin:$PATH
mkdir -p .build out
blood build galley.cabi --release --emit staticlib --emit-header .build/galley.h -o .build/libgalley.a
swiftc -O -import-objc-header .build/galley.h app/Engine.swift app/Sheet.swift tools/press/main.swift -o .build/press .build/libgalley.a -module-name press
