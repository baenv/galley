#!/bin/zsh
# Builds the app's program into .build/galley. Use install.sh for the app itself.
# tools/app.sh quick   leaves out the optimizer and puts the program into the test copy in .build/dev.
set -e
cd ${0:A:h}/..
[[ $1 == quick ]] && how=(-Onone) || how=(-O)
swiftc $how -swift-version 5 -import-objc-header .build/galley.h app/*.swift -o .build/galley .build/libgalley.a -module-name galley
if [[ $1 == quick ]]; then
  cp .build/galley .build/dev/Galley.app/Contents/MacOS/galley
  cp fonts/* .build/dev/Galley.app/Contents/Resources/fonts/
  cp app/first/*.md .build/dev/Galley.app/Contents/Resources/first/
  codesign --force --sign - .build/dev/Galley.app 2>/dev/null
fi
