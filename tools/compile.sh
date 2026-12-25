#!/bin/zsh
# Compiles the app without its own main.swift together with a tool: tools/compile.sh NAME. Only files that changed are compiled again.
set -e
cd ${0:A:h}/..
n=$1 dir=.build/swift/$1
mkdir -p $dir
files=(${(@)$(print app/*.swift):#app/main.swift} tools/$n/main.swift)
{
  print -n "{\"\": {\"swift-dependencies\": \"$dir/all.swiftdeps\"}"
  for f in $files; do s=${${f:r}//\//-}; print -n ", \"$f\": {\"object\": \"$dir/$s.o\", \"swift-dependencies\": \"$dir/$s.swiftdeps\"}"; done
  print "}"
} > $dir/map.json
swiftc -Onone -incremental -enable-batch-mode -j4 -output-file-map $dir/map.json -swift-version 5 -import-objc-header .build/galley.h $files -o .build/$n .build/libgalley.a -module-name galley
