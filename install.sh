#!/bin/sh
# Builds Galley and puts Galley.app in ~/Applications, or in the folder given.
set -eu
cd "$(dirname "$0")"
[ "$(uname)" = Darwin ] || { echo "This script is for a Mac." >&2; exit 1; }
xcrun --find swiftc >/dev/null 2>&1 || { echo "Install Apple's command line tools first: xcode-select --install" >&2; exit 1; }
PATH="$HOME/.blood/bin:$PATH"
if ! command -v blood >/dev/null; then
  echo "Installing the Blood compiler in ~/.blood"
  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/install.sh" https://github.com/anomalyco/blood/raw/v0.0.21/tools/install/install.sh
  sh "$tmp/install.sh" --version 0.0.21
fi
mkdir -p .build
blood build galley.cabi --release --emit staticlib --emit-header .build/galley.h -o .build/libgalley.a
tools/app.sh
to="${1:-$HOME/Applications}/Galley.app"
app="$to/Contents"
mkdir -p "$app/MacOS" "$app/Resources/fonts" "$app/Resources/first"
cp fonts/* "$app/Resources/fonts/"
cp app/first/*.md "$app/Resources/first/"
cp app/Galley.icns "$app/Resources/"
cp .build/galley "$app/MacOS/galley"
cat > "$app/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Galley</string>
<key>CFBundleIdentifier</key><string>local.galley</string>
<key>CFBundleExecutable</key><string>galley</string>
<key>CFBundleIconFile</key><string>Galley</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
P
codesign --force --sign - "$to"
touch "$to" # So Finder and the Dock read the icon again.
echo "Done. Open it with: open \"$to\""
