#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
cargo test --locked
scripts/build.sh
if [[ -n ${IOS_DEVELOPER_DIR:-} ]]; then
    DEVELOPER_DIR="$IOS_DEVELOPER_DIR" scripts/example.sh
else
    scripts/example.sh
fi
temp=$(mktemp -d "$PWD/target/check.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
export OPENIPA_LIBRARY="$temp/Apps"
swift=(xcrun swiftc -target arm64-apple-macosx15.0 -swift-version 6 -parse-as-library -module-cache-path "$PWD/target/swift-cache")
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Core,Profile,Game}.swift tests/Bridge.swift \
    target/release/libopenipa.a -o "$temp/Bridge"
"$temp/Bridge" "$OPENIPA_LIBRARY" target/example/Orbit.ipa
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls}.swift tests/Input.swift \
    target/release/libopenipa.a -o "$temp/Input"
"$temp/Input"
app="$OPENIPA_LIBRARY/org.openipa.example.orbit/Game.app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements - "$app" | grep -q com.apple.security.app-sandbox
vtool -show-build "$app/Frameworks/Star.framework/Star" | grep -q MACCATALYST
vtool -show-build "$app/Orbit" | grep -q MACCATALYST
target/release/openipa list | grep -q org.openipa.example.orbit
test "$(ls -A "$OPENIPA_LIBRARY")" = org.openipa.example.orbit
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls}.swift tests/Launch.swift \
    target/release/libopenipa.a -o "$temp/Launch"
if [[ ${1:-} == --windows ]]; then
    "$app/Orbit" --probe | grep -q 'UIViewController GCController org.openipa.guest.org.openipa.example.orbit'
    "$temp/Launch" "$PWD/dist/OpenIPA.app" "$app"
fi
echo 'Checks passed'
