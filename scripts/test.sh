#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
cargo test --locked
scripts/build.sh --example
scripts/test-marketplace.sh
scripts/test-catalyst.sh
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
# Use only a generated sample and a temporary home for external launch tests.
home="$temp/External Home"
id=org.openipa.example.orbit
other="$home/Library/Containers/io.playcover.PlayCover/Applications/$id.app"
mkdir -p "$(dirname "$other")"
resolve_copy() { HOME="$home" target/release/openipa playcover-path "$id"; }
expect_rejection() {
    if resolve_copy > "$temp/result" 2>&1 || ! grep -Fq "$1" "$temp/result"; then
        cat "$temp/result" >&2
        exit 1
    fi
}
expect_rejection 'No matching PlayCover installation'
cp -R "$app" "$other"
expect_rejection 'identifier mismatch'
plutil -replace CFBundleIdentifier -string "$id" "$other/Info.plist"
expect_rejection 'did not pass signature verification'
codesign --force --sign - --entitlements native/App.entitlements "$other"
mv "$other" "$temp/moved.app"
ln -s "$temp/moved.app" "$other"
expect_rejection 'No matching PlayCover installation'
unlink "$other"
mv "$temp/moved.app" "$other"
shasum -a 256 "$other/Info.plist" "$other/Orbit" "$app/Info.plist" "$app/Orbit" > "$temp/before"
test "$(resolve_copy)" = "\"$other\""
echo 'PlayCover lookup, identity, signature and symlink checks passed'
test "$(ls -A "$OPENIPA_LIBRARY")" = org.openipa.example.orbit
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls,Core,Game,Library}.swift tests/ImportQueue.swift \
    target/release/libopenipa.a -o "$temp/QueueCheck"
"$temp/QueueCheck" "$temp" target/example/Orbit.ipa target/scratchpad/Scratchpad.ipa
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls,Core,Game,Library}.swift tests/External.swift \
    target/release/libopenipa.a -o "$temp/External"
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls}.swift tests/Launch.swift \
    target/release/libopenipa.a -o "$temp/Launch"
scripts/test-export.sh "${1:-}" "$temp/Launch"
"${swift[@]}" -import-objc-header native/OpenIPA.h native/{Profile,Controls,Core,Game}.swift tests/Drop.swift \
    target/release/libopenipa.a -o "$temp/Drop"
if [[ ${1:-} == --windows ]]; then
    "$app/Orbit" --probe | grep -q 'UIViewController GCController org.openipa.example.orbit.openipa.guest'
    "$temp/Launch" "$PWD/dist/OpenIPA.app" "$app" "$temp/Queue/org.openipa.example.scratchpad/Game.app"
    if [[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]; then
        HOME="$home" "$temp/External" "$OPENIPA_LIBRARY" "$other" --windows
        "$temp/Drop" "$PWD/dist/OpenIPA.app" "$PWD/target/scratchpad/Scratchpad.ipa" "$PWD/target/example/Orbit.ipa"
    fi
else
    HOME="$home" "$temp/External" "$OPENIPA_LIBRARY" "$other"
fi
shasum -a 256 -c "$temp/before"
codesign --verify --strict --deep "$other"
echo 'Checks passed'
