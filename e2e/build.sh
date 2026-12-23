#!/bin/sh
# Builds the fixture app into the folder given.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$1/Computer Use Fixture.app/Contents"
mkdir -p "$app/MacOS"
clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=13.0 -framework AppKit "$here/Fixture.m" -o "$app/MacOS/Fixture"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Fixture</string>
<key>CFBundleIdentifier</key><string>dev.computer-use.fixture</string>
<key>CFBundleName</key><string>Computer Use Fixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
codesign --force --sign - "$1/Computer Use Fixture.app"
