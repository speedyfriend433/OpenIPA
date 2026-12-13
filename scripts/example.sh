#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app=target/example/Payload/Orbit.app
mkdir -p "$app"
cp examples/Info.plist "$app/"
xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -fobjc-arc -O2 \
    -framework Foundation -framework UIKit -framework GameController \
    -framework QuartzCore examples/Orbit.m -o "$app/Orbit"
(cd target/example && /usr/bin/zip -q -r -FS Orbit.ipa Payload)
