#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="${SPARKLE_ROOT:-$PWD/.build/sparkle}"
out="$PWD/.build"
mkdir -p "$out"
if [[ ! -d "$sdk/Sparkle.framework" ]]; then
  curl --fail --location --proto '=https' --proto-redir '=https' https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-2.11.1.tar.xz -o "$out/Sparkle.tar.xz"
  echo "d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  $out/Sparkle.tar.xz" | shasum -a 256 -c -
  mkdir -p "$sdk"
  tar xf "$out/Sparkle.tar.xz" -C "$sdk"
fi
codesign --verify --deep --strict "$sdk/Sparkle.framework"
app="$out/BubbleRead.app"
rm -rf "$app"
mkdir -p "$app/Contents/"{MacOS,Frameworks,Resources}
cp Info.plist "$app/Contents/"
cp "$sdk/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
ditto "$sdk/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
swiftc -swift-version 5 -O -target arm64-apple-macosx15.0 -module-cache-path "${TMPDIR:-/tmp}/BubbleSwiftCache" -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' main.swift Notes.swift -o "$app/Contents/MacOS/BubbleRead"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/BubbleRead" --test
