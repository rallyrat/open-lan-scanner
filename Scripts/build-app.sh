#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

cd "$ROOT"

if [[ -f "$ROOT/VERSION" ]]; then
  VERSION="${VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
else
  VERSION="${VERSION:-0.1.0}"
fi
BUILD_NUMBER="${BUILD_NUMBER:-1}"
CONFIG="${CONFIG:-release}"
# Prefer a local scratch path — external volumes with spaces can break SwiftPM indexes.
# Override BUILD_PATH for concurrent builds (CI / ASan / packaging) to avoid clobbering.
BUILD_PATH="${BUILD_PATH:-/tmp/open-lan-scanner-build}"
# DIST_DIR and BUNDLE_ID keep test builds apart from release output and the installed app's settings.
DIST="${DIST_DIR:-$ROOT/dist}"
BUNDLE_ID="${BUNDLE_ID:-}"
# UNIVERSAL=1 builds arm64 + x86_64.
ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi
APP="$DIST/OpenLANScanner.app"
mkdir -p "$DIST"

echo "==> Building OpenLANScanner $VERSION ($CONFIG) → $BUILD_PATH"
swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --product OpenLANScanner --build-path "$BUILD_PATH"

EXECUTABLE="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path --build-path "$BUILD_PATH")/OpenLANScanner"

if [[ ! -x "$EXECUTABLE" ]]; then
  echo "error: built executable not found" >&2
  exit 1
fi

echo "==> Assembling app bundle at $APP"
# Prevent AppleDouble (._*) / resource-fork copies on filesystems that support them.
export COPYFILE_DISABLE=1
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$EXECUTABLE" "$APP/Contents/MacOS/OpenLANScanner"
cp "$ROOT/App/Info.plist" "$APP/Contents/Info.plist"

# App icon, and a teal accent for controls. macOS still honours an accent chosen in System Settings.
xcrun actool "$ROOT/Resources/Assets.xcassets" --compile "$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target 14.0 --accent-color AccentColor --app-icon AppIcon \
  --output-partial-info-plist "$BUILD_PATH/assets-info.plist" >/dev/null
test -f "$APP/Contents/Resources/Assets.car" || { echo "error: asset catalog was not compiled" >&2; exit 1; }
xcrun assetutil --info "$APP/Contents/Resources/Assets.car" | grep -q '"Name" : "AppIcon"' \
  || { echo "error: app icon missing from the asset catalog" >&2; exit 1; }
# After actool, which writes a reduced AppIcon.icns of its own.
cp "$ROOT/Resources/Icon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

mkdir -p "$APP/Contents/Resources/OUI"
cp "$ROOT/Resources/OUI/oui-sample.csv" "$APP/Contents/Resources/OUI/oui-sample.csv"

# Strip any stray AppleDouble / Finder metadata before signing.
find "$APP" \( -name '._*' -o -name '.DS_Store' \) -delete 2>/dev/null || true

/usr/bin/plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
/usr/bin/plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"

if [[ -n "$BUNDLE_ID" ]]; then
  /usr/bin/plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$APP/Contents/Info.plist"
fi

SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if command -v codesign >/dev/null 2>&1; then
  if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "==> Ad-hoc code signature (not notarized)"
    codesign --force --sign - "$APP"
  else
    echo "==> Signing with identity: $SIGN_IDENTITY"
    ENTITLEMENTS="${ENTITLEMENTS:-$ROOT/App/OpenLANScanner.entitlements}"
    test -f "$ENTITLEMENTS" || { echo "error: entitlements not found: $ENTITLEMENTS" >&2; exit 1; }
    # The bundle has no nested code, so one signature covers it. Never use --deep for distribution.
    codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP"
    codesign --verify --strict --deep --verbose=2 "$APP"
  fi
fi

echo "==> Built $APP"
echo "Launch with: open \"$APP\""
