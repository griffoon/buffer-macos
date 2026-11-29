#!/bin/bash
set -euo pipefail

: "${BUFFER_REPOSITORY:?Set BUFFER_REPOSITORY to owner/repository}"
: "${BUFFER_SPARKLE_DIR:?Set BUFFER_SPARKLE_DIR to an extracted Sparkle distribution}"
developer_id="${BUFFER_DEVELOPER_ID:-}"
notary_profile="${BUFFER_NOTARY_PROFILE:-}"
if [[ -n "$developer_id" && -z "$notary_profile" || -z "$developer_id" && -n "$notary_profile" ]]; then
    echo "Set both BUFFER_DEVELOPER_ID and BUFFER_NOTARY_PROFILE for an Apple-notarized release." >&2
    exit 1
fi

project="$(cd "$(dirname "$0")/.." && pwd)"
sparkle="$(cd "$BUFFER_SPARKLE_DIR" && pwd)"
account="${BUFFER_SPARKLE_ACCOUNT:-buffer-macos-updates}"
output="${1:-$project/build/release}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
staging="$(mktemp -d "$output/.buffer-release.XXXXXX")"
trap 'rm -rf "$staging"' EXIT

BUFFER_SPARKLE_PUBLIC_KEY="$("$sparkle/bin/generate_keys" --account "$account" -p)" \
    BUFFER_UNIVERSAL=1 BUFFER_DEVELOPER_ID="$developer_id" \
    BUFFER_REPOSITORY="$BUFFER_REPOSITORY" BUFFER_SPARKLE_DIR="$sparkle" \
    "$project/build.sh" "$staging"
app="$staging/Buffer.app"
plist="$app/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$plist")"
build="$(plutil -extract CFBundleVersion raw "$plist")"
minimum="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
release="https://github.com/$BUFFER_REPOSITORY/releases/tag/v$version"

archive="$staging/Buffer-macOS.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
if [[ -n "$developer_id" ]]; then
    result="$staging/notary-result.plist"
    if ! xcrun notarytool submit "$archive" --keychain-profile "$notary_profile" \
        --wait --output-format plist >"$result" ||
        [[ "$(plutil -extract status raw "$result")" != Accepted ]]; then
        cat "$result" >&2
        echo "Apple did not accept the release for notarization." >&2
        exit 1
    fi
    xcrun stapler staple "$app"
    rm "$archive"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
fi
ditto -x -k "$archive" "$staging/verification"
verified_app="$staging/verification/Buffer.app"
codesign --verify --deep --strict "$verified_app"
if [[ -n "$developer_id" ]]; then
    xcrun stapler validate "$verified_app"
    syspolicy_check distribution "$verified_app"
fi

signature="$("$sparkle/bin/sign_update" --account "$account" -p "$archive")"
"$sparkle/bin/sign_update" --account "$account" --verify "$archive" "$signature"
length="$(stat -f %z "$archive")"
date="$(LC_ALL=C TZ=UTC date '+%a, %d %b %Y %H:%M:%S %z')"
feed="$staging/appcast.xml"
cat >"$feed" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Buffer updates</title>
    <link>https://github.com/$BUFFER_REPOSITORY</link>
    <item>
      <title>Buffer $version</title>
      <link>$release</link>
      <pubDate>$date</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/$BUFFER_REPOSITORY/releases/download/v$version/Buffer-macOS.zip"
                 length="$length" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
EOF
"$sparkle/bin/sign_update" --account "$account" "$feed"
"$sparkle/bin/sign_update" --account "$account" --verify "$feed"
(
    cd "$staging"
    shasum -a 256 Buffer-macOS.zip appcast.xml >SHA256SUMS.txt
    shasum -a 256 -c SHA256SUMS.txt
)
mv "$archive" "$feed" "$staging/SHA256SUMS.txt" "$output/"
printf 'Buffer %s release assets: %s\n' "$version" "$output"
