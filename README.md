# Open LAN Scanner

Native, open-source **macOS LAN scanner**. Scan local IPv4 ranges, review live hosts, and open common remote actions — without accounts, cloud backends, or Electron.

**Not affiliated with Advanced IP Scanner or Famatech.**

<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/icon-256.png" alt="Open LAN Scanner icon" width="96" height="96">
</p>

![Main window with populated scan results and device inspector](Docs/assets/01-main-results.png)

<p align="center"><em>Main window: choose what to scan, filter the results, and act on a device. Demo data (RFC 5737 TEST-NET-3); no live network scan.</em></p>

| | |
|---|---|
| **Platform** | macOS 14.0+ (Apple Silicon and Intel when you build for that architecture) |
| **Stack** | Swift, SwiftUI, AppKit table, Network.framework |
| **License** | MIT |
| **Status** | Early public release (`0.x`) |

## Features

- Interface picker with readable name, local IP, and subnet; CIDR, ranges, and single IPv4 targets
- Host discovery separate from service probes (TCP open/refuse, optional ICMP, best-effort Bonjour)
- Bounded concurrent scanning with cancel, progress, live results, and progressive enrichment
- Columns: status, IP (numeric sort), display name, MAC, vendor, probe latency, services — multi-select and copy
- Filters: search by name, IP, MAC (any common format), vendor, or service; responded only; favorites only. Active filters are always shown, with one button to clear them
- Column chooser with saved order, widths, and visibility
- Actions: SMB, HTTP/HTTPS, SSH, Screen Sharing (VNC), RDP (if a client is installed), Wake-on-LAN, Ping, Traceroute
- Favorites with notes; CSV/JSON export for all, filtered, or selected rows
- Compare saved scans on this Mac: shows time and range, flags uncertain matches, and reports a missing response only for addresses both scans checked
- OUI import to Application Support
- Local preferences only — no telemetry or cloud backend

## Install (releases)

1. Download the `.dmg` (preferred) or `.zip` from the [latest GitHub Release](https://github.com/rallyrat/open-lan-scanner/releases).
2. Open the disk image and drag **Open LAN Scanner** into **Applications**.
3. If macOS blocks launch on an **unsigned / ad-hoc** build: try to open it once, then use **System Settings → Privacy & Security → Open Anyway** (on macOS 14, right-click the app → **Open**). Do not disable Gatekeeper globally.
4. Verify checksums when provided:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

## First scan

1. Select a network interface (non-VPN preferred when listed).
2. Confirm the suggested range or enter CIDR / `a.b.c.d-e`. Problems are explained under the field.
3. Click **Scan** (⌘R). Stop at any time with **Stop** (⌘.).
4. Use the inspector, the **Device** menu, or a right-click for actions.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘R / ⌘. | Scan / Stop |
| ⌘L | Edit range |
| ⌘F / ⇧⌘K | Find in results / Clear filters |
| ⌘O | Open the selected device |
| ⌘D | Add or edit a favorite |
| ⇧⌘C | Copy IP addresses |
| ⌥⌘I | Show or hide the inspector |
| ⌘Y | Compare saved scans |

### Permissions

| Permission | When |
|---|---|
| **Local Network** (macOS 15+) | First LAN probe / Bonjour use — allow in System Settings → Privacy & Security → Local Network if scans find nothing |
| Apple Events / Automation (optional) | Opening Terminal for Ping / SSH |

## Requirements

- **macOS 14.0+**
- Full **Xcode** app (not Command Line Tools alone) for local builds
- Architecture: build produces **arm64**, **x86_64**, or **universal** depending on the host; set `UNIVERSAL=1` for both. Release artifact names are derived from the binary via `lipo`

## Signing status

| Build | Meaning |
|---|---|
| Ad-hoc / unsigned | Default local and CI without secrets. Gatekeeper blocks the first launch; see [Install](#install-releases). |
| Developer ID signed | Requires `MACOS_CERTIFICATE_*` secrets. Still not Gatekeeper-trusted until notarized. |
| Notarized | Requires a Developer ID certificate and notarization credentials. The app and DMG are both stapled. Release notes never claim notarization when it was skipped. |

Ordinary `swift build` / `./Scripts/build-app.sh` never requires Apple credentials.

## Limitations

- **IPv4 only.** An IPv6 network is too large to scan address by address, so IPv6 ranges are refused with an explanation. A device that offers both is listed by its IPv4 address; one that offers only IPv6 is not listed.
- A failed probe does **not** prove a host is offline (“No response” / “Not observed”).
- Neighbor-cache MACs alone are not treated as proof a device is currently online.
- Interface binding uses supported Network.framework constraints; some routes cannot be forced — the UI explains this.
- Bonjour discovery is best-effort and often hostname-oriented; it is not a complete inventory.
- Response times are **TCP connect probe** latency unless an ICMP sample succeeds.
- Windows remote shutdown and Radmin are **not** supported ([notes](Docs/REMOTE_SHUTDOWN.md)).
- Early `0.x` software — expect rough edges.
- README screenshots use explicit demo data, not a live LAN capture.

## Build from source

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export BUILD_PATH=/tmp/open-lan-scanner-build
git clone https://github.com/rallyrat/open-lan-scanner.git
cd open-lan-scanner
chmod +x Scripts/*.sh
swift test --build-path "$BUILD_PATH"
./Scripts/build-app.sh
open dist/OpenLANScanner.app
```

Package ZIP + DMG locally:

```bash
CREATE_DMG=1 ./Scripts/package-release.sh
```

## Documentation

- [Architecture](Docs/ARCHITECTURE.md)
- [Feature parity](Docs/FEATURE_PARITY.md)
- [Distribution, sandbox, signing](Docs/DISTRIBUTION.md)
- [Maintainer guide](Docs/MAINTAINERS.md)
- [Contributing](CONTRIBUTING.md)
- [Security](SECURITY.md)
- [Changelog](CHANGELOG.md)
- [Design](DESIGN.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)

## OUI vendor data

A small verified sample OUI table is bundled (compact CSV). Import a larger IEEE MA-L / assignment CSV from **Settings → Data → Vendor database**, or:

```bash
./Scripts/download-oui.sh
```

Imported data is stored under Application Support and kept if a later import fails. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) before redistributing large IEEE datasets. Nothing uploads your network data.

## Screenshots

Captured from the real app UI with `--demo-ui` (fictional TEST-NET-3 hosts). They illustrate layout and actions only — not accessibility sign-off or authorized live-network testing.

![Selected host inspector with remote actions](Docs/assets/02-inspector-actions.png)

<p align="center"><em>Inspector: suggested actions first, then details and favorite notes. Demo data.</em></p>

![Favorites filter in dark appearance](Docs/assets/03-favorites-dark.png)

<p align="center"><em>Favorites filter in dark appearance with adaptive status colors. Demo data.</em></p>

Regenerate locally (no network probes):

```bash
./Scripts/export-demo-screenshots.sh
```

GitHub social preview: [`Docs/assets/github-social-preview.png`](Docs/assets/github-social-preview.png).

## CI

Workflows live in [`.github/workflows/`](.github/workflows/). Tag `v*` releases validate `VERSION`, run tests, package ZIP/DMG, sign and notarize when credentials exist, regenerate checksums on final bytes, and create a **draft** release for a maintainer to publish.

## License

MIT — see [LICENSE](LICENSE).
