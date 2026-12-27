#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if [[ -f "$ROOT/VERSION" ]]; then
  VERSION="${VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
else
  VERSION="${VERSION:-0.1.0}"
fi
export BUILD_NUMBER="${BUILD_NUMBER:-$(tr -d '[:space:]' < "$ROOT/BUILD_NUMBER")}"
DIST="${DIST_DIR:-$ROOT/dist}"
export DIST_DIR="$DIST"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="$DIST/OpenLANScanner.app"
CREATE_DMG="${CREATE_DMG:-1}"
ARCH_LABEL="${ARCH_LABEL:-}"

# SKIP_BUILD=1 packages the existing app, such as one that has just been stapled.
if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
  "$ROOT/Scripts/build-app.sh"
fi

if [[ ! -d "$APP" ]]; then
  echo "error: app bundle missing after build" >&2
  exit 1
fi

# Validate packaged app
echo "==> Validating app bundle"
test -x "$APP/Contents/MacOS/OpenLANScanner"
test -f "$APP/Contents/Info.plist"
test -f "$APP/Contents/Resources/AppIcon.icns"
test -f "$APP/Contents/Resources/Assets.car"
for item in Resources/OUI/vendors.tsv Resources/VendorLogos/logos.json Resources/THIRD_PARTY_NOTICES.md \
  Frameworks/Sparkle.framework/Versions/B/Sparkle; do
  test -s "$APP/Contents/$item" || { echo "error: the app has no $item" >&2; exit 1; }
done
plutil -lint "$APP/Contents/Info.plist" >/dev/null
SHORT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
ICON="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$APP/Contents/Info.plist" 2>/dev/null || true)"
echo "    version=$SHORT build=$BUILD icon=$ICON"
if [[ "$SHORT" != "$VERSION" ]]; then
  echo "error: Info.plist version $SHORT != VERSION $VERSION" >&2
  exit 1
fi

# Detect architecture of the binary for artifact naming
BIN_ARCH="$(lipo -archs "$APP/Contents/MacOS/OpenLANScanner" 2>/dev/null || true)"
if [[ -z "$ARCH_LABEL" ]]; then
  case "$BIN_ARCH" in
    *x86_64*arm64*|*arm64*x86_64*) ARCH_LABEL="universal" ;;
    *arm64*) ARCH_LABEL="arm64" ;;
    *x86_64*) ARCH_LABEL="x86_64" ;;
    *) ARCH_LABEL="macos" ;;
  esac
fi

# Ephemeral staging under dist/, removed before exit (also cleaned by Scripts/clean-local.sh).
STAGE="$DIST/stage.$$"
cleanup_packaging_temps() {
  # Use if/fi (not `[[ ]] && rm`) so an empty path cannot make the EXIT trap
  # return 1 under `set -e` and fail an otherwise successful package run.
  if [[ -n "${STAGE:-}" ]]; then rm -rf -- "$STAGE"; fi
  return 0
}
trap cleanup_packaging_temps EXIT

rm -rf "$STAGE"
mkdir -p "$STAGE"
export COPYFILE_DISABLE=1
ditto --norsrc --noextattr "$APP" "$STAGE/OpenLANScanner.app"
find "$STAGE" \( -name '._*' -o -name '.DS_Store' \) -delete 2>/dev/null || true

ZIP="$DIST/OpenLANScanner-${VERSION}-${ARCH_LABEL}.zip"
rm -f "$ZIP"
# --norsrc/--noextattr keep AppleDouble out of the zip payload.
ditto -c -k --norsrc --noextattr --keepParent "$STAGE/OpenLANScanner.app" "$ZIP"
echo "==> Created $ZIP"

DMG=""
if [[ "$CREATE_DMG" == "1" ]]; then
  DMG="$DIST/OpenLANScanner-${VERSION}-${ARCH_LABEL}.dmg"
  rm -f "$DMG"
  # dmgbuild writes the window layout directly, without Finder scripting, so it also works in CI.
  DMG_TOOLS="${BUILD_PATH:-/tmp/open-lan-scanner-build}/dmg-tools"
  if ! "$DMG_TOOLS/bin/dmgbuild" --help >/dev/null 2>&1; then
    python3 -m venv --clear "$DMG_TOOLS"
    "$DMG_TOOLS/bin/pip" install --quiet --disable-pip-version-check --only-binary :all: --require-hashes \
      -r "$ROOT/Scripts/dmg-requirements.txt"
  fi
  "$DMG_TOOLS/bin/dmgbuild" -s "$ROOT/Scripts/dmg-settings.py" -D app="$STAGE/OpenLANScanner.app" -D root="$ROOT" \
    "Open LAN Scanner" "$DMG" >/dev/null
  if [[ "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  fi
  echo "==> Created $DMG"
fi
rm -rf "$STAGE"
STAGE=""

# Reject AppleDouble / missing required paths before checksums settle.
"$ROOT/Scripts/validate-archive-contents.sh" "$DIST"

# Checksums only after final downloadable bytes are settled
(
  cd "$DIST"
  rm -f SHA256SUMS.txt
  shasum -a 256 "OpenLANScanner-${VERSION}-${ARCH_LABEL}.zip" >> SHA256SUMS.txt
  if [[ -n "$DMG" && -f "$DMG" ]]; then
    shasum -a 256 "$(basename "$DMG")" >> SHA256SUMS.txt
  fi
  echo "==> Checksums"
  cat SHA256SUMS.txt
)

# Signing status note for humans (grep non-match must not trip `pipefail`).
SIGN_STATE="signed-other"
CS_OUT="$(codesign -dv --verbose=2 "$APP" 2>&1 || true)"
if printf '%s\n' "$CS_OUT" | grep -Eq 'Signature=adhoc|flags=0x0|Authority=\(absent\)'; then
  SIGN_STATE="adhoc-or-unsigned"
elif printf '%s\n' "$CS_OUT" | grep -Eq 'Developer ID Application'; then
  SIGN_STATE="developer-id"
fi
echo "SIGN_STATE=$SIGN_STATE" > "$DIST/build-metadata.txt"
echo "VERSION=$VERSION" >> "$DIST/build-metadata.txt"
echo "BUILD_NUMBER=$BUILD_NUMBER" >> "$DIST/build-metadata.txt"
echo "ARCH=$BIN_ARCH" >> "$DIST/build-metadata.txt"
echo "ARCH_LABEL=$ARCH_LABEL" >> "$DIST/build-metadata.txt"

cat <<EOF

Packaging complete for Open LAN Scanner $VERSION (build $BUILD_NUMBER).

Signing state: $SIGN_STATE
Ad-hoc builds are not notarized, so Gatekeeper warns on first launch.
For a Developer ID release, see Docs/DISTRIBUTION.md and Scripts/notarize-release.sh.

EOF
