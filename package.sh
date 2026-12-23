#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
: "${BR_SIGNING_KEY:?Provide an absolute path outside the repository}"
v=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
pub=$(plutil -extract SUPublicEDKey raw Info.plist)
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
app=.build/BubbleRead.app
cmp Info.plist "$app/Contents/Info.plist"
codesign --verify --strict --deep "$app"
archive="BubbleRead-$v.zip"
swiftc -module-cache-path "${TMPDIR:-/tmp}/BubbleSwiftCache" Sign.swift -o .build/sign
cd .build
rm -f "$archive"
zip -qryX "$archive" BubbleRead.app -x '*/._*' '*/.DS_Store'
sig=$(./sign sign "$BR_SIGNING_KEY" "$pub" "$archive")
bytes=$(stat -f %z "$archive")
cat > appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
 <channel><title>BubbleRead</title>
  <item>
   <title>BubbleRead $v</title>
   <sparkle:version>$build</sparkle:version>
   <sparkle:shortVersionString>$v</sparkle:shortVersionString>
   <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
   <enclosure url="https://github.com/soopeach/BubbleRead/releases/download/v$v/$archive" length="$bytes" type="application/octet-stream" sparkle:edSignature="$sig"/>
  </item>
 </channel>
</rss>
XML
xmllint --noout appcast.xml
