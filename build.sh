#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")" && pwd)"
output="${1:-$project/build}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
staging="$(mktemp -d "$output/.buffer-build.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/Buffer.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

plist="$app/Contents/Info.plist"
cp "$project/Info.plist" "$plist"
cp "$project/Resources/Buffer.icns" "$app/Contents/Resources/Buffer.icns"
cp -R "$project"/Resources/*.lproj "$app/Contents/Resources/"
cp "$project/LICENSE" "$app/Contents/Resources/LICENSE.txt"

icon_catalog="$project/Resources/Assets.car"
# Ship the compiled catalog so routine builds also work with Command Line Tools.
if [[ "${BUFFER_REBUILD_ICON:-0}" == 1 ]]; then
    icon_output="$staging/icon"
    mkdir -p "$icon_output"
    minimum_system="$(plutil -extract LSMinimumSystemVersion raw "$plist")"
    xcrun actool "$project/Resources/AppIcon.icon" --compile "$icon_output" \
        --platform macosx --target-device mac --minimum-deployment-target "$minimum_system" \
        --app-icon AppIcon --output-partial-info-plist "$icon_output/Info.plist"
    icon_catalog="$icon_output/Assets.car"
    test -s "$icon_catalog"
fi
if [[ -f "$icon_catalog" ]]; then
    cp "$icon_catalog" "$app/Contents/Resources/Assets.car"
    plutil -insert CFBundleIconName -string AppIcon "$plist"
else
    echo "Using the standard icon. To compile icon appearances, run with BUFFER_REBUILD_ICON=1 and Xcode 26 or newer." >&2
fi

repository="${BUFFER_REPOSITORY:-}"
if [[ -z "$repository" ]]; then
    remote="$(git -C "$project" remote get-url origin 2>/dev/null || true)"
    if [[ "$remote" =~ ^(https://github\.com/|git@github\.com:)([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$ ]]; then
        repository="${BASH_REMATCH[2]%.git}"
    fi
fi
if [[ -n "$repository" ]]; then
    if [[ ! "$repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
        echo "BUFFER_REPOSITORY must have the form owner/repository." >&2
        exit 1
    fi
    plutil -insert BufferRepositoryURL -string "https://github.com/$repository" "$plist"
fi

flags=(-O -file-prefix-map "$project=." -module-cache-path "$output/ModuleCache")
if [[ -n "${BUFFER_SPARKLE_DIR:-}" ]]; then
    : "${repository:?Set BUFFER_REPOSITORY for the update feed}"
    : "${BUFFER_SPARKLE_PUBLIC_KEY:?Set BUFFER_SPARKLE_PUBLIC_KEY for Sparkle}"
    sparkle="$(cd "$BUFFER_SPARKLE_DIR" && pwd)"
    frameworks="$app/Contents/Frameworks"
    mkdir -p "$frameworks"
    ditto "$sparkle/Sparkle.framework" "$frameworks/Sparkle.framework"
    cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
    plutil -insert SUFeedURL -string "https://github.com/$repository/releases/latest/download/appcast.xml" "$plist"
    plutil -insert SUPublicEDKey -string "$BUFFER_SPARKLE_PUBLIC_KEY" "$plist"
    plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
    plutil -insert SUAllowsAutomaticUpdates -bool YES "$plist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$plist"
    plutil -insert SURequireSignedFeed -bool YES "$plist"
    flags+=(-D SPARKLE -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
fi

cd "$project"
binary="$app/Contents/MacOS/Buffer"
if [[ "${BUFFER_UNIVERSAL:-0}" == 1 ]]; then
    for arch in arm64 x86_64; do
        xcrun swiftc "${flags[@]}" -target "$arch-apple-macosx14.0" Sources/*.swift -o "$staging/$arch"
    done
    xcrun lipo -create "$staging/arm64" "$staging/x86_64" -output "$binary"
else
    xcrun swiftc "${flags[@]}" -target "$(uname -m)-apple-macosx14.0" Sources/*.swift -o "$binary"
fi
if [[ -n "${BUFFER_DEVELOPER_ID:-}" ]]; then
    sign_distribution() {
        codesign --force --sign "$BUFFER_DEVELOPER_ID" --timestamp --options runtime "$@"
    }

    if [[ -n "${BUFFER_SPARKLE_DIR:-}" ]]; then
        framework="$frameworks/Sparkle.framework"
        helpers="$framework/Versions/Current"
        sign_distribution "$helpers/XPCServices/Installer.xpc"
        sign_distribution --preserve-metadata=entitlements "$helpers/XPCServices/Downloader.xpc"
        sign_distribution "$helpers/Autoupdate"
        sign_distribution "$helpers/Updater.app"
        sign_distribution "$framework"
    fi
    sign_distribution "$app"
else
    codesign --force --sign - "$app"
fi
codesign --verify --deep --strict "$app"
rm -rf "$output/Buffer.app"
mv "$app" "$output/Buffer.app"
printf '%s\n' "$output/Buffer.app"
