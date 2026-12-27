#!/usr/bin/env bash
# Fail if release archives contain AppleDouble / resource-fork debris or missing required paths.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${1:-$ROOT/dist}"

fail() { echo "error: $*" >&2; exit 1; }
# Without these the app runs, but shows no manufacturers, no logos, or never updates.
REQUIRED=(MacOS/OpenLANScanner Info.plist Resources/AppIcon.icns Resources/OUI/vendors.tsv
  Resources/VendorLogos/logos.json Resources/THIRD_PARTY_NOTICES.md Frameworks/Sparkle.framework/Versions/B/Sparkle
  Frameworks/Sparkle.framework/Versions/B/Autoupdate)

shopt -s nullglob
zips=("$DIST"/OpenLANScanner-*.zip)
dmgs=("$DIST"/OpenLANScanner-*.dmg)
[[ ${#zips[@]} -gt 0 ]] || fail "no OpenLANScanner-*.zip in $DIST"

for zip in "${zips[@]}"; do
  echo "==> Checking $(basename "$zip")"
  listing="$(unzip -l "$zip")"
  if echo "$listing" | grep -E '(^|/)(\._|__MACOSX/)' >/dev/null; then
    echo "$listing" | grep -E '(^|/)(\._|__MACOSX/)' | head -40 >&2
    fail "AppleDouble / __MACOSX entries found in $(basename "$zip")"
  fi
  for item in "${REQUIRED[@]}"; do
    grep -q "OpenLANScanner.app/Contents/$item\$" <<<"$listing" || fail "missing $item in zip"
  done
  echo "    zip content OK"
done

# nullglob leaves dmgs empty when CREATE_DMG=0; skip rather than unbound-expand.
if ((${#dmgs[@]} > 0)); then
  for dmg in "${dmgs[@]}"; do
    echo "==> Checking $(basename "$dmg")"
    mnt="$(mktemp -d /tmp/ols-dmg-check-XXXX)"
    cleanup() { hdiutil detach "$mnt" >/dev/null 2>&1 || true; rmdir "$mnt" 2>/dev/null || true; }
    trap cleanup EXIT
    hdiutil attach "$dmg" -readonly -nobrowse -mountpoint "$mnt" >/dev/null
    test -d "$mnt/OpenLANScanner.app" || fail "DMG missing OpenLANScanner.app"
    test -x "$mnt/OpenLANScanner.app/Contents/MacOS/OpenLANScanner" || fail "DMG app not executable"
    for item in "${REQUIRED[@]}"; do test -s "$mnt/OpenLANScanner.app/Contents/$item" || fail "missing $item in DMG"; done
    codesign --verify --deep --strict "$mnt/OpenLANScanner.app" || fail "DMG app signature is broken"
    [[ "$(readlink "$mnt/Applications")" == "/Applications" ]] || fail "DMG missing Applications link"
    for item in .DS_Store .background.tiff .VolumeIcon.icns; do
      test -s "$mnt/$item" || fail "DMG window layout incomplete: $item"
    done
    if find "$mnt/OpenLANScanner.app" \( -name '._*' -o -name '.DS_Store' \) | grep -q .; then
      find "$mnt/OpenLANScanner.app" \( -name '._*' -o -name '.DS_Store' \) | head -40 >&2
      fail "AppleDouble / .DS_Store found inside mounted DMG app"
    fi
    echo "    dmg content OK"
    cleanup
    trap - EXIT
  done
fi

echo "==> Archive content validation passed"
