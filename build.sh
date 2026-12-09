#!/bin/zsh
set -euo pipefail

cd -- "${0:A:h}"
stage="$(mktemp -d "${TMPDIR:-/tmp}/pasteboard-build.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT

app="Paste Board.app"
mkdir -p "$stage/$app/Contents/MacOS" "$stage/$app/Contents/Resources"
cp Info.plist "$stage/$app/Contents/Info.plist"
iconset="$stage/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "Design/Paste Board.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    sips -z "$retina" "$retina" "Design/Paste Board.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$stage/$app/Contents/Resources/AppIcon.icns"
target="$(uname -m)-apple-macos14.0"
xcrun swiftc -swift-version 5 -target "$target" -O -whole-module-optimization \
    Sources/*.swift -o "$stage/$app/Contents/MacOS/Paste Board"
codesign --force --sign "${PASTE_BOARD_SIGNING_IDENTITY:--}" "$stage/$app"
mkdir -p "$app"
ditto "$stage/$app" "$app"
codesign --verify --strict "$app"
print "Built $PWD/$app"
