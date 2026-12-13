#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
temp=$(mktemp -d "${TMPDIR:-/private/tmp}/oi-project.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
if [[ -n ${IOS_DEVELOPER_DIR:-} ]]; then export DEVELOPER_DIR="$IOS_DEVELOPER_DIR"; fi
export OPENIPA_PROJECTS="$temp/Signing Projects"
id=org.openipa.example.orbit
source_app="${OPENIPA_LIBRARY:?}/$id/Game.app"
shasum -a 256 "$source_app/Orbit" "$source_app/Info.plist" > "$temp/before"
if target/release/openipa export-project "../$id" > "$temp/error" 2>&1; then exit 1; fi
grep -q 'Invalid bundle ID' "$temp/error"
project=$(target/release/openipa export-project "$id" | tr -d '"')
dir=$(dirname "$project")
test -d "$project"
test -f "$dir/.gitignore"
grep -Fq '$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)' "$dir/Guest.entitlements"
if grep -Eq 'DEVELOPMENT_TEAM|PBXShellScriptBuildPhase' "$project/project.pbxproj"; then exit 1; fi
# Exercise the same unqualified My Mac choice as Xcode's destination picker.
# A plain macOS wrapper still contains the copied Catalyst binary.
xcodebuild -quiet -project "$project" -scheme OpenIPAGuest -configuration Debug \
    -derivedDataPath "$temp/DerivedData" -destination 'platform=macOS,arch=arm64' \
    CODE_SIGNING_ALLOWED=NO build
app="$temp/DerivedData/Build/Products/Debug-maccatalyst/OpenIPAGuest.app"
plutil -extract UIDeviceFamily json -o - "$app/Contents/Info.plist" | grep -q '2'
new_id=$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")
[[ $new_id == org.openipa.local.guest-* ]]
for file in Orbit Score.ios.dylib Frameworks/Star.framework/Star; do
    cmp "$source_app/$file" "$app/Contents/MacOS/$file"
done
test ! -e "$app/Contents/embedded.provisionprofile"
codesign --force --sign - --entitlements native/App.entitlements "$app"
codesign --verify --deep --strict "$app"
shasum -a 256 -c "$temp/before"
codesign --verify --deep --strict "$source_app"
if [[ ${1:-} == --windows ]]; then
    "$app/Contents/MacOS/Orbit" --probe | grep -Fq "UIViewController GCController $new_id"
    "$2" "$app"
fi
echo 'Isolated Catalyst signing project export passed'
