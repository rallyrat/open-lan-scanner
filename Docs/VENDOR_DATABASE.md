# Vendor database

The app names the maker of a network adapter from the first digits of its MAC address. The list is on the Mac, and no address is ever looked up online.

## Source

The three public lists of the [IEEE Registration Authority](https://standards.ieee.org/products-programs/regauth/):

| List | Prefix length |
|---|---|
| MA-L | 6 hex digits |
| MA-M | 7 |
| MA-S | 9 |

The longest matching prefix wins. Blocks that IEEE holds only to divide further are left out. Randomized, multicast, and malformed addresses never get a manufacturer.

## Refresh the bundled copy

```bash
./Scripts/update-vendor-database.py
git diff --stat Resources/OUI/vendors.tsv
```

The script downloads the lists over HTTPS, refuses an incomplete one, and writes `Resources/OUI/vendors.tsv`. The same input gives the same file. `--from DIR` uses files already downloaded; `--check` only validates.

Refresh it shortly before a release, then run `./Scripts/update-vendor-logos.py --check` and the tests.

## Update in the app

**Settings → Vendor Database → Update Database** downloads the same three files. The new database replaces the old one only after it has passed every check, in one step. A failed or cancelled update leaves the current one in use, and a damaged file makes the app fall back to the bundled copy. **Restore Bundled Database** returns to it at any time.

See [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md) for terms.
