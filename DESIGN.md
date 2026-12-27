# Open LAN Scanner — Design

## Audience and tasks

Network-savvy Mac users who need a fast, honest LAN inventory: pick an interface, set a range, scan, act on hosts. Primary task is **scan → find → open/copy/wake**.

## Visual direction

**Precision instrument** — dense, calm utility chrome. No dashboard cards, charts, or onboarding carousels. Hierarchy comes from the toolbar + results table + optional inspector.

Native macOS materials and controls. SF Symbols, plus manufacturer logos where they identify a vendor. System typography (SF Pro) for OS alignment and Dynamic Type.

## Color tokens

| Token | Light | Dark |
|---|---|---|
| background | `#F4F5F7` | `#1C1D1F` |
| surface | `#FFFFFF` | `#2A2B2E` |
| text | `#1A1C1E` | `#F3F4F6` |
| mutedText | `#5C6370` | `#A0A6B0` |
| border | `#D5D8DE` | `#3E4248` |
| accent | `#0F6B63` | `#3DBEAF` |
| onAccent | `#FFFFFF` | `#062E2A` |
| accentFill | `#0F6B63` | `#147A71` |
| focus | `#0F6B63` | `#3DBEAF` |
| success | `#1B7F4A` | `#3DDC97` |
| warning | `#A15C00` | `#F0B429` |
| error | `#B42318` | `#F97066` |
| offline | `#8B919A` | `#6B7280` |

Status colors are adaptive semantic tokens (not a fixed green). Online = success, Offline = warning, Unknown = muted, each with its own symbol and word. Must remain readable on alternating and selected rows.

## Type scale (SwiftUI / AppKit table)

| Role | Size | Weight |
|---|---|---|
| caption | 11–12 | regular |
| secondary / table (default) | 13 | regular |
| table (compact) | 12 | regular |
| toolbar | 13 | medium |
| title | 15 | semibold |

Monospaced digits for IP, MAC, and latency/response columns.

## Layout tokens (`OLSTheme`)

Implemented in `Theme.swift` and reused by toolbar, inspector, footer, and sheets:

| Token | Value | Use |
|---|---|---|
| `contentInset` | 16 pt | Outer pane / sheet padding |
| `controlGap` | 8 pt | Tight control spacing |
| `relatedGap` | 12 pt | Related content blocks |
| `inspectorSectionGap` | 20 pt | Inspector sections |
| `tableRowHeight` | 28 pt | Default density |
| `tableRowHeightCompact` | 22 pt | Compact preference |
| `tableFontSize` | 13 / 12 | Default / compact |
| Inspector width | 270–360 pt (ideal 300) | Trailing split |
| Window min | 800×480 | Labels collapse before controls disappear |
| Window default | 1120×700 | First launch |

Spare table width goes to Name and Services. Only widths the user drags are saved. Response values and their header are right-aligned; the method is in the tooltip and inspector.

Do not sprinkle padding indiscriminately — apply tokens at pane and group boundaries.

## Icons

App icon: a mint radar scope on deep teal, sweeping toward an amber device. Keep the sweep, ring, and amber dot recognizable at 16 px; drop the inner rings below 128 px.

SF Symbols: `wifi`, `play.fill`, `stop.fill`, `star`, `magnifyingglass`, `network`, `sidebar.trailing`, `line.3.horizontal.decrease.circle`, `checkmark.circle.fill`, `questionmark.circle`. One family, consistent hierarchical rendering.

## Motion

160ms control feedback; interruptible. Progress is a determinate bar — not decorative. Honor Reduce Motion.

## Layout

```
┌─ Window toolbar ───────────────────────────────────────── History · Inspector ─┐
├─ Scan bar:    interface · range · range options · Scan/Stop                    │
├─ Results bar: count · active filters · Clear ············ Filters · search     │
├─ Results table (flexible) ──────────────┬─ Inspector (optional, scrollable) ───┤
├─────────────────────────────────────────┴──────────────────────────────────────┤
└─ Status bar:  message · progress ····································· elapsed ─┘
```

- **Scan bar:** what will be scanned. A range problem is explained under the field, whichever command started the scan.
- **Results bar:** what is shown and why. Status segments carry counts. Active filters are removable tags, with Clear All Filters beside them.
- **Table:** Name, IP Address, Status, Vendor, MAC Address, Services, Response. No stripes below the last row.
- **Inspector:** name and status, suggested actions, More Actions, details, favorite. Favorites are edited in a sheet with Save and Cancel.
- **Empty window:** one short explanation and one primary action.
- **Settings:** General, Scanning, Appearance, Vendor Database, Updates, Privacy, About (⌘,). Changes apply immediately.
- **Compare Saved Scans:** each scan shows its time and range. Uncertain matches are flagged. A partial scan is never evidence that a device was removed.

Errors give a cause and a recovery. A timeout is never presented as proof that a device left the network.

## Language

Use readable labels (“TCP connection”, “Open TCP port”, “Responded”, “No response”, “Unavailable”). Keep raw evidence kinds behind expandable details.
