# Distribution, permissions, and signing

## App Sandbox decision

**App Sandbox is off** for Open LAN Scanner.

Local discovery needs unrestricted outbound TCP to arbitrary LAN addresses, neighbor/ARP visibility, UDP broadcast for Wake-on-LAN, and Bonjour browsing. A sandboxed app with only `com.apple.security.network.client` can open TCP connections but typically cannot read the full neighbor table and may be constrained for broadcast WoL. Shipping a privileged helper solely for ARP was judged unnecessary for v1.

Hardened Runtime is enabled for Developer ID builds. Do not disable SIP or add setuid helpers.

## Local Network privacy (macOS 15+)

Per Apple TN3179:

- Add `NSLocalNetworkUsageDescription` to Info.plist.
- List every browsed service type under `NSBonjourServices`. A test keeps the list in step with the code.
- First LAN operation may prompt; user can change later in **System Settings → Privacy & Security → Local Network**.
- Multicast entitlement is **not** required on macOS.
- Prefer `NWConnection` so a denied path can surface `localNetworkDenied` and wait/retry after the user allows access.

On macOS 14, the Local Network privilege UI does not apply the same way; scanning still works with standard networking APIs.

## Minimum OS

**macOS 14.0**. Apple Silicon and Intel (x86_64) when building universal.

## Development builds

No Apple account is needed. Run on a Mac, from the repository root:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export BUILD_PATH=/tmp/open-lan-scanner-build
./Scripts/build-app.sh                       # dist/OpenLANScanner.app, ad-hoc signed
CREATE_DMG=1 ./Scripts/package-release.sh    # ZIP, DMG, and SHA256SUMS.txt
```

`UNIVERSAL=1` builds for Apple Silicon and Intel. `DIST_DIR` and `BUNDLE_ID` keep a test build apart from `dist/` and from the installed app's settings.

| Build | Gatekeeper on another Mac |
|---|---|
| Ad-hoc | Blocked until the user approves it |
| Developer ID signed | Still blocked until notarized |
| Developer ID signed, notarized, and stapled | Opens normally, even offline |

### Disk image

`package-release.sh` builds the DMG with [dmgbuild](https://dmgbuild.readthedocs.io/), which writes the window layout without controlling Finder, so local and CI builds match. The first run installs the pinned, hash-checked versions from `Scripts/dmg-requirements.txt` into the build folder and needs a network connection.

| File | Purpose |
|---|---|
| `Scripts/dmg-settings.py` | Window size, icon positions, volume icon |
| `Resources/Installer/background.svg` | Editable background |
| `Resources/Installer/background.png`, `background@2x.png` | Rendered background, standard and Retina |

After editing the background:

```bash
swift Scripts/render-svg.swift Resources/Installer/background.svg 660 420 Resources/Installer/background.png
swift Scripts/render-svg.swift Resources/Installer/background.svg 1320 840 Resources/Installer/background@2x.png
```

### App icon

The artwork is drawn by `Scripts/draw-app-icon.py`. After changing it, rebuild every icon file and the GitHub social preview, then commit the results:

```bash
./Scripts/generate-app-icon.sh
```

| Output | Used for |
|---|---|
| `Resources/Assets.xcassets/AppIcon.appiconset` | The app. Has separate artwork at 16, 32, and 64 px |
| `Resources/Icon/AppIcon.icns` | Disk image volume, and a fallback in the app |
| `Resources/Icon/AppIcon*.svg`, `MenuBarIcon.svg` | Vector sources. The menu bar icon is not used yet |
| `Resources/Icon/AppIcon.icon` | Icon Composer version. Not compiled into the app: it cannot hold separate small artwork, and the CI Xcode cannot read it |

Keep the 824-unit plate inside the 1024 canvas. Recent macOS versions put a grey plate behind other shapes, and behind 16 and 32 px images in an `.icns`.

## Notarized release

Releases are distributed directly through GitHub.

### 1. One-time setup

You need a paid Apple Developer Program membership.

1. Create a **Developer ID Application** certificate in Xcode (**Settings → Accounts → Manage Certificates**). Its private key must be in the login keychain; a downloaded `.cer` alone cannot sign.
2. Confirm that macOS can use it:

   ```bash
   security find-identity -v -p codesigning
   ```

3. Store the notarization credentials in the keychain. The command prompts for the Apple ID, team ID, and an app-specific password, so nothing secret reaches the shell history:

   ```bash
   xcrun notarytool store-credentials open-lan-scanner
   ```

### 2. Preflight

`./Scripts/release.sh X.Y.Z` runs this and the next two steps, and publishes the result; see the [maintainer guide](MAINTAINERS.md). The scripts below also work on their own.

```bash
export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
export NOTARY_PROFILE=open-lan-scanner
./Scripts/release-preflight.sh --check-notary
```

This checks tools, version, changelog, entitlements, a clean working tree, the certificate with its private key, and the notary profile. It exits non-zero and lists each problem. It uploads nothing.

### 3. Build, notarize, and staple

```bash
CONFIRM_APPLE_UPLOAD=yes ./Scripts/notarize-release.sh
```

This uploads the app and the DMG to Apple. It does not publish them. In order, it:

1. builds and signs the app with hardened runtime, a secure timestamp, and `App/OpenLANScanner.entitlements`;
2. submits the app and requires the status `Accepted`, printing Apple's log otherwise;
3. staples the app, then creates the ZIP and DMG from the stapled app (a ZIP cannot be stapled itself);
4. signs, submits, and staples the DMG;
5. writes `SHA256SUMS.txt` last, because stapling changes the DMG;
6. runs `verify-release.sh`.

### 4. Verify

```bash
./Scripts/verify-release.sh
```

It checks the final checksums, signatures, hardened runtime, timestamps, entitlement, stapled tickets, and Gatekeeper's assessment of the DMG and of the app inside each archive.

Then check on a **clean Mac** (or a fresh VM) that has never run the app:

1. Download the DMG with a browser, so that macOS quarantines it.
2. Turn networking off, open the DMG, drag the app to Applications, and open it. It should start without a right-click or an override.
3. Run `spctl --assess --type execute --verbose=2 /Applications/OpenLANScanner.app`. Expect `accepted` and `source=Notarized Developer ID`.
4. Turn networking on, scan a network you are allowed to scan, and check the Local Network prompt.
5. Use **Ping** on a device and check the Automation prompt for Terminal.

### Entitlement

Hardened runtime blocks Apple Events by default. The app needs `com.apple.security.automation.apple-events` to open Terminal for SSH, Ping, and Traceroute. It requests no other hardened-runtime exception.

Sparkle's helper programs are signed one by one, from the inside out. Its XPC services are removed because only sandboxed apps need them.

Mac App Store distribution would require revisiting Sandbox and may lose neighbor-table features; not targeted for v1.

## Privacy

No telemetry. Scan results and favorites stay on-device. The vendor database is updated only when the user asks. Update checks need permission and send no information about the user or network.
