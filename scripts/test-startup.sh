#!/bin/bash
# A small linked library checks the host name before main() can print anything.
set -eu
cd "$(dirname "$0")/.."
temp=$(mktemp -d "$PWD/target/startup.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
export OPENIPA_LIBRARY="$temp/Apps"
app="$temp/Payload/Probe.app"
mkdir -p "$app"
sed -e 's/Orbit/Probe/g' -e 's/example.orbit/example.startup/g' examples/Info.plist > "$app/Info.plist"
cat > "$temp/Feature.c" <<'C'
#include <CoreFoundation/CoreFoundation.h>
#include <unistd.h>
__attribute__((constructor)) static void check_host(void) {
    CFStringRef id = CFBundleGetIdentifier(CFBundleGetMainBundle());
    if (!id || !CFStringHasPrefix(id, CFSTR("org.openipa.example.startup."))) _exit(0);
}
int feature(void) { return 42; }
C
cat > "$temp/Probe.c" <<'C'
#include <stdio.h>
extern int feature(void);
int main(void) { printf("Result %d\n", feature()); return 0; }
C
(
    if [[ -n ${IOS_DEVELOPER_DIR:-} ]]; then export DEVELOPER_DIR="$IOS_DEVELOPER_DIR"; fi
    cc=(xcrun --sdk iphoneos clang -target arm64-apple-ios16.0)
    "${cc[@]}" -dynamiclib -install_name @executable_path/Feature.dylib \
        "$temp/Feature.c" -framework CoreFoundation -o "$app/Feature.dylib"
    "${cc[@]}" "$temp/Probe.c" "$app/Feature.dylib" -o "$app/Probe"
)
(cd "$temp" && /usr/bin/zip -qr Probe.ipa Payload)
cli=target/release/openipa
id=org.openipa.example.startup
"$cli" import "$temp/Probe.ipa"
installed="$OPENIPA_LIBRARY/$id/Game.app"
check() {
    codesign --verify --strict --deep "$installed"
    # In headless tests run only the generated fixture without GUI entitlements.
    if [[ $mode != --windows ]]; then codesign -fs - "$installed"; fi
    report=$("$cli" diagnose "$id")
    echo "$report"
    grep -Fq "Tested OpenIPA copy · $(plutil -extract CFBundleIdentifier raw -o - "$installed/Info.plist")" <<< "$report"
    grep -q 'exit code 0' <<< "$report"
    grep -q 'Loaded from this app.*Feature.dylib' <<< "$report"
    grep -q 'Initializers started.*Feature.dylib' <<< "$report"
    if [[ $1 == ready ]]; then
        grep -q 'Result 42' <<< "$report"
    elif grep -q 'Result 42' <<< "$report"; then
        echo "Unexpectedly reached main" >&2
        exit 1
    fi
}
mode=${1:-}
check ready
"$cli" prefix-id "$id"
check closed
"$cli" suffix-id "$id"
check ready
echo 'Bundled library startup trace and identifier round trip passed'

# A source-integrated sample with an ephemeral, in-memory key and synthetic data.
id=org.openipa.example.standalone-store
plutil -replace CFBundleIdentifier -string "$id" "$app/Info.plist"
rm "$app/Feature.dylib"
(
    if [[ -n ${IOS_DEVELOPER_DIR:-} ]]; then export DEVELOPER_DIR="$IOS_DEVELOPER_DIR"; fi
    xcrun --sdk iphoneos swiftc -target arm64-apple-ios16.0 -parse-as-library -swift-version 6 \
        -module-cache-path "$PWD/target/ios-cache" guest/OpenIPAStore.swift tests/StandaloneStore.swift -o "$app/Probe"
)
(cd "$temp" && /usr/bin/zip -qr Store.ipa Payload)
"$cli" import "$temp/Store.ipa"
if [[ $mode != --windows ]]; then codesign -fs - "$OPENIPA_LIBRARY/$id/Game.app"; fi
report=$("$cli" diagnose "$id")
echo "$report"
grep -Fq 'Standalone encrypted storage checks passed' <<< "$report"
grep -Fq 'exit code 0' <<< "$report"

# Only the disposable hosted desktop runs the synthetic Keychain write.
if [[ $mode == --windows && ${GITHUB_ACTIONS:-} == true && ${RUNNER_ENVIRONMENT:-} == github-hosted ]]; then
    id=org.openipa.example.write-test
    plutil -replace CFBundleIdentifier -string "$id" "$app/Info.plist"
    xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -fobjc-arc \
        -framework Foundation -framework Security tests/Keychain.m -o "$app/Probe"
    (cd "$temp" && /usr/bin/zip -qr Keychain.ipa Payload)
    "$cli" import "$temp/Keychain.ipa"
    report=$("$cli" diagnose "$id")
    echo "$report"
    if grep -q 'errSecMissingEntitlement' <<< "$report"; then
        grep -q 'Keychain compatibility' <<< "$report"
        echo 'Confirmed missing entitlement in ad hoc Catalyst fixture'
    else
        grep -q 'SecItemAdd status 0' <<< "$report"
        grep -q 'exit code 0' <<< "$report"
    fi
fi
