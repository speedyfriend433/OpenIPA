#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app=target/example/Payload/Orbit.app
framework="$app/Frameworks/Star.framework"
mkdir -p "$framework"
cp examples/Star.plist "$framework/Info.plist"
xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -O2 -dynamiclib \
    -install_name @rpath/Star.framework/Star examples/Star.c -o "$framework/Star"
xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -O2 -dynamiclib \
    -install_name @executable_path/Score.ios.dylib examples/Score.c -o "$app/Score.ios.dylib"
cp examples/Info.plist "$app/"
xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -fobjc-arc -O2 \
    -framework Foundation -framework UIKit -framework GameController \
    -F "$app/Frameworks" -framework Star -Wl,-rpath,@executable_path/Frameworks \
    -framework QuartzCore examples/Orbit.m "$app/Score.ios.dylib" -o "$app/Orbit"
(cd target/example && /usr/bin/zip -q -r -FS Orbit.ipa Payload)
