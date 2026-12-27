# Manufacturer logos

| File | Purpose |
|---|---|
| `Resources/VendorLogos/brands.txt` | Which registered names may show which logo. Edited by hand |
| `Resources/VendorLogos/logos.json` | Generated outlines and colors. Do not edit |
| `Scripts/update-vendor-logos.py` | Builds one from the other |

Logos come from [Simple Icons](https://simpleicons.org/), pinned to one version and checked against its published hash. They are part of the app and never downloaded by it.

## Rules

- **Official artwork only.** Never draw, trace, or approximate a logo. Without suitable artwork, the neutral icon is right.
- **Check the terms.** The script refuses icons that Simple Icons lists under a licence of their own. Read the brand's guidelines before adding one.
- **Match exact names.** Write each name as IEEE lists it. Only capitals, punctuation, and endings such as "Inc." are ignored, so an unrelated company with a similar name cannot get the logo.
- **Take care with subsidiaries.** Use a parent's logo only where the product line carries that brand today, as with Cisco Meraki.
- **Check that it is the same company.** Several icons share a name with a hardware maker but belong to someone else, such as "eve", "sharp", and "beats".

## Add a logo

1. Find the slug on simpleicons.org.
2. Find the registered names:

   ```bash
   grep -i "synology" Resources/OUI/vendors.tsv | cut -f1
   ```

3. Add a line to `brands.txt`: `slug | Brand name | Registered name | …`
4. Run `./Scripts/update-vendor-logos.py`, then the tests.
5. Look at it in light and dark mode, in the table and in the inspector:

   ```bash
   ./Scripts/export-demo-screenshots.sh --all /tmp/ols-shots
   ```

If a company asks for its logo to be removed, delete its line and run the script again. The name stays, with the neutral icon.

## Trademarks

Logos belong to their owners. Simple Icons gives its files to the public domain, but that does not cover the trademarks. The app shows a logo only to say who made a network adapter, next to the name, unaltered apart from color. Some companies restrict any use of their logo; **Settings → Appearance** can hide all of them.

## Device types

Device type icons are Apple's SF Symbols and say nothing about the maker. The app suggests a type only from the hostname and open services, never from the manufacturer alone. People can choose another type or icon, which is saved in `device-types.json`.
