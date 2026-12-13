#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app=target/scratchpad/Payload/Scratchpad.app
mkdir -p "$app"
sed -e 's/Orbit/Scratchpad/g' -e 's/example.orbit/example.scratchpad/g' \
    examples/Info.plist > "$app/Info.plist"
xcrun --sdk iphoneos swiftc -target arm64-apple-ios16.0 -parse-as-library -O \
    -module-cache-path "$PWD/target/ios-cache" examples/Scratchpad.swift -o "$app/Scratchpad"
(cd target/scratchpad && /usr/bin/zip -q -r -FS Scratchpad.ipa Payload)
