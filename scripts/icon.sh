#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p target
temp=$(mktemp -d "$PWD/target/icon.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
rustc --edition 2024 scripts/icon.rs -o "$temp/icon"
"$temp/icon" "$temp"
cp "$temp/OpenIPA.icns" "$1"
