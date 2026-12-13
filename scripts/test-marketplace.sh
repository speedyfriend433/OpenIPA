#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
temp=$(mktemp -d "$PWD/target/marketplace.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
export OPENIPA_LIBRARY="$temp/Apps"
app="$temp/Payload/Probe.app"
mkdir -p "$app"
sed -e 's/Orbit/Probe/g' -e 's/example.orbit/example.probe/g' examples/Info.plist > "$app/Info.plist"
(
    if [[ -n ${IOS_DEVELOPER_DIR:-} ]]; then export DEVELOPER_DIR="$IOS_DEVELOPER_DIR"; fi
    xcrun --sdk iphoneos swiftc -target arm64-apple-ios16.0 \
        -module-cache-path "$PWD/target/ios-cache" tests/Marketplace.swift -o "$app/Probe"
)
(cd "$temp" && /usr/bin/zip -qr Probe.ipa Payload)
ios=/System/Library/Frameworks/MarketplaceKit.framework/MarketplaceKit
mac=/System/iOSSupport/System/Library/Frameworks/MarketplaceKit.framework/Versions/A/MarketplaceKit
otool -L "$app/Probe" | grep -F "$ios " | grep -q weak
target/release/openipa import "$temp/Probe.ipa"
dir="$OPENIPA_LIBRARY/org.openipa.example.probe"
exe="$dir/Game.app/Probe"
otool -L "$exe" | grep -F "$mac " | grep -q weak

# Recreate a layout-1 import, then check the upgrade through the same
# preparation call used by the Play button.
install_name_tool -change "$mac" "$ios" "$exe"
codesign -fs - --entitlements native/App.entitlements "$dir/Game.app"
plutil -replace layout -integer 1 "$dir/app.json"
plutil -convert json "$dir/app.json"
target/release/openipa prepare org.openipa.example.probe
codesign --verify --strict --deep "$dir/Game.app"
otool -L "$exe" | grep -F "$mac " | grep -q weak
# Isolate the generated metadata-only probe from the GUI app sandbox so
# the test can also run in headless builds without a logged-in session.
cp "$exe" "$temp/typecheck"
codesign -fs - "$temp/typecheck"
"$temp/typecheck" | grep -F 'Swift.Optional<MarketplaceKit.AppDistributor>'
echo 'Swift weak framework import and upgrade passed'
