# Architecture

## Layers

```
┌─────────────────────────────────────────────────────────┐
│  UI (SwiftUI + AppKit NSTableView)                      │
│  ScanSessionViewModel — main-actor state, filters, UX   │
├─────────────────────────────────────────────────────────┤
│  Actions / Export / Persistence                         │
│  DeviceActions · ResultExporter · FavoritesStore · Prefs│
├─────────────────────────────────────────────────────────┤
│  Discovery                                              │
│  ScanEngine — concurrency, cancellation, reconciliation │
├─────────────────────────────────────────────────────────┤
│  Protocol adapters (injectable)                         │
│  ReachabilityProbing · NeighborTable · HostnameResolver │
│  ServiceProbing · VendorDatabase · InterfaceEnumerating │
└─────────────────────────────────────────────────────────┘
```

## Scan lifecycle

1. Parse target expression → ordered unique `IPv4Address` list (cap warning above threshold).
2. Create `ScanGeneration` UUID; cancel prior task.
3. For each address, run bounded worker pool:
   - TCP probes (configured ports) with timeout.
   - Optional ICMP adapter (best-effort).
   - On any positive signal → mark online, record probe latency.
   - Reverse DNS + merge neighbor MAC + OUI vendor + open services.
4. Yield `HostRecord` updates only if generation still current.
5. Completion sets progress to finished; UI remains interactive.

## Result reconciliation

`HostRecord` is keyed by IPv4. Partial updates merge non-nil fields. Favorites overlay custom name/notes without inventing network facts.

## Device status

`DeviceStatusClassifier` turns evidence into a status. It is a pure function of the latest scan and saved scans, so tests use fixtures only.

- **Online** needs an answer in the latest scan. A neighbor-table entry alone is not an answer.
- **Offline** needs a device known from the last 30 days to miss at least two comparable scans, ten minutes or more apart, while others answered on what is recognizably the same network.
- Everything else is **Unknown**. `statusExplanation` states the reason shown in the inspector.

`ScanResponse` records separately whether an address answered.

## Updates

`UpdateController` wraps Sparkle. It is inactive unless the bundle contains a feed address and public key, which only release builds do. It holds back reminders and relaunches while a scan runs. See [UPDATES.md](UPDATES.md).

## Dependency injection

Protocols in `OpenLANScannerCore` allow `SimulatedTransport` in tests. Production uses Network.framework `NWConnection`, `getifaddrs`, routing/ARP sysctl, and `Network` Bonjour browsers.

## Shared UI state

- `HostFilter` decides which rows are visible and describes the active filters.
- `DeviceCommand` defines each device action once for the inspector, context menu, and Device menu.
- `requestScan()` validates the range for every way of starting a scan.
- Only visible rows count as selected, so actions never reach a device hidden by a filter.

## IPv4 and IPv6

Every result, favorite, and history entry is keyed by `IPv4Address`. IPv6 is recognised only to explain that it is not supported (`IPv6Literal`). Bonjour lookups are limited to IPv4, because macOS otherwise prefers IPv6 for a device that offers both and the result has no IPv4 address to match. Only the remote end of a lookup identifies a device; the local end is this Mac.

Service types in `SystemBonjourBrowser` must also be listed under `NSBonjourServices` in `App/Info.plist`. A test compares the two.

## Demo mode

`--demo-ui` uses fictional TEST-NET-3 hosts, a simulated scan engine, and temporary settings and files. It sends no probes, opens no devices, and does not read or change real user data. `--export-screenshots <directory>` writes a PNG of each main state and quits.

## Persistence

- Preferences: `UserDefaults` via `ScanPreferences`
- Favorites: Application Support JSON (`favorites.json`)
- An unreadable favorites or history file is copied to `<name>.unreadable` before anything is written
- Table layout: `ols.table.layout` in `UserDefaults`; only widths the user dragged are stored
- Device types: `device-types.json`. Updated vendor database: `vendors.tsv`; the bundled copy is used if it is missing or damaged
- No telemetry; the vendor database is updated only on request

## Subprocess policy

Shell parsing of network tables is avoided. Terminal launches for user-facing Ping/Traceroute/SSH pass argv-style commands via AppleScript/`open`. Wake-on-LAN uses a UDP socket directly.
