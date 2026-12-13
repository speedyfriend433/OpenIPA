#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
temp=$(mktemp -d "${TMPDIR:-/private/tmp}/openipa-check.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
if [[ -n ${IOS_DEVELOPER_DIR:-} ]]; then export DEVELOPER_DIR="$IOS_DEVELOPER_DIR"; fi
xcodebuild -quiet -project examples/KeychainCheck/KeychainCheck.xcodeproj \
    -scheme KeychainCheck -configuration Debug -derivedDataPath "$temp" \
    -destination 'platform=macOS,variant=Mac Catalyst,arch=arm64' CODE_SIGNING_ALLOWED=NO build
app="$temp/Build/Products/Debug-maccatalyst/KeychainCheck.app"
xcrun vtool -arch arm64 -show-build "$app/Contents/MacOS/KeychainCheck" | grep -q MACCATALYST
echo 'Mac Catalyst sample build passed'
codesign --force --sign - "$app"
if target/release/openipa catalyst-build "$app" > "$temp/result" 2>&1; then
    echo "Unexpectedly accepted a local ad hoc signature" >&2
    exit 1
fi
grep -Fq 'No signing team found' "$temp/result" || { cat "$temp/result" >&2; exit 1; }
codesign --verify --strict --deep "$app"
echo 'Catalyst build rejected without a development team and left intact'
