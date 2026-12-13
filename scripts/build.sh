#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=15.0
cargo build --release --locked
app=dist/OpenIPA.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp native/Info.plist "$app/Contents/"
scripts/icon.sh "$app/Contents/Resources/OpenIPA.icns"
if [[ ${1:-} == --example ]]; then
    if [[ -n ${IOS_DEVELOPER_DIR:-} ]]; then
        DEVELOPER_DIR="$IOS_DEVELOPER_DIR" scripts/example.sh
    else
        scripts/example.sh
    fi
    cp target/example/Orbit.ipa "$app/Contents/Resources/"
else
    rm -f "$app/Contents/Resources/Orbit.ipa"
fi
xcrun swiftc -target arm64-apple-macosx15.0 -swift-version 6 -O \
    -module-cache-path "$PWD/target/swift-cache" -import-objc-header native/OpenIPA.h \
    native/*.swift target/release/libopenipa.a -o "$app/Contents/MacOS/OpenIPA"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
