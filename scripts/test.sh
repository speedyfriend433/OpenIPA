#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
cargo test --locked
scripts/build.sh --example
scripts/test-marketplace.sh
scripts/test-startup.sh "${1:-}"
if [[ -n ${IOS_DEVELOPER_DIR:-} ]]; then
    DEVELOPER_DIR="$IOS_DEVELOPER_DIR" scripts/scratchpad.sh
else
    scripts/scratchpad.sh
fi
temp=$(mktemp -d "$PWD/target/check.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
export OPENIPA_LIBRARY="$temp/Apps"
swift=(xcrun swiftc -target arm64-apple-macosx15.0 -swift-version 6 -parse-as-library -module-cache-path "$PWD/target/swift-cache")
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Core,Profile,Game}.swift tests/Bridge.swift \
    target/release/libopenipa.a -o "$temp/Bridge"
"$temp/Bridge" "$OPENIPA_LIBRARY" dist/OpenIPA.app/Contents/Resources/Orbit.ipa
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls}.swift tests/Input.swift \
    target/release/libopenipa.a -o "$temp/Input"
"$temp/Input"
app="$OPENIPA_LIBRARY/org.openipa.example.orbit/Game.app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements - "$app" | grep -q com.apple.security.app-sandbox
vtool -show-build "$app/Frameworks/Star.framework/Star" | grep -q MACCATALYST
vtool -show-build "$app/Orbit" | grep -q MACCATALYST
vtool -show-build "$app/Score.ios.dylib" | grep -q MACCATALYST
target/release/openipa list | grep -q org.openipa.example.orbit

# An older install keeps its existing identifier and data container on migration.
target/release/openipa prefix-id org.openipa.example.orbit
metadata="$OPENIPA_LIBRARY/org.openipa.example.orbit/app.json"
plutil -remove layout "$metadata"
plutil -convert json "$metadata"
cp target/example/Payload/Orbit.app/Score.ios.dylib "$app/"
codesign --force --sign - --entitlements native/App.entitlements "$app"
vtool -show-build "$app/Score.ios.dylib" | grep -q 'platform IOS'
target/release/openipa prepare org.openipa.example.orbit
vtool -show-build "$app/Score.ios.dylib" | grep -q MACCATALYST
codesign --verify --deep --strict "$app"
target/release/openipa prepare org.openipa.example.orbit
test "$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")" = org.openipa.guest.org.openipa.example.orbit
target/release/openipa suffix-id org.openipa.example.orbit
test "$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")" = org.openipa.example.orbit.openipa.guest
echo 'Old library migration and identifier preservation passed'
test "$(ls -A "$OPENIPA_LIBRARY")" = org.openipa.example.orbit
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls,Core,Game,Library}.swift tests/ImportQueue.swift \
    target/release/libopenipa.a -o "$temp/QueueCheck"
"$temp/QueueCheck" "$temp" target/example/Orbit.ipa target/scratchpad/Scratchpad.ipa
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls}.swift tests/Launch.swift \
    target/release/libopenipa.a -o "$temp/Launch"
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls,Core,Game}.swift tests/Drop.swift \
    target/release/libopenipa.a -o "$temp/Drop"
if [[ ${1:-} == --windows ]]; then
    "$app/Orbit" --probe | grep -q 'UIViewController GCController org.openipa.example.orbit.openipa.guest'
    "$temp/Launch" "$PWD/dist/OpenIPA.app" "$app" "$temp/Queue/org.openipa.example.scratchpad/Game.app"
    if [[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]; then
        # The last installed app is selected for Play.
        "$temp/Drop" "$PWD/dist/OpenIPA.app" "$PWD/target/scratchpad/Scratchpad.ipa" "$PWD/target/example/Orbit.ipa"
    fi
fi
echo 'Checks passed'
