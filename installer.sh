#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
v=$(plutil -extract CFBundleShortVersionString raw Info.plist)
app=.build/BubbleRead-Install.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
ditto .build/BubbleRead.app "$app/Contents/Resources/BubbleRead.app"
cp Info.plist "$app/Contents/"
plutil -replace CFBundleExecutable -string BubbleRead-Install "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string local.hyunsoo.BubbleRead.installer "$app/Contents/Info.plist"
swiftc -swift-version 5 -target arm64-apple-macosx15.0 -module-cache-path "${TMPDIR:-/tmp}/BubbleSwiftCache" Installer.swift -o "$app/Contents/MacOS/BubbleRead-Install"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
"$app/Contents/MacOS/BubbleRead-Install" --test
cd .build
rm -f "BubbleRead-Install-$v.zip"
zip -qryX "BubbleRead-Install-$v.zip" BubbleRead-Install.app -x '*/._*' '*/.DS_Store'
