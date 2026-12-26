#!/bin/sh
# Builds the web page into out/site: index.html, one file with the engine inside, and the licences.
# Needs Blood 0.0.21, node, rustc's linker, and python3 with fontTools.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.blood/bin:$PATH"
: "${BLOOD_WASM_LD:=$(command ls "$(rustc --print sysroot)"/lib/rustlib/*/bin/gcc-ld/wasm-ld | head -1)}"
export BLOOD_WASM_LD
mkdir -p out/site .build
blood build galley.cabi --release --target wasm32-unknown-unknown --emit cdylib -o .build/galley.wasm
[ .build/glyphs.json -nt page/glyphs.py ] || /usr/bin/python3 page/glyphs.py .build/glyphs.json
node page/bundle.mjs .build/galley.wasm .build/glyphs.json out/site
for f in GUST-FONT-LICENSE OpenMono-OFL Marrow-Torn-OFL hyph-en-us.LICENSE; do cat "fonts/$f.txt"; echo; done > out/site/licences.txt
cp page/favicon.ico page/apple-touch-icon.png out/site/
command ls -l out/site
