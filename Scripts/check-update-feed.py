#!/usr/bin/env python3
"""Checks an update feed before anyone sees it. Used by release.sh and the Pages workflow.

  check-update-feed.py FEED --version X.Y.Z [--archive ZIP]   compare the entry with a local archive
  check-update-feed.py FEED --version X.Y.Z --online          also require every download to exist
"""
import argparse
import pathlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
PREFIX = "https://github.com/rallyrat/open-lan-scanner/releases/download/"


def fail(message):
    sys.exit(f"error: {message}")


parser = argparse.ArgumentParser()
parser.add_argument("feed", type=pathlib.Path)
parser.add_argument("--version", required=True)
parser.add_argument("--archive", type=pathlib.Path)
parser.add_argument("--online", action="store_true")
options = parser.parse_args()

text = options.feed.read_text("utf-8")
if "<!DOCTYPE" in text or "<!ENTITY" in text:
    fail("the feed declares entities")
if not re.search(r"<!-- sparkle-signatures:\s*edSignature: \S+\s*length: \d+", text):
    fail("the feed is not signed")

builds, found = [], None
for item in ET.fromstring(text).iter("item"):
    version, build = item.findtext(SPARKLE + "shortVersionString"), item.findtext(SPARKLE + "version")
    enclosure = item.find("enclosure")
    if enclosure is None or not version or not (build or "").isdigit():
        fail("an entry has no download, version, or build number")
    url, length = enclosure.get("url", ""), enclosure.get("length", "")
    if not url.startswith(f"{PREFIX}v{version}/"):
        fail(f"{version} points outside its GitHub release: {url}")
    if not enclosure.get(SPARKLE + "edSignature"):
        fail(f"{version} has no signature")
    builds.append((int(build), version))
    if version == options.version:
        found = (int(build), url, length)
    if options.online:
        result = subprocess.run(["curl", "-fsSLI", "--proto", "=https", "--max-time", "60", "-w", "%{http_code} %header{content-length}",
                                 "-o", "/dev/null", url], capture_output=True, text=True)
        if result.stdout.split() != ["200", length]:
            fail(f"{version} is not downloadable at the expected size: {url} ({result.stdout or result.stderr})")

if not found:
    fail(f"the feed has no entry for {options.version}")
if len({build for build, _ in builds}) != len(builds):
    fail("two entries share a build number")
if found[0] != max(builds)[0]:
    fail(f"{options.version} is not the newest build in the feed")
if options.archive and (not found[1].endswith("/" + options.archive.name) or int(found[2]) != options.archive.stat().st_size):
    fail("the entry does not match the archive")
print(f"Update feed OK: {options.version} (build {found[0]}), {len(builds)} version(s)")
