#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
lab="$PWD/build/computer/ApxelLab.app"
mkdir -p "$lab/Contents/MacOS"
cat >"$lab/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.apxel.Live.Lab</string>
<key>CFBundleName</key><string>ApxelLab</string>
<key>CFBundleExecutable</key><string>ApxelLab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 -warnings-as-errors Tests/ComputerLab.swift -o "$lab/Contents/MacOS/ApxelLab"
codesign -f -s - "$lab"
