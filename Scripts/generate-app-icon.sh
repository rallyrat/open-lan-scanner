#!/usr/bin/env bash
# Rebuilds every icon file from Scripts/draw-app-icon.py. Run after changing the artwork, then commit
# the results: normal builds use the committed files.
#
# The app takes its icon from the asset catalog, which keeps the separate 16 and 32 px artwork.
# macOS 27 puts a grey plate behind those two sizes when they come from an .icns, so AppIcon.icns
# (disk image and fallback) starts at 64 px.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ICON_DIR="$ROOT/Resources/Icon"
CATALOG="$ROOT/Resources/Assets.xcassets/AppIcon.appiconset"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ols-icon.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

mkdir -p "$CATALOG" "$WORK/AppIcon.iconset"
python3 "$ROOT/Scripts/draw-app-icon.py" "$ICON_DIR" "$WORK/social.svg"
xcrun swiftc "$ROOT/Scripts/render-svg.swift" -o "$WORK/render"

for size in 16 32 64 128 256 512 1024; do
  source="$ICON_DIR/AppIcon.svg"
  if ((size <= 64)); then source="$ICON_DIR/AppIcon-$size.svg"; fi
  "$WORK/render" "$source" "$size" "$size" "$CATALOG/icon-$size.png"
done

entries=""
for size in 16 32 128 256 512; do
  for scale in 1 2; do
    entries+="    { \"idiom\" : \"mac\", \"size\" : \"${size}x${size}\", \"scale\" : \"${scale}x\", \"filename\" : \"icon-$((size * scale)).png\" },"$'\n'
  done
done
printf '{\n  "images" : [\n%s\n  ],\n  "info" : { "author" : "xcode", "version" : 1 }\n}\n' "${entries%,$'\n'}" \
  > "$CATALOG/Contents.json"

for entry in 64:32x32@2x 128:128x128 256:128x128@2x 256:256x256 512:256x256@2x 512:512x512 1024:512x512@2x; do
  cp "$CATALOG/icon-${entry%%:*}.png" "$WORK/AppIcon.iconset/icon_${entry#*:}.png"
done
iconutil -c icns "$WORK/AppIcon.iconset" -o "$ICON_DIR/AppIcon.icns"
"$WORK/render" "$WORK/social.svg" 1280 640 "$ROOT/Docs/assets/github-social-preview.png"
echo "==> Wrote $ICON_DIR, $CATALOG, and Docs/assets/github-social-preview.png"
