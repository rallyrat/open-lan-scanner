# Maintainer guide — Open LAN Scanner

App display name: **Open LAN Scanner**  
Bundle ID: `org.openlanscanner.app`  
Executable / product: `OpenLANScanner`  
Minimum macOS: **14.0**  
Version source of truth: `VERSION` (SemVer). Build number: `BUILD_NUMBER`, a whole number that rises with every release.

## 1. Run and develop locally

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export BUILD_PATH=/tmp/open-lan-scanner-build
swift test --build-path "$BUILD_PATH"
./Scripts/build-app.sh
open dist/OpenLANScanner.app
```

Core logic lives in `Sources/OpenLANScannerCore/`. UI in `Sources/OpenLANScanner/`.

## 2. Make a change and run checks

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export BUILD_PATH=/tmp/open-lan-scanner-build
swift test --build-path "$BUILD_PATH"
./Scripts/build-app.sh   # when UI, Info.plist, icon, or packaging changes
```

Update `CHANGELOG.md` under `[Unreleased]` for user-visible work. Open a PR into `main`.

## 3. Prepare a version

1. Refresh the vendor data: `./Scripts/update-vendor-database.py`.
2. Set `VERSION`, and raise `BUILD_NUMBER`. Put both in `App/Info.plist` as well.
3. Date the entry in `CHANGELOG.md`: `## [X.Y.Z] - YYYY-MM-DD`.
4. Write `Docs/releases/X.Y.Z.md` (GitHub) and `Docs/releases/X.Y.Z-summary.md` (update window).
5. Run `./Scripts/export-demo-screenshots.sh` if the interface changed.
6. Try it: `./Scripts/release.sh X.Y.Z --dry-run`. This needs no account and uploads nothing.
7. Commit to `main`, push, and wait for CI.

## 4. Release

Needs the one-time setup in [DISTRIBUTION.md](DISTRIBUTION.md) and [UPDATES.md](UPDATES.md), and `gh auth login`.

```bash
export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
export NOTARY_PROFILE=open-lan-scanner
./Scripts/release.sh X.Y.Z
```

It stops at the first problem. It asks before uploading to Apple, and again before publishing. Publishing creates the tag.

Pushing a `v*` tag yourself builds an unsigned **draft** instead. `release.sh` replaces that draft's files. Never publish it as it is.

## 4b. Sanitizer / archive gates (local)

```bash
./Scripts/run-asan-harness.sh          # ASan positive control + parser fuzz
./Scripts/validate-archive-contents.sh # fails on AppleDouble / missing app paths
```

Package scripts already exclude AppleDouble (`COPYFILE_DISABLE`, `ditto --norsrc --noextattr`) and run the archive gate before checksums.

## 5. Signing and notarization

Optional GitHub Actions secrets:

| Secret | Purpose |
|---|---|
| `MACOS_CERTIFICATE_P12_BASE64` | Base64-encoded Developer ID Application `.p12` |
| `MACOS_CERTIFICATE_PASSWORD` | Password for that `.p12` |
| `KEYCHAIN_PASSWORD` | Temporary CI keychain password |
| `APPLE_ID` | Apple ID for `notarytool` |
| `APPLE_TEAM_ID` | Team ID |
| `APPLE_APP_SPECIFIC_PASSWORD` | App-specific password |

Without certificate secrets, CI produces **ad-hoc** builds and release notes warn about Gatekeeper. Never commit certificates or passwords.

Local signed build:

```bash
export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
./Scripts/release-preflight.sh
# Then notarize, staple, and verify as described in Docs/DISTRIBUTION.md
```

## 6. Troubleshoot a failed release

| Symptom | Check |
|---|---|
| Tag rejected by workflow | `VERSION` file must equal tag without `v` |
| SwiftPM / index errors | Use `BUILD_PATH=/tmp/open-lan-scanner-build` |
| Missing icon in app | `AppIcon.appiconset` in `Resources/Assets.xcassets` + `CFBundleIconName=AppIcon` |
| Empty release assets | Ensure `package-release.sh` created `dist/OpenLANScanner-*.{zip,dmg}` |
| Notarization failure | Confirm Developer ID + notary secrets; inspect `notarytool` log |
| Gatekeeper blocks download | Expected for ad-hoc builds. Use System Settings → Privacy & Security → Open Anyway |

Re-run the failed workflow from the Actions UI after fixing secrets or pushing a fix tag only when appropriate (prefer a new patch version over reusing a bad tag).

## 7. Deprecate a bad release and ship a fix

1. On the GitHub Release, edit the notes: mark **Do not use** and explain the issue.
2. Optionally delete the broken assets (keep the tag history honest) or leave them with a warning.
3. Bump a patch version (`0.1.0` → `0.1.1`), document in `CHANGELOG.md`, tag `v0.1.1`, push.
4. Do **not** force-push tags that others may have mirrored unless you accept the breakage and announce it.

## Identity checklist

- Display name: Open LAN Scanner  
- Bundle ID: `org.openlanscanner.app`  
- Artifact prefix: `OpenLANScanner-<version>-<arch>.{zip,dmg}`  
- Repo: `https://github.com/rallyrat/open-lan-scanner`
