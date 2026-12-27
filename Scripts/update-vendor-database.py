#!/usr/bin/env python3
"""Rebuilds the bundled vendor database from the IEEE public registries.

  ./Scripts/update-vendor-database.py                 download from IEEE and rebuild
  ./Scripts/update-vendor-database.py --from DIR      rebuild from oui.csv, mam.csv, oui36.csv in DIR
  ./Scripts/update-vendor-database.py --check         validate the bundled file only

Output: Resources/OUI/vendors.tsv. The app reads and writes the same format (VendorDatabase.swift):
"#key: value" lines, then one line per organization: official name, tab, space-separated prefixes.
The same input always gives the same output.
"""
import argparse
import csv
import datetime
import email.utils
import io
import pathlib
import re
import subprocess
import sys
import tempfile

OUTPUT = pathlib.Path(__file__).resolve().parent.parent / "Resources/OUI/vendors.tsv"
# Registry, file, prefix length in hex digits, and the fewest entries a complete list can have.
REGISTRIES = [
    ("MA-L", "oui.csv", "https://standards-oui.ieee.org/oui/oui.csv", 6, 30_000),
    ("MA-M", "mam.csv", "https://standards-oui.ieee.org/oui28/mam.csv", 7, 4_000),
    ("MA-S", "oui36.csv", "https://standards-oui.ieee.org/oui36/oui36.csv", 9, 5_000),
]
# IEEE owns these blocks only to divide them into MA-M and MA-S. They do not name a manufacturer.
SUBDIVIDED = "IEEE Registration Authority"


def fail(message):
    sys.exit(f"error: {message}")


def read(source, name, url):
    """Returns the CSV text and the date the list was published."""
    if source:
        path = pathlib.Path(source) / name
        return path.read_text("utf-8"), datetime.date.fromtimestamp(path.stat().st_mtime)
    print(f"Downloading {url}")
    # curl, because the IEEE server refuses Python's own client.
    with tempfile.TemporaryDirectory() as folder:
        body, headers = pathlib.Path(folder) / "body", pathlib.Path(folder) / "headers"
        result = subprocess.run(["curl", "-fsSL", "--proto", "=https", "--max-time", "120",
                                 "-D", headers, "-o", body, url])
        if result.returncode:
            fail(f"could not download {url}")
        modified = re.findall(r"(?im)^last-modified:\s*(.+?)\s*$", headers.read_text("latin-1"))
        date = email.utils.parsedate_to_datetime(modified[-1]).date() if modified else datetime.date.today()
        return body.read_text("utf-8"), date


def build(source):
    owners, dates, counts, duplicates = {}, [], {}, 0
    for registry, name, url, digits, minimum in REGISTRIES:
        text, date = read(source, name, url)
        dates.append(date)
        rows = csv.DictReader(io.StringIO(text))
        if not rows.fieldnames or not {"Registry", "Assignment", "Organization Name"} <= set(rows.fieldnames):
            fail(f"{name} is not an IEEE registry list")
        counts[registry] = 0
        for row in rows:
            prefix = row["Assignment"].strip().upper()
            owner = " ".join((row["Organization Name"] or "").split())
            if row["Registry"] != registry or not re.fullmatch(rf"[0-9A-F]{{{digits}}}", prefix):
                fail(f"{name}: unexpected row {row}")
            if not owner or owner == SUBDIVIDED:
                continue
            if prefix in owners:
                duplicates += 1  # IEEE lists a few old prefixes twice. The first entry wins.
                continue
            owners[prefix] = owner
            counts[registry] += 1
        if counts[registry] < minimum:
            fail(f"{name} has only {counts[registry]} entries; expected at least {minimum}")

    groups = {}
    for prefix, owner in owners.items():
        groups.setdefault(owner, []).append(prefix)
    lines = [
        "#format: ols-vendors-1",
        f"#version: {max(dates):%Y.%m.%d}",
        "#source: IEEE Registration Authority public listings (MA-L, MA-M, MA-S)",
        f"#entries: {len(owners)}",
    ]
    lines += [f"{owner}\t{' '.join(sorted(groups[owner]))}" for owner in sorted(groups)]
    OUTPUT.write_text("\n".join(lines) + "\n", "utf-8")
    print(f"Wrote {OUTPUT}: {len(owners)} prefixes {counts}, {len(groups)} organizations, "
          f"{duplicates} duplicates skipped, {OUTPUT.stat().st_size} bytes")


def check():
    lines = OUTPUT.read_text("utf-8").splitlines()
    header = dict(line[1:].split(": ", 1) for line in lines if line.startswith("#"))
    prefixes = [p for line in lines if not line.startswith("#") for p in line.split("\t")[1].split()]
    if header.get("format") != "ols-vendors-1":
        fail("unknown format")
    if len(prefixes) != len(set(prefixes)) or len(prefixes) != int(header["entries"]):
        fail("duplicate prefixes, or the entry count is wrong")
    for registry, _, _, digits, minimum in REGISTRIES:
        if sum(len(p) == digits for p in prefixes) < minimum:
            fail(f"too few {registry} entries")
    if any(not re.fullmatch(r"[0-9A-F]{6}|[0-9A-F]{7}|[0-9A-F]{9}", p) for p in prefixes):
        fail("malformed prefix")
    print(f"Vendor database {header['version']}: {len(prefixes)} prefixes OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--from", dest="source")
    parser.add_argument("--check", action="store_true")
    options = parser.parse_args()
    if not options.check:
        build(options.source)
    check()
