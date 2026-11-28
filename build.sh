#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")" && pwd)"
output="${1:-$project/build}"
app="$output/Буфер.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp "$project/Info.plist" "$app/Contents/Info.plist"
cp "$project/Resources/Buffer.icns" "$app/Contents/Resources/Buffer.icns"
target="$(uname -m)-apple-macosx14.0"
xcrun swiftc -O -target "$target" -module-cache-path "$output/ModuleCache" \
    "$project"/Sources/*.swift -o "$app/Contents/MacOS/Buffer"
codesign --force --sign - "$app"
printf '%s\n' "$app"
